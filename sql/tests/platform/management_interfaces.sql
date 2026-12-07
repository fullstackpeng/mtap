BEGIN;
CREATE ROLE mtap_test_api_admin NOLOGIN IN ROLE mtap_admin;
CREATE ROLE mtap_test_api_runtime NOLOGIN IN ROLE mtap_runtime;
CREATE ROLE mtap_test_api_auditor NOLOGIN IN ROLE mtap_auditor;

SET SESSION AUTHORIZATION mtap_test_api_admin;
DO $test$
DECLARE
    tenant uuid := platform.create_tenant('management-api-test', 'Management API test');
    application uuid := platform.register_application('management-api-app', 'Management API app');
    account uuid := auth.create_user('management-api-user', 'Old user name');
    organization uuid := platform.create_organization(tenant, 'management-api-org', 'Old organization name');
    role_id uuid := auth.create_role(tenant, 'old-role');
    permission_id uuid := auth.register_permission(application, 'management.api.test');
    global_config jsonb := platform.get_config('platform.locale');
BEGIN
    PERFORM platform.activate_tenant(tenant);
    PERFORM platform.enable_application(tenant, application);
    PERFORM platform.update_application(application, 'Renamed application');
    IF (platform.get_tenant('management-api-test')).id IS DISTINCT FROM tenant
        OR platform.count_tenants('ACTIVE') < 1
        OR (SELECT count(*) FROM platform.list_tenants('ACTIVE', 1)) <> 1
        OR NOT EXISTS (SELECT FROM platform.list_tenant_applications(tenant) WHERE effective_enabled)
        OR NOT EXISTS (SELECT FROM platform.list_applications(true) WHERE id = application AND name = 'Renamed application') THEN
        RAISE EXCEPTION 'Tenant or application management query failed';
    END IF;
    PERFORM platform.disable_application(tenant, application);
    IF NOT EXISTS (SELECT FROM platform.list_tenant_applications(tenant)
                   WHERE globally_enabled AND NOT tenant_enabled AND NOT effective_enabled) THEN
        RAISE EXCEPTION 'Application status flags are inaccurate';
    END IF;

    PERFORM auth.update_user(account, 'Renamed user');
    PERFORM auth.add_tenant_user(tenant, account);
    PERFORM platform.rename_organization(tenant, organization, 'Renamed organization');
    PERFORM platform.add_organization_member(tenant, organization, account);
    IF (auth.get_user(account)).display_name IS DISTINCT FROM 'Renamed user'
        OR NOT EXISTS (SELECT FROM auth.list_users(true) WHERE id = account)
        OR NOT EXISTS (SELECT FROM platform.list_organizations(tenant) WHERE name = 'Renamed organization')
        OR NOT EXISTS (SELECT FROM platform.list_organization_members(tenant, organization) WHERE user_id = account)
        OR NOT EXISTS (SELECT FROM auth.list_tenant_users(tenant, true) WHERE user_id = account) THEN
        RAISE EXCEPTION 'User or organization management query failed';
    END IF;
    PERFORM auth.remove_tenant_user(tenant, account);
    IF EXISTS (SELECT FROM auth.list_tenant_users(tenant, true) WHERE user_id = account)
        OR NOT EXISTS (SELECT FROM auth.list_tenant_users(tenant) WHERE user_id = account AND NOT membership_active) THEN
        RAISE EXCEPTION 'Member status filter failed';
    END IF;

    PERFORM auth.rename_role(tenant, role_id, 'renamed-role');
    PERFORM auth.assign_role(tenant, account, role_id);
    PERFORM auth.grant_permission(tenant, role_id, application, permission_id);
    IF NOT EXISTS (SELECT FROM auth.list_roles(tenant) WHERE id = role_id AND code = 'renamed-role')
        OR NOT EXISTS (SELECT FROM auth.list_permissions(application) WHERE id = permission_id)
        OR NOT EXISTS (SELECT FROM auth.list_user_roles(tenant, account) WHERE id = role_id)
        OR NOT EXISTS (SELECT FROM auth.list_role_permissions(tenant, role_id) WHERE id = permission_id) THEN
        RAISE EXCEPTION 'Role management query failed';
    END IF;
    BEGIN
        PERFORM auth.delete_role(tenant, role_id);
        RAISE EXCEPTION 'Role deleted with assignments';
    EXCEPTION WHEN foreign_key_violation THEN NULL;
    END;
    PERFORM auth.unassign_role(tenant, account, role_id);
    PERFORM auth.revoke_permission(tenant, role_id, application, permission_id);
    PERFORM auth.delete_role(tenant, role_id);

    PERFORM platform.set_config('platform.locale', '"fr"', tenant);
    PERFORM platform.set_config('platform.locale', '"ja"', tenant, application);
    IF NOT EXISTS (SELECT FROM platform.list_configs(tenant, application)
                   WHERE key = 'platform.locale' AND value = '"ja"' AND source_scope = 'tenant_application') THEN
        RAISE EXCEPTION 'Configuration override not listed';
    END IF;
    PERFORM platform.clear_config_override('platform.locale', tenant, application);
    IF platform.get_config('platform.locale', tenant, application) IS DISTINCT FROM '"fr"'::jsonb THEN
        RAISE EXCEPTION 'Application configuration did not fall back to tenant';
    END IF;
    PERFORM platform.clear_config_override('platform.locale', tenant);
    IF platform.get_config('platform.locale', tenant, application) IS DISTINCT FROM global_config THEN
        RAISE EXCEPTION 'Tenant configuration did not fall back to system';
    END IF;
END;
$test$;
RESET SESSION AUTHORIZATION;

SET SESSION AUTHORIZATION mtap_test_api_auditor;
DO $test$
DECLARE
    operation_id uuid;
BEGIN
    SELECT operation.id INTO STRICT operation_id
    FROM audit.list_operations(p_database_login => 'mtap_test_api_admin') AS operation
    WHERE operation.resource_type = 'platform.tenants' AND operation.action = 'INSERT';
    IF (audit.get_operation_change(operation_id)).after_data ->> 'code' IS DISTINCT FROM 'management-api-test' THEN
        RAISE EXCEPTION 'Audit filtering or snapshot lookup failed';
    END IF;
END;
$test$;
RESET SESSION AUTHORIZATION;

SET SESSION AUTHORIZATION mtap_test_api_runtime;
DO $test$
BEGIN
    BEGIN
        PERFORM platform.count_tenants();
        RAISE EXCEPTION 'Runtime role reached platform management API';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        PERFORM FROM auth.list_tenant_users(gen_random_uuid());
        RAISE EXCEPTION 'Runtime role reached tenant member API';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
$test$;
RESET SESSION AUTHORIZATION;
ROLLBACK;
