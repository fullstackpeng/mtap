\set ON_ERROR_STOP on
\set AUTOCOMMIT on

SET search_path = pg_catalog;
SET client_min_messages = warning;
SET ROLE mtap_owner;
SELECT pg_catalog.pg_advisory_lock(1297367376, 2);

BEGIN;
CREATE SCHEMA IF NOT EXISTS mtap_meta;
CREATE TABLE IF NOT EXISTS mtap_meta.schema_migrations (
    version integer PRIMARY KEY CHECK (version > 0),
    filename text NOT NULL UNIQUE,
    checksum text NOT NULL CHECK (checksum ~ '^[0-9a-f]{64}$'),
    applied_at timestamptz NOT NULL DEFAULT pg_catalog.clock_timestamp(),
    applied_by name NOT NULL DEFAULT session_user
);
COMMIT;

-- Validate the complete applied prefix before changing any versioned objects.
SELECT NOT (EXISTS (
    SELECT FROM mtap_meta.schema_migrations
    WHERE NOT (
        (version = 1 AND filename = 'V0001__init_schemas.sql' AND checksum = :'v0001_checksum')
        OR (version = 2 AND filename = 'V0002__init_common.sql' AND checksum = :'v0002_checksum')
        OR (version = 3 AND filename = 'V0003__init_platform.sql' AND checksum = :'v0003_checksum')
        OR (version = 4 AND filename = 'V0004__init_auth.sql' AND checksum = :'v0004_checksum')
        OR (version = 5 AND filename = 'V0005__init_rbac.sql' AND checksum = :'v0005_checksum')
        OR (version = 6 AND filename = 'V0006__init_rls.sql' AND checksum = :'v0006_checksum')
        OR (version = 7 AND filename = 'V0007__init_grants.sql' AND checksum = :'v0007_checksum')
        OR (version = 8 AND filename = 'V0008__init_audit.sql' AND checksum = :'v0008_checksum')
        OR (version = 9 AND filename = 'V0009__reserve_extension_schemas.sql' AND checksum = :'v0009_checksum')
        OR (version = 10 AND filename = 'V0010__web_identities.sql' AND checksum = :'v0010_checksum')
        OR (version = 11 AND filename = 'V0011__web_admin_sessions.sql' AND checksum = :'v0011_checksum')
        OR (version = 12 AND filename = 'V0012__tenant_invitations.sql' AND checksum = :'v0012_checksum')
        OR (version = 13 AND filename = 'V0013__tenant_member_management.sql' AND checksum = :'v0013_checksum')
        OR (version = 14 AND filename = 'V0014__tenant_workspace_settings.sql' AND checksum = :'v0014_checksum')
        OR (version = 15 AND filename = 'V0015__iot.sql' AND checksum = :'v0015_checksum')
    )
) OR (
    EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 2)
    AND NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 1)
    OR EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 3)
    AND NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 2)
    OR EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 4)
    AND NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 3)
    OR EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 5)
    AND NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 4)
    OR EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 6)
    AND NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 5)
    OR EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 7)
    AND NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 6)
    OR EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 8)
    AND NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 7)
    OR EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 9)
    AND NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 8)
    OR EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 10)
    AND NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 9)
    OR EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 11)
    AND NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 10)
    OR EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 12)
    AND NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 11)
    OR EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 13)
    AND NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 12)
    OR EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 14)
    AND NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 13)
    OR EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 15)
    AND NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 14)
)) AS history_valid \gset
\if :history_valid
\else
    DO $$ BEGIN
        RAISE EXCEPTION 'Migration history is incompatible with this checkout (version, filename, checksum, or order)';
    END $$;
\endif

SELECT NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 1) AS pending \gset
\if :pending
    BEGIN;
    \ir ../sql/migrations/V0001__init_schemas.sql
    INSERT INTO mtap_meta.schema_migrations (version, filename, checksum)
    VALUES (1, 'V0001__init_schemas.sql', :'v0001_checksum');
    COMMIT;
\endif

SELECT NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 2) AS pending \gset
\if :pending
    BEGIN;
    \ir ../sql/migrations/V0002__init_common.sql
    INSERT INTO mtap_meta.schema_migrations (version, filename, checksum)
    VALUES (2, 'V0002__init_common.sql', :'v0002_checksum');
    COMMIT;
\endif

SELECT NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 3) AS pending \gset
\if :pending
    BEGIN;
    \ir ../sql/migrations/V0003__init_platform.sql
    INSERT INTO mtap_meta.schema_migrations (version, filename, checksum)
    VALUES (3, 'V0003__init_platform.sql', :'v0003_checksum');
    COMMIT;
\endif

SELECT NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 4) AS pending \gset
\if :pending
    BEGIN;
    \ir ../sql/migrations/V0004__init_auth.sql
    INSERT INTO mtap_meta.schema_migrations (version, filename, checksum)
    VALUES (4, 'V0004__init_auth.sql', :'v0004_checksum');
    COMMIT;
