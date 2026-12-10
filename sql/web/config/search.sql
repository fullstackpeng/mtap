SELECT * FROM platform.search_web_related(
    %(section)s, %(tenant_id)s, %(application_id)s, %(q)s, false, %(page)s, %(page_size)s, NULL
);
