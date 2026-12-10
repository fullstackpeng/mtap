SELECT * FROM platform.search_web_related(
    'tenant.members', %(tenant_id)s, NULL, %(q)s, %(active_only)s, %(page)s, %(page_size)s, NULL
);
