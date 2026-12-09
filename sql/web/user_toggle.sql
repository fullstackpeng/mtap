SELECT * FROM auth.set_user_enabled(%(user_id)s, %(enabled)s) WHERE id IS NOT NULL;
