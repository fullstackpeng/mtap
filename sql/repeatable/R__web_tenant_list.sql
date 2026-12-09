CREATE OR REPLACE FUNCTION platform.search_web_tenants(
    p_search text, p_status text, p_page integer, p_page_size integer
)
RETURNS TABLE (total bigint, page_number bigint, page_count bigint, items jsonb)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    WITH parameters AS (
        SELECT nullif(lower(btrim(p_search)), '') AS term,
               nullif(p_status, '') AS status,
               greatest(coalesce(p_page, 1), 1)::bigint AS requested_page,
               CASE WHEN p_page_size IN (5, 10, 20, 50, 100) THEN p_page_size ELSE 20 END AS page_size
    ), filtered AS (
        SELECT tenant.code, tenant.name, tenant.status
        FROM platform.tenants AS tenant
        CROSS JOIN parameters AS params
        WHERE (params.status IS NULL OR tenant.status = params.status)
          AND (params.term IS NULL OR strpos(lower(tenant.code), params.term) > 0
                                   OR strpos(lower(tenant.name), params.term) > 0)
    ), totals AS (
        SELECT count(*) AS total FROM filtered
    ), bounds AS (
        SELECT totals.total, params.page_size, params.requested_page,
               greatest((totals.total + params.page_size - 1) / params.page_size, 1) AS page_count
        FROM totals CROSS JOIN parameters AS params
    ), paging AS (
        SELECT bounds.*, least(requested_page, page_count) AS page_number FROM bounds
    ), selected AS (
        SELECT * FROM filtered ORDER BY code
        LIMIT (SELECT page_size FROM paging)
        OFFSET (SELECT (page_number - 1) * page_size FROM paging)
    )
    SELECT paging.total, paging.page_number, paging.page_count,
           coalesce((SELECT jsonb_agg(to_jsonb(selected) ORDER BY selected.code) FROM selected), '[]'::jsonb)
    FROM paging;
$function$;

REVOKE EXECUTE ON FUNCTION platform.search_web_tenants(text, text, integer, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.search_web_tenants(text, text, integer, integer) TO mtap_admin;
