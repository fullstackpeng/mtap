BEGIN;
SET ROLE mtap_admin;
DO $test$
DECLARE
    tenant_a uuid := platform.create_tenant('web-access-a', 'Web access A');
    tenant_b uuid := platform.create_tenant('web-access-b', 'Web access B');
    manager uuid := auth.create_user('web-access-manager', 'Manager');
    member uuid := auth.create_user('web-access-member', 'Member');
    external_user uuid := auth.create_user('web-access-external', 'External user');
    app uuid := (SELECT id FROM platform.list_applications(true) WHERE code = 'platform');
    manage_permission uuid := (SELECT id FROM auth.list_permissions(app) WHERE code = 'platform.access.manage');
    read_permission uuid := (SELECT id FROM auth.list_permissions(app) WHERE code = 'platform.organization.read');
    invite_permission uuid := (SELECT id FROM auth.list_permissions(app) WHERE code = 'platform.member.invite');
    admin_role uuid := auth.create_role(tenant_a, 'access-admin');
    manager_token text := repeat('a', 64);
    member_token text := repeat('b', 64);
    password_hash text := repeat('c', 32) || ':' || repeat('d', 128);
    existing_invite text := repeat('e', 64);
    old_invite text := repeat('f', 64);
    new_invite text := repeat('1', 64);
    revoked_invite text := repeat('2', 64);
    request_id uuid := gen_random_uuid();
    ordinary_role uuid;
    joined_tenant uuid;
    invitation_id uuid;
