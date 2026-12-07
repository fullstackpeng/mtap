CREATE OR REPLACE FUNCTION platform.set_tenant_status(p_tenant_id uuid, p_status text)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog
AS $function$
BEGIN
    UPDATE platform.tenants SET status = p_status WHERE id = p_tenant_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = 'MT001', MESSAGE = 'Tenant does not exist';
    END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION platform.set_tenant_application_enabled(
    p_tenant_id uuid, p_application_id uuid, p_enabled boolean
)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog
AS $function$
DECLARE
    tenant_status text;
    application_enabled boolean;
BEGIN
    IF p_enabled THEN
        SELECT status INTO tenant_status FROM platform.tenants WHERE id = p_tenant_id FOR SHARE;
        IF NOT FOUND THEN
            RAISE EXCEPTION USING ERRCODE = 'MT001', MESSAGE = 'Tenant does not exist';
        END IF;
        IF tenant_status <> 'ACTIVE' THEN
            RAISE EXCEPTION USING ERRCODE = 'MT002', MESSAGE = 'Tenant is not active';
        END IF;

        SELECT enabled INTO application_enabled
        FROM platform.applications WHERE id = p_application_id FOR SHARE;
        IF application_enabled IS DISTINCT FROM true THEN
            RAISE EXCEPTION USING ERRCODE = 'MT003', MESSAGE = 'Application is not enabled globally';
        END IF;

        INSERT INTO platform.tenant_applications (tenant_id, application_id)
        VALUES (p_tenant_id, p_application_id)
        ON CONFLICT (tenant_id, application_id) DO UPDATE SET enabled = true;
    ELSE
        UPDATE platform.tenant_applications
        SET enabled = false
        WHERE tenant_id = p_tenant_id AND application_id = p_application_id AND enabled;
    END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION platform.resolve_config(
    p_key text, p_tenant_id uuid DEFAULT NULL, p_application_id uuid DEFAULT NULL
)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog
AS $function$
    SELECT COALESCE(
        (SELECT value FROM platform.tenant_application_configs
         WHERE tenant_id = p_tenant_id AND application_id = p_application_id AND key = p_key),
        (SELECT value FROM platform.tenant_configs WHERE tenant_id = p_tenant_id AND key = p_key),
        (SELECT value FROM platform.system_configs WHERE key = p_key)
    );
$function$;

CREATE OR REPLACE FUNCTION platform.get_config(
    p_key text, p_tenant_id uuid DEFAULT NULL, p_application_id uuid DEFAULT NULL
)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog
AS $function$
    SELECT platform.resolve_config(p_key, p_tenant_id, p_application_id);
$function$;

CREATE OR REPLACE FUNCTION platform.set_config(
    p_key text, p_value jsonb, p_tenant_id uuid DEFAULT NULL, p_application_id uuid DEFAULT NULL
)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog
AS $function$
BEGIN
    IF p_tenant_id IS NULL AND p_application_id IS NULL THEN
        UPDATE platform.system_configs SET value = p_value WHERE key = p_key;
        IF NOT FOUND THEN
            RAISE EXCEPTION USING ERRCODE = 'MT006', MESSAGE = 'Configuration key is not registered';
        END IF;
    ELSIF p_tenant_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'MT006', MESSAGE = 'Application configuration requires a tenant';
    ELSIF p_application_id IS NULL THEN
        INSERT INTO platform.tenant_configs (tenant_id, key, value)
        VALUES (p_tenant_id, p_key, p_value)
        ON CONFLICT (tenant_id, key) DO UPDATE SET value = EXCLUDED.value;
    ELSE
        INSERT INTO platform.tenant_application_configs (tenant_id, application_id, key, value)
        VALUES (p_tenant_id, p_application_id, p_key, p_value)
        ON CONFLICT (tenant_id, application_id, key) DO UPDATE SET value = EXCLUDED.value;
    END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION platform.create_tenant(p_code text, p_name text)
RETURNS uuid LANGUAGE sql SET search_path = pg_catalog
AS $function$
    INSERT INTO platform.tenants (code, name) VALUES (p_code, p_name) RETURNING id;
$function$;

CREATE OR REPLACE FUNCTION platform.update_tenant(p_tenant_id uuid, p_name text)
RETURNS platform.tenants LANGUAGE sql SET search_path = pg_catalog
AS $function$
    UPDATE platform.tenants SET name = p_name WHERE id = p_tenant_id RETURNING *;
$function$;

CREATE OR REPLACE FUNCTION platform.register_application(p_code text, p_name text)
RETURNS uuid LANGUAGE sql SET search_path = pg_catalog
AS $function$
    INSERT INTO platform.applications (code, name) VALUES (p_code, p_name) RETURNING id;
