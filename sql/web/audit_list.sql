SELECT * FROM audit.list_operations(%(tenant_id)s, %(database_login)s::name, %(request_id)s, %(user_id)s, %(limit)s, %(offset)s);
