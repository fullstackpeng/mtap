SET LOCAL client_encoding = 'UTF8';

CREATE OR REPLACE FUNCTION platform.list_tenants(p_status text DEFAULT NULL, p_limit integer DEFAULT 100, p_offset integer DEFAULT 0)
RETURNS SETOF platform.tenants
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT tenant.* FROM platform.tenants AS tenant
    WHERE p_status IS NULL OR tenant.status = p_status
    ORDER BY tenant.code
    LIMIT LEAST(GREATEST(COALESCE(p_limit, 100), 1), 1000)
    OFFSET GREATEST(COALESCE(p_offset, 0), 0);
$function$;

GRANT EXECUTE ON FUNCTION platform.list_tenants(text, integer, integer) TO mtap_admin;
COMMENT ON FUNCTION platform.list_tenants(text, integer, integer)
IS '分页查询租户，可按状态筛选，默认每页 100 条，最多 1000 条。';

CREATE OR REPLACE FUNCTION platform.count_tenants(p_status text DEFAULT NULL)
RETURNS bigint
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT count(*) FROM platform.tenants AS tenant
    WHERE p_status IS NULL OR tenant.status = p_status;
$function$;

GRANT EXECUTE ON FUNCTION platform.count_tenants(text) TO mtap_admin;
COMMENT ON FUNCTION platform.count_tenants(text)
IS '统计租户数，可按状态筛选。';

CREATE OR REPLACE FUNCTION platform.get_tenant(p_code text)
RETURNS platform.tenants
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT tenant.* FROM platform.tenants AS tenant WHERE tenant.code = p_code;
$function$;

GRANT EXECUTE ON FUNCTION platform.get_tenant(text) TO mtap_admin;
COMMENT ON FUNCTION platform.get_tenant(text)
IS '按租户编码查询详情，找不到时返回空值。';

CREATE OR REPLACE FUNCTION platform.list_applications(p_enabled boolean DEFAULT NULL, p_limit integer DEFAULT 100, p_offset integer DEFAULT 0)
RETURNS SETOF platform.applications
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT application.* FROM platform.applications AS application
    WHERE p_enabled IS NULL OR application.enabled = p_enabled
    ORDER BY application.code
    LIMIT LEAST(GREATEST(COALESCE(p_limit, 100), 1), 1000)
    OFFSET GREATEST(COALESCE(p_offset, 0), 0);
$function$;

GRANT EXECUTE ON FUNCTION platform.list_applications(boolean, integer, integer) TO mtap_admin;
COMMENT ON FUNCTION platform.list_applications(boolean, integer, integer)
IS '分页查询应用目录，可按全局启用状态筛选。';

CREATE OR REPLACE FUNCTION platform.update_application(p_application_id uuid, p_name text)
RETURNS platform.applications
LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    UPDATE platform.applications SET name = p_name
    WHERE id = p_application_id RETURNING *;
$function$;

GRANT EXECUTE ON FUNCTION platform.update_application(uuid, text) TO mtap_admin;
COMMENT ON FUNCTION platform.update_application(uuid, text)
IS '修改应用名称，保留应用编码。';

