CREATE TABLE platform.tenants (
    id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
    code text NOT NULL UNIQUE CHECK (pg_catalog.btrim(code) <> ''),
    name text NOT NULL CHECK (pg_catalog.btrim(name) <> ''),
    status text NOT NULL DEFAULT 'PENDING'
        CHECK (status IN ('PENDING', 'ACTIVE', 'SUSPENDED', 'ARCHIVED')),
    created_at timestamptz NOT NULL DEFAULT pg_catalog.statement_timestamp(),
    updated_at timestamptz NOT NULL DEFAULT pg_catalog.statement_timestamp()
);

CREATE TABLE platform.applications (
    id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
    code text NOT NULL UNIQUE CHECK (pg_catalog.btrim(code) <> ''),
    name text NOT NULL CHECK (pg_catalog.btrim(name) <> ''),
    enabled boolean NOT NULL DEFAULT true,
    created_at timestamptz NOT NULL DEFAULT pg_catalog.statement_timestamp(),
    updated_at timestamptz NOT NULL DEFAULT pg_catalog.statement_timestamp()
);

CREATE TABLE platform.tenant_applications (
    tenant_id uuid NOT NULL REFERENCES platform.tenants (id),
    application_id uuid NOT NULL REFERENCES platform.applications (id),
    enabled boolean NOT NULL DEFAULT true,
    created_at timestamptz NOT NULL DEFAULT pg_catalog.statement_timestamp(),
    updated_at timestamptz NOT NULL DEFAULT pg_catalog.statement_timestamp(),
    PRIMARY KEY (tenant_id, application_id)
);

CREATE FUNCTION platform.enforce_tenant_status()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog
AS $function$
BEGIN
    IF TG_OP = 'INSERT' THEN
        IF NEW.status = 'PENDING' THEN
            RETURN NEW;
        END IF;
    ELSIF NEW.status = OLD.status
        OR (OLD.status = 'PENDING' AND NEW.status = 'ACTIVE')
        OR (OLD.status = 'ACTIVE' AND NEW.status IN ('SUSPENDED', 'ARCHIVED'))
        OR (OLD.status = 'SUSPENDED' AND NEW.status IN ('ACTIVE', 'ARCHIVED')) THEN
        RETURN NEW;
    END IF;

    RAISE EXCEPTION USING ERRCODE = 'MT006', MESSAGE = 'Invalid tenant status transition';
END;
$function$;

CREATE TRIGGER tenant_status
BEFORE INSERT OR UPDATE OF status ON platform.tenants
FOR EACH ROW EXECUTE FUNCTION platform.enforce_tenant_status();

CREATE TRIGGER tenant_updated_at BEFORE UPDATE ON platform.tenants
FOR EACH ROW EXECUTE FUNCTION common.touch_updated_at();
CREATE TRIGGER application_updated_at BEFORE UPDATE ON platform.applications
FOR EACH ROW EXECUTE FUNCTION common.touch_updated_at();
CREATE TRIGGER tenant_application_updated_at BEFORE UPDATE ON platform.tenant_applications
FOR EACH ROW EXECUTE FUNCTION common.touch_updated_at();

CREATE TABLE platform.system_configs (
    key text PRIMARY KEY CHECK (pg_catalog.btrim(key) <> ''),
    value jsonb NOT NULL,
    default_value jsonb NOT NULL,
    value_type text GENERATED ALWAYS AS (pg_catalog.jsonb_typeof(default_value)) STORED,
    description text NOT NULL,
    allow_tenant_override boolean NOT NULL DEFAULT false,
    allow_application_override boolean NOT NULL DEFAULT false,
    CHECK (pg_catalog.jsonb_typeof(value) = value_type),
    UNIQUE (key, value_type, allow_tenant_override),
    UNIQUE (key, value_type, allow_application_override)
);

CREATE TABLE platform.tenant_configs (
    tenant_id uuid NOT NULL REFERENCES platform.tenants (id),
    key text NOT NULL,
    value jsonb NOT NULL,
    value_type text GENERATED ALWAYS AS (pg_catalog.jsonb_typeof(value)) STORED,
    override_allowed boolean NOT NULL DEFAULT true CHECK (override_allowed),
    PRIMARY KEY (tenant_id, key),
    FOREIGN KEY (key, value_type, override_allowed)
        REFERENCES platform.system_configs (key, value_type, allow_tenant_override)
);

CREATE TABLE platform.tenant_application_configs (
    tenant_id uuid NOT NULL,
    application_id uuid NOT NULL,
    key text NOT NULL,
    value jsonb NOT NULL,
    value_type text GENERATED ALWAYS AS (pg_catalog.jsonb_typeof(value)) STORED,
    override_allowed boolean NOT NULL DEFAULT true CHECK (override_allowed),
    PRIMARY KEY (tenant_id, application_id, key),
    FOREIGN KEY (tenant_id, application_id)
        REFERENCES platform.tenant_applications (tenant_id, application_id),
    FOREIGN KEY (key, value_type, override_allowed)
        REFERENCES platform.system_configs (key, value_type, allow_application_override)
);
