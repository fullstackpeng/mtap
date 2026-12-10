SELECT auth.accept_tenant_invitation(
    %(token)s, %(existing_hash)s, %(new_hash)s, %(display_name)s, %(request_id)s
) AS tenant_id;
