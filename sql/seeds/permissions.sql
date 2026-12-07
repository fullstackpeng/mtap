INSERT INTO auth.permissions (application_id, code)
SELECT id, 'platform.organization.read' FROM platform.applications WHERE code = 'platform'
ON CONFLICT (code) DO NOTHING;
