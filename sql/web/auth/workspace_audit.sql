SELECT auth.web_tenant_audit(
    %(token)s, %(tenant)s, %(actor)s, %(resource)s, %(audit_action)s, %(date_from)s, %(date_to)s, %(offset)s
) AS data;
