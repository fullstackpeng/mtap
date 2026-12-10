INSERT INTO auth.permissions (application_id, code)
SELECT app.id, permission.code
FROM platform.applications AS app
CROSS JOIN (VALUES ('platform.organization.read'), ('platform.access.manage'),
                   ('platform.member.invite')) AS permission(code)
WHERE app.code = 'platform'
ON CONFLICT (code) DO NOTHING;

INSERT INTO auth.permissions (application_id, code)
SELECT app.id, permission.code
FROM platform.applications AS app
CROSS JOIN (VALUES ('iot.device.read'), ('iot.device.manage'), ('iot.telemetry.read')) AS permission(code)
WHERE app.code = 'iot'
ON CONFLICT (code) DO NOTHING;
