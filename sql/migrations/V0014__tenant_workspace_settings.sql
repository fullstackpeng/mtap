ALTER TABLE platform.tenants
    ADD COLUMN time_zone text NOT NULL DEFAULT 'UTC',
    ADD COLUMN contact text;

ALTER TABLE auth.web_member_sessions ADD COLUMN created_at timestamptz;
ALTER TABLE auth.web_member_sessions ALTER COLUMN created_at SET DEFAULT statement_timestamp();

DROP TRIGGER audit_row_change ON platform.tenants;
CREATE TRIGGER audit_row_change AFTER INSERT OR UPDATE OR DELETE ON platform.tenants
FOR EACH ROW EXECUTE FUNCTION audit.capture_row_change('id', 'id,code,name,status,time_zone');
