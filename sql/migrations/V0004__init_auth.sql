CREATE TABLE auth.users (
    id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
    username text NOT NULL UNIQUE CHECK (pg_catalog.btrim(username) <> ''),
    display_name text NOT NULL CHECK (pg_catalog.btrim(display_name) <> ''),
    enabled boolean NOT NULL DEFAULT true
);

CREATE TABLE auth.tenant_users (
    tenant_id uuid NOT NULL REFERENCES platform.tenants (id),
    user_id uuid NOT NULL REFERENCES auth.users (id),
    active boolean NOT NULL DEFAULT true,
    PRIMARY KEY (tenant_id, user_id)
);

CREATE TABLE platform.organizations (
    id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES platform.tenants (id),
    parent_id uuid,
    code text NOT NULL CHECK (pg_catalog.btrim(code) <> ''),
    name text NOT NULL CHECK (pg_catalog.btrim(name) <> ''),
    enabled boolean NOT NULL DEFAULT true,
    UNIQUE (tenant_id, id),
    UNIQUE (tenant_id, code),
    FOREIGN KEY (tenant_id, parent_id) REFERENCES platform.organizations (tenant_id, id)
);

CREATE INDEX organizations_parent_idx ON platform.organizations (tenant_id, parent_id);

CREATE TABLE platform.organization_members (
    tenant_id uuid NOT NULL,
    organization_id uuid NOT NULL,
    user_id uuid NOT NULL,
    PRIMARY KEY (tenant_id, organization_id, user_id),
    FOREIGN KEY (tenant_id, organization_id) REFERENCES platform.organizations (tenant_id, id),
    FOREIGN KEY (tenant_id, user_id) REFERENCES auth.tenant_users (tenant_id, user_id)
);

CREATE INDEX organization_members_user_idx ON platform.organization_members (tenant_id, user_id);

-- A real write also forces conflicting snapshot-isolation transactions to retry.
CREATE TABLE platform.organization_tree_guards (
    tenant_id uuid PRIMARY KEY REFERENCES platform.tenants (id)
);

CREATE FUNCTION platform.enforce_organization_tree()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog
AS $function$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        IF NEW.tenant_id IS DISTINCT FROM OLD.tenant_id OR NEW.id IS DISTINCT FROM OLD.id THEN
            RAISE EXCEPTION USING ERRCODE = 'MT006', MESSAGE = 'Organization identity cannot change';
        END IF;
        IF NEW.parent_id IS NOT DISTINCT FROM OLD.parent_id THEN
            RETURN NEW;
        END IF;
    END IF;

    INSERT INTO platform.organization_tree_guards (tenant_id) VALUES (NEW.tenant_id)
    ON CONFLICT (tenant_id) DO UPDATE SET tenant_id = EXCLUDED.tenant_id;

    IF EXISTS (
        WITH RECURSIVE ancestors (id, parent_id) AS (
            SELECT NEW.parent_id, organization.parent_id
            FROM (VALUES (1)) AS seed(n)
            LEFT JOIN platform.organizations AS organization
                ON (organization.tenant_id, organization.id) = (NEW.tenant_id, NEW.parent_id)
            WHERE NEW.parent_id IS NOT NULL
            UNION
            SELECT organization.id, organization.parent_id
            FROM ancestors
            JOIN platform.organizations AS organization
                ON (organization.tenant_id, organization.id) = (NEW.tenant_id, ancestors.parent_id)
        )
        SELECT FROM ancestors WHERE id = NEW.id
    ) THEN
        RAISE EXCEPTION USING ERRCODE = 'MT006', MESSAGE = 'Organization hierarchy contains a cycle';
    END IF;
    RETURN NEW;
END;
$function$;

CREATE TRIGGER organization_tree
BEFORE INSERT OR UPDATE OF tenant_id, id, parent_id ON platform.organizations
FOR EACH ROW EXECUTE FUNCTION platform.enforce_organization_tree();
