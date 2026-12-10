SELECT * FROM platform.search_web_related(
    'application.permissions', NULL, %(application_id)s, %(q)s, false, %(page)s, %(page_size)s, NULL
);