CREATE OR REPLACE FUNCTION platform.list_tenant_applications(p_tenant_id uuid)
RETURNS TABLE (application_id uuid, code text, name text, globally_enabled boolean,
               tenant_enabled boolean, effective_enabled boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT application.id, application.code, application.name, application.enabled,
           binding.enabled, application.enabled AND binding.enabled AND tenant.status = 'ACTIVE'
    FROM platform.tenant_applications AS binding
    JOIN platform.applications AS application ON application.id = binding.application_id
    JOIN platform.tenants AS tenant ON tenant.id = binding.tenant_id
    WHERE binding.tenant_id = p_tenant_id
    ORDER BY application.code;
$function$;

GRANT EXECUTE ON FUNCTION platform.list_tenant_applications(uuid) TO mtap_admin;
COMMENT ON FUNCTION platform.list_tenant_applications(uuid)
IS '列出租户已有的应用绑定，分别显示全局启用、租户开通和当前有效状态。';

CREATE OR REPLACE FUNCTION auth.get_user(p_user_id uuid)
RETURNS auth.users
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT account.* FROM auth.users AS account WHERE account.id = p_user_id;
$function$;

GRANT EXECUTE ON FUNCTION auth.get_user(uuid) TO mtap_admin;
COMMENT ON FUNCTION auth.get_user(uuid)
IS '按全局用户 UUID 查询详情，找不到时返回空值。';

CREATE OR REPLACE FUNCTION auth.list_users(p_enabled boolean DEFAULT NULL, p_limit integer DEFAULT 100, p_offset integer DEFAULT 0)
RETURNS SETOF auth.users
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT account.* FROM auth.users AS account
    WHERE p_enabled IS NULL OR account.enabled = p_enabled
    ORDER BY account.username
    LIMIT LEAST(GREATEST(COALESCE(p_limit, 100), 1), 1000)
    OFFSET GREATEST(COALESCE(p_offset, 0), 0);
$function$;

GRANT EXECUTE ON FUNCTION auth.list_users(boolean, integer, integer) TO mtap_admin;
COMMENT ON FUNCTION auth.list_users(boolean, integer, integer)
IS '分页查询全局用户，可按账号启用状态筛选。';

CREATE OR REPLACE FUNCTION auth.list_tenant_users(p_tenant_id uuid, p_active_only boolean DEFAULT false)
RETURNS TABLE (user_id uuid, username text, display_name text, user_enabled boolean, membership_active boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT account.id, account.username, account.display_name, account.enabled, member.active
    FROM auth.tenant_users AS member
    JOIN auth.users AS account ON account.id = member.user_id
    WHERE member.tenant_id = p_tenant_id AND (NOT COALESCE(p_active_only, false) OR member.active)
    ORDER BY account.username;
$function$;

GRANT EXECUTE ON FUNCTION auth.list_tenant_users(uuid, boolean) TO mtap_admin;
COMMENT ON FUNCTION auth.list_tenant_users(uuid, boolean)
IS '查询租户成员及账号状态，可仅显示有效成员关系。';

CREATE OR REPLACE FUNCTION auth.update_user(p_user_id uuid, p_display_name text)
RETURNS auth.users
LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    UPDATE auth.users SET display_name = p_display_name
    WHERE id = p_user_id RETURNING *;
$function$;

GRANT EXECUTE ON FUNCTION auth.update_user(uuid, text) TO mtap_admin;
COMMENT ON FUNCTION auth.update_user(uuid, text)
IS '修改全局用户的显示名称。';

CREATE OR REPLACE FUNCTION platform.list_organizations(p_tenant_id uuid)
RETURNS SETOF platform.organizations
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT organization.* FROM platform.organizations AS organization
    WHERE organization.tenant_id = p_tenant_id ORDER BY organization.code;
$function$;

GRANT EXECUTE ON FUNCTION platform.list_organizations(uuid) TO mtap_admin;
COMMENT ON FUNCTION platform.list_organizations(uuid)
IS '供平台管理员按租户列出组织，返回父组织标识和启用状态。';

CREATE OR REPLACE FUNCTION platform.list_organization_members(p_tenant_id uuid, p_organization_id uuid)
RETURNS TABLE (user_id uuid, username text, display_name text, user_enabled boolean, membership_active boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT account.id, account.username, account.display_name, account.enabled, member.active
    FROM platform.organization_members AS assignment
    JOIN auth.tenant_users AS member
        ON (member.tenant_id, member.user_id) = (assignment.tenant_id, assignment.user_id)
    JOIN auth.users AS account ON account.id = member.user_id
    WHERE (assignment.tenant_id, assignment.organization_id) = (p_tenant_id, p_organization_id)
    ORDER BY account.username;
$function$;

GRANT EXECUTE ON FUNCTION platform.list_organization_members(uuid, uuid) TO mtap_admin;
COMMENT ON FUNCTION platform.list_organization_members(uuid, uuid)
IS '查询指定租户组织的归属记录，同时显示账号和租户成员状态。';

CREATE OR REPLACE FUNCTION platform.rename_organization(p_tenant_id uuid, p_organization_id uuid, p_name text)
RETURNS platform.organizations
LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    UPDATE platform.organizations SET name = p_name
    WHERE (tenant_id, id) = (p_tenant_id, p_organization_id) RETURNING *;
$function$;

GRANT EXECUTE ON FUNCTION platform.rename_organization(uuid, uuid, text) TO mtap_admin;
COMMENT ON FUNCTION platform.rename_organization(uuid, uuid, text)
IS '在指定租户内修改组织名称，保留组织编码及父子关系。';

CREATE OR REPLACE FUNCTION auth.list_roles(p_tenant_id uuid)
RETURNS SETOF auth.roles
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT role_row.* FROM auth.roles AS role_row
    WHERE role_row.tenant_id = p_tenant_id ORDER BY role_row.code;
$function$;

GRANT EXECUTE ON FUNCTION auth.list_roles(uuid) TO mtap_admin;
COMMENT ON FUNCTION auth.list_roles(uuid)
IS '查询指定租户的业务角色。';

CREATE OR REPLACE FUNCTION auth.list_permissions(p_application_id uuid)
RETURNS SETOF auth.permissions
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT permission.* FROM auth.permissions AS permission
    WHERE permission.application_id = p_application_id ORDER BY permission.code;
$function$;

GRANT EXECUTE ON FUNCTION auth.list_permissions(uuid) TO mtap_admin;
COMMENT ON FUNCTION auth.list_permissions(uuid)
IS '查询指定应用的权限目录。';

CREATE OR REPLACE FUNCTION auth.list_user_roles(p_tenant_id uuid, p_user_id uuid)
RETURNS SETOF auth.roles
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT role_row.* FROM auth.user_roles AS assignment
    JOIN auth.roles AS role_row ON (role_row.tenant_id, role_row.id) = (assignment.tenant_id, assignment.role_id)
    WHERE (assignment.tenant_id, assignment.user_id) = (p_tenant_id, p_user_id)
    ORDER BY role_row.code;
$function$;

GRANT EXECUTE ON FUNCTION auth.list_user_roles(uuid, uuid) TO mtap_admin;
COMMENT ON FUNCTION auth.list_user_roles(uuid, uuid)
IS '查询指定用户在该租户内的角色分配。';

CREATE OR REPLACE FUNCTION auth.list_role_permissions(p_tenant_id uuid, p_role_id uuid)
RETURNS SETOF auth.permissions
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT permission.* FROM auth.role_permissions AS assignment
    JOIN auth.permissions AS permission
        ON (permission.application_id, permission.id) = (assignment.application_id, assignment.permission_id)
    WHERE (assignment.tenant_id, assignment.role_id) = (p_tenant_id, p_role_id)
    ORDER BY permission.code;
$function$;

GRANT EXECUTE ON FUNCTION auth.list_role_permissions(uuid, uuid) TO mtap_admin;
COMMENT ON FUNCTION auth.list_role_permissions(uuid, uuid)
IS '查询指定租户角色已授予的应用权限。';

CREATE OR REPLACE FUNCTION auth.rename_role(p_tenant_id uuid, p_role_id uuid, p_code text)
RETURNS auth.roles
LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    UPDATE auth.roles SET code = p_code
    WHERE (tenant_id, id) = (p_tenant_id, p_role_id) RETURNING *;
$function$;

GRANT EXECUTE ON FUNCTION auth.rename_role(uuid, uuid, text) TO mtap_admin;
COMMENT ON FUNCTION auth.rename_role(uuid, uuid, text)
IS '修改租户角色编码，保留角色 UUID 和关联授权。';

CREATE OR REPLACE FUNCTION auth.delete_role(p_tenant_id uuid, p_role_id uuid)
RETURNS void
LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    DELETE FROM auth.roles WHERE (tenant_id, id) = (p_tenant_id, p_role_id);
$function$;

GRANT EXECUTE ON FUNCTION auth.delete_role(uuid, uuid) TO mtap_admin;
COMMENT ON FUNCTION auth.delete_role(uuid, uuid)
IS '删除指定租户角色。仍有成员分配或权限绑定时，由外键拒绝删除。';

CREATE OR REPLACE FUNCTION platform.list_configs(p_tenant_id uuid DEFAULT NULL, p_application_id uuid DEFAULT NULL)
RETURNS TABLE (key text, value jsonb, default_value jsonb, value_type text, description text,
               source_scope text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT definition.key, COALESCE(app_override.value, tenant_override.value, definition.value),
           definition.default_value, definition.value_type, definition.description,
           CASE WHEN app_override.key IS NOT NULL THEN 'tenant_application'
                WHEN tenant_override.key IS NOT NULL THEN 'tenant'
                ELSE 'system' END
    FROM platform.system_configs AS definition
    LEFT JOIN platform.tenant_configs AS tenant_override
        ON tenant_override.key = definition.key AND tenant_override.tenant_id = p_tenant_id
    LEFT JOIN platform.tenant_application_configs AS app_override
        ON app_override.key = definition.key AND app_override.tenant_id = p_tenant_id
        AND app_override.application_id = p_application_id
    ORDER BY definition.key;
$function$;

GRANT EXECUTE ON FUNCTION platform.list_configs(uuid, uuid) TO mtap_admin;
COMMENT ON FUNCTION platform.list_configs(uuid, uuid)
IS '查询配置及其生效值，显示值来自全局、租户还是租户应用。';

CREATE OR REPLACE FUNCTION platform.clear_config_override(
    p_key text, p_tenant_id uuid, p_application_id uuid DEFAULT NULL
)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
BEGIN
    IF p_tenant_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'MT006', MESSAGE = 'Clearing an override requires a tenant';
    END IF;

    IF p_application_id IS NULL THEN
        DELETE FROM platform.tenant_configs
        WHERE tenant_id = p_tenant_id AND key = p_key;
    ELSE
        DELETE FROM platform.tenant_application_configs
        WHERE tenant_id = p_tenant_id AND application_id = p_application_id AND key = p_key;
    END IF;
END;
$function$;

GRANT EXECUTE ON FUNCTION platform.clear_config_override(text, uuid, uuid) TO mtap_admin;
COMMENT ON FUNCTION platform.clear_config_override(text, uuid, uuid)
IS '清除租户或租户应用覆盖值，使配置回退到上一级。';
