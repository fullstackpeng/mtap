CREATE OR REPLACE FUNCTION auth.issue_tenant_invitation(
    p_session text, p_tenant uuid, p_username text, p_token text, p_request uuid
)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
DECLARE
    actor text := coalesce(auth.web_tenant_access_actor(p_session, p_tenant),
        auth.web_tenant_permission_actor(p_session, p_tenant, 'platform.member.invite'));
    existing_user uuid;
BEGIN
    IF actor IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'MT008', MESSAGE = 'Invitation management is unavailable';
    END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended(p_tenant::text || ':' || p_username, 0));
    SELECT id INTO existing_user FROM auth.users WHERE username = p_username;
    IF EXISTS (SELECT FROM auth.tenant_users WHERE (tenant_id, user_id) = (p_tenant, existing_user)) THEN
        RAISE EXCEPTION USING ERRCODE = 'MT009', MESSAGE = 'Account already has a membership';
    END IF;
    PERFORM audit.set_web_request(actor, p_request);
    UPDATE auth.tenant_invitations SET revoked_at = statement_timestamp()
    WHERE (tenant_id, username) = (p_tenant, p_username)
      AND accepted_at IS NULL AND revoked_at IS NULL;
    INSERT INTO auth.tenant_invitations (tenant_id, username, existing_user_id, token_hash, issued_at, issued_by, expires_at)
    VALUES (p_tenant, p_username, existing_user, p_token, statement_timestamp(), actor,
            statement_timestamp() + interval '24 hours');
END;
$function$;

CREATE OR REPLACE FUNCTION auth.tenant_invitation_account(p_token text)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT credential.password_hash
    FROM auth.tenant_invitations AS invitation
    JOIN auth.users AS account ON account.id = invitation.existing_user_id AND account.enabled
    JOIN auth.web_member_credentials AS credential ON credential.user_id = account.id
    WHERE invitation.token_hash = p_token AND invitation.expires_at > statement_timestamp()
      AND invitation.accepted_at IS NULL AND invitation.revoked_at IS NULL
      AND account.username = invitation.username;
$function$;

CREATE OR REPLACE FUNCTION auth.accept_tenant_invitation(
    p_token text, p_existing_hash text, p_new_hash text, p_display_name text, p_request uuid
)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
DECLARE
    invitation auth.tenant_invitations;
    account_id uuid;
BEGIN
    SELECT candidate.* INTO invitation
    FROM auth.tenant_invitations AS candidate
    JOIN platform.tenants AS tenant ON tenant.id = candidate.tenant_id AND tenant.status = 'ACTIVE'
    JOIN platform.tenant_applications AS binding ON binding.tenant_id = tenant.id AND binding.enabled
    JOIN platform.applications AS app ON app.id = binding.application_id AND app.enabled AND app.code = 'platform'
    WHERE candidate.token_hash = p_token AND candidate.expires_at > statement_timestamp()
      AND candidate.accepted_at IS NULL AND candidate.revoked_at IS NULL
    FOR UPDATE OF candidate;
    IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = 'MT008', MESSAGE = 'Invitation is unavailable';
    END IF;
    PERFORM audit.set_web_request(invitation.username, p_request);
    IF invitation.existing_user_id IS NULL AND p_new_hash IS NOT NULL THEN
        INSERT INTO auth.users (username, display_name)
        VALUES (invitation.username, p_display_name)
        ON CONFLICT (username) DO NOTHING RETURNING id INTO account_id;
        IF account_id IS NOT NULL THEN
            PERFORM auth.set_web_member_password(account_id, p_new_hash);
        END IF;
    ELSIF p_existing_hash IS NOT NULL THEN
        SELECT account.id INTO account_id
        FROM auth.users AS account
        JOIN auth.web_member_credentials AS credential ON credential.user_id = account.id
        WHERE account.id = invitation.existing_user_id AND account.enabled
          AND account.username = invitation.username AND credential.password_hash = p_existing_hash
        FOR SHARE OF account, credential;
    END IF;
    IF account_id IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'MT008', MESSAGE = 'Invitation account could not be verified';
    END IF;

    INSERT INTO auth.tenant_users (tenant_id, user_id) VALUES (invitation.tenant_id, account_id)
    ON CONFLICT (tenant_id, user_id) DO NOTHING;
    IF NOT FOUND THEN
        RAISE EXCEPTION USING ERRCODE = 'MT009', MESSAGE = 'Account already has a membership';
    END IF;
    UPDATE auth.tenant_invitations SET accepted_at = statement_timestamp() WHERE id = invitation.id;
    RETURN invitation.tenant_id;
END;
$function$;

REVOKE ALL ON FUNCTION auth.issue_tenant_invitation(text, uuid, text, text, uuid),
    auth.tenant_invitation_account(text), auth.accept_tenant_invitation(text, text, text, text, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION auth.issue_tenant_invitation(text, uuid, text, text, uuid),
    auth.tenant_invitation_account(text), auth.accept_tenant_invitation(text, text, text, text, uuid) TO mtap_admin;

CREATE OR REPLACE FUNCTION auth.revoke_tenant_invitation(p_session text, p_tenant uuid, p_id uuid, p_request uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog
AS $function$
DECLARE
    actor text := coalesce(auth.web_tenant_access_actor(p_session, p_tenant),
        auth.web_tenant_permission_actor(p_session, p_tenant, 'platform.member.invite'));
BEGIN
    IF actor IS NULL THEN
        RAISE EXCEPTION USING ERRCODE = 'MT008', MESSAGE = 'Invitation management is unavailable';
    END IF;
    PERFORM audit.set_web_request(actor, p_request);
    UPDATE auth.tenant_invitations SET revoked_at = statement_timestamp()
    WHERE (id, tenant_id) = (p_id, p_tenant)
      AND accepted_at IS NULL AND revoked_at IS NULL AND expires_at > statement_timestamp();
END;
$function$;

CREATE OR REPLACE FUNCTION auth.preview_tenant_invitation(p_token text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog
AS $function$
    SELECT jsonb_build_object('tenant', tenant.name, 'username', invitation.username,
        'existing', invitation.existing_user_id IS NOT NULL, 'expires_at', invitation.expires_at)
    FROM auth.tenant_invitations AS invitation
    JOIN platform.tenants AS tenant ON tenant.id = invitation.tenant_id AND tenant.status = 'ACTIVE'
    JOIN platform.tenant_applications AS binding ON binding.tenant_id = tenant.id AND binding.enabled
    JOIN platform.applications AS app ON app.id = binding.application_id AND app.enabled AND app.code = 'platform'
    WHERE invitation.token_hash = p_token AND invitation.expires_at > statement_timestamp()
      AND invitation.accepted_at IS NULL AND invitation.revoked_at IS NULL;
$function$;

REVOKE ALL ON FUNCTION auth.revoke_tenant_invitation(text, uuid, uuid, uuid),
    auth.preview_tenant_invitation(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION auth.revoke_tenant_invitation(text, uuid, uuid, uuid),
    auth.preview_tenant_invitation(text) TO mtap_admin;
