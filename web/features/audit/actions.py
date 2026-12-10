from fastapi import HTTPException

from web.actions import DetailAction, DetailResult, ReadAction
from web.db import load_sql, open_connection
from web.features.audit.schemas import AuditDetailInput, AuditListInput
from web.features.tenants.actions import tenant_options
from web.features.users.actions import list_users, user_options
from web.pagination import pagination_context

PAGE = "audit.list"
CALLS = {name: load_sql(f"audit/{name}") for name in ("count", "list", "detail", "logins", "mark_request")}


def mark_request(connection, username, request_id):
    connection.execute(CALLS["mark_request"], {"actor": username, "request_id": request_id})


def filter_options():
    with open_connection() as connection:
        return {
            "tenant_id": tenant_options(connection),
            "user_id": user_options(list_users(connection)),
        }


def audit_list(connection, data: AuditListInput):
    params = data.model_dump(exclude={"page", "page_size"})
    params["database_login"] = params["database_login"] or None
    size = int(data.page_size)
    page = connection.execute(CALLS["count"], {**params, "page": data.page, "page_size": size}).fetchone()
    records = connection.execute(CALLS["list"], {
        **params, "limit": size, "offset": (page["page_number"] - 1) * size,
    }).fetchall()
    logins = connection.execute(CALLS["logins"]).fetchall()
    return {"section": PAGE, "records": records, "audit_logins": [row["login"] for row in logins],
            "audit_choices": filter_options(), **pagination_context(page, data)}


def audit_detail(connection, data: AuditDetailInput):
    if data.operation_id is None:
        raise HTTPException(422, "请选择审计记录")
    change = connection.execute(CALLS["detail"], {"operation_id": data.operation_id}).fetchone()
    return DetailResult(PAGE, data.model_dump(exclude_none=True, exclude={"operation_id"}), {
        "detail_title": "变更快照", "detail_rows": [], "change": change,
    })


READ_ACTIONS = {
    PAGE: ReadAction(AuditListInput, audit_list, "pages/audit/list.html", audit=True),
}
WRITE_ACTIONS = {}
DETAIL_ACTIONS = {"audit": DetailAction(AuditDetailInput, audit_detail, audit=True)}
