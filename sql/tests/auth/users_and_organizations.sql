BEGIN;
SET LOCAL ROLE mtap_owner;
DO $test$
DECLARE
    tenant_a uuid := platform.create_tenant('phase03-test-a', 'Test A');
    tenant_b uuid := platform.create_tenant('phase03-test-b', 'Test B');
    shared_user uuid := auth.create_user('phase03-test-user', 'Test User');
    root_a uuid := platform.create_organization(tenant_a, 'root', 'Root A');
    child_a uuid := platform.create_organization(tenant_a, 'child', 'Child A', root_a);
    root_b uuid := platform.create_organization(tenant_b, 'root', 'Root B');
BEGIN
    PERFORM auth.add_tenant_user(tenant_a, shared_user);
    BEGIN
        INSERT INTO platform.organization_members (tenant_id, organization_id, user_id)
        VALUES (tenant_b, root_b, shared_user);
        RAISE EXCEPTION 'Cross-tenant member accepted';
    EXCEPTION WHEN foreign_key_violation THEN NULL;
    END;

    PERFORM auth.add_tenant_user(tenant_b, shared_user);
    PERFORM platform.add_organization_member(tenant_a, root_a, shared_user);
    PERFORM platform.add_organization_member(tenant_a, child_a, shared_user);
    PERFORM platform.add_organization_member(tenant_b, root_b, shared_user);
    IF (SELECT count(*) FROM platform.organization_members WHERE user_id = shared_user) <> 3 THEN
        RAISE EXCEPTION 'Multi-organization membership failed';
    END IF;

    BEGIN
        PERFORM platform.move_organization(tenant_a, root_a, root_b);
        RAISE EXCEPTION 'Cross-tenant parent accepted';
    EXCEPTION WHEN foreign_key_violation THEN NULL;
    END;
    BEGIN
        PERFORM platform.move_organization(tenant_a, root_a, child_a);
        RAISE EXCEPTION 'Organization cycle accepted';
    EXCEPTION WHEN SQLSTATE 'MT006' THEN NULL;
    END;
    BEGIN
        PERFORM platform.move_organization(tenant_a, root_a, root_a);
        RAISE EXCEPTION 'Organization self-cycle accepted';
    EXCEPTION WHEN SQLSTATE 'MT006' THEN NULL;
    END;

    PERFORM auth.remove_tenant_user(tenant_a, shared_user);
    BEGIN
        PERFORM platform.add_organization_member(tenant_a, root_a, shared_user);
        RAISE EXCEPTION 'Inactive tenant member accepted';
    EXCEPTION WHEN SQLSTATE 'MT004' THEN NULL;
    END;
    IF NOT EXISTS (SELECT FROM auth.tenant_users
                   WHERE tenant_id = tenant_b AND user_id = shared_user AND active) THEN
        RAISE EXCEPTION 'Leaving one tenant changed another membership';
    END IF;
    PERFORM auth.set_user_enabled(shared_user, false);
    BEGIN
        PERFORM platform.add_organization_member(tenant_b, root_b, shared_user);
        RAISE EXCEPTION 'Disabled global user accepted';
    EXCEPTION WHEN SQLSTATE 'MT004' THEN NULL;
    END;
    PERFORM auth.set_user_enabled(shared_user, true);
    PERFORM platform.set_organization_enabled(tenant_b, root_b, false);
    BEGIN
        PERFORM platform.add_organization_member(tenant_b, root_b, shared_user);
        RAISE EXCEPTION 'Disabled organization accepted';
    EXCEPTION WHEN SQLSTATE 'MT006' THEN NULL;
    END;
END;
$test$;
ROLLBACK;
