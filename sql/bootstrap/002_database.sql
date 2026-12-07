\set ON_ERROR_STOP on

BEGIN;
SELECT pg_catalog.pg_advisory_xact_lock(1297367376, 2);

SELECT pg_catalog.format(
    'ALTER DATABASE %I OWNER TO mtap_owner', pg_catalog.current_database()
) \gexec
SELECT pg_catalog.format(
    'REVOKE ALL ON DATABASE %I FROM PUBLIC', pg_catalog.current_database()
) \gexec
SELECT pg_catalog.format(
    'GRANT CONNECT ON DATABASE %I TO mtap_migrator, mtap_admin, mtap_runtime, mtap_readonly, mtap_auditor',
    pg_catalog.current_database()
) \gexec
REVOKE ALL ON SCHEMA public FROM PUBLIC;
COMMIT;
