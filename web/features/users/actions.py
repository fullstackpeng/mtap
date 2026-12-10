from web.actions import FormValues, Operation, ReadAction, WriteAction
from web.auth.identity import hash_password
from web.db import execute_operation, fetch_all_pages, load_sql
from web.features.users.schemas import MemberCredential, UserCreate, UserRename, UserStatus
from web.pagination import pagination_context
from web.schemas import EnabledListInput

CALLS = {
    name: load_sql(f"users/{name}")
    for name in ("search", "list_all", "create", "rename", "toggle", "set_portal_password")
}


def list_users(connection):
    return fetch_all_pages(connection, CALLS["list_all"], enabled=None)


def user_options(rows):
    return [(row["id"], f'{row["display_name"]} · {row["username"]}') for row in rows]


def user_list(connection, data: EnabledListInput):
    page = connection.execute(CALLS["search"], {
        "q": data.q, "enabled": data.enabled_filter, "page": data.page, "page_size": int(data.page_size),
    }).fetchone()
    return {"section": "user.list", "records": page["items"], **pagination_context(page, data)}


def create_user(connection, data: UserCreate):
    execute_operation(connection, CALLS["create"], data.model_dump())
    return {}


def rename_user(connection, data: UserRename):
    execute_operation(connection, CALLS["rename"], data.model_dump())
    return {}


def toggle_user(connection, data: UserStatus):
    execute_operation(connection, CALLS["toggle"], data.model_dump())
    return {}


def set_portal_password(connection, data: MemberCredential):
    execute_operation(connection, CALLS["set_portal_password"], {
        "user_id": data.user_id, "password_hash": hash_password(data.password),
    })
    return {}


def prepare_user(connection, context, fixed):
    rows = list_users(connection)
    selected = next((row for row in rows if row["id"] == fixed.get("user_id")), None)
    return FormValues(
        options={"user_id": user_options(rows)},
        defaults={"display_name": selected["display_name"]} if selected else {},
    )


READ_ACTIONS = {
    "user.list": ReadAction(
        EnabledListInput, user_list, "pages/users/list.html",
        return_fields=("q", "enabled", "page", "page_size"),
    ),
}
WRITE_ACTIONS = {
    "user_create": WriteAction(UserCreate, create_user, "user.list",
                               Operation("user.list", "创建用户", ("username", "display_name"))),
    "user_rename": WriteAction(UserRename, rename_user, "user.list",
                               Operation("user.list", "修改显示名称", ("user_id", "display_name"),
                                         prepare=prepare_user)),
    "user_toggle": WriteAction(UserStatus, toggle_user, "user.list",
                               Operation("user.list", "启停用户", ("user_id", "enabled"),
                                         confirm=True, subject="用户", prepare=prepare_user)),
    "member.password": WriteAction(MemberCredential, set_portal_password, "user.list",
                                   Operation("user.list", "设置租户登录密码", ("user_id", "password"),
                                             prepare=prepare_user)),
}