BEGIN
    PERFORM platform.activate_tenant(tenant_a);
    PERFORM platform.activate_tenant(tenant_b);
    PERFORM platform.enable_application(tenant_a, app);
    PERFORM platform.enable_application(tenant_b, app);
    PERFORM auth.add_tenant_user(tenant_a, manager);
    PERFORM auth.add_tenant_user(tenant_a, member);
    PERFORM auth.add_tenant_user(tenant_b, manager);
    PERFORM auth.grant_permission(tenant_a, admin_role, app, manage_permission);
    PERFORM auth.assign_role(tenant_a, manager, admin_role);
    PERFORM auth.set_web_member_password(manager, password_hash);
    PERFORM auth.set_web_member_password(member, password_hash);
    PERFORM auth.set_web_member_password(external_user, password_hash);
    IF NOT auth.start_web_member_session(manager, password_hash, manager_token)
        OR NOT auth.start_web_member_session(member, password_hash, member_token) THEN
        RAISE EXCEPTION 'Test sessions were not started';
    END IF;
    IF auth.web_tenant_access(manager_token, tenant_a) IS NULL
        OR auth.web_tenant_access(manager_token, tenant_b) IS NOT NULL
        OR auth.web_tenant_access(member_token, tenant_a) IS NOT NULL THEN
        RAISE EXCEPTION 'Incorrect tenant access management authorization';
    END IF;
    PERFORM auth.change_web_tenant_access(manager_token, tenant_a, 'create', NULL, NULL, 'viewer', request_id);
    SELECT id INTO STRICT ordinary_role FROM auth.list_roles(tenant_a) WHERE code = 'viewer';
    PERFORM auth.change_web_tenant_access(manager_token, tenant_a, 'grant', ordinary_role, read_permission, NULL, request_id);
    PERFORM auth.change_web_tenant_access(manager_token, tenant_a, 'assign', ordinary_role, member, NULL, request_id);
    IF NOT (auth.web_member_workspace(member_token, tenant_a)->>'may_read_organizations')::boolean THEN
        RAISE EXCEPTION 'Assigned permission did not take effect';
    END IF;
    PERFORM auth.set_web_tenant_role_profile(manager_token, tenant_a, ordinary_role, 'Viewer', 'Read only', request_id);
    IF NOT EXISTS (SELECT FROM jsonb_array_elements(auth.web_tenant_access(manager_token, tenant_a)->'roles') AS role
                   WHERE role->>'id' = ordinary_role::text AND role->>'name' = 'Viewer') THEN
        RAISE EXCEPTION 'Role metadata did not take effect';
    END IF;
    PERFORM auth.set_web_tenant_member_active(manager_token, tenant_a, member, false, request_id);
    IF auth.web_member_workspace(member_token, NULL)->>'tenant_id' IS NOT NULL THEN
        RAISE EXCEPTION 'Suspended membership still allows access';
    END IF;
    PERFORM auth.set_web_tenant_member_active(manager_token, tenant_a, member, true, request_id);
    IF NOT (auth.web_member_workspace(member_token, tenant_a)->>'may_read_organizations')::boolean THEN
        RAISE EXCEPTION 'Restored membership did not retain prior roles';
    END IF;
    BEGIN
        PERFORM auth.set_web_tenant_member_active(manager_token, tenant_a, manager, false, request_id);
        RAISE EXCEPTION 'Protected tenant manager could be suspended';
    EXCEPTION WHEN SQLSTATE 'MT008' THEN NULL;
    END;
    BEGIN
        PERFORM auth.change_web_tenant_access(manager_token, tenant_a, 'assign', admin_role, member, NULL, request_id);
        RAISE EXCEPTION 'Protected role could be assigned';
    EXCEPTION WHEN SQLSTATE 'MT008' THEN NULL;
    END;
    BEGIN
        PERFORM auth.change_web_tenant_access(member_token, tenant_a, 'revoke', ordinary_role, read_permission, NULL, request_id);
        RAISE EXCEPTION 'Ordinary member could alter permissions';
    EXCEPTION WHEN SQLSTATE 'MT008' THEN NULL;
    END;
    BEGIN
        PERFORM auth.change_web_tenant_access(manager_token, tenant_b, 'create', NULL, NULL, 'viewer', request_id);
        RAISE EXCEPTION 'Tenant administrator could write to another tenant';
    EXCEPTION WHEN SQLSTATE 'MT008' THEN NULL;
    END;
    BEGIN
        PERFORM auth.issue_tenant_invitation(member_token, tenant_a, 'web-access-external', existing_invite, request_id);
        RAISE EXCEPTION 'Ordinary member could invite';
    EXCEPTION WHEN SQLSTATE 'MT008' THEN NULL;
    END;
    PERFORM auth.change_web_tenant_access(manager_token, tenant_a, 'grant', ordinary_role, invite_permission, NULL, request_id);
    IF (auth.web_tenant_access(member_token, tenant_a)->>'can_manage')::boolean IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'Invitation permission escalated to role management';
    END IF;
    PERFORM auth.issue_tenant_invitation(member_token, tenant_a, 'web-access-external', existing_invite, request_id);
    BEGIN
        PERFORM auth.accept_tenant_invitation(existing_invite, NULL, password_hash, 'Wrong flow', request_id);
        RAISE EXCEPTION 'An existing account was accepted via registration';
    EXCEPTION WHEN SQLSTATE 'MT008' THEN NULL;
    END;
    IF auth.tenant_invitation_account(existing_invite) IS DISTINCT FROM password_hash THEN
        RAISE EXCEPTION 'Invitation account did not match';
    END IF;
    joined_tenant := auth.accept_tenant_invitation(existing_invite, password_hash, NULL, NULL, request_id);
    IF joined_tenant IS DISTINCT FROM tenant_a
        OR NOT EXISTS (SELECT FROM auth.list_tenant_users(tenant_a, true) WHERE user_id = external_user) THEN
        RAISE EXCEPTION 'Existing account could not join via invitation';
    END IF;
    PERFORM auth.issue_tenant_invitation(manager_token, tenant_a, 'web-access-new', old_invite, request_id);
    PERFORM auth.issue_tenant_invitation(manager_token, tenant_a, 'web-access-new', new_invite, request_id);
    BEGIN
        PERFORM auth.accept_tenant_invitation(old_invite, NULL, password_hash, 'New user', request_id);
        RAISE EXCEPTION 'Replaced invitation was accepted';
    EXCEPTION WHEN SQLSTATE 'MT008' THEN NULL;
    END;
    joined_tenant := auth.accept_tenant_invitation(new_invite, NULL, password_hash, 'New user', request_id);
    IF joined_tenant IS DISTINCT FROM tenant_a
        OR NOT EXISTS (SELECT FROM auth.list_tenant_users(tenant_a, true) WHERE username = 'web-access-new') THEN
        RAISE EXCEPTION 'New account could not join via invitation';
    END IF;
    BEGIN
        PERFORM auth.accept_tenant_invitation(new_invite, NULL, password_hash, 'New user', request_id);
        RAISE EXCEPTION 'Consumed invitation was accepted again';
    EXCEPTION WHEN SQLSTATE 'MT008' THEN NULL;
    END;
    PERFORM auth.issue_tenant_invitation(manager_token, tenant_a, 'web-access-revoked', revoked_invite, request_id);
    IF auth.preview_tenant_invitation(revoked_invite)->>'username' IS DISTINCT FROM 'web-access-revoked' THEN
        RAISE EXCEPTION 'Invitation preview did not match';
    END IF;
    SELECT (invitation->>'id')::uuid INTO STRICT invitation_id
    FROM jsonb_array_elements(auth.web_tenant_access(manager_token, tenant_a)->'invitations') AS invitation
    WHERE invitation->>'username' = 'web-access-revoked';
    PERFORM auth.revoke_tenant_invitation(manager_token, tenant_a, invitation_id, request_id);
    IF auth.preview_tenant_invitation(revoked_invite) IS NOT NULL
        OR NOT EXISTS (SELECT FROM jsonb_array_elements(auth.web_tenant_access(manager_token, tenant_a)->'invitations') AS invitation
                       WHERE invitation->>'id' = invitation_id::text AND invitation->>'status' = 'revoked') THEN
        RAISE EXCEPTION 'Revoked invitation still usable or missing from history';
    END IF;
    PERFORM auth.change_web_tenant_access(manager_token, tenant_a, 'revoke', ordinary_role, invite_permission, NULL, request_id);
    PERFORM auth.change_web_tenant_access(manager_token, tenant_a, 'revoke', ordinary_role, read_permission, NULL, request_id);
    PERFORM auth.change_web_tenant_access(manager_token, tenant_a, 'unassign', ordinary_role, member, NULL, request_id);
    PERFORM auth.change_web_tenant_access(manager_token, tenant_a, 'delete', ordinary_role, NULL, NULL, request_id);
    IF (auth.web_member_workspace(member_token, tenant_a)->>'may_read_organizations')::boolean THEN
        RAISE EXCEPTION 'Revoked permission still applies';
    END IF;
END;
$test$;
ROLLBACK;
