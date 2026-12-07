CREATE TABLE auth.roles (
    tenant_id uuid NOT NULL REFERENCES platform.tenants (id),
    id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
    code text NOT NULL CHECK (pg_catalog.btrim(code) <> ''),
    PRIMARY KEY (tenant_id, id),
    UNIQUE (tenant_id, code)
);

CREATE TABLE auth.permissions (
    application_id uuid NOT NULL REFERENCES platform.applications (id),
    id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid(),
    code text NOT NULL CHECK (pg_catalog.btrim(code) <> ''),
    PRIMARY KEY (application_id, id),
    UNIQUE (code)
);

CREATE TABLE auth.role_permissions (
    tenant_id uuid NOT NULL,
    role_id uuid NOT NULL,
    application_id uuid NOT NULL,
    permission_id uuid NOT NULL,
    PRIMARY KEY (tenant_id, role_id, application_id, permission_id),
    FOREIGN KEY (tenant_id, role_id) REFERENCES auth.roles (tenant_id, id),
    FOREIGN KEY (tenant_id, application_id)
        REFERENCES platform.tenant_applications (tenant_id, application_id),
    FOREIGN KEY (application_id, permission_id) REFERENCES auth.permissions (application_id, id)
);

CREATE TABLE auth.user_roles (
    tenant_id uuid NOT NULL,
    user_id uuid NOT NULL,
    role_id uuid NOT NULL,
    PRIMARY KEY (tenant_id, user_id, role_id),
    FOREIGN KEY (tenant_id, user_id) REFERENCES auth.tenant_users (tenant_id, user_id),
    FOREIGN KEY (tenant_id, role_id) REFERENCES auth.roles (tenant_id, id)
);

CREATE TABLE auth.login_bindings (
    login_role oid PRIMARY KEY,
    user_id uuid NOT NULL REFERENCES auth.users (id)
);

CREATE TABLE auth.transaction_contexts (
    backend_pid integer PRIMARY KEY,
    transaction_id xid8 NOT NULL,
    login_role oid NOT NULL,
    user_id uuid NOT NULL,
    tenant_id uuid NOT NULL,
    application_id uuid NOT NULL,
    request_id uuid NOT NULL
);

CREATE FUNCTION auth.set_context(p_tenant_id uuid, p_application_id uuid, p_request_id uuid)
RETURNS void
LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
DECLARE
    login_id oid := session_user::regrole::oid;
    bound_user uuid;
BEGIN
    SELECT binding.user_id INTO bound_user
    FROM auth.login_bindings AS binding
    JOIN auth.users AS account ON account.id = binding.user_id AND account.enabled
    JOIN auth.tenant_users AS member
        ON member.user_id = binding.user_id AND member.tenant_id = p_tenant_id AND member.active
    JOIN platform.tenants AS tenant ON tenant.id = member.tenant_id AND tenant.status = 'ACTIVE'
    JOIN platform.tenant_applications AS grant_row
        ON grant_row.tenant_id = member.tenant_id AND grant_row.application_id = p_application_id
        AND grant_row.enabled
    JOIN platform.applications AS application ON application.id = grant_row.application_id AND application.enabled
    WHERE binding.login_role = login_id;

    IF bound_user IS NULL OR p_request_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'MT008', MESSAGE = 'Invalid login, tenant, application, or request context';
    END IF;

    INSERT INTO auth.transaction_contexts
    VALUES (pg_backend_pid(), pg_current_xact_id(), login_id, bound_user,
            p_tenant_id, p_application_id, p_request_id)
    ON CONFLICT (backend_pid) DO UPDATE
    SET transaction_id = EXCLUDED.transaction_id, login_role = EXCLUDED.login_role,
        user_id = EXCLUDED.user_id, tenant_id = EXCLUDED.tenant_id,
        application_id = EXCLUDED.application_id, request_id = EXCLUDED.request_id;
END;
$function$;

CREATE FUNCTION auth.clear_context()
RETURNS void LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    DELETE FROM auth.transaction_contexts
    WHERE backend_pid = pg_backend_pid()
      AND transaction_id = pg_current_xact_id_if_assigned()
      AND login_role = session_user::regrole::oid;
$function$;

CREATE FUNCTION auth.current_context()
RETURNS TABLE (user_id uuid, tenant_id uuid, application_id uuid, request_id uuid)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT context.user_id, context.tenant_id, context.application_id, context.request_id
    FROM auth.transaction_contexts AS context
    JOIN auth.login_bindings AS binding ON binding.login_role = context.login_role AND binding.user_id = context.user_id
    JOIN auth.users AS account ON account.id = context.user_id AND account.enabled
    JOIN auth.tenant_users AS member
        ON (member.tenant_id, member.user_id) = (context.tenant_id, context.user_id) AND member.active
    JOIN platform.tenants AS tenant ON tenant.id = context.tenant_id AND tenant.status = 'ACTIVE'
    JOIN platform.tenant_applications AS grant_row
        ON (grant_row.tenant_id, grant_row.application_id) = (context.tenant_id, context.application_id)
        AND grant_row.enabled
    JOIN platform.applications AS application ON application.id = context.application_id AND application.enabled
    WHERE context.backend_pid = pg_backend_pid()
      AND context.transaction_id = pg_current_xact_id_if_assigned()
      AND context.login_role = session_user::regrole::oid;
$function$;

CREATE FUNCTION auth.current_user_id()
RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$ SELECT user_id FROM auth.current_context(); $function$;

CREATE FUNCTION auth.current_tenant_id()
RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$ SELECT tenant_id FROM auth.current_context(); $function$;

CREATE FUNCTION auth.current_application_id()
RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$ SELECT application_id FROM auth.current_context(); $function$;

CREATE FUNCTION auth.has_permission(p_code text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT EXISTS (
        SELECT FROM auth.current_context() AS context
        JOIN auth.user_roles AS membership
            ON (membership.tenant_id, membership.user_id) = (context.tenant_id, context.user_id)
        JOIN auth.role_permissions AS grant_row
            ON (grant_row.tenant_id, grant_row.role_id, grant_row.application_id)
             = (membership.tenant_id, membership.role_id, context.application_id)
        JOIN auth.permissions AS permission
            ON (permission.application_id, permission.id) = (grant_row.application_id, grant_row.permission_id)
        WHERE permission.code = p_code
    );
$function$;

CREATE FUNCTION auth.require_permission(p_code text)
RETURNS void LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
BEGIN
    IF auth.current_tenant_id() IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'MT008', MESSAGE = 'Invalid transaction context';
    END IF;
    IF NOT auth.has_permission(p_code) THEN
        RAISE EXCEPTION USING ERRCODE = 'MT005', MESSAGE = 'Permission denied';
    END IF;
END;
$function$;
