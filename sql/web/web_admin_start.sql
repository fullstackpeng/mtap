SELECT auth.start_web_admin_session(
    %(username)s, %(token_hash)s, %(password_hash)s, %(bootstrap_marker)s
) AS started;