\endif

SELECT NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 5) AS pending \gset
\if :pending
    BEGIN;
    \ir ../sql/migrations/V0005__init_rbac.sql
    INSERT INTO mtap_meta.schema_migrations (version, filename, checksum)
    VALUES (5, 'V0005__init_rbac.sql', :'v0005_checksum');
    COMMIT;
\endif

SELECT NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 6) AS pending \gset
\if :pending
    BEGIN;
    \ir ../sql/migrations/V0006__init_rls.sql
    INSERT INTO mtap_meta.schema_migrations (version, filename, checksum)
    VALUES (6, 'V0006__init_rls.sql', :'v0006_checksum');
    COMMIT;
\endif

SELECT NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 7) AS pending \gset
\if :pending
    BEGIN;
    \ir ../sql/migrations/V0007__init_grants.sql
    INSERT INTO mtap_meta.schema_migrations (version, filename, checksum)
    VALUES (7, 'V0007__init_grants.sql', :'v0007_checksum');
    COMMIT;
\endif

SELECT NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 8) AS pending \gset
\if :pending
    BEGIN;
    \ir ../sql/migrations/V0008__init_audit.sql
    INSERT INTO mtap_meta.schema_migrations (version, filename, checksum)
    VALUES (8, 'V0008__init_audit.sql', :'v0008_checksum');
    COMMIT;
\endif

SELECT NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 9) AS pending \gset
\if :pending
    BEGIN;
    \ir ../sql/migrations/V0009__reserve_extension_schemas.sql
    INSERT INTO mtap_meta.schema_migrations (version, filename, checksum)
    VALUES (9, 'V0009__reserve_extension_schemas.sql', :'v0009_checksum');
    COMMIT;
\endif

SELECT NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 10) AS pending \gset
\if :pending
    BEGIN;
    \ir ../sql/migrations/V0010__web_identities.sql
    INSERT INTO mtap_meta.schema_migrations (version, filename, checksum)
    VALUES (10, 'V0010__web_identities.sql', :'v0010_checksum');
    COMMIT;
\endif

SELECT NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 11) AS pending \gset
\if :pending
    BEGIN;
    \ir ../sql/migrations/V0011__web_admin_sessions.sql
    INSERT INTO mtap_meta.schema_migrations (version, filename, checksum)
    VALUES (11, 'V0011__web_admin_sessions.sql', :'v0011_checksum');
    COMMIT;
\endif



SELECT NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 12) AS pending \gset
\if :pending
    BEGIN;
    \ir ../sql/migrations/V0012__tenant_invitations.sql
    INSERT INTO mtap_meta.schema_migrations (version, filename, checksum)
    VALUES (12, 'V0012__tenant_invitations.sql', :'v0012_checksum');
    COMMIT;
\endif

SELECT NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 13) AS pending \gset
\if :pending
    BEGIN;
    \ir ../sql/migrations/V0013__tenant_member_management.sql
    INSERT INTO mtap_meta.schema_migrations (version, filename, checksum)
    VALUES (13, 'V0013__tenant_member_management.sql', :'v0013_checksum');
    COMMIT;
\endif

SELECT NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 14) AS pending \gset
\if :pending
    BEGIN;
    \ir ../sql/migrations/V0014__tenant_workspace_settings.sql
    INSERT INTO mtap_meta.schema_migrations (version, filename, checksum)
    VALUES (14, 'V0014__tenant_workspace_settings.sql', :'v0014_checksum');
    COMMIT;
\endif

SELECT NOT EXISTS (SELECT FROM mtap_meta.schema_migrations WHERE version = 15) AS pending \gset
\if :pending
    BEGIN;
    \ir ../sql/migrations/V0015__iot.sql
    INSERT INTO mtap_meta.schema_migrations (version, filename, checksum)
    VALUES (15, 'V0015__iot.sql', :'v0015_checksum');
    COMMIT;
\endif

BEGIN;
\ir ../sql/repeatable/R__auth_functions.sql
\ir ../sql/repeatable/R__platform_functions.sql
\ir ../sql/repeatable/R__admin_grants.sql
\ir ../sql/repeatable/R__function_comments.sql
\ir ../sql/repeatable/R__management_interfaces.sql
\ir ../sql/repeatable/R__web_tenant_list.sql
\ir ../sql/repeatable/R__web_lists.sql
\ir ../sql/repeatable/R__audit_functions.sql
\ir ../sql/repeatable/R__web_tenant_access.sql
\ir ../sql/repeatable/R__web_tenant_invitations.sql
\ir ../sql/repeatable/R__web_tenant_workspace.sql
\ir ../sql/repeatable/R__iot.sql
\ir seed.sql
COMMIT;

SELECT pg_catalog.pg_advisory_unlock(1297367376, 2);
RESET ROLE;
