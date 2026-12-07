INSERT INTO platform.system_configs (
    key, value, default_value, description, allow_tenant_override, allow_application_override
)
VALUES ('platform.locale', '"en"'::jsonb, '"en"'::jsonb, 'Platform locale preference', true, true)
ON CONFLICT (key) DO NOTHING;
