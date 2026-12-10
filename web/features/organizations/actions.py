from functools import partial

from web.actions import FormValues, Operation, ReadAction, WriteAction
from web.db import load_sql, require_record
from web.features.members.actions import list_members
from web.features.organizations.schemas import (
    OrganizationCreate, OrganizationInput, OrganizationMember, OrganizationMove,
    OrganizationPage, OrganizationRename, OrganizationStatus,
)
from web.features.tenants.actions import execute_tenant_operation, get_tenant

PAGE = "tenant.organizations"
CALLS = {
    name: load_sql(f"organizations/{name}")
    for name in ("list", "list_members", "create", "rename", "move", "toggle", "add_member", "remove_member")
}


def organization_page(connection, data: OrganizationPage):
    tenant = get_tenant(connection, data.code)
    tenant_id = tenant["id"]
    records = connection.execute(CALLS["list"], {"tenant_id": tenant_id}).fetchall()
    tree = {}
    for record in records:
        tree.setdefault(record["parent_id"], []).append(record)
    context = {"section": PAGE, "tenant": tenant, "tree": tree}
    if data.organization_id is not None:
        context["detail"] = require_record(records, "id", data.organization_id, "组织不存在")
        context["related"] = connection.execute(CALLS["list_members"], {
            "tenant_id": tenant_id, "organization_id": data.organization_id,
        }).fetchall()
    return context


def organization_options(tree):
    return [(row["id"], f'{row["name"]} · {row["code"]}') for siblings in tree.values() for row in siblings]


def prepare_organization(connection, context, fixed):
    options = organization_options(context["tree"])
    selected = context.get("detail")
    return FormValues(
        options={"organization_id": options, "parent_id": options},
        defaults={"name": selected["name"]} if selected else {},
    )


def prepare_move(connection, context, fixed):
    values = prepare_organization(connection, context, fixed)
    if organization_id := fixed.get("organization_id"):
        excluded = set()
        pending = [organization_id]
        while pending:
            current = pending.pop()
            if current not in excluded:
                excluded.add(current)
                pending.extend(row["id"] for row in context["tree"].get(current, ()))
        values.options["parent_id"] = [
            (key, label) for key, label in values.options["parent_id"] if key not in excluded
        ]
    return values


def prepare_member(connection, context, fixed, *, adding):
    values = prepare_organization(connection, context, fixed)
    rows = list_members(connection, context["tenant"]["id"])
    if adding and "user_id" not in fixed:
        assigned = {row["user_id"] for row in context.get("related", ())}
        rows = [row for row in rows if row["user_enabled"] and row["membership_active"]
                and row["user_id"] not in assigned]
    values.options["user_id"] = [
        (row["user_id"], f'{row["display_name"]} · {row["username"]}') for row in rows
    ]
    return values


READ_ACTIONS = {
    PAGE: ReadAction(
        OrganizationPage, organization_page, "pages/organizations/index.html",
        return_fields=("organization_id",),
    ),
}
WRITE_ACTIONS = {
    "org_create": WriteAction(
        OrganizationCreate, partial(execute_tenant_operation, CALLS["create"]), PAGE,
        Operation(PAGE, "创建组织", ("organization_code", "name", "parent_id"), prepare=prepare_organization),
    ),
    "org_rename": WriteAction(
        OrganizationRename, partial(execute_tenant_operation, CALLS["rename"]), PAGE,
        Operation(PAGE, "修改组织名称", ("organization_id", "name"), prepare=prepare_organization),
    ),
    "org_move": WriteAction(
        OrganizationMove, partial(execute_tenant_operation, CALLS["move"]), PAGE,
        Operation(PAGE, "移动组织", ("organization_id", "parent_id"), prepare=prepare_move),
    ),
    "org_toggle": WriteAction(
        OrganizationStatus, partial(execute_tenant_operation, CALLS["toggle"]), PAGE,
        Operation(PAGE, "启停组织", ("organization_id", "enabled"),
                  confirm=True, subject="组织", prepare=prepare_organization),
    ),
    "org_member_add": WriteAction(
        OrganizationMember, partial(execute_tenant_operation, CALLS["add_member"]), PAGE,
        Operation(PAGE, "添加组织成员", ("organization_id", "user_id"), prepare=partial(prepare_member, adding=True)),
    ),
    "org_member_remove": WriteAction(
        OrganizationMember, partial(execute_tenant_operation, CALLS["remove_member"]), PAGE,
        Operation(PAGE, "移除组织成员", ("organization_id", "user_id"),
                  confirm=True, prepare=partial(prepare_member, adding=False)),
    ),
}
