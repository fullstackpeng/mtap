DO $test$
DECLARE
    schema_name text;
    role_name text;
BEGIN
    FOREACH schema_name IN ARRAY ARRAY['master_data', 'integration'] LOOP
        IF NOT EXISTS (
            SELECT FROM pg_catalog.pg_namespace
            WHERE nspname = schema_name AND nspowner = 'mtap_owner'::regrole
        ) THEN
            RAISE EXCEPTION 'Missing extension schema or unexpected owner for %', schema_name;
        END IF;
        FOREACH role_name IN ARRAY ARRAY[
            'public', 'mtap_admin', 'mtap_runtime', 'mtap_readonly', 'mtap_auditor'
        ] LOOP
            IF pg_catalog.has_schema_privilege(role_name, schema_name, 'USAGE')
                OR pg_catalog.has_schema_privilege(role_name, schema_name, 'CREATE') THEN
                RAISE EXCEPTION 'Unexpected privilege for % on %', role_name, schema_name;
            END IF;
        END LOOP;
    END LOOP;
END;
$test$;
