BEGIN;
SET ROLE mtap_admin;

DO $test$
DECLARE
    tenant uuid := platform.create_tenant('web-workspace-test', 'Workspace test');
    other_tenant uuid := platform.create_tenant('web-workspace-other', 'Unrelated tenant');
    manager uuid := auth.create_user('web-workspace-manager', 'Manager');
    member uuid := auth.create_user('web-workspace-member', 'Member');
    app uuid := (SELECT id FROM platform.list_applications(true) WHERE code = 'platform');
    manage_permission uuid := (SELECT id FROM auth.list_permissions(app) WHERE code = 'platform.access.manage');
    manager_role uuid := auth.create_role(tenant, 'access-admin');
    manager_session text := repeat('b', 64);
    second_session text := repeat('d', 64);
    member_session text := repeat('e', 64);
    password_hash text := repeat('c', 32) || ':' || repeat('d', 128);
    new_hash text := repeat('e', 32) || ':' || repeat('f', 128);
    request_id uuid := gen_random_uuid();
    source uuid;
    target uuid;
    retained uuid;
    remote_org uuid;
    entries jsonb;
BEGIN
    PERFORM platform.activate_tenant(tenant);
    PERFORM platform.activate_tenant(other_tenant);
    PERFORM platform.enable_application(tenant, app);
    PERFORM platform.enable_application(other_tenant, app);
    PERFORM auth.add_tenant_user(tenant, manager);
    PERFORM auth.add_tenant_user(tenant, member);
    PERFORM auth.add_tenant_user(other_tenant, manager);
    PERFORM auth.grant_permission(tenant, manager_role, app, manage_permission);
    PERFORM auth.assign_role(tenant, manager, manager_role);
    PERFORM auth.set_web_member_password(manager, password_hash);
    PERFORM auth.set_web_member_password(member, password_hash);
    IF NOT auth.start_web_member_session(manager, password_hash, manager_session)
        OR NOT auth.start_web_member_session(manager, password_hash, second_session)
        OR NOT auth.start_web_member_session(member, password_hash, member_session) THEN
        RAISE EXCEPTION 'Test sessions were not started';
    END IF;

    source := auth.change_web_tenant_organization(
        manager_session, tenant, 'create', NULL, NULL, NULL, NULL, 'source', 'Source', request_id);
    target := auth.change_web_tenant_organization(
        manager_session, tenant, 'create', NULL, source, NULL, NULL, 'target', 'Target', request_id);
    retained := platform.create_organization(tenant, 'retained', 'Retained');
    remote_org := platform.create_organization(other_tenant, 'remote', 'Remote');
    PERFORM auth.change_web_tenant_organization(
        manager_session, tenant, 'rename', target, NULL, NULL, NULL, NULL, 'Target renamed', request_id);
    BEGIN
        PERFORM auth.change_web_tenant_organization(
            manager_session, tenant, 'move', source, target, NULL, NULL, NULL, NULL, request_id);
        RAISE EXCEPTION 'Organization cycle was allowed';
    EXCEPTION WHEN SQLSTATE 'MT006' THEN NULL;
    END;
    BEGIN
        PERFORM auth.change_web_tenant_organization(
            manager_session, tenant, 'move', remote_org, NULL, NULL, NULL, NULL, NULL, request_id);
        RAISE EXCEPTION 'Cross-tenant organization could be moved';
    EXCEPTION WHEN SQLSTATE 'MT008' THEN NULL;
    END;
    PERFORM auth.change_web_tenant_organization(
        manager_session, tenant, 'add', source, NULL, NULL, member, NULL, NULL, request_id);
    PERFORM platform.add_organization_member(tenant, retained, member);
    PERFORM auth.change_web_tenant_organization(
        manager_session, tenant, 'transfer', target, NULL, source, member, NULL, NULL, request_id);
    IF EXISTS (SELECT FROM platform.list_organization_members(tenant, source) WHERE user_id = member)
        OR NOT EXISTS (SELECT FROM platform.list_organization_members(tenant, target) WHERE user_id = member)
        OR NOT EXISTS (SELECT FROM platform.list_organization_members(tenant, retained) WHERE user_id = member) THEN
        RAISE EXCEPTION 'Member transfer incorrectly updated organization memberships';
    END IF;
    IF auth.web_tenant_organizations(member_session, tenant) IS NOT NULL
        OR auth.web_tenant_audit(manager_session, other_tenant, '', '', '', NULL, NULL, 0) IS NOT NULL
        OR auth.web_tenant_audit(member_session, tenant, '', '', '', NULL, NULL, 0) IS NOT NULL THEN
        RAISE EXCEPTION 'Unexpected workspace management visibility';
    END IF;
    entries := auth.web_tenant_audit(manager_session, tenant, 'web-workspace-manager',
        'platform.organization_members', 'DELETE', NULL, NULL, 0)->'entries';
    IF NOT EXISTS (SELECT FROM jsonb_array_elements(entries) AS entry
                   WHERE entry->>'subject' = 'Source · web-workspace-member'
                     AND entry->>'request_id' = request_id::text) THEN
        RAISE EXCEPTION 'Organization transfer is missing from the tenant audit';
    END IF;

    PERFORM auth.update_web_tenant_settings(
        manager_session, tenant, 'Workspace renamed', 'Asia/Taipei', 'Office contact', request_id);
    IF auth.web_tenant_settings(manager_session, tenant)->>'time_zone' IS DISTINCT FROM 'Asia/Taipei'
        OR auth.web_tenant_settings(manager_session, tenant)->>'contact' IS DISTINCT FROM 'Office contact'
        OR auth.web_tenant_settings(manager_session, other_tenant) IS NOT NULL THEN
        RAISE EXCEPTION 'Tenant settings were not scoped or saved';
    END IF;
    BEGIN
        PERFORM auth.update_web_tenant_settings(manager_session, tenant, 'Invalid zone', 'invalid/invalid', '', request_id);
        RAISE EXCEPTION 'Invalid timezone was saved';
    EXCEPTION WHEN SQLSTATE 'MT006' THEN NULL;
    END;

    IF jsonb_array_length(auth.web_member_security(manager_session)->'sessions') <> 2 THEN
        RAISE EXCEPTION 'Account did not list its own sessions';
    END IF;
    PERFORM auth.change_web_member_security(manager_session, NULL, NULL, request_id);
    IF auth.web_member_security(second_session) IS NOT NULL
        OR auth.web_member_security(manager_session) IS NULL
        OR auth.web_member_security(member_session) IS NULL THEN
        RAISE EXCEPTION 'Session revocation affected the wrong sessions';
    END IF;
    BEGIN
        PERFORM auth.change_web_member_security(manager_session, 'wrong', new_hash, request_id);
        RAISE EXCEPTION 'Incorrect previous password hash was accepted';
    EXCEPTION WHEN SQLSTATE 'MT008' THEN NULL;
    END;
    PERFORM auth.change_web_member_security(manager_session, password_hash, new_hash, request_id);
    IF auth.web_member_security(manager_session) IS NOT NULL
        OR auth.start_web_member_session(manager, password_hash, manager_session)
        OR NOT auth.start_web_member_session(manager, new_hash, manager_session) THEN
        RAISE EXCEPTION 'Password change did not invalidate old credentials or sessions';
    END IF;
END;
$test$;

ROLLBACK;