$function$;

CREATE OR REPLACE FUNCTION platform.set_application_enabled(p_application_id uuid, p_enabled boolean)
RETURNS platform.applications LANGUAGE sql SET search_path = pg_catalog
AS $function$
    UPDATE platform.applications SET enabled = p_enabled WHERE id = p_application_id RETURNING *;
$function$;

CREATE OR REPLACE FUNCTION platform.activate_tenant(p_tenant_id uuid)
RETURNS void LANGUAGE sql SET search_path = pg_catalog
AS $function$
    SELECT platform.set_tenant_status(p_tenant_id, 'ACTIVE');
$function$;

CREATE OR REPLACE FUNCTION platform.suspend_tenant(p_tenant_id uuid)
RETURNS void LANGUAGE sql SET search_path = pg_catalog
AS $function$
    SELECT platform.set_tenant_status(p_tenant_id, 'SUSPENDED');
$function$;

CREATE OR REPLACE FUNCTION platform.archive_tenant(p_tenant_id uuid)
RETURNS void LANGUAGE sql SET search_path = pg_catalog
AS $function$
    SELECT platform.set_tenant_status(p_tenant_id, 'ARCHIVED');
$function$;

CREATE OR REPLACE FUNCTION platform.enable_application(p_tenant_id uuid, p_application_id uuid)
RETURNS void LANGUAGE sql SET search_path = pg_catalog
AS $function$
    SELECT platform.set_tenant_application_enabled(p_tenant_id, p_application_id, true);
$function$;

CREATE OR REPLACE FUNCTION platform.disable_application(p_tenant_id uuid, p_application_id uuid)
RETURNS void LANGUAGE sql SET search_path = pg_catalog
AS $function$
    SELECT platform.set_tenant_application_enabled(p_tenant_id, p_application_id, false);
$function$;

CREATE OR REPLACE FUNCTION platform.create_organization(p_tenant_id uuid, p_code text, p_name text, p_parent_id uuid DEFAULT NULL)
RETURNS uuid LANGUAGE sql SET search_path = pg_catalog
AS $function$
    INSERT INTO platform.organizations (tenant_id, parent_id, code, name)
    VALUES (p_tenant_id, p_parent_id, p_code, p_name) RETURNING id;
$function$;

CREATE OR REPLACE FUNCTION platform.move_organization(p_tenant_id uuid, p_organization_id uuid, p_parent_id uuid)
RETURNS platform.organizations LANGUAGE sql SET search_path = pg_catalog
AS $function$
    UPDATE platform.organizations SET parent_id = p_parent_id
    WHERE tenant_id = p_tenant_id AND id = p_organization_id RETURNING *;
$function$;

CREATE OR REPLACE FUNCTION platform.set_organization_enabled(p_tenant_id uuid, p_organization_id uuid, p_enabled boolean)
RETURNS platform.organizations LANGUAGE sql SET search_path = pg_catalog
AS $function$
    UPDATE platform.organizations SET enabled = p_enabled
    WHERE tenant_id = p_tenant_id AND id = p_organization_id RETURNING *;
$function$;

CREATE OR REPLACE FUNCTION platform.remove_organization_member(p_tenant_id uuid, p_organization_id uuid, p_user_id uuid)
RETURNS void LANGUAGE sql SET search_path = pg_catalog
AS $function$
    DELETE FROM platform.organization_members
    WHERE tenant_id = p_tenant_id AND organization_id = p_organization_id AND user_id = p_user_id;
$function$;

CREATE OR REPLACE FUNCTION platform.add_organization_member(
    p_tenant_id uuid, p_organization_id uuid, p_user_id uuid
)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog
AS $function$
BEGIN
    PERFORM FROM auth.tenant_users AS member
    JOIN auth.users AS account ON account.id = member.user_id
    WHERE member.tenant_id = p_tenant_id AND member.user_id = p_user_id
      AND member.active AND account.enabled
    FOR SHARE OF member, account;
    IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = 'MT004', MESSAGE = 'User is not an active tenant member';
    END IF;

    PERFORM FROM platform.organizations
    WHERE tenant_id = p_tenant_id AND id = p_organization_id AND enabled
    FOR SHARE;
    IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = 'MT006', MESSAGE = 'Organization is missing or disabled';
    END IF;

    INSERT INTO platform.organization_members (tenant_id, organization_id, user_id)
    VALUES (p_tenant_id, p_organization_id, p_user_id)
    ON CONFLICT (tenant_id, organization_id, user_id) DO NOTHING;
END;
$function$;
