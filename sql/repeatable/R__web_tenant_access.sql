CREATE OR REPLACE FUNCTION auth.web_tenant_permission_actor(p_token text, p_tenant uuid, p_permission text)
RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog
AS $function$
    SELECT account.username
    FROM auth.web_member_sessions AS session_row
    JOIN auth.users AS account ON account.id = session_row.user_id AND account.enabled
    JOIN auth.tenant_users AS member ON member.user_id = account.id
        AND member.tenant_id = p_tenant AND member.active
    JOIN platform.tenants AS tenant ON tenant.id = member.tenant_id AND tenant.status = 'ACTIVE'
    JOIN platform.tenant_applications AS binding ON binding.tenant_id = tenant.id AND binding.enabled
    JOIN platform.applications AS app ON app.id = binding.application_id AND app.enabled AND app.code = 'platform'
    WHERE session_row.token_hash = p_token AND session_row.expires_at > statement_timestamp()
      AND auth.user_has_permission_for(account.id, tenant.id, app.id, p_permission);
$function$;

CREATE OR REPLACE FUNCTION auth.web_tenant_access_actor(p_token text, p_tenant uuid)
RETURNS text LANGUAGE sql STABLE SET search_path = pg_catalog
AS $function$
    SELECT auth.web_tenant_permission_actor(p_token, p_tenant, 'platform.access.manage');
$function$;

