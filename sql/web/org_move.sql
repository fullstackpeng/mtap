SELECT * FROM platform.move_organization(%(tenant_id)s, %(organization_id)s, %(parent_id)s) WHERE id IS NOT NULL;
