GRANT USAGE ON SCHEMA auth, platform TO mtap_admin, mtap_runtime, mtap_readonly;
GRANT EXECUTE ON FUNCTION
    auth.set_context(uuid, uuid, uuid), auth.clear_context(),
    auth.current_user_id(), auth.current_tenant_id(), auth.current_application_id(),
    auth.has_permission(text), auth.require_permission(text)
TO mtap_runtime, mtap_readonly;
GRANT SELECT ON platform.organizations, platform.visible_organizations TO mtap_runtime, mtap_readonly;
