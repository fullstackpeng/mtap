CREATE SCHEMA iot AUTHORIZATION mtap_owner;
REVOKE ALL ON SCHEMA iot FROM PUBLIC;

CREATE TABLE iot.sites (
    tenant_id uuid NOT NULL REFERENCES platform.tenants(id),
    id uuid NOT NULL DEFAULT gen_random_uuid(),
    code text NOT NULL CHECK (btrim(code) <> ''),
    name text NOT NULL CHECK (btrim(name) <> ''),
    enabled boolean NOT NULL DEFAULT true,
    PRIMARY KEY (tenant_id, id),
    UNIQUE (tenant_id, code)
);

CREATE TABLE iot.device_types (
    tenant_id uuid NOT NULL REFERENCES platform.tenants(id),
    id uuid NOT NULL DEFAULT gen_random_uuid(),
    code text NOT NULL CHECK (btrim(code) <> ''),
    name text NOT NULL CHECK (btrim(name) <> ''),
    PRIMARY KEY (tenant_id, id),
    UNIQUE (tenant_id, code)
);

CREATE TABLE iot.template_points (
    tenant_id uuid NOT NULL,
    type_id uuid NOT NULL,
    id uuid NOT NULL DEFAULT gen_random_uuid(),
    code text NOT NULL CHECK (btrim(code) <> ''),
    name text NOT NULL CHECK (btrim(name) <> ''),
    value_type text NOT NULL CHECK (value_type IN ('number', 'boolean', 'text')),
    unit text NOT NULL DEFAULT '',
    stale_after_seconds integer CHECK (stale_after_seconds > 0),
    PRIMARY KEY (tenant_id, type_id, id),
    UNIQUE (tenant_id, type_id, code),
    FOREIGN KEY (tenant_id, type_id) REFERENCES iot.device_types (tenant_id, id)
);

CREATE TABLE iot.devices (
    tenant_id uuid NOT NULL,
    id uuid NOT NULL DEFAULT gen_random_uuid(),
    site_id uuid NOT NULL,
    type_id uuid NOT NULL,
    code text NOT NULL CHECK (btrim(code) <> ''),
    name text NOT NULL CHECK (btrim(name) <> ''),
    enabled boolean NOT NULL DEFAULT true,
    PRIMARY KEY (tenant_id, id),
    UNIQUE (tenant_id, code),
    FOREIGN KEY (tenant_id, site_id) REFERENCES iot.sites (tenant_id, id),
    FOREIGN KEY (tenant_id, type_id) REFERENCES iot.device_types (tenant_id, id)
);

CREATE TABLE iot.points (
    tenant_id uuid NOT NULL,
    device_id uuid NOT NULL,
    id uuid NOT NULL DEFAULT gen_random_uuid(),
    code text NOT NULL CHECK (btrim(code) <> ''),
    name text NOT NULL CHECK (btrim(name) <> ''),
    value_type text NOT NULL CHECK (value_type IN ('number', 'boolean', 'text')),
    unit text NOT NULL DEFAULT '',
    mqtt_key text UNIQUE CHECK (length(mqtt_key) BETWEEN 1 AND 256),
    stale_after_seconds integer CHECK (stale_after_seconds > 0),
    enabled boolean NOT NULL DEFAULT true,
    PRIMARY KEY (tenant_id, id),
    UNIQUE (tenant_id, device_id, code),
    FOREIGN KEY (tenant_id, device_id) REFERENCES iot.devices (tenant_id, id)
);

CREATE TABLE iot.current_values (
    tenant_id uuid NOT NULL,
    point_id uuid NOT NULL,
    value jsonb NOT NULL,
    observed_at timestamptz,
    received_at timestamptz NOT NULL,
    PRIMARY KEY (tenant_id, point_id),
    FOREIGN KEY (tenant_id, point_id) REFERENCES iot.points (tenant_id, id)
);

CREATE INDEX iot_devices_site ON iot.devices (tenant_id, site_id);
CREATE INDEX iot_devices_type ON iot.devices (tenant_id, type_id);

DO $policies$
DECLARE
    table_name text;
BEGIN
    FOREACH table_name IN ARRAY ARRAY['sites', 'device_types', 'template_points', 'devices', 'points', 'current_values'] LOOP
        EXECUTE format('ALTER TABLE iot.%I ENABLE ROW LEVEL SECURITY', table_name);
        EXECUTE format('ALTER TABLE iot.%I FORCE ROW LEVEL SECURITY', table_name);
        EXECUTE format('CREATE POLICY owner_interface ON iot.%I TO mtap_owner USING (true) WITH CHECK (true)', table_name);
    END LOOP;
END;
$policies$;

CREATE TRIGGER audit_row_change AFTER INSERT OR UPDATE ON iot.sites
FOR EACH ROW EXECUTE FUNCTION audit.capture_row_change('tenant_id,id', 'tenant_id,id,code,name,enabled');
CREATE TRIGGER audit_row_change AFTER INSERT OR UPDATE ON iot.device_types
FOR EACH ROW EXECUTE FUNCTION audit.capture_row_change('tenant_id,id', 'tenant_id,id,code,name');
CREATE TRIGGER audit_row_change AFTER INSERT OR UPDATE OR DELETE ON iot.template_points
FOR EACH ROW EXECUTE FUNCTION audit.capture_row_change('tenant_id,id', 'tenant_id,id,type_id,code,name,value_type,unit,stale_after_seconds');
CREATE TRIGGER audit_row_change AFTER INSERT OR UPDATE ON iot.devices
FOR EACH ROW EXECUTE FUNCTION audit.capture_row_change('tenant_id,id', 'tenant_id,id,site_id,type_id,code,name,enabled');
CREATE TRIGGER audit_row_change AFTER INSERT OR UPDATE ON iot.points
FOR EACH ROW EXECUTE FUNCTION audit.capture_row_change('tenant_id,id', 'tenant_id,id,device_id,code,name,value_type,unit,stale_after_seconds,enabled');
