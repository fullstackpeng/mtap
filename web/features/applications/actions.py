from web.actions import FormValues, Operation, ReadAction, WriteAction
from web.db import execute_operation, fetch_all_pages, load_sql
from web.features.applications.schemas import (
    ApplicationCreate, ApplicationRename, ApplicationStatus, TenantApplicationInput,
)
from web.features.tenants.actions import get_tenant
from web.features.tenants.schemas import TenantSearchInput
from web.pagination import pagination_context
from web.schemas import EnabledListInput

CALLS = {
    name: load_sql(f"applications/{name}")
    for name in ("search", "list_all", "list_bindings", "search_bindings",
                 "register", "rename", "toggle", "open_for_tenant", "close_for_tenant")
}


def list_applications(connection, *, enabled=None):
    return fetch_all_pages(connection, CALLS["list_all"], enabled=enabled)


def list_bindings(connection, tenant_id):
    return connection.execute(CALLS["list_bindings"], {"id": tenant_id}).fetchall()


def catalog(connection, data: EnabledListInput):
    page = connection.execute(CALLS["search"], {
        "q": data.q, "enabled": data.enabled_filter, "page": data.page, "page_size": int(data.page_size),
    }).fetchone()
    return {"applications": page["items"], **pagination_context(page, data)}


def tenant_applications(connection, data: TenantSearchInput):
    tenant = get_tenant(connection, data.code)
    page = connection.execute(CALLS["search_bindings"], {
        "tenant_id": tenant["id"], "q": data.q, "page": data.page, "page_size": int(data.page_size),
    }).fetchone()
    return {"tenant": tenant, "bindings": page["items"], **pagination_context(page, data)}


def register(connection, data: ApplicationCreate):
    execute_operation(connection, CALLS["register"], data.model_dump())
    return {}


def rename(connection, data: ApplicationRename):
    execute_operation(connection, CALLS["rename"], data.model_dump())
    return {}


def toggle(connection, data: ApplicationStatus):
    execute_operation(connection, CALLS["toggle"], data.model_dump())
    return {}


def open_for_tenant(connection, data: TenantApplicationInput):
    tenant = get_tenant(connection, data.code)
    execute_operation(connection, CALLS["open_for_tenant"], {
        "tenant_id": tenant["id"], "application_id": data.application_id,
    })
    return {"code": data.code}


def close_for_tenant(connection, data: TenantApplicationInput):
    tenant = get_tenant(connection, data.code)
    execute_operation(connection, CALLS["close_for_tenant"], {
        "tenant_id": tenant["id"], "application_id": data.application_id,
    })
    return {"code": data.code}


def application_options(rows):
    return [(row["id"], f'{row["name"]} · {row["code"]}') for row in rows]


def prepare_application(connection, context, fixed):
    rows = list_applications(connection)
    selected = next((row for row in rows if row["id"] == fixed.get("application_id")), None)
    return FormValues(
        options={"application_id": application_options(rows)},
        defaults={"name": selected["name"]} if selected else {},
    )


def prepare_open(connection, context, fixed):
    rows = list_applications(connection, enabled=True)
    if "application_id" not in fixed:
        enabled_ids = {row["application_id"] for row in list_bindings(connection, context["tenant"]["id"])
                       if row["tenant_enabled"]}
        rows = [row for row in rows if row["id"] not in enabled_ids]
    return FormValues(options={"application_id": application_options(rows)})


READ_ACTIONS = {
    "application.list": ReadAction(
        EnabledListInput, catalog, "pages/applications/list.html",
        return_fields=("q", "enabled", "page", "page_size"),
    ),
    "tenant.applications": ReadAction(
        TenantSearchInput, tenant_applications, "pages/applications/tenant_list.html",
        return_fields=("q", "page", "page_size"),
    ),
}
WRITE_ACTIONS = {
    "app_register": WriteAction(ApplicationCreate, register, "application.list",
                                Operation("application.list", "注册应用", ("app_code", "name"))),
    "app_rename": WriteAction(ApplicationRename, rename, "application.list",
                              Operation("application.list", "修改应用名称", ("application_id", "name"),
                                        prepare=prepare_application)),
    "app_toggle": WriteAction(ApplicationStatus, toggle, "application.list",
                              Operation("application.list", "全局启停应用", ("application_id", "enabled"),
                                        confirm=True, subject="应用", prepare=prepare_application)),
    "app_open": WriteAction(TenantApplicationInput, open_for_tenant, "tenant.applications",
                            Operation("tenant.applications", "开通应用", ("application_id",), prepare=prepare_open)),
    "app_close": WriteAction(TenantApplicationInput, close_for_tenant, "tenant.applications",
                             Operation("tenant.applications", "关闭应用", ("application_id",),
                                       confirm=True, prepare=prepare_application)),
}
