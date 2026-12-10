SELECT * FROM auth.rename_role(%(tenant_id)s, %(role_id)s, %(role_code)s) WHERE id IS NOT NULL;
