CREATE TABLE auth.web_admins (
    username text PRIMARY KEY CHECK (username = lower(username) AND username ~ '^[a-z0-9_.-]{1,64}$'),
    password_hash text NOT NULL,
    enabled boolean NOT NULL DEFAULT true
);

CREATE TABLE auth.web_member_credentials (
    user_id uuid PRIMARY KEY REFERENCES auth.users(id),
    password_hash text NOT NULL
);

CREATE TABLE auth.web_member_sessions (
    token_hash text PRIMARY KEY,
    user_id uuid NOT NULL REFERENCES auth.web_member_credentials(user_id) ON DELETE CASCADE,
    expires_at timestamptz NOT NULL
);

CREATE INDEX web_member_sessions_user_idx ON auth.web_member_sessions(user_id);
CREATE INDEX web_member_sessions_expiry_idx ON auth.web_member_sessions(expires_at);

CREATE FUNCTION auth.web_admin_hash(p_username text)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT password_hash FROM auth.web_admins WHERE username = p_username AND enabled;
$function$;

CREATE FUNCTION auth.list_web_admins()
RETURNS TABLE (username text, enabled boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT account.username, account.enabled FROM auth.web_admins AS account ORDER BY account.username;
$function$;

CREATE FUNCTION auth.create_web_admin(p_username text, p_hash text)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    INSERT INTO auth.web_admins (username, password_hash) VALUES (p_username, p_hash);
$function$;

CREATE FUNCTION auth.reset_web_admin_password(p_username text, p_hash text)
RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    WITH updated AS (
        UPDATE auth.web_admins SET password_hash = p_hash WHERE username = p_username RETURNING 1
    )
    SELECT EXISTS (SELECT FROM updated);
$function$;

CREATE FUNCTION auth.set_web_admin_enabled(p_username text, p_enabled boolean)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
BEGIN
    IF NOT p_enabled AND p_username = current_setting('mtap.web_actor', true) THEN
        RAISE EXCEPTION USING ERRCODE = 'MT006', MESSAGE = 'Cannot disable the current administrator';
    END IF;
    UPDATE auth.web_admins SET enabled = p_enabled WHERE username = p_username;
    RETURN FOUND;
END;
$function$;

CREATE FUNCTION auth.set_web_member_password(p_user_id uuid, p_hash text)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    INSERT INTO auth.web_member_credentials (user_id, password_hash)
    VALUES (p_user_id, p_hash)
    ON CONFLICT (user_id) DO UPDATE SET password_hash = EXCLUDED.password_hash;
    DELETE FROM auth.web_member_sessions WHERE user_id = p_user_id;
$function$;

CREATE FUNCTION auth.web_member_hash(p_username text)
RETURNS TABLE (user_id uuid, password_hash text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT account.id, credential.password_hash
    FROM auth.users AS account
    JOIN auth.web_member_credentials AS credential ON credential.user_id = account.id
    WHERE account.username = p_username AND account.enabled;
$function$;

CREATE FUNCTION auth.start_web_member_session(p_user_id uuid, p_password_hash text, p_token_hash text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
BEGIN
    PERFORM FROM auth.web_member_credentials AS credential
    JOIN auth.users AS account ON account.id = credential.user_id AND account.enabled
    WHERE credential.user_id = p_user_id AND credential.password_hash = p_password_hash
    FOR UPDATE OF credential FOR SHARE OF account;
    IF NOT FOUND THEN
        RETURN false;
    END IF;
    DELETE FROM auth.web_member_sessions WHERE expires_at <= statement_timestamp();
    INSERT INTO auth.web_member_sessions (token_hash, user_id, expires_at)
    VALUES (p_token_hash, p_user_id, statement_timestamp() + interval '8 hours');
    RETURN true;
END;
$function$;

CREATE FUNCTION auth.end_web_member_session(p_token_hash text)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    DELETE FROM auth.web_member_sessions WHERE token_hash = p_token_hash;
$function$;

CREATE FUNCTION auth.revoke_web_member_sessions_on_disable()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
BEGIN
    DELETE FROM auth.web_member_sessions WHERE user_id = NEW.id;
    RETURN NULL;
END;
$function$;

CREATE TRIGGER web_member_disabled
AFTER UPDATE OF enabled ON auth.users FOR EACH ROW
WHEN (OLD.enabled AND NOT NEW.enabled)
EXECUTE FUNCTION auth.revoke_web_member_sessions_on_disable();

CREATE FUNCTION auth.user_has_permission_for(p_user uuid, p_tenant uuid, p_application uuid, p_code text)
RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog
AS $function$
    SELECT EXISTS (
        SELECT FROM auth.user_roles AS membership
        JOIN auth.role_permissions AS grant_row
            ON (grant_row.tenant_id, grant_row.role_id) = (membership.tenant_id, membership.role_id)
        JOIN auth.permissions AS permission
            ON (permission.application_id, permission.id) = (grant_row.application_id, grant_row.permission_id)
        WHERE (membership.tenant_id, membership.user_id, grant_row.application_id, permission.code)
            = (p_tenant, p_user, p_application, p_code)
    );
$function$;

CREATE OR REPLACE FUNCTION auth.has_permission(p_code text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT coalesce((
        SELECT auth.user_has_permission_for(context.user_id, context.tenant_id, context.application_id, p_code)
        FROM auth.current_context() AS context
    ), false);
$function$;

CREATE FUNCTION auth.web_member_workspace(p_token_hash text, p_tenant_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
DECLARE
    account auth.users;
    selected platform.tenants;
    memberships jsonb;
    applications jsonb;
    organizations jsonb;
    platform_app uuid;
    may_read_organizations boolean;
BEGIN
    SELECT user_row.* INTO account
    FROM auth.web_member_sessions AS session_row
    JOIN auth.users AS user_row ON user_row.id = session_row.user_id AND user_row.enabled
    WHERE session_row.token_hash = p_token_hash AND session_row.expires_at > statement_timestamp();
    IF NOT FOUND THEN
        RETURN NULL;
    END IF;

    SELECT coalesce(jsonb_agg(jsonb_build_object('id', tenant.id, 'name', tenant.name)
                             ORDER BY tenant.name, tenant.id), '[]'::jsonb)
    INTO memberships
    FROM platform.tenants AS tenant
    JOIN auth.tenant_users AS member ON member.tenant_id = tenant.id AND member.active
    WHERE tenant.status = 'ACTIVE' AND member.user_id = account.id;

    SELECT tenant.* INTO selected
    FROM platform.tenants AS tenant
    JOIN auth.tenant_users AS member ON member.tenant_id = tenant.id AND member.active
    WHERE tenant.status = 'ACTIVE' AND member.user_id = account.id
      AND (p_tenant_id IS NULL OR tenant.id = p_tenant_id)
    ORDER BY tenant.name, tenant.id
    LIMIT 1;
    IF p_tenant_id IS NOT NULL AND NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = 'MT008', MESSAGE = 'Tenant is unavailable for this session';
    END IF;

    SELECT coalesce(jsonb_agg(jsonb_build_object('id', app.id, 'code', app.code, 'name', app.name)
                             ORDER BY app.code), '[]'::jsonb)
    INTO applications
    FROM platform.applications AS app
    JOIN platform.tenant_applications AS binding ON binding.application_id = app.id AND binding.enabled
    WHERE binding.tenant_id = selected.id AND app.enabled;

    SELECT app.id INTO platform_app
    FROM platform.applications AS app
    JOIN platform.tenant_applications AS binding ON binding.application_id = app.id AND binding.enabled
    WHERE binding.tenant_id = selected.id AND app.code = 'platform' AND app.enabled;
    may_read_organizations := auth.user_has_permission_for(
        account.id, selected.id, platform_app, 'platform.organization.read'
    );

    SELECT coalesce(jsonb_agg(jsonb_build_object('id', organization.id, 'parent_id', organization.parent_id,
                         'code', organization.code, 'name', organization.name, 'enabled', organization.enabled)
                         ORDER BY organization.code), '[]'::jsonb)
    INTO organizations
    FROM platform.organizations AS organization
    WHERE may_read_organizations AND organization.tenant_id = selected.id;

    RETURN jsonb_build_object(
        'display_name', account.display_name, 'tenants', memberships,
        'tenant_id', selected.id, 'tenant_name', selected.name,
        'applications', applications, 'may_read_organizations', may_read_organizations,
        'organizations', organizations
    );
END;
$function$;

CREATE FUNCTION audit.set_web_request(p_actor text, p_request_id uuid)
RETURNS void LANGUAGE plpgsql VOLATILE SET search_path = pg_catalog
AS $function$
BEGIN
    PERFORM set_config('mtap.web_actor', p_actor, true);
    PERFORM set_config('mtap.web_request_id', p_request_id::text, true);
END;
$function$;

REVOKE EXECUTE ON FUNCTION
    auth.web_admin_hash(text), auth.list_web_admins(), auth.create_web_admin(text, text),
    auth.reset_web_admin_password(text, text), auth.set_web_admin_enabled(text, boolean),
    auth.set_web_member_password(uuid, text), auth.web_member_hash(text),
    auth.start_web_member_session(uuid, text, text), auth.end_web_member_session(text),
    auth.revoke_web_member_sessions_on_disable(), auth.user_has_permission_for(uuid, uuid, uuid, text),
    auth.web_member_workspace(text, uuid), audit.set_web_request(text, uuid)
FROM PUBLIC;
GRANT USAGE ON SCHEMA audit TO mtap_admin;
GRANT EXECUTE ON FUNCTION
    auth.web_admin_hash(text), auth.list_web_admins(), auth.create_web_admin(text, text),
    auth.reset_web_admin_password(text, text), auth.set_web_admin_enabled(text, boolean),
    auth.set_web_member_password(uuid, text), auth.web_member_hash(text),
    auth.start_web_member_session(uuid, text, text), auth.end_web_member_session(text),
    auth.web_member_workspace(text, uuid), audit.set_web_request(text, uuid)
TO mtap_admin;

CREATE OR REPLACE FUNCTION audit.capture_row_change()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
DECLARE
    previous_row jsonb;
    current_row jsonb;
    resource_row jsonb;
    resource_key jsonb;
    before_snapshot jsonb;
    after_snapshot jsonb;
    actor record;
    operation_id uuid;
    web_actor text;
    web_request uuid;
BEGIN
    IF TG_OP <> 'INSERT' THEN
        previous_row := to_jsonb(OLD);
    END IF;
    IF TG_OP <> 'DELETE' THEN
        current_row := to_jsonb(NEW);
    END IF;
    IF previous_row IS NOT DISTINCT FROM current_row THEN
        RETURN NULL;
    END IF;

    resource_row := coalesce(current_row, previous_row);
    SELECT jsonb_object_agg(key, value) INTO resource_key
    FROM jsonb_each(resource_row)
    WHERE key = ANY(string_to_array(TG_ARGV[0], ','));

    -- Snapshot only explicitly listed columns. Unlisted fields may contain sensitive data.
    SELECT jsonb_object_agg(key, value) INTO before_snapshot
    FROM jsonb_each(previous_row)
    WHERE key = ANY(string_to_array(TG_ARGV[1], ','));
    SELECT jsonb_object_agg(key, value) INTO after_snapshot
    FROM jsonb_each(current_row)
    WHERE key = ANY(string_to_array(TG_ARGV[1], ','));

    SELECT * INTO actor FROM auth.current_context();
    IF pg_has_role(session_user, 'mtap_admin', 'USAGE') OR session_user = 'mtap_owner' THEN
        web_actor := nullif(current_setting('mtap.web_actor', true), '');
        web_request := nullif(current_setting('mtap.web_request_id', true), '')::uuid;
    END IF;
    INSERT INTO audit.operation_logs (
        tenant_id, application_id, user_id, request_id, database_login, action,
        resource_type, resource_id, metadata
    )
    VALUES (
        coalesce((resource_row ->> 'tenant_id')::uuid,
                 CASE WHEN TG_TABLE_NAME = 'tenants' THEN (resource_row ->> 'id')::uuid END,
                 actor.tenant_id),
        coalesce((resource_row ->> 'application_id')::uuid,
                 CASE WHEN TG_TABLE_NAME = 'applications' THEN (resource_row ->> 'id')::uuid END,
                 actor.application_id),
        actor.user_id, coalesce(actor.request_id, web_request), session_user, TG_OP,
        TG_TABLE_SCHEMA || '.' || TG_TABLE_NAME, resource_key,
        CASE WHEN TG_TABLE_NAME LIKE '%configs' THEN '{"values_redacted":true}'::jsonb ELSE '{}'::jsonb END
        || CASE WHEN web_actor IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('web_actor', web_actor) END
    )
    RETURNING id INTO operation_id;

    INSERT INTO audit.data_change_logs (operation_id, before_data, after_data)
    VALUES (operation_id, before_snapshot, after_snapshot);
    RETURN NULL;
END;
$function$;


CREATE TRIGGER audit_row_change AFTER INSERT OR UPDATE OR DELETE ON auth.web_admins
FOR EACH ROW EXECUTE FUNCTION audit.capture_row_change('username', 'username,enabled');
CREATE TRIGGER audit_row_change AFTER INSERT OR UPDATE OR DELETE ON auth.web_member_credentials
FOR EACH ROW EXECUTE FUNCTION audit.capture_row_change('user_id', 'user_id');
