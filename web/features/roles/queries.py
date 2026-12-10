from web.db import load_sql

CALLS = {
    name: load_sql(f"roles/{name}")
    for name in (
        "search", "list", "list_role_permissions", "list_application_permissions",
        "permission_choices", "list_members", "search_application_permissions",
        "create", "rename", "delete", "assign", "unassign",
        "register_permission", "grant_permission", "revoke_permission",
    )
}


def query(connection, name, **params):
    return connection.execute(CALLS[name], params).fetchall()


def list_roles(connection, tenant_id):
    return query(connection, "list", tenant_id=tenant_id)


def list_role_permissions(connection, tenant_id, role_id):
    return query(connection, "list_role_permissions", tenant_id=tenant_id, role_id=role_id)
