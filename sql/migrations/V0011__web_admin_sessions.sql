CREATE TABLE auth.web_admin_sessions (
    token_hash text PRIMARY KEY CHECK (token_hash ~ '^[0-9a-f]{64}$'),
    username text NOT NULL,
    bootstrap_marker text CHECK (bootstrap_marker IS NULL OR bootstrap_marker ~ '^[0-9a-f]{64}$'),
    expires_at timestamptz NOT NULL
);

CREATE INDEX web_admin_sessions_user_idx ON auth.web_admin_sessions(username)
WHERE bootstrap_marker IS NULL;
CREATE INDEX web_admin_sessions_expiry_idx ON auth.web_admin_sessions(expires_at);

CREATE FUNCTION auth.start_web_admin_session(
    p_username text, p_token_hash text, p_password_hash text, p_bootstrap_marker text
)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
BEGIN
    IF p_bootstrap_marker IS NULL THEN
        PERFORM FROM auth.web_admins AS account
        WHERE account.username = p_username AND account.enabled AND account.password_hash = p_password_hash
        FOR SHARE;
        IF NOT FOUND THEN
            RETURN false;
        END IF;
    END IF;
    DELETE FROM auth.web_admin_sessions WHERE expires_at <= statement_timestamp();
    INSERT INTO auth.web_admin_sessions (token_hash, username, bootstrap_marker, expires_at)
    VALUES (p_token_hash, p_username, p_bootstrap_marker, statement_timestamp() + interval '8 hours');
    RETURN true;
END;
$function$;

CREATE FUNCTION auth.get_web_admin_session(p_token_hash text)
RETURNS TABLE (username text, bootstrap_marker text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT session_row.username, session_row.bootstrap_marker
    FROM auth.web_admin_sessions AS session_row
    WHERE session_row.token_hash = p_token_hash AND session_row.expires_at > statement_timestamp()
      AND (session_row.bootstrap_marker IS NOT NULL OR EXISTS (
          SELECT FROM auth.web_admins AS account WHERE account.username = session_row.username AND account.enabled
      ));
$function$;

CREATE FUNCTION auth.end_web_admin_session(p_token_hash text)
RETURNS void LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    DELETE FROM auth.web_admin_sessions WHERE token_hash = p_token_hash;
$function$;

CREATE FUNCTION auth.revoke_web_admin_sessions()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
BEGIN
    DELETE FROM auth.web_admin_sessions WHERE username = OLD.username AND bootstrap_marker IS NULL;
    RETURN NULL;
END;
$function$;

CREATE TRIGGER web_admin_credentials_changed
AFTER UPDATE OF password_hash, enabled ON auth.web_admins
FOR EACH ROW WHEN (OLD.password_hash IS DISTINCT FROM NEW.password_hash OR (OLD.enabled AND NOT NEW.enabled))
EXECUTE FUNCTION auth.revoke_web_admin_sessions();

CREATE TRIGGER web_admin_removed
AFTER DELETE ON auth.web_admins FOR EACH ROW
EXECUTE FUNCTION auth.revoke_web_admin_sessions();

REVOKE EXECUTE ON FUNCTION auth.start_web_admin_session(text, text, text, text),
    auth.get_web_admin_session(text), auth.end_web_admin_session(text),
    auth.revoke_web_admin_sessions()
FROM PUBLIC;
GRANT EXECUTE ON FUNCTION auth.start_web_admin_session(text, text, text, text),
    auth.get_web_admin_session(text), auth.end_web_admin_session(text)
TO mtap_admin;
