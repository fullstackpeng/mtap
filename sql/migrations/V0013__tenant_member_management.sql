ALTER TABLE auth.roles
    ADD COLUMN display_name text,
    ADD COLUMN description text;

ALTER TABLE auth.tenant_invitations
    ADD COLUMN id uuid NOT NULL DEFAULT gen_random_uuid(),
    ADD COLUMN issued_at timestamptz,
    ADD COLUMN issued_by text,
    ADD COLUMN accepted_at timestamptz,
    ADD COLUMN revoked_at timestamptz,
    DROP CONSTRAINT tenant_invitations_pkey,
    ADD PRIMARY KEY (id);

CREATE UNIQUE INDEX tenant_invitations_pending
    ON auth.tenant_invitations (tenant_id, username)
    WHERE accepted_at IS NULL AND revoked_at IS NULL;

CREATE INDEX tenant_invitations_tenant ON auth.tenant_invitations (tenant_id, expires_at DESC);

DROP TRIGGER audit_row_change ON auth.tenant_invitations;
CREATE TRIGGER audit_row_change AFTER INSERT OR UPDATE OR DELETE ON auth.tenant_invitations
FOR EACH ROW EXECUTE FUNCTION audit.capture_row_change(
    'id,tenant_id,username', 'tenant_id,username,issued_at,issued_by,expires_at,accepted_at,revoked_at'
);
