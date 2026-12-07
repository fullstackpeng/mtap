BEGIN;
CREATE ROLE mtap_test_security_login LOGIN IN ROLE mtap_runtime;
CREATE ROLE mtap_test_security_admin NOLOGIN IN ROLE mtap_admin;

SELECT id AS platform_app FROM platform.applications WHERE code = 'platform' \gset
SELECT id AS read_permission FROM auth.permissions WHERE code = 'platform.organization.read' \gset

SET SESSION AUTHORIZATION mtap_test_security_admin;
SELECT platform.create_tenant('phase04-test-a', 'Test A') AS tenant_a,
       platform.create_tenant('phase04-test-b', 'Test B') AS tenant_b,
       platform.register_application('phase04-test-app', 'Test App') AS other_app,
       auth.create_user('phase04-test-user', 'Test User') AS test_user \gset
SELECT platform.activate_tenant(:'tenant_a'), platform.activate_tenant(:'tenant_b');
SELECT platform.enable_application(:'tenant_a', :'platform_app'),
       platform.enable_application(:'tenant_a', :'other_app'),
       platform.enable_application(:'tenant_b', :'platform_app');
SELECT auth.add_tenant_user(:'tenant_a', :'test_user');
SELECT auth.bind_login('mtap_test_security_login', :'test_user');
SELECT auth.create_role(:'tenant_a', 'phase04-reader') AS reader_role \gset
SELECT auth.assign_role(:'tenant_a', :'test_user', :'reader_role');
SELECT auth.grant_permission(:'tenant_a', :'reader_role', :'platform_app', :'read_permission');
SELECT platform.create_organization(:'tenant_a', 'phase04-a', 'Visible A'),
       platform.create_organization(:'tenant_b', 'phase04-b', 'Hidden B');
RESET SESSION AUTHORIZATION;

SET SESSION AUTHORIZATION mtap_test_security_login;
SELECT set_config('mtap.tenant_id', :'tenant_b', true),
       set_config('mtap.test_tenant_a', :'tenant_a', true),
       set_config('mtap.test_tenant_b', :'tenant_b', true),
       set_config('mtap.test_app', :'platform_app', true),
       set_config('mtap.test_other_app', :'other_app', true);
DO $test$
DECLARE
    tenant_a uuid := current_setting('mtap.test_tenant_a')::uuid;
    tenant_b uuid := current_setting('mtap.test_tenant_b')::uuid;
    platform_app uuid := current_setting('mtap.test_app')::uuid;
    other_app uuid := current_setting('mtap.test_other_app')::uuid;
BEGIN
    IF auth.current_tenant_id() IS NOT NULL OR EXISTS (SELECT FROM platform.visible_organizations) THEN
        RAISE EXCEPTION 'Caller-defined context escaped isolation';
    END IF;
    BEGIN
        PERFORM auth.set_context(tenant_b, platform_app, gen_random_uuid());
        RAISE EXCEPTION 'Nonmember established context';
    EXCEPTION WHEN SQLSTATE 'MT008' THEN NULL;
    END;
    PERFORM auth.set_context(tenant_a, other_app, gen_random_uuid());
    BEGIN
        PERFORM auth.require_permission('platform.organization.read');
        RAISE EXCEPTION 'Permission escaped its application scope';
    EXCEPTION WHEN SQLSTATE 'MT005' THEN NULL;
    END;
    IF EXISTS (SELECT FROM platform.visible_organizations) THEN
        RAISE EXCEPTION 'Other application read platform rows';
    END IF;

    PERFORM auth.set_context(tenant_a, platform_app, gen_random_uuid());
    PERFORM auth.require_permission('platform.organization.read');
    IF (SELECT count(*) FROM platform.visible_organizations) <> 1
        OR EXISTS (SELECT FROM platform.organizations WHERE tenant_id = tenant_b) THEN
        RAISE EXCEPTION 'RLS did not isolate tenant rows';
    END IF;
    BEGIN
        UPDATE platform.organizations SET name = 'Unauthorized' WHERE tenant_id = tenant_b;
        RAISE EXCEPTION 'Direct write accepted';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        PERFORM platform.create_tenant('unauthorized', 'Unauthorized');
        RAISE EXCEPTION 'Runtime role called a platform administration function';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    PERFORM auth.clear_context();
    IF auth.current_tenant_id() IS NOT NULL OR EXISTS (SELECT FROM platform.visible_organizations) THEN
        RAISE EXCEPTION 'Context remained after clear';
    END IF;
END;
$test$;
RESET SESSION AUTHORIZATION;
ROLLBACK;
