CREATE DOMAIN common.row_version AS bigint
    CHECK (VALUE >= 1);

CREATE FUNCTION common.touch_updated_at()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog
AS $function$
BEGIN
    NEW.updated_at := pg_catalog.statement_timestamp();
    RETURN NEW;
END;
$function$;
