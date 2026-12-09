CREATE OR REPLACE FUNCTION platform.search_web_applications(
    p_search text, p_enabled boolean, p_page integer, p_page_size integer
)
RETURNS TABLE (total bigint, page_number bigint, page_count bigint, items jsonb)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    WITH filtered AS (
        SELECT id, code, name, enabled FROM platform.applications
        WHERE (p_enabled IS NULL OR enabled = p_enabled)
          AND (coalesce(p_search, '') = '' OR strpos(lower(code), lower(p_search)) > 0
                                         OR strpos(lower(name), lower(p_search)) > 0)
    ), bounds AS (
        SELECT count(*) AS total, greatest((count(*) + p_page_size - 1) / p_page_size, 1) AS page_count
        FROM filtered
    ), paging AS (
        SELECT bounds.*, least(greatest(p_page, 1), page_count) AS page_number FROM bounds
    ), selected AS (
        SELECT * FROM filtered ORDER BY code LIMIT p_page_size
        OFFSET (SELECT (page_number - 1) * p_page_size FROM paging)
    )
    SELECT paging.total, paging.page_number, paging.page_count,
           coalesce((SELECT jsonb_agg(to_jsonb(selected) ORDER BY selected.code) FROM selected), '[]'::jsonb)
    FROM paging;
$function$;

CREATE OR REPLACE FUNCTION auth.search_web_users(
    p_search text, p_enabled boolean, p_page integer, p_page_size integer
)
RETURNS TABLE (total bigint, page_number bigint, page_count bigint, items jsonb)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    WITH filtered AS (
        SELECT id, username, display_name, enabled FROM auth.users
        WHERE (p_enabled IS NULL OR enabled = p_enabled)
          AND (coalesce(p_search, '') = '' OR strpos(lower(username), lower(p_search)) > 0
                                         OR strpos(lower(display_name), lower(p_search)) > 0)
    ), bounds AS (
        SELECT count(*) AS total, greatest((count(*) + p_page_size - 1) / p_page_size, 1) AS page_count
        FROM filtered
    ), paging AS (
        SELECT bounds.*, least(greatest(p_page, 1), page_count) AS page_number FROM bounds
    ), selected AS (
        SELECT * FROM filtered ORDER BY username LIMIT p_page_size
        OFFSET (SELECT (page_number - 1) * p_page_size FROM paging)
    )
    SELECT paging.total, paging.page_number, paging.page_count,
           coalesce((SELECT jsonb_agg(to_jsonb(selected) ORDER BY selected.username) FROM selected), '[]'::jsonb)
    FROM paging;
$function$;

CREATE OR REPLACE FUNCTION audit.search_web_operations(
    p_tenant_id uuid, p_database_login name, p_request_id uuid, p_user_id uuid,
    p_page integer, p_page_size integer
)
RETURNS TABLE (total bigint, page_number bigint, page_count bigint)
LANGUAGE sql STABLE SET search_path = pg_catalog
AS $function$
    WITH counted AS (
        SELECT count(*) AS total FROM audit.operation_logs AS operation
        WHERE (p_tenant_id IS NULL OR operation.tenant_id = p_tenant_id)
          AND (p_database_login IS NULL OR operation.database_login = p_database_login)
          AND (p_request_id IS NULL OR operation.request_id = p_request_id)
          AND (p_user_id IS NULL OR operation.user_id = p_user_id)
    ), bounds AS (
        SELECT total, greatest((total + p_page_size - 1) / p_page_size, 1) AS page_count FROM counted
    )
    SELECT total, least(greatest(p_page, 1), page_count), page_count FROM bounds;
$function$;

REVOKE EXECUTE ON FUNCTION platform.search_web_applications(text, boolean, integer, integer),
    auth.search_web_users(text, boolean, integer, integer),
    audit.search_web_operations(uuid, name, uuid, uuid, integer, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.search_web_applications(text, boolean, integer, integer),
    auth.search_web_users(text, boolean, integer, integer) TO mtap_admin;
GRANT EXECUTE ON FUNCTION audit.search_web_operations(uuid, name, uuid, uuid, integer, integer) TO mtap_auditor;
CREATE OR REPLACE FUNCTION platform.search_web_related(
    p_section text, p_tenant uuid, p_application uuid, p_search text,
    p_active_only boolean, p_page integer, p_page_size integer, p_bootstrap text
)
RETURNS TABLE (total bigint, page_number bigint, page_count bigint, items jsonb)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    WITH all_rows AS (
        SELECT row.code AS sort_key, row.name || ' ' || row.code AS searchable, to_jsonb(row) AS item
        FROM platform.list_tenant_applications(p_tenant) AS row WHERE p_section = 'tenant.applications'
        UNION ALL
        SELECT row.username, row.username || ' ' || row.display_name, to_jsonb(row)
        FROM auth.list_tenant_users(p_tenant, p_active_only) AS row WHERE p_section = 'tenant.members'
        UNION ALL
        SELECT row.code, row.code, to_jsonb(row)
        FROM auth.list_roles(p_tenant) AS row WHERE p_section = 'tenant.roles'
        UNION ALL
        SELECT row.key, row.key || ' ' || row.description, to_jsonb(row)
        FROM platform.list_configs(p_tenant, p_application) AS row
        WHERE p_section IN ('tenant.config', 'config.system')
        UNION ALL
        SELECT row.code, row.code, to_jsonb(row)
        FROM auth.list_permissions(p_application) AS row WHERE p_section = 'application.permissions'
        UNION ALL
        SELECT row.username, row.username, to_jsonb(row)
        FROM auth.list_web_admins() AS row WHERE p_section = 'admin.list'
        UNION ALL
        SELECT p_bootstrap, p_bootstrap, jsonb_build_object('username', p_bootstrap, 'enabled', true, 'bootstrap', true)
        WHERE p_section = 'admin.list' AND nullif(p_bootstrap, '') IS NOT NULL
    ), filtered AS (
        SELECT * FROM all_rows WHERE coalesce(p_search, '') = '' OR strpos(lower(searchable), lower(p_search)) > 0
    ), bounds AS (
        SELECT count(*) AS total, greatest((count(*) + p_page_size - 1) / p_page_size, 1) AS page_count
        FROM filtered
    ), paging AS (
        SELECT bounds.*, least(greatest(p_page, 1), page_count) AS page_number FROM bounds
    ), selected AS (
        SELECT * FROM filtered ORDER BY sort_key LIMIT p_page_size
        OFFSET (SELECT (page_number - 1) * p_page_size FROM paging)
    )
    SELECT paging.total, paging.page_number, paging.page_count,
           coalesce((SELECT jsonb_agg(selected.item ORDER BY selected.sort_key) FROM selected), '[]'::jsonb)
    FROM paging;
$function$;

REVOKE EXECUTE ON FUNCTION platform.search_web_related(text, uuid, uuid, text, boolean, integer, integer, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.search_web_related(text, uuid, uuid, text, boolean, integer, integer, text) TO mtap_admin;
