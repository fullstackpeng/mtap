BEGIN;
CREATE ROLE mtap_test_audit_admin NOLOGIN IN ROLE mtap_admin;
CREATE ROLE mtap_test_audit_reader NOLOGIN IN ROLE mtap_auditor;
CREATE ROLE mtap_test_audit_runtime NOLOGIN IN ROLE mtap_runtime;

SET SESSION AUTHORIZATION mtap_test_audit_admin;
DO $test$
DECLARE
    tenant uuid := platform.create_tenant('phase05-audit-test', 'Audit test');
BEGIN
    PERFORM platform.activate_tenant(tenant);
    PERFORM platform.set_config('platform.locale', '"phase05-confidential-test-value"', tenant);
    BEGIN
        PERFORM platform.suspend_tenant(tenant);
        RAISE EXCEPTION USING ERRCODE = 'MT006', MESSAGE = 'Simulated business failure';
    EXCEPTION WHEN SQLSTATE 'MT006' THEN NULL;
    END;
END;
$test$;
RESET SESSION AUTHORIZATION;

SET SESSION AUTHORIZATION mtap_test_audit_reader;
DO $test$
DECLARE
    tenant uuid;
BEGIN
    SELECT tenant_id INTO STRICT tenant
    FROM audit.operation_logs AS operation
    JOIN audit.data_change_logs AS change ON change.operation_id = operation.id
    WHERE operation.resource_type = 'platform.tenants' AND operation.action = 'INSERT'
      AND change.after_data ->> 'code' = 'phase05-audit-test';

    IF NOT EXISTS (
        SELECT FROM audit.operation_logs AS operation
        JOIN audit.data_change_logs AS change ON change.operation_id = operation.id
        WHERE operation.tenant_id = tenant AND operation.action = 'UPDATE'
          AND operation.database_login = 'mtap_test_audit_admin'
          AND change.before_data ->> 'status' = 'PENDING'
          AND change.after_data ->> 'status' = 'ACTIVE'
    ) THEN
        RAISE EXCEPTION 'Missing activation audit';
    END IF;
    IF EXISTS (
        SELECT FROM audit.operation_logs AS operation
        JOIN audit.data_change_logs AS change ON change.operation_id = operation.id
        WHERE operation.tenant_id = tenant AND change.after_data ->> 'status' = 'SUSPENDED'
    ) THEN
        RAISE EXCEPTION 'Rolled back update left an audit record';
    END IF;
    IF NOT EXISTS (
        SELECT FROM audit.operation_logs AS operation
        JOIN audit.data_change_logs AS change ON change.operation_id = operation.id
        WHERE operation.tenant_id = tenant AND operation.resource_type = 'platform.tenant_configs'
          AND operation.metadata ->> 'values_redacted' = 'true'
          AND change.after_data ->> 'key' = 'platform.locale'
          AND NOT (change.after_data ? 'value')
    ) THEN
        RAISE EXCEPTION 'Configuration audit is missing or includes its value';
    END IF;
    BEGIN
        DELETE FROM audit.operation_logs WHERE tenant_id = tenant;
        RAISE EXCEPTION 'Auditor can delete logs';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
$test$;
RESET SESSION AUTHORIZATION;

SET SESSION AUTHORIZATION mtap_test_audit_runtime;
DO $test$
BEGIN
    BEGIN
        PERFORM FROM audit.operation_logs;
        RAISE EXCEPTION 'Runtime role can read audit logs';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        UPDATE audit.data_change_logs SET after_data = '{}'::jsonb;
        RAISE EXCEPTION 'Runtime role can modify audit logs';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
$test$;
RESET SESSION AUTHORIZATION;
ROLLBACK;
