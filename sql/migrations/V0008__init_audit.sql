CREATE TABLE audit.operation_logs (
    id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
    tenant_id uuid,
    application_id uuid,
    user_id uuid,
    request_id uuid,
    database_login name NOT NULL,
    action text NOT NULL CHECK (action IN ('INSERT', 'UPDATE', 'DELETE')),
    resource_type text NOT NULL,
    resource_id jsonb NOT NULL,
    metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
    created_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp()
);

CREATE TABLE audit.data_change_logs (
    operation_id uuid PRIMARY KEY REFERENCES audit.operation_logs (id),
    before_data jsonb,
    after_data jsonb,
    CHECK (before_data IS NOT NULL OR after_data IS NOT NULL)
);

CREATE INDEX operation_logs_tenant_created_idx ON audit.operation_logs (tenant_id, created_at);
CREATE INDEX operation_logs_request_idx ON audit.operation_logs (request_id) WHERE request_id IS NOT NULL;

ALTER TABLE audit.operation_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE audit.operation_logs FORCE ROW LEVEL SECURITY;
CREATE POLICY audit_owner_write ON audit.operation_logs TO mtap_owner USING (true) WITH CHECK (true);
CREATE POLICY audit_read ON audit.operation_logs FOR SELECT TO mtap_auditor USING (true);

ALTER TABLE audit.data_change_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE audit.data_change_logs FORCE ROW LEVEL SECURITY;
CREATE POLICY audit_owner_write ON audit.data_change_logs TO mtap_owner USING (true) WITH CHECK (true);
CREATE POLICY audit_read ON audit.data_change_logs FOR SELECT TO mtap_auditor USING (true);

GRANT USAGE ON SCHEMA audit TO mtap_auditor;
GRANT SELECT ON audit.operation_logs, audit.data_change_logs TO mtap_auditor;

CREATE FUNCTION audit.capture_row_change()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
DECLARE
    previous_row jsonb;
    current_row jsonb;
    resource_row jsonb;
    resource_key jsonb;
    before_snapshot jsonb;
    after_snapshot jsonb;
    actor record;
    operation_id uuid;
BEGIN
    IF TG_OP <> 'INSERT' THEN
        previous_row := to_jsonb(OLD);
    END IF;
    IF TG_OP <> 'DELETE' THEN
        current_row := to_jsonb(NEW);
    END IF;
    IF previous_row IS NOT DISTINCT FROM current_row THEN
        RETURN NULL;
    END IF;

    resource_row := coalesce(current_row, previous_row);
    SELECT jsonb_object_agg(key, value) INTO resource_key
    FROM jsonb_each(resource_row)
    WHERE key = ANY(string_to_array(TG_ARGV[0], ','));

    -- Snapshot only explicitly listed columns. Unlisted fields may contain sensitive data.
    SELECT jsonb_object_agg(key, value) INTO before_snapshot
    FROM jsonb_each(previous_row)
    WHERE key = ANY(string_to_array(TG_ARGV[1], ','));
    SELECT jsonb_object_agg(key, value) INTO after_snapshot
    FROM jsonb_each(current_row)
    WHERE key = ANY(string_to_array(TG_ARGV[1], ','));

    SELECT * INTO actor FROM auth.current_context();
    INSERT INTO audit.operation_logs (
        tenant_id, application_id, user_id, request_id, database_login, action,
        resource_type, resource_id, metadata
    )
    VALUES (
        coalesce((resource_row ->> 'tenant_id')::uuid,
                 CASE WHEN TG_TABLE_NAME = 'tenants' THEN (resource_row ->> 'id')::uuid END,
                 actor.tenant_id),
        coalesce((resource_row ->> 'application_id')::uuid,
                 CASE WHEN TG_TABLE_NAME = 'applications' THEN (resource_row ->> 'id')::uuid END,
                 actor.application_id),
        actor.user_id, actor.request_id, session_user, TG_OP,
        TG_TABLE_SCHEMA || '.' || TG_TABLE_NAME, resource_key,
        CASE WHEN TG_TABLE_NAME LIKE '%configs' THEN '{"values_redacted":true}'::jsonb ELSE '{}'::jsonb END
    )
    RETURNING id INTO operation_id;

    INSERT INTO audit.data_change_logs (operation_id, before_data, after_data)
    VALUES (operation_id, before_snapshot, after_snapshot);
    RETURN NULL;
END;
$function$;

DO $triggers$
DECLARE
    spec record;
BEGIN
    FOR spec IN SELECT * FROM (VALUES
        ('platform.tenants', 'id', 'id,code,status'),
        ('platform.applications', 'id', 'id,code,enabled'),
        ('platform.tenant_applications', 'tenant_id,application_id', 'tenant_id,application_id,enabled'),
        ('platform.organizations', 'tenant_id,id', 'tenant_id,id,parent_id,code,enabled'),
        ('platform.organization_members', 'tenant_id,organization_id,user_id', 'tenant_id,organization_id,user_id'),
        ('platform.system_configs', 'key', 'key,value_type,allow_tenant_override,allow_application_override'),
        ('platform.tenant_configs', 'tenant_id,key', 'tenant_id,key,value_type'),
        ('platform.tenant_application_configs', 'tenant_id,application_id,key', 'tenant_id,application_id,key,value_type'),
        ('auth.users', 'id', 'id,enabled'),
        ('auth.tenant_users', 'tenant_id,user_id', 'tenant_id,user_id,active'),
        ('auth.login_bindings', 'login_role', 'login_role,user_id'),
        ('auth.roles', 'tenant_id,id', 'tenant_id,id,code'),
        ('auth.permissions', 'application_id,id', 'application_id,id,code'),
        ('auth.role_permissions', 'tenant_id,role_id,application_id,permission_id', 'tenant_id,role_id,application_id,permission_id'),
        ('auth.user_roles', 'tenant_id,user_id,role_id', 'tenant_id,user_id,role_id')
    ) AS audited(relation_name, key_columns, snapshot_columns)
    LOOP
        EXECUTE format(
            'CREATE TRIGGER audit_row_change AFTER INSERT OR UPDATE OR DELETE ON %s
             FOR EACH ROW EXECUTE FUNCTION audit.capture_row_change(%L, %L)',
            spec.relation_name::regclass, spec.key_columns, spec.snapshot_columns
        );
    END LOOP;
END;
$triggers$;
