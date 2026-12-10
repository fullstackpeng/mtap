INSERT INTO platform.applications (code, name)
VALUES ('platform', 'MTAP Platform Core'), ('iot', '设备监控')
ON CONFLICT (code) DO NOTHING;
