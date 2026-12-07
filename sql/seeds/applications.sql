INSERT INTO platform.applications (code, name)
VALUES ('platform', 'MTAP Platform Core')
ON CONFLICT (code) DO NOTHING;
