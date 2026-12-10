CREATE OR REPLACE FUNCTION auth.web_tenant_settings(p_token text, p_tenant uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT jsonb_build_object('name', name, 'time_zone', time_zone, 'contact', contact)
    FROM platform.tenants
    WHERE id = p_tenant AND auth.web_tenant_access_actor(p_token, p_tenant) IS NOT NULL;
$function$;

CREATE OR REPLACE FUNCTION auth.update_web_tenant_settings(
    p_token text, p_tenant uuid, p_name text, p_zone text, p_contact text, p_request uuid
)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
DECLARE
    actor text := auth.web_tenant_access_actor(p_token, p_tenant);
BEGIN
    IF actor IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'MT008', MESSAGE = 'Tenant settings access denied';
    END IF;
    IF NOT EXISTS (SELECT FROM pg_timezone_names WHERE name = p_zone) THEN
        RAISE EXCEPTION USING ERRCODE = 'MT006', MESSAGE = 'Invalid time zone';
    END IF;
    PERFORM audit.set_web_request(actor, p_request);
    UPDATE platform.tenants SET name = p_name, time_zone = p_zone, contact = nullif(p_contact, ''),
        updated_at = statement_timestamp()
    WHERE id = p_tenant AND (name, time_zone, contact) IS DISTINCT FROM (p_name, p_zone, nullif(p_contact, ''));
END;
$function$;

CREATE OR REPLACE FUNCTION auth.web_tenant_organizations(p_token text, p_tenant uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT jsonb_build_object(
        'organizations', ARRAY(
            SELECT row_to_json(org) FROM platform.list_organizations(p_tenant) AS org
        ),
        'memberships', ARRAY(
            SELECT jsonb_build_object('organization_id', organization_id, 'user_id', user_id)
            FROM platform.organization_members WHERE tenant_id = p_tenant
        )
    )
    WHERE auth.web_tenant_access_actor(p_token, p_tenant) IS NOT NULL;
$function$;

CREATE OR REPLACE FUNCTION auth.change_web_tenant_organization(
    p_token text, p_tenant uuid, p_operation text, p_org uuid, p_parent uuid,
    p_source uuid, p_user uuid, p_code text, p_name text, p_request uuid
)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
DECLARE
    actor text := auth.web_tenant_access_actor(p_token, p_tenant);
BEGIN
    IF actor IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'MT008', MESSAGE = 'Organization management access denied';
    END IF;
    IF p_operation <> 'create' AND NOT EXISTS (
        SELECT FROM platform.organizations WHERE (tenant_id, id) = (p_tenant, p_org)
    ) THEN
        RAISE EXCEPTION USING ERRCODE = 'MT008', MESSAGE = 'Organization is outside this tenant';
    END IF;
    PERFORM audit.set_web_request(actor, p_request);
    CASE p_operation
        WHEN 'create' THEN RETURN platform.create_organization(p_tenant, p_code, p_name, p_parent);
        WHEN 'rename' THEN PERFORM platform.rename_organization(p_tenant, p_org, p_name);
        WHEN 'move' THEN PERFORM platform.move_organization(p_tenant, p_org, p_parent);
        WHEN 'enable' THEN PERFORM platform.set_organization_enabled(p_tenant, p_org, true);
        WHEN 'disable' THEN PERFORM platform.set_organization_enabled(p_tenant, p_org, false);
        WHEN 'add' THEN PERFORM platform.add_organization_member(p_tenant, p_org, p_user);
        WHEN 'remove' THEN PERFORM platform.remove_organization_member(p_tenant, p_org, p_user);
        WHEN 'transfer' THEN
            PERFORM FROM platform.organization_members
            WHERE (tenant_id, organization_id, user_id) = (p_tenant, p_source, p_user) FOR UPDATE;
            IF NOT FOUND OR p_source = p_org THEN
                RAISE EXCEPTION USING ERRCODE = 'MT006', MESSAGE = 'Source organization membership is invalid';
            END IF;
            PERFORM platform.add_organization_member(p_tenant, p_org, p_user);
            PERFORM platform.remove_organization_member(p_tenant, p_source, p_user);
        ELSE RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Unknown organization operation';
    END CASE;
    RETURN p_org;
END;
$function$;

DROP FUNCTION IF EXISTS auth.web_tenant_audit(text, uuid, text, text, date, date, integer);

CREATE OR REPLACE FUNCTION auth.web_tenant_audit(
    p_token text, p_tenant uuid, p_actor text, p_resource text, p_action text, p_from date, p_to date, p_offset integer
)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT jsonb_build_object('time_zone', tenant.time_zone, 'entries', ARRAY(
        SELECT jsonb_build_object('action', operation.action, 'resource', operation.resource_type,
            'subject', concat_ws(' · ', organization.name, affected.username),
            'actor', coalesce(operation.metadata->>'web_actor', account.username, operation.database_login::text),
            'time', to_char(operation.created_at AT TIME ZONE tenant.time_zone, 'YYYY-MM-DD HH24:MI:SS'),
            'request_id', operation.request_id, 'before', change.before_data, 'after', change.after_data)
        FROM audit.operation_logs AS operation
        JOIN audit.data_change_logs AS change ON change.operation_id = operation.id
        LEFT JOIN auth.users AS account ON account.id = operation.user_id
        LEFT JOIN platform.organizations AS organization ON organization.tenant_id = tenant.id
            AND organization.id = coalesce(operation.resource_id->>'organization_id',
                CASE WHEN operation.resource_type = 'platform.organizations' THEN operation.resource_id->>'id' END)::uuid
        LEFT JOIN auth.users AS affected ON affected.id = (operation.resource_id->>'user_id')::uuid
        WHERE operation.tenant_id = tenant.id
          AND operation.resource_type IN ('auth.tenant_invitations', 'auth.tenant_users', 'auth.roles',
              'auth.user_roles', 'auth.role_permissions', 'platform.organizations',
              'platform.organization_members', 'platform.tenants',
              'iot.sites', 'iot.device_types', 'iot.template_points', 'iot.devices', 'iot.points')
          AND (p_resource = '' OR operation.resource_type = p_resource)
          AND (p_action = '' OR operation.action = p_action)
          AND (p_actor = '' OR strpos(lower(coalesce(operation.metadata->>'web_actor', account.username,
                                                      operation.database_login::text)), lower(p_actor)) > 0)
          AND (p_from IS NULL OR operation.created_at >= (p_from::timestamp AT TIME ZONE tenant.time_zone))
          AND (p_to IS NULL OR operation.created_at < ((p_to + 1)::timestamp AT TIME ZONE tenant.time_zone))
        ORDER BY operation.created_at DESC, operation.id DESC LIMIT 26 OFFSET greatest(0, p_offset)
    ))
    FROM platform.tenants AS tenant
    WHERE tenant.id = p_tenant AND auth.web_tenant_access_actor(p_token, p_tenant) IS NOT NULL;
$function$;

CREATE OR REPLACE FUNCTION auth.web_member_security(p_token text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT jsonb_build_object('username', account.username, 'sessions', ARRAY(
        SELECT jsonb_build_object('current', other_session.token_hash = p_token,
            'created_at', other_session.created_at AT TIME ZONE 'UTC',
            'expires_at', other_session.expires_at AT TIME ZONE 'UTC')
        FROM auth.web_member_sessions AS other_session
        WHERE other_session.user_id = account.id AND other_session.expires_at > statement_timestamp()
        ORDER BY (other_session.token_hash = p_token) DESC, other_session.created_at DESC NULLS LAST
    ))
    FROM auth.web_member_sessions AS session_row
    JOIN auth.users AS account ON account.id = session_row.user_id AND account.enabled
    WHERE session_row.token_hash = p_token AND session_row.expires_at > statement_timestamp();
$function$;

CREATE OR REPLACE FUNCTION auth.web_member_own_password_hash(p_token text)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT credential.password_hash
    FROM auth.web_member_sessions AS session_row
    JOIN auth.users AS account ON account.id = session_row.user_id AND account.enabled
    JOIN auth.web_member_credentials AS credential ON credential.user_id = account.id
    WHERE session_row.token_hash = p_token AND session_row.expires_at > statement_timestamp();
$function$;

CREATE OR REPLACE FUNCTION auth.change_web_member_security(
    p_token text, p_old_hash text, p_new_hash text, p_request uuid
)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
DECLARE
    account_id uuid;
    actor text;
BEGIN
    SELECT account.id, account.username INTO account_id, actor
    FROM auth.web_member_sessions AS session_row
    JOIN auth.users AS account ON account.id = session_row.user_id AND account.enabled
    JOIN auth.web_member_credentials AS credential ON credential.user_id = account.id
    WHERE session_row.token_hash = p_token AND session_row.expires_at > statement_timestamp()
      AND (p_new_hash IS NULL OR credential.password_hash = p_old_hash)
    FOR UPDATE OF credential FOR SHARE OF account;
    IF account_id IS NULL OR NOT EXISTS (
        SELECT FROM auth.web_member_sessions WHERE token_hash = p_token AND expires_at > statement_timestamp()
    ) THEN
        RAISE EXCEPTION USING ERRCODE = 'MT008', MESSAGE = 'Account session changed';
    END IF;
    IF p_new_hash IS NOT NULL THEN
        PERFORM audit.set_web_request(actor, p_request);
        PERFORM auth.set_web_member_password(account_id, p_new_hash);
    ELSE
        DELETE FROM auth.web_member_sessions WHERE user_id = account_id AND token_hash <> p_token;
    END IF;
END;
$function$;

REVOKE ALL ON FUNCTION auth.web_tenant_settings(text, uuid),
    auth.update_web_tenant_settings(text, uuid, text, text, text, uuid),
    auth.web_tenant_organizations(text, uuid),
    auth.change_web_tenant_organization(text, uuid, text, uuid, uuid, uuid, uuid, text, text, uuid),
    auth.web_tenant_audit(text, uuid, text, text, text, date, date, integer),
    auth.web_member_security(text), auth.web_member_own_password_hash(text),
    auth.change_web_member_security(text, text, text, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION auth.web_tenant_settings(text, uuid),
    auth.update_web_tenant_settings(text, uuid, text, text, text, uuid),
    auth.web_tenant_organizations(text, uuid),
    auth.change_web_tenant_organization(text, uuid, text, uuid, uuid, uuid, uuid, text, text, uuid),
    auth.web_tenant_audit(text, uuid, text, text, text, date, date, integer),
    auth.web_member_security(text), auth.web_member_own_password_hash(text),
    auth.change_web_member_security(text, text, text, uuid) TO mtap_admin;
