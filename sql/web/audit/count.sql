SELECT * FROM audit.search_web_operations(%(tenant_id)s, %(database_login)s::name, %(request_id)s, %(user_id)s, %(page)s, %(page_size)s);
