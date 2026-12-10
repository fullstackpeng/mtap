CREATE OR REPLACE FUNCTION iot.web_access(p_session text, p_tenant uuid)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog
AS $function$
    SELECT jsonb_build_object('actor', account.username,
        'manage', auth.user_has_permission_for(account.id, p_tenant, app.id, 'iot.device.manage'),
        'read_devices', auth.user_has_permission_for(account.id, p_tenant, app.id, 'iot.device.read'),
        'read_values', auth.user_has_permission_for(account.id, p_tenant, app.id, 'iot.telemetry.read'))
    FROM auth.web_member_sessions AS session_row
    JOIN auth.users AS account ON account.id = session_row.user_id AND account.enabled
    JOIN auth.tenant_users AS member ON member.user_id = account.id AND member.active AND member.tenant_id = p_tenant
    JOIN platform.tenants AS tenant ON tenant.id = member.tenant_id AND tenant.status = 'ACTIVE'
    JOIN platform.tenant_applications AS binding ON binding.tenant_id = tenant.id AND binding.enabled
    JOIN platform.applications AS app ON app.id = binding.application_id AND app.enabled AND app.code = 'iot'
    WHERE session_row.token_hash = p_session AND session_row.expires_at > statement_timestamp();
$function$;

CREATE OR REPLACE FUNCTION iot.web_can_open(p_session text, p_tenant uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT coalesce((access->>'manage')::boolean OR (access->>'read_devices')::boolean, false)
    FROM iot.web_access(p_session, p_tenant) AS access;
$function$;

CREATE OR REPLACE FUNCTION iot.web_device_directory(
    p_session text, p_tenant uuid, p_query text, p_site uuid, p_type uuid, p_offset integer
)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
DECLARE
    access jsonb := iot.web_access(p_session, p_tenant);
BEGIN
    IF NOT coalesce((access->>'manage')::boolean OR (access->>'read_devices')::boolean, false) THEN
        RETURN NULL;
    END IF;
    RETURN jsonb_build_object('manage', (access->>'manage')::boolean, 'read_values', (access->>'read_values')::boolean,
        'sites', ARRAY(
            SELECT jsonb_build_object('id', id, 'code', code, 'name', name, 'enabled', enabled)
            FROM iot.sites WHERE tenant_id = p_tenant ORDER BY name, id
        ),
        'types', ARRAY(
            SELECT jsonb_build_object('id', id, 'code', code, 'name', name)
            FROM iot.device_types WHERE tenant_id = p_tenant ORDER BY name, id
        ),
        'devices', ARRAY(
            SELECT jsonb_build_object('id', device.id, 'code', device.code, 'name', device.name,
                'site', site.name, 'type', device_type.name, 'enabled', device.enabled AND site.enabled)
            FROM iot.devices AS device
            JOIN iot.sites AS site ON (site.tenant_id, site.id) = (device.tenant_id, device.site_id)
            JOIN iot.device_types AS device_type ON (device_type.tenant_id, device_type.id) = (device.tenant_id, device.type_id)
            WHERE device.tenant_id = p_tenant
              AND (p_site IS NULL OR device.site_id = p_site) AND (p_type IS NULL OR device.type_id = p_type)
              AND (p_query = '' OR strpos(lower(device.name), lower(p_query)) > 0 OR strpos(lower(device.code), lower(p_query)) > 0)
            ORDER BY device.name, device.id LIMIT 26 OFFSET greatest(0, p_offset)
        )
    );
END;
$function$;

CREATE OR REPLACE FUNCTION iot.web_type(p_session text, p_tenant uuid, p_type uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT jsonb_build_object('id', device_type.id, 'code', device_type.code, 'name', device_type.name,
        'points', ARRAY(
            SELECT jsonb_build_object('id', id, 'code', code, 'name', name, 'value_type', value_type,
                'unit', unit, 'stale_after_seconds', stale_after_seconds)
            FROM iot.template_points WHERE (tenant_id, type_id) = (p_tenant, p_type) ORDER BY code
        ))
    FROM iot.device_types AS device_type
    WHERE (device_type.tenant_id, device_type.id) = (p_tenant, p_type)
      AND (iot.web_access(p_session, p_tenant)->>'manage')::boolean;
$function$;

CREATE OR REPLACE FUNCTION iot.web_device(p_session text, p_tenant uuid, p_device uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
DECLARE
    access jsonb := iot.web_access(p_session, p_tenant);
    can_manage boolean := coalesce((access->>'manage')::boolean, false);
    result jsonb;
BEGIN
    IF NOT (can_manage OR coalesce((access->>'read_devices')::boolean, false)) THEN
        RETURN NULL;
    END IF;
    SELECT jsonb_build_object('id', device.id, 'code', device.code, 'name', device.name,
        'site', site.name, 'site_id', site.id, 'enabled', device.enabled, 'site_enabled', site.enabled,
        'type', device_type.name, 'manage', can_manage, 'read_values', (access->>'read_values')::boolean,
        'points', ARRAY(
            SELECT jsonb_build_object('id', id, 'code', code, 'name', name, 'value_type', value_type,
                'unit', unit, 'enabled', enabled, 'stale_after_seconds', stale_after_seconds,
                'mqtt_key', CASE WHEN can_manage THEN mqtt_key END)
            FROM iot.points WHERE (tenant_id, device_id) = (p_tenant, p_device) ORDER BY code
        ))
    INTO result
    FROM iot.devices AS device
    JOIN iot.sites AS site ON (site.tenant_id, site.id) = (device.tenant_id, device.site_id)
    JOIN iot.device_types AS device_type ON (device_type.tenant_id, device_type.id) = (device.tenant_id, device.type_id)
    WHERE (device.tenant_id, device.id) = (p_tenant, p_device);
    RETURN result;
END;
$function$;

CREATE OR REPLACE FUNCTION iot.web_values(p_session text, p_tenant uuid, p_device uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
DECLARE
    access jsonb := iot.web_access(p_session, p_tenant);
    result jsonb;
BEGIN
    IF NOT coalesce(((access->>'manage')::boolean OR (access->>'read_devices')::boolean)
        AND (access->>'read_values')::boolean, false) THEN
        RETURN NULL;
    END IF;
    SELECT to_jsonb(ARRAY(
        SELECT jsonb_build_object('id', point.id, 'name', point.name, 'unit', point.unit,
            'value', latest.value, 'observed_at', latest.observed_at, 'received_at', latest.received_at,
            'state', CASE
                WHEN NOT (site.enabled AND device.enabled AND point.enabled) THEN 'disabled'
                WHEN point.mqtt_key IS NULL THEN 'unbound'
                WHEN latest.point_id IS NULL THEN 'waiting'
                WHEN point.stale_after_seconds IS NOT NULL AND latest.received_at
                    + make_interval(secs => point.stale_after_seconds) <= statement_timestamp() THEN 'stale'
                ELSE 'current'
            END)
        FROM iot.points AS point
        LEFT JOIN iot.current_values AS latest ON (latest.tenant_id, latest.point_id) = (point.tenant_id, point.id)
        WHERE (point.tenant_id, point.device_id) = (p_tenant, p_device)
        ORDER BY point.code
    ))
    INTO result
    FROM iot.devices AS device
    JOIN iot.sites AS site ON (site.tenant_id, site.id) = (device.tenant_id, device.site_id)
    WHERE (device.tenant_id, device.id) = (p_tenant, p_device);
    RETURN result;
END;
$function$;

CREATE OR REPLACE FUNCTION iot.change_web_configuration(
    p_session text, p_tenant uuid, p_operation text, p_data jsonb, p_request uuid
)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
DECLARE
    access jsonb := iot.web_access(p_session, p_tenant);
    target uuid := (p_data->>'id')::uuid;
    parent uuid := (p_data->>'parent_id')::uuid;
    site uuid := (p_data->>'site_id')::uuid;
    device_type uuid := (p_data->>'type_id')::uuid;
    old_point iot.points;
    result uuid;
BEGIN
    IF NOT coalesce((access->>'manage')::boolean, false) THEN
        RAISE EXCEPTION USING ERRCODE = 'MT008', MESSAGE = 'Device management access denied';
    END IF;
    PERFORM audit.set_web_request(access->>'actor', p_request);
    CASE p_operation
        WHEN 'site_create' THEN
            INSERT INTO iot.sites (tenant_id, code, name) VALUES (p_tenant, p_data->>'code', p_data->>'name')
            RETURNING id INTO result;
        WHEN 'site_update' THEN
            UPDATE iot.sites SET name = p_data->>'name', enabled = (p_data->>'enabled')::boolean
            WHERE (tenant_id, id) = (p_tenant, target) RETURNING id INTO result;
        WHEN 'type_create' THEN
            INSERT INTO iot.device_types (tenant_id, code, name) VALUES (p_tenant, p_data->>'code', p_data->>'name')
            RETURNING id INTO result;
        WHEN 'type_update' THEN
            UPDATE iot.device_types SET name = p_data->>'name'
            WHERE (tenant_id, id) = (p_tenant, target) RETURNING id INTO result;
        WHEN 'template_create' THEN
            INSERT INTO iot.template_points (tenant_id, type_id, code, name, value_type, unit, stale_after_seconds)
            VALUES (p_tenant, parent, p_data->>'code', p_data->>'name', p_data->>'value_type',
                p_data->>'unit', (p_data->>'stale_after_seconds')::integer)
            RETURNING type_id INTO result;
        WHEN 'template_update' THEN
            UPDATE iot.template_points SET name = p_data->>'name', value_type = p_data->>'value_type',
                unit = p_data->>'unit', stale_after_seconds = (p_data->>'stale_after_seconds')::integer
            WHERE (tenant_id, type_id, id) = (p_tenant, parent, target) RETURNING type_id INTO result;
        WHEN 'template_delete' THEN
            DELETE FROM iot.template_points WHERE (tenant_id, type_id, id) = (p_tenant, parent, target)
            RETURNING type_id INTO result;
        WHEN 'device_create' THEN
            PERFORM FROM iot.sites WHERE (tenant_id, id) = (p_tenant, site) AND enabled FOR SHARE;
            IF NOT FOUND THEN
                RAISE EXCEPTION USING ERRCODE = 'MT006', MESSAGE = 'Site is unavailable';
            END IF;
            INSERT INTO iot.devices (tenant_id, site_id, type_id, code, name)
            VALUES (p_tenant, site, device_type, p_data->>'code', p_data->>'name') RETURNING id INTO result;
            INSERT INTO iot.points (tenant_id, device_id, code, name, value_type, unit, stale_after_seconds)
            SELECT p_tenant, result, code, name, value_type, unit, stale_after_seconds
            FROM iot.template_points WHERE (tenant_id, type_id) = (p_tenant, device_type);
        WHEN 'device_update' THEN
            UPDATE iot.devices SET name = p_data->>'name', site_id = site, enabled = (p_data->>'enabled')::boolean
            WHERE (tenant_id, id) = (p_tenant, target) RETURNING id INTO result;
        WHEN 'point_create' THEN
            INSERT INTO iot.points (tenant_id, device_id, code, name, value_type, unit, mqtt_key, stale_after_seconds)
            VALUES (p_tenant, parent, p_data->>'code', p_data->>'name', p_data->>'value_type', p_data->>'unit',
                nullif(p_data->>'mqtt_key', ''), (p_data->>'stale_after_seconds')::integer) RETURNING device_id INTO result;
        WHEN 'point_update' THEN
            SELECT * INTO old_point FROM iot.points
            WHERE (tenant_id, device_id, id) = (p_tenant, parent, target) FOR UPDATE;
            IF FOUND THEN
                UPDATE iot.points SET name = p_data->>'name', value_type = p_data->>'value_type', unit = p_data->>'unit',
                    mqtt_key = nullif(p_data->>'mqtt_key', ''), stale_after_seconds = (p_data->>'stale_after_seconds')::integer,
                    enabled = (p_data->>'enabled')::boolean
                WHERE (tenant_id, id) = (p_tenant, target) RETURNING device_id INTO result;
                IF (old_point.mqtt_key, old_point.value_type) IS DISTINCT FROM
                    (nullif(p_data->>'mqtt_key', ''), p_data->>'value_type') THEN
                    DELETE FROM iot.current_values WHERE (tenant_id, point_id) = (p_tenant, target);
                END IF;
            END IF;
        ELSE RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Unknown IoT configuration action';
    END CASE;
    IF result IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'MT008', MESSAGE = 'Object is unavailable for this tenant';
    END IF;
    RETURN result;
END;
$function$;

CREATE OR REPLACE FUNCTION iot.report_value(p_key text, p_value jsonb, p_observed_at timestamptz)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
DECLARE
    point_id uuid;
    tenant_id uuid;
    value_type text;
BEGIN
    SELECT point.id, point.tenant_id, point.value_type INTO point_id, tenant_id, value_type
    FROM iot.points AS point
    JOIN iot.devices AS device ON (device.tenant_id, device.id) = (point.tenant_id, point.device_id) AND device.enabled
    JOIN iot.sites AS site ON (site.tenant_id, site.id) = (device.tenant_id, device.site_id) AND site.enabled
    JOIN platform.tenants AS tenant ON tenant.id = point.tenant_id AND tenant.status = 'ACTIVE'
    JOIN platform.tenant_applications AS binding ON binding.tenant_id = tenant.id AND binding.enabled
    JOIN platform.applications AS app ON app.id = binding.application_id AND app.enabled AND app.code = 'iot'
    WHERE point.mqtt_key = p_key AND point.enabled
    FOR SHARE OF point, device, site, tenant, binding, app;
    IF NOT FOUND THEN
        RETURN 'unavailable';
    END IF;
    IF jsonb_typeof(p_value) IS DISTINCT FROM (CASE WHEN value_type = 'text' THEN 'string' ELSE value_type END) THEN
        RETURN 'invalid_type';
    END IF;
    INSERT INTO iot.current_values AS latest (tenant_id, point_id, value, observed_at, received_at)
    VALUES (tenant_id, point_id, p_value, p_observed_at, clock_timestamp())
    ON CONFLICT ON CONSTRAINT current_values_pkey DO UPDATE
    SET value = EXCLUDED.value, observed_at = EXCLUDED.observed_at, received_at = EXCLUDED.received_at
    WHERE (latest.observed_at IS NULL OR EXCLUDED.observed_at IS NULL OR latest.observed_at < EXCLUDED.observed_at)
      AND latest.received_at <= EXCLUDED.received_at;
    RETURN CASE WHEN FOUND THEN 'updated' ELSE 'out_of_order' END;
END;
$function$;

REVOKE ALL ON FUNCTION iot.web_access(text, uuid), iot.web_can_open(text, uuid),
    iot.web_device_directory(text, uuid, text, uuid, uuid, integer),
    iot.web_type(text, uuid, uuid), iot.web_device(text, uuid, uuid), iot.web_values(text, uuid, uuid),
    iot.change_web_configuration(text, uuid, text, jsonb, uuid), iot.report_value(text, jsonb, timestamptz) FROM PUBLIC;
GRANT USAGE ON SCHEMA iot TO mtap_admin, mtap_iot_ingest;
GRANT EXECUTE ON FUNCTION iot.web_can_open(text, uuid), iot.web_device_directory(text, uuid, text, uuid, uuid, integer),
    iot.web_type(text, uuid, uuid), iot.web_device(text, uuid, uuid), iot.web_values(text, uuid, uuid),
    iot.change_web_configuration(text, uuid, text, jsonb, uuid) TO mtap_admin;
GRANT EXECUTE ON FUNCTION iot.report_value(text, jsonb, timestamptz) TO mtap_iot_ingest;
