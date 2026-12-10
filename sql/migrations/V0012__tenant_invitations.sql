CREATE TABLE auth.tenant_invitations (
    tenant_id uuid NOT NULL REFERENCES platform.tenants(id),
    username text NOT NULL,
    existing_user_id uuid REFERENCES auth.users(id),
    token_hash text NOT NULL UNIQUE,
    expires_at timestamptz NOT NULL,
    PRIMARY KEY (tenant_id, username)
);

CREATE TRIGGER audit_row_change AFTER INSERT OR UPDATE OR DELETE ON auth.tenant_invitations
FOR EACH ROW EXECUTE FUNCTION audit.capture_row_change('tenant_id,username', 'tenant_id,username,expires_at');
