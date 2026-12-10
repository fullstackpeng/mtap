from web.actions import FormValues
from web.features.applications.actions import application_options, list_applications, list_bindings
from web.features.members.actions import list_members
from web.features.roles.queries import list_roles, query


def prepare_role(connection, context, fixed):
    rows = list_roles(connection, context["tenant"]["id"])
    selected = context.get("detail")
    return FormValues(
        options={"role_id": [(row["id"], row["code"]) for row in rows]},
        defaults={"role_code": selected["code"]} if selected else {},
    )


def prepare_assignment(connection, context, fixed, *, removing):
    tenant_id = context["tenant"]["id"]
    members = list_members(connection, tenant_id)
    if "role_id" in fixed and "user_id" not in fixed:
        assigned = {row["user_id"] for row in query(connection, "list_members",
                    tenant_id=tenant_id, role_id=fixed["role_id"])}
        if removing:
            members = [row for row in members if row["user_id"] in assigned]
        else:
            members = [row for row in members if row["user_id"] not in assigned
                       and row["membership_active"] and row["user_enabled"]]
    values = prepare_role(connection, context, fixed)
    values.options["user_id"] = [
        (row["user_id"], f'{row["display_name"]} · {row["username"]}') for row in members
    ]
    return values


def prepare_permission(connection, context, fixed, *, granting):
    applications = list_applications(connection)
    if granting:
        enabled_ids = {row["application_id"] for row in list_bindings(connection, context["tenant"]["id"])
                       if row["effective_enabled"]}
        applications = [row for row in applications if row["id"] in enabled_ids]
    permissions = query(connection, "permission_choices", application_ids=[row["id"] for row in applications])
    groups = {}
    for row in permissions:
        groups.setdefault(str(row["application_id"]), []).append((str(row["id"]), row["code"]))
    values = prepare_role(connection, context, fixed)
    if granting:
        applications = [row for row in applications if str(row["id"]) in groups]
        if not applications:
            values.context["grant_unavailable"] = "该租户暂无可授权的应用。请先在租户详情的「应用」中开通所需应用。"
    values.options["application_id"] = application_options(applications)
    values.options["permission_id"] = [(row["id"], row["code"]) for row in permissions]
    values.context["permission_groups"] = groups
    return values
