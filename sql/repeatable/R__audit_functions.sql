CREATE OR REPLACE FUNCTION audit.list_operations(
    p_tenant_id uuid DEFAULT NULL,
    p_database_login name DEFAULT NULL,
    p_request_id uuid DEFAULT NULL,
    p_user_id uuid DEFAULT NULL,
    p_limit integer DEFAULT 100,
    p_offset integer DEFAULT 0
)
RETURNS SETOF audit.operation_logs
LANGUAGE sql STABLE SET search_path = pg_catalog
AS $function$
    SELECT operation.* FROM audit.operation_logs AS operation
    WHERE (p_tenant_id IS NULL OR operation.tenant_id = p_tenant_id)
      AND (p_database_login IS NULL OR operation.database_login = p_database_login)
      AND (p_request_id IS NULL OR operation.request_id = p_request_id)
      AND (p_user_id IS NULL OR operation.user_id = p_user_id)
    ORDER BY operation.created_at DESC, operation.id DESC
    LIMIT LEAST(GREATEST(COALESCE(p_limit, 100), 1), 1000)
    OFFSET GREATEST(COALESCE(p_offset, 0), 0);
$function$;

GRANT EXECUTE ON FUNCTION audit.list_operations(uuid, name, uuid, uuid, integer, integer) TO mtap_auditor;
COMMENT ON FUNCTION audit.list_operations(uuid, name, uuid, uuid, integer, integer)
IS '分页查询操作日志，可按租户、数据库登录角色、请求或业务用户筛选。';

CREATE OR REPLACE FUNCTION audit.get_operation_change(p_operation_id uuid)
RETURNS audit.data_change_logs
LANGUAGE sql STABLE SET search_path = pg_catalog
AS $function$
    SELECT change.* FROM audit.data_change_logs AS change WHERE change.operation_id = p_operation_id;
$function$;

GRANT EXECUTE ON FUNCTION audit.get_operation_change(uuid) TO mtap_auditor;
COMMENT ON FUNCTION audit.get_operation_change(uuid)
IS '按审计操作 UUID 读取变更前后的脱敏快照。';
