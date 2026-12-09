SELECT DISTINCT database_login::text AS login FROM audit.operation_logs ORDER BY login;
