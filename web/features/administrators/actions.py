import os

from fastapi import HTTPException

from web.actions import FormValues, Operation, ReadAction, WriteAction
from web.auth.identity import hash_password
from web.db import execute_operation, load_sql
from web.features.administrators.schemas import AdminCredential, AdminStatus
from web.pagination import pagination_context
from web.schemas import SearchInput

PAGE = "admin.list"
CALLS = {name: load_sql(f"administrators/{name}") for name in ("search", "list", "create", "reset_password", "toggle")}


def administrators(connection, data: SearchInput):
    page = connection.execute(CALLS["search"], {
        "section": PAGE, "tenant_id": None, "application_id": None, "q": data.q,
        "active_only": False, "page": data.page, "page_size": int(data.page_size),
        "bootstrap": os.environ.get("MTAP_WEB_ADMIN_USER"),
    }).fetchone()
    return {"section": PAGE, "records": page["items"], **pagination_context(page, data)}


def require_managed_account(username):
    if username == os.environ.get("MTAP_WEB_ADMIN_USER"):
        raise HTTPException(409, "此管理员通过本地环境配置管理")


def create_administrator(connection, data: AdminCredential):
    require_managed_account(data.username)
    execute_operation(connection, CALLS["create"], {
        "username": data.username, "password_hash": hash_password(data.password),
    })
    return {}


def reset_password(connection, data: AdminCredential):
    require_managed_account(data.username)
    result = connection.execute(CALLS["reset_password"], {
        "username": data.username, "password_hash": hash_password(data.password),
    }).fetchone()
    if not result["updated"]:
        raise HTTPException(404, "管理员不存在")
    return {}


def toggle_administrator(connection, data: AdminStatus):
    require_managed_account(data.username)
    result = connection.execute(CALLS["toggle"], data.model_dump()).fetchone()
    if not result["updated"]:
        raise HTTPException(404, "管理员不存在")
    return {}


def prepare_account(connection, context, fixed):
    rows = connection.execute(CALLS["list"]).fetchall()
    return FormValues(options={"username": [(row["username"], row["username"]) for row in rows]})


def resets_current_password(data: AdminCredential, username: str) -> bool:
    return data.username == username


READ_ACTIONS = {
    PAGE: ReadAction(SearchInput, administrators, "pages/administrators/list.html",
                     return_fields=("q", "page", "page_size")),
}
WRITE_ACTIONS = {
    "admin.create": WriteAction(
        AdminCredential, create_administrator, PAGE,
        Operation(PAGE, "新增管理员", ("username", "password")),
    ),
    "admin.reset": WriteAction(
        AdminCredential, reset_password, PAGE,
        Operation(PAGE, "修改管理员密码", ("username", "password"), prepare=prepare_account),
        reauthenticate=resets_current_password,
    ),
    "admin.status": WriteAction(
        AdminStatus, toggle_administrator, PAGE,
        Operation(PAGE, "启停管理员", ("username", "enabled"),
                  confirm=True, subject="管理员", prepare=prepare_account),
    ),
}
