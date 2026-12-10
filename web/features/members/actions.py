from web.actions import FormValues, Operation, ReadAction, WriteAction
from web.db import execute_operation, load_sql, require_record
from web.features.members.schemas import MemberListInput, MembershipInput
from web.features.tenants.actions import get_tenant
from web.features.users.actions import list_users, user_options
from web.pagination import pagination_context

CALLS = {
    name: load_sql(f"members/{name}")
    for name in ("search", "list_all", "list_roles", "add", "remove")
}


def list_members(connection, tenant_id, *, active_only=False):
    return connection.execute(CALLS["list_all"], {
        "tenant_id": tenant_id, "active_only": active_only,
    }).fetchall()


def member_list(connection, data: MemberListInput):
    tenant = get_tenant(connection, data.code)
    tenant_id = tenant["id"]
    page = connection.execute(CALLS["search"], {
        "tenant_id": tenant_id, "q": data.q, "active_only": data.active_only,
        "page": data.page, "page_size": int(data.page_size),
    }).fetchone()
    context = {"section": "tenant.members", "tenant": tenant, "records": page["items"],
               **pagination_context(page, data)}
    if data.user_id is not None:
        members = list_members(connection, tenant_id)
        context["detail"] = require_record(members, "user_id", data.user_id, "成员不存在")
        context["related"] = connection.execute(CALLS["list_roles"], {
            "tenant_id": tenant_id, "user_id": data.user_id,
        }).fetchall()
    return context


def add_member(connection, data: MembershipInput):
    tenant = get_tenant(connection, data.code)
    execute_operation(connection, CALLS["add"], {"tenant_id": tenant["id"], "user_id": data.user_id})
    return {"code": data.code}


def remove_member(connection, data: MembershipInput):
    tenant = get_tenant(connection, data.code)
    execute_operation(connection, CALLS["remove"], {"tenant_id": tenant["id"], "user_id": data.user_id})
    return {"code": data.code}


def prepare_add_member(connection, context, fixed):
    rows = list_users(connection)
    if "user_id" not in fixed:
        active_ids = {row["user_id"] for row in list_members(connection, context["tenant"]["id"], active_only=True)}
        rows = [row for row in rows if row["id"] not in active_ids]
    return FormValues(options={"user_id": user_options(rows)})


def prepare_remove_member(connection, context, fixed):
    rows = list_members(connection, context["tenant"]["id"])
    return FormValues(options={"user_id": [
        (row["user_id"], f'{row["display_name"]} · {row["username"]}') for row in rows
    ]})


READ_ACTIONS = {
    "tenant.members": ReadAction(
        MemberListInput, member_list, "pages/members/list.html",
        return_fields=("q", "page", "page_size", "active_only"),
    ),
}
WRITE_ACTIONS = {
    "member_add": WriteAction(MembershipInput, add_member, "tenant.members",
                              Operation("tenant.members", "添加成员", ("user_id",), prepare=prepare_add_member)),
    "member_remove": WriteAction(MembershipInput, remove_member, "tenant.members",
                                 Operation("tenant.members", "移除成员", ("user_id",), confirm=True,
                                           prepare=prepare_remove_member)),
}
