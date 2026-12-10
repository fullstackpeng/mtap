SELECT auth.change_web_tenant_organization(
    %(token)s, %(tenant_id)s, %(operation)s, %(org_id)s, %(parent_id)s,
    %(source_id)s, %(user_id)s, %(code)s, %(name)s, %(request_id)s
) AS org_id;
