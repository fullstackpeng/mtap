SELECT auth.change_web_tenant_access(
    %(token)s, %(tenant)s, %(operation)s, %(role_id)s, %(target_id)s, %(code)s, %(request_id)s
);
