SELECT permission.id, permission.code, permission.application_id
FROM unnest(%(application_ids)s::uuid[]) AS application(id)
CROSS JOIN LATERAL auth.list_permissions(application.id) AS permission
ORDER BY permission.application_id, permission.code;
