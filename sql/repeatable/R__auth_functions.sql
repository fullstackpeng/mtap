CREATE OR REPLACE FUNCTION auth.create_user(p_username text, p_display_name text)
RETURNS uuid LANGUAGE sql SET search_path = pg_catalog
AS $function$
    INSERT INTO auth.users (username, display_name)
    VALUES (p_username, p_display_name) RETURNING id;
$function$;

CREATE OR REPLACE FUNCTION auth.set_user_enabled(p_user_id uuid, p_enabled boolean)
RETURNS auth.users LANGUAGE sql SET search_path = pg_catalog
AS $function$
    UPDATE auth.users SET enabled = p_enabled WHERE id = p_user_id RETURNING *;
$function$;

CREATE OR REPLACE FUNCTION auth.add_tenant_user(p_tenant_id uuid, p_user_id uuid)
RETURNS void LANGUAGE sql SET search_path = pg_catalog
AS $function$
    INSERT INTO auth.tenant_users (tenant_id, user_id)
    VALUES (p_tenant_id, p_user_id)
    ON CONFLICT (tenant_id, user_id) DO UPDATE SET active = true;
$function$;

CREATE OR REPLACE FUNCTION auth.remove_tenant_user(p_tenant_id uuid, p_user_id uuid)
RETURNS void LANGUAGE sql SET search_path = pg_catalog
AS $function$
    UPDATE auth.tenant_users SET active = false
    WHERE tenant_id = p_tenant_id AND user_id = p_user_id AND active;
$function$;

CREATE OR REPLACE FUNCTION auth.bind_login(p_login regrole, p_user_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
BEGIN
    IF NOT EXISTS (
        SELECT FROM pg_roles
        WHERE oid = p_login AND rolcanlogin AND NOT (rolsuper OR rolbypassrls OR rolcreaterole)
          AND NOT pg_has_role(oid, 'mtap_owner', 'MEMBER')
          AND NOT pg_has_role(oid, 'mtap_admin', 'MEMBER')
          AND (pg_has_role(oid, 'mtap_runtime', 'MEMBER') OR pg_has_role(oid, 'mtap_readonly', 'MEMBER'))
    ) THEN
        RAISE EXCEPTION USING ERRCODE = 'MT004', MESSAGE = 'Login is not eligible for identity binding';
    END IF;

    INSERT INTO auth.login_bindings (login_role, user_id) VALUES (p_login, p_user_id)
    ON CONFLICT (login_role) DO UPDATE SET user_id = EXCLUDED.user_id;
END;
$function$;

CREATE OR REPLACE FUNCTION auth.unbind_login(p_login regrole)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog
AS $function$ DELETE FROM auth.login_bindings WHERE login_role = p_login; $function$;

CREATE OR REPLACE FUNCTION auth.register_permission(p_application_id uuid, p_code text)
RETURNS uuid LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    INSERT INTO auth.permissions (application_id, code) VALUES (p_application_id, p_code) RETURNING id;
$function$;

CREATE OR REPLACE FUNCTION auth.create_role(p_tenant_id uuid, p_code text)
RETURNS uuid LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    INSERT INTO auth.roles (tenant_id, code) VALUES (p_tenant_id, p_code) RETURNING id;
$function$;

CREATE OR REPLACE FUNCTION auth.assign_role(p_tenant_id uuid, p_user_id uuid, p_role_id uuid)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    INSERT INTO auth.user_roles (tenant_id, user_id, role_id)
    VALUES (p_tenant_id, p_user_id, p_role_id) ON CONFLICT DO NOTHING;
$function$;

CREATE OR REPLACE FUNCTION auth.unassign_role(p_tenant_id uuid, p_user_id uuid, p_role_id uuid)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    DELETE FROM auth.user_roles
    WHERE (tenant_id, user_id, role_id) = (p_tenant_id, p_user_id, p_role_id);
$function$;

CREATE OR REPLACE FUNCTION auth.grant_permission(
    p_tenant_id uuid, p_role_id uuid, p_application_id uuid, p_permission_id uuid
)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    INSERT INTO auth.role_permissions (tenant_id, role_id, application_id, permission_id)
    VALUES (p_tenant_id, p_role_id, p_application_id, p_permission_id) ON CONFLICT DO NOTHING;
$function$;

CREATE OR REPLACE FUNCTION auth.revoke_permission(
    p_tenant_id uuid, p_role_id uuid, p_application_id uuid, p_permission_id uuid
)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    DELETE FROM auth.role_permissions
    WHERE (tenant_id, role_id, application_id, permission_id)
        = (p_tenant_id, p_role_id, p_application_id, p_permission_id);
$function$;
