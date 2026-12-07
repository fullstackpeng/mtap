DO $policies$
DECLARE
    target regclass;
BEGIN
    FOREACH target IN ARRAY ARRAY[
        'platform.tenant_applications'::regclass, 'platform.organizations'::regclass,
        'platform.organization_members'::regclass, 'platform.organization_tree_guards'::regclass,
        'platform.tenant_configs'::regclass, 'platform.tenant_application_configs'::regclass,
        'auth.tenant_users'::regclass, 'auth.roles'::regclass,
        'auth.role_permissions'::regclass, 'auth.user_roles'::regclass,
        'auth.transaction_contexts'::regclass
    ] LOOP
        EXECUTE format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY', target);
        EXECUTE format('ALTER TABLE %s FORCE ROW LEVEL SECURITY', target);
        EXECUTE format(
            'CREATE POLICY owner_access ON %s TO mtap_owner USING (true) WITH CHECK (true)', target
        );
    END LOOP;
END;
$policies$;

CREATE POLICY tenant_organization_read ON platform.organizations
FOR SELECT TO mtap_runtime, mtap_readonly
USING (
    tenant_id = (SELECT auth.current_tenant_id())
    AND (SELECT auth.has_permission('platform.organization.read'))
);

CREATE VIEW platform.visible_organizations WITH (security_invoker = true) AS
SELECT id, tenant_id, parent_id, code, name, enabled FROM platform.organizations;
