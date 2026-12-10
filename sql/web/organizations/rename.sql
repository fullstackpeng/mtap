SELECT * FROM platform.rename_organization(%(tenant_id)s, %(organization_id)s, %(name)s) WHERE id IS NOT NULL;
