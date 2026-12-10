\set ON_ERROR_STOP on

BEGIN;
SELECT pg_catalog.pg_advisory_xact_lock(1297367376, 1);

DO $roles$
DECLARE
    role_name text;
BEGIN
    FOREACH role_name IN ARRAY ARRAY[
        'mtap_owner', 'mtap_migrator', 'mtap_admin',
        'mtap_runtime', 'mtap_readonly', 'mtap_auditor', 'mtap_iot_ingest'
    ] LOOP
        IF NOT EXISTS (SELECT FROM pg_catalog.pg_roles WHERE rolname = role_name) THEN
            EXECUTE pg_catalog.format(
                'CREATE ROLE %I NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS',
                role_name
            );
        END IF;

        IF EXISTS (
            SELECT FROM pg_catalog.pg_roles
            WHERE rolname = role_name
              AND (rolcanlogin OR rolsuper OR rolcreatedb OR rolcreaterole OR rolreplication OR rolbypassrls)
        ) THEN
            RAISE EXCEPTION 'Existing role % has incompatible attributes', role_name;
        END IF;
    END LOOP;
END
$roles$;

GRANT mtap_owner TO mtap_migrator WITH INHERIT FALSE, SET TRUE;
COMMIT;
