BEGIN;
SET ROLE mtap_admin;

DO $test$
DECLARE
    tenant_a uuid := platform.create_tenant('iot-test-a', 'IoT test A');
    tenant_b uuid := platform.create_tenant('iot-test-b', 'IoT test B');
    operator_a uuid := auth.create_user('iot-operator-a', 'IoT operator A');
    operator_b uuid := auth.create_user('iot-operator-b', 'IoT operator B');
    app uuid := (SELECT id FROM platform.list_applications(true) WHERE code = 'iot');
    role_a uuid := auth.create_role(tenant_a, 'iot-maintainer');
    role_b uuid := auth.create_role(tenant_b, 'iot-maintainer');
    value_permission uuid := (SELECT id FROM auth.list_permissions(app) WHERE code = 'iot.telemetry.read');
    session_a text := repeat('a', 63) || '1';
    session_b text := repeat('b', 63) || '2';
    password_hash text := repeat('c', 32) || ':' || repeat('d', 128);
    request_id uuid := gen_random_uuid();
    site_a uuid;
    site_b uuid;
    type_a uuid;
    type_b uuid;
    device_a uuid;
    device_b uuid;
    point_a uuid;
    values_a jsonb;
BEGIN
    PERFORM platform.activate_tenant(tenant_a);
    PERFORM platform.activate_tenant(tenant_b);
    PERFORM platform.enable_application(tenant_a, app);
    PERFORM platform.enable_application(tenant_b, app);
    PERFORM auth.add_tenant_user(tenant_a, operator_a);
    PERFORM auth.add_tenant_user(tenant_b, operator_b);
    PERFORM auth.grant_permission(tenant_a, role_a, app, id)
        FROM auth.list_permissions(app) WHERE code IN ('iot.device.manage', 'iot.telemetry.read');
    PERFORM auth.grant_permission(tenant_b, role_b, app, id)
        FROM auth.list_permissions(app) WHERE code = 'iot.device.manage';
    PERFORM auth.assign_role(tenant_a, operator_a, role_a);
    PERFORM auth.assign_role(tenant_b, operator_b, role_b);
    PERFORM auth.set_web_member_password(operator_a, password_hash);
    PERFORM auth.set_web_member_password(operator_b, password_hash);
    IF NOT auth.start_web_member_session(operator_a, password_hash, session_a)
        OR NOT auth.start_web_member_session(operator_b, password_hash, session_b) THEN
        RAISE EXCEPTION 'Could not create IoT test sessions';
    END IF;

    site_a := iot.change_web_configuration(session_a, tenant_a, 'site_create', '{"code":"a","name":"Factory A"}', request_id);
    site_b := iot.change_web_configuration(session_b, tenant_b, 'site_create', '{"code":"b","name":"Factory B"}', request_id);
    type_a := iot.change_web_configuration(session_a, tenant_a, 'type_create', '{"code":"pump","name":"Pump"}', request_id);
    type_b := iot.change_web_configuration(session_b, tenant_b, 'type_create', '{"code":"pump","name":"Pump"}', request_id);
    PERFORM iot.change_web_configuration(session_a, tenant_a, 'template_create',
        jsonb_build_object('parent_id', type_a, 'code', 'pressure', 'name', 'Pressure',
            'value_type', 'number', 'unit', 'bar'), request_id);
    device_a := iot.change_web_configuration(session_a, tenant_a, 'device_create',
        jsonb_build_object('site_id', site_a, 'type_id', type_a, 'code', 'pump-01', 'name', 'Pump A'), request_id);
    device_b := iot.change_web_configuration(session_b, tenant_b, 'device_create',
        jsonb_build_object('site_id', site_b, 'type_id', type_b, 'code', 'pump-01', 'name', 'Pump B'), request_id);
    point_a := (iot.web_device(session_a, tenant_a, device_a)->'points'->0->>'id')::uuid;
    IF point_a IS NULL OR (iot.web_values(session_a, tenant_a, device_a)->0->>'state') IS DISTINCT FROM 'unbound' THEN
        RAISE EXCEPTION 'Device template points were not copied';
    END IF;
    PERFORM iot.change_web_configuration(session_a, tenant_a, 'point_update',
        jsonb_build_object('id', point_a, 'parent_id', device_a, 'name', 'Pressure', 'value_type', 'number',
            'unit', 'bar', 'mqtt_key', 'iot-test/a/pressure', 'enabled', true), request_id);
    BEGIN
        PERFORM iot.change_web_configuration(session_b, tenant_b, 'point_create',
            jsonb_build_object('parent_id', device_b, 'code', 'pressure', 'name', 'Pressure', 'value_type', 'number',
                'unit', 'bar', 'mqtt_key', 'iot-test/a/pressure'), request_id);
        RAISE EXCEPTION 'Duplicate MQTT key was accepted';
    EXCEPTION WHEN unique_violation THEN NULL;
    END;
    IF iot.web_device(session_b, tenant_a, device_a) IS NOT NULL
        OR iot.web_values(session_b, tenant_b, device_a) IS NOT NULL
        OR iot.web_values(session_b, tenant_b, device_b) IS NOT NULL THEN
        RAISE EXCEPTION 'Tenant or telemetry permissions were bypassed';
    END IF;

    SET LOCAL ROLE mtap_iot_ingest;
    IF iot.report_value('iot-test/a/pressure', '"wrong"', NULL) <> 'invalid_type'
        OR iot.report_value('iot-test/unknown', '7', NULL) <> 'unavailable' THEN
        RAISE EXCEPTION 'Unexpected MQTT validation result';
    END IF;
    IF iot.report_value('iot-test/a/pressure', '7.5', '2026-01-01T00:00:00Z') <> 'updated' THEN
        RAISE EXCEPTION 'MQTT value was not saved';
    END IF;
    IF iot.report_value('iot-test/a/pressure', '2', '2025-01-01T00:00:00Z') <> 'out_of_order' THEN
        RAISE EXCEPTION 'Late MQTT value was accepted';
    END IF;
    BEGIN
        PERFORM FROM iot.points;
        RAISE EXCEPTION 'Ingest role was able to read point bindings directly';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    SET LOCAL ROLE mtap_admin;
    values_a := iot.web_values(session_a, tenant_a, device_a);
    IF values_a->0->'value' IS DISTINCT FROM '7.5'::jsonb
        OR values_a->0->>'state' IS DISTINCT FROM 'current' THEN
        RAISE EXCEPTION 'MQTT update was not visible in authorized device snapshot';
    END IF;

    PERFORM auth.revoke_permission(tenant_a, role_a, app, value_permission);
    IF iot.web_values(session_a, tenant_a, device_a) IS NOT NULL THEN
        RAISE EXCEPTION 'Telemetry remained readable after permission was revoked';
    END IF;
    PERFORM platform.disable_application(tenant_a, app);
    IF coalesce(iot.web_can_open(session_a, tenant_a), false)
        OR iot.web_device_directory(session_a, tenant_a, '', NULL, NULL, 0) IS NOT NULL THEN
        RAISE EXCEPTION 'IoT application remained accessible after being disabled';
    END IF;
    SET LOCAL ROLE mtap_iot_ingest;
    IF iot.report_value('iot-test/a/pressure', '8', NULL) <> 'unavailable' THEN
        RAISE EXCEPTION 'Disabled application still accepts reports';
    END IF;
END;
$test$;

ROLLBACK;
