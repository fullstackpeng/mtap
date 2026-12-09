SELECT member.user_id
FROM auth.list_tenant_users(%(tenant_id)s, false) AS member
WHERE EXISTS (
    SELECT FROM auth.list_user_roles(%(tenant_id)s, member.user_id) AS assigned
    WHERE assigned.id = %(role_id)s
);
