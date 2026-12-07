DO $grants$
DECLARE
    signature regprocedure;
BEGIN
    FOREACH signature IN ARRAY ARRAY[
        'platform.create_tenant(text,text)'::regprocedure,
        'platform.update_tenant(uuid,text)'::regprocedure,
        'platform.activate_tenant(uuid)'::regprocedure,
        'platform.suspend_tenant(uuid)'::regprocedure,
        'platform.archive_tenant(uuid)'::regprocedure,
        'platform.register_application(text,text)'::regprocedure,
        'platform.set_application_enabled(uuid,boolean)'::regprocedure,
        'platform.enable_application(uuid,uuid)'::regprocedure,
        'platform.disable_application(uuid,uuid)'::regprocedure,
        'platform.get_config(text,uuid,uuid)'::regprocedure,
        'platform.set_config(text,jsonb,uuid,uuid)'::regprocedure,
        'platform.create_organization(uuid,text,text,uuid)'::regprocedure,
        'platform.move_organization(uuid,uuid,uuid)'::regprocedure,
        'platform.set_organization_enabled(uuid,uuid,boolean)'::regprocedure,
        'platform.add_organization_member(uuid,uuid,uuid)'::regprocedure,
        'platform.remove_organization_member(uuid,uuid,uuid)'::regprocedure,
        'auth.create_user(text,text)'::regprocedure,
        'auth.set_user_enabled(uuid,boolean)'::regprocedure,
        'auth.add_tenant_user(uuid,uuid)'::regprocedure,
        'auth.remove_tenant_user(uuid,uuid)'::regprocedure,
        'auth.bind_login(regrole,uuid)'::regprocedure,
        'auth.unbind_login(regrole)'::regprocedure,
        'auth.register_permission(uuid,text)'::regprocedure,
        'auth.create_role(uuid,text)'::regprocedure,
        'auth.assign_role(uuid,uuid,uuid)'::regprocedure,
        'auth.unassign_role(uuid,uuid,uuid)'::regprocedure,
        'auth.grant_permission(uuid,uuid,uuid,uuid)'::regprocedure,
        'auth.revoke_permission(uuid,uuid,uuid,uuid)'::regprocedure
    ] LOOP
        EXECUTE format('ALTER FUNCTION %s SECURITY DEFINER', signature);
        EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO mtap_admin', signature);
    END LOOP;
END;
$grants$;
