SELECT * FROM platform.search_web_related(
    'tenant.roles', %(tenant_id)s, NULL, %(q)s, false, %(page)s, %(page_size)s, NULL
);
