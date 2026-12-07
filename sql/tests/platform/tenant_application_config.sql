BEGIN;
SET LOCAL ROLE mtap_owner;
DO $test$
DECLARE
    tenant_a uuid := platform.create_tenant('phase02-test-a', 'Test A');
    tenant_b uuid := platform.create_tenant('phase02-test-b', 'Test B');
    app_a uuid := platform.register_application('phase02-app-a', 'App A');
    app_b uuid := platform.register_application('phase02-app-b', 'App B');
BEGIN
    BEGIN
        PERFORM platform.enable_application(tenant_a, app_a);
        RAISE EXCEPTION 'Pending tenant accepted';
    EXCEPTION WHEN SQLSTATE 'MT002' THEN NULL;
    END;
    PERFORM platform.activate_tenant(tenant_a);
    PERFORM platform.activate_tenant(tenant_b);
    PERFORM platform.enable_application(tenant_a, app_a);
    PERFORM platform.enable_application(tenant_a, app_b);
    PERFORM platform.enable_application(tenant_b, app_b);
    IF (SELECT count(*) FROM platform.tenant_applications
        WHERE tenant_id IN (tenant_a, tenant_b) AND enabled) <> 3 THEN
        RAISE EXCEPTION 'Unexpected tenant application combinations';
    END IF;

    PERFORM platform.set_config('platform.locale', '"zh-TW"', tenant_a);
    PERFORM platform.set_config('platform.locale', '"zh-CN"', tenant_a, app_a);
    IF platform.resolve_config('platform.locale', tenant_a, app_a) IS DISTINCT FROM '"zh-CN"'::jsonb
        OR platform.resolve_config('platform.locale', tenant_a, app_b) IS DISTINCT FROM '"zh-TW"'::jsonb
        OR platform.resolve_config('platform.locale', tenant_b, app_b)
            IS DISTINCT FROM platform.get_config('platform.locale') THEN
        RAISE EXCEPTION 'Configuration precedence failed';
    END IF;
    BEGIN
        PERFORM platform.set_config('platform.locale', '42', tenant_a);
        RAISE EXCEPTION 'Invalid configuration type accepted';
    EXCEPTION WHEN foreign_key_violation THEN NULL;
    END;
    INSERT INTO platform.system_configs (key, value, default_value, description)
    VALUES ('phase02.locked', 'true', 'true', 'Test locked configuration');
    BEGIN
        PERFORM platform.set_config('phase02.locked', 'false', tenant_a, app_a);
        RAISE EXCEPTION 'Forbidden override accepted';
    EXCEPTION WHEN foreign_key_violation THEN NULL;
    END;

    PERFORM platform.disable_application(tenant_a, app_a);
    IF NOT EXISTS (SELECT FROM platform.tenant_applications
                   WHERE tenant_id = tenant_a AND application_id = app_a AND NOT enabled)
        OR NOT EXISTS (SELECT FROM platform.tenant_application_configs
                       WHERE tenant_id = tenant_a AND application_id = app_a) THEN
        RAISE EXCEPTION 'Disabling application did not retain data';
    END IF;
    PERFORM platform.set_application_enabled(app_b, false);
    BEGIN
        PERFORM platform.enable_application(tenant_a, app_b);
        RAISE EXCEPTION 'Globally disabled application accepted';
    EXCEPTION WHEN SQLSTATE 'MT003' THEN NULL;
    END;
    PERFORM platform.suspend_tenant(tenant_a);
    PERFORM platform.archive_tenant(tenant_a);
    BEGIN
        PERFORM platform.activate_tenant(tenant_a);
        RAISE EXCEPTION 'Archived tenant reactivated';
    EXCEPTION WHEN SQLSTATE 'MT006' THEN NULL;
    END;
END;
$test$;
ROLLBACK;