CREATE OR REPLACE FUNCTION auth.web_tenant_access(p_token text, p_tenant uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
DECLARE
    can_manage boolean := auth.web_tenant_access_actor(p_token, p_tenant) IS NOT NULL;
    can_invite boolean := can_manage OR
        auth.web_tenant_permission_actor(p_token, p_tenant, 'platform.member.invite') IS NOT NULL;
BEGIN
    IF NOT can_invite THEN
        RETURN NULL;
    END IF;
    RETURN jsonb_build_object(
        'can_manage', can_manage,
        'members', ARRAY(
            SELECT to_jsonb(member) || jsonb_build_object('organizations', ARRAY(
                SELECT org.name FROM platform.organization_members AS membership
                JOIN platform.organizations AS org
                  ON (org.tenant_id, org.id) = (membership.tenant_id, membership.organization_id)
                WHERE (membership.tenant_id, membership.user_id) = (p_tenant, member.user_id)
                ORDER BY org.name), 'organization_ids', ARRAY(
                SELECT membership.organization_id FROM platform.organization_members AS membership
                WHERE (membership.tenant_id, membership.user_id) = (p_tenant, member.user_id)))
            FROM auth.list_tenant_users(p_tenant) AS member
        ),
        'roles', ARRAY(
            SELECT jsonb_build_object('id', role_row.id, 'code', role_row.code,
                'name', coalesce(role_row.display_name, role_row.code), 'description', role_row.description,
                'protected', EXISTS (
                    SELECT FROM auth.role_permissions AS grant_row
                    JOIN auth.permissions AS permission
                      ON (permission.application_id, permission.id) = (grant_row.application_id, grant_row.permission_id)
                    WHERE (grant_row.tenant_id, grant_row.role_id) = (p_tenant, role_row.id)
                      AND permission.code = 'platform.access.manage'
                ))
            FROM auth.roles AS role_row WHERE role_row.tenant_id = p_tenant ORDER BY role_row.code
        ),
        'assignments', ARRAY(
            SELECT jsonb_build_object('role_id', role_id, 'user_id', user_id)
            FROM auth.user_roles WHERE tenant_id = p_tenant
        ),
        'grants', ARRAY(
            SELECT jsonb_build_object('role_id', role_id, 'permission_id', permission_id)
            FROM auth.role_permissions WHERE tenant_id = p_tenant
        ),
        'invitations', ARRAY(
            SELECT jsonb_build_object('id', id, 'username', username, 'issued_by', issued_by,
                'issued_at', issued_at AT TIME ZONE 'UTC', 'expires_at', expires_at AT TIME ZONE 'UTC',
                'status', CASE
                    WHEN accepted_at IS NOT NULL THEN 'accepted'
                    WHEN expires_at <= coalesce(revoked_at, statement_timestamp()) THEN 'expired'
                    WHEN revoked_at IS NOT NULL THEN 'revoked'
                    ELSE 'pending'
                END)
            FROM auth.tenant_invitations WHERE tenant_id = p_tenant ORDER BY expires_at DESC, id
        ),
        'permissions', ARRAY(
            SELECT jsonb_build_object('id', permission.id, 'code', permission.code, 'application', app.name,
                                      'enabled', app.enabled AND binding.enabled)
            FROM auth.permissions AS permission
            JOIN platform.applications AS app ON app.id = permission.application_id
            JOIN platform.tenant_applications AS binding
              ON binding.application_id = app.id AND binding.tenant_id = p_tenant
            WHERE permission.code <> 'platform.access.manage' ORDER BY app.code, permission.code
        )
    );
END;
$function$;

CREATE OR REPLACE FUNCTION auth.change_web_tenant_access(
    p_token text, p_tenant uuid, p_action text, p_role uuid, p_target uuid, p_code text, p_request uuid
)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
DECLARE
    actor text := auth.web_tenant_access_actor(p_token, p_tenant);
    target_app uuid;
BEGIN
    IF actor IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'MT008', MESSAGE = 'Tenant access management is unavailable';
    END IF;
    PERFORM audit.set_web_request(actor, p_request);
    IF p_action = 'create' THEN
        PERFORM auth.create_role(p_tenant, btrim(p_code));
        RETURN;
    END IF;

    PERFORM FROM auth.roles WHERE (tenant_id, id) = (p_tenant, p_role) FOR UPDATE;
    IF NOT FOUND OR EXISTS (
        SELECT FROM auth.role_permissions AS grant_row
        JOIN auth.permissions AS permission
          ON (permission.application_id, permission.id) = (grant_row.application_id, grant_row.permission_id)
        WHERE (grant_row.tenant_id, grant_row.role_id) = (p_tenant, p_role)
          AND permission.code = 'platform.access.manage'
    ) THEN
        RAISE EXCEPTION USING ERRCODE = 'MT008', MESSAGE = 'Role is unavailable for tenant management';
    END IF;

    IF p_action IN ('assign', 'unassign') THEN
        IF NOT EXISTS (
            SELECT FROM auth.tenant_users AS member
            JOIN auth.users AS account ON account.id = member.user_id
            WHERE (member.tenant_id, member.user_id) = (p_tenant, p_target)
              AND (p_action = 'unassign' OR (member.active AND account.enabled))
        ) THEN
            RAISE EXCEPTION USING ERRCODE = 'MT008', MESSAGE = 'Member is outside this tenant';
        END IF;
    ELSIF p_action IN ('grant', 'revoke') THEN
        SELECT permission.application_id INTO target_app
        FROM auth.permissions AS permission
        JOIN platform.applications AS app ON app.id = permission.application_id
        JOIN platform.tenant_applications AS binding ON binding.application_id = app.id AND binding.tenant_id = p_tenant
        WHERE permission.id = p_target AND permission.code <> 'platform.access.manage'
          AND (p_action = 'revoke' OR (app.enabled AND binding.enabled));
        IF NOT FOUND THEN
            RAISE EXCEPTION USING ERRCODE = 'MT008', MESSAGE = 'Permission is unavailable for this tenant';
        END IF;
    END IF;

    CASE p_action
        WHEN 'rename' THEN PERFORM auth.rename_role(p_tenant, p_role, btrim(p_code));
        WHEN 'delete' THEN PERFORM auth.delete_role(p_tenant, p_role);
        WHEN 'assign' THEN PERFORM auth.assign_role(p_tenant, p_target, p_role);
        WHEN 'unassign' THEN PERFORM auth.unassign_role(p_tenant, p_target, p_role);
        WHEN 'grant' THEN PERFORM auth.grant_permission(p_tenant, p_role, target_app, p_target);
        WHEN 'revoke' THEN PERFORM auth.revoke_permission(p_tenant, p_role, target_app, p_target);
        ELSE RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'Unknown tenant access operation';
    END CASE;
END;
$function$;

REVOKE ALL ON FUNCTION auth.web_tenant_permission_actor(text, uuid, text), auth.web_tenant_access_actor(text, uuid),
    auth.web_tenant_access(text, uuid), auth.change_web_tenant_access(text, uuid, text, uuid, uuid, text, uuid)
FROM PUBLIC;
GRANT EXECUTE ON FUNCTION auth.web_tenant_access(text, uuid),
    auth.change_web_tenant_access(text, uuid, text, uuid, uuid, text, uuid) TO mtap_admin;

CREATE OR REPLACE FUNCTION auth.set_web_tenant_member_active(
    p_token text, p_tenant uuid, p_user uuid, p_active boolean, p_request uuid
)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
DECLARE
    actor text := auth.web_tenant_access_actor(p_token, p_tenant);
BEGIN
    IF actor IS NULL OR EXISTS (
        SELECT FROM auth.user_roles AS assignment
        JOIN auth.role_permissions AS grant_row
          ON (grant_row.tenant_id, grant_row.role_id) = (assignment.tenant_id, assignment.role_id)
        JOIN auth.permissions AS permission
          ON (permission.application_id, permission.id) = (grant_row.application_id, grant_row.permission_id)
        WHERE (assignment.tenant_id, assignment.user_id) = (p_tenant, p_user)
          AND permission.code = 'platform.access.manage'
    ) THEN
        RAISE EXCEPTION USING ERRCODE = 'MT008', MESSAGE = 'Tenant member cannot be managed';
    END IF;
    PERFORM audit.set_web_request(actor, p_request);
    UPDATE auth.tenant_users SET active = p_active WHERE (tenant_id, user_id) = (p_tenant, p_user);
    IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = 'MT008', MESSAGE = 'Member is outside this tenant';
    END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION auth.set_web_tenant_role_profile(
    p_token text, p_tenant uuid, p_role uuid, p_name text, p_description text, p_request uuid
)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
DECLARE
    actor text := auth.web_tenant_access_actor(p_token, p_tenant);
BEGIN
    IF actor IS NULL OR EXISTS (
        SELECT FROM auth.role_permissions AS grant_row
        JOIN auth.permissions AS permission
          ON (permission.application_id, permission.id) = (grant_row.application_id, grant_row.permission_id)
        WHERE (grant_row.tenant_id, grant_row.role_id) = (p_tenant, p_role)
          AND permission.code = 'platform.access.manage'
    ) THEN
        RAISE EXCEPTION USING ERRCODE = 'MT008', MESSAGE = 'Role is unavailable for tenant management';
    END IF;
    PERFORM audit.set_web_request(actor, p_request);
    UPDATE auth.roles SET display_name = nullif(p_name, ''), description = nullif(p_description, '')
    WHERE (tenant_id, id) = (p_tenant, p_role);
    IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = 'MT008', MESSAGE = 'Role is outside this tenant';
    END IF;
END;
$function$;

REVOKE ALL ON FUNCTION auth.set_web_tenant_member_active(text, uuid, uuid, boolean, uuid),
    auth.set_web_tenant_role_profile(text, uuid, uuid, text, text, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION auth.set_web_tenant_member_active(text, uuid, uuid, boolean, uuid),
    auth.set_web_tenant_role_profile(text, uuid, uuid, text, text, uuid) TO mtap_admin;
