SELECT * FROM platform.set_organization_enabled(%(tenant_id)s, %(organization_id)s, %(enabled)s) WHERE id IS NOT NULL;
