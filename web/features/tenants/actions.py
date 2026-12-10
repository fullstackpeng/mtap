from fastapi import HTTPException

from web.actions import FormValues, Operation, ReadAction, WriteAction
from web.db import execute_operation, fetch_all_pages, load_sql
from web.features.tenants.schemas import TenantInput, TenantListInput, TenantNameInput
from web.pagination import pagination_context

STATUSES = {"PENDING": "待激活", "ACTIVE": "运行中", "SUSPENDED": "已暂停", "ARCHIVED": "已归档"}
STATUS_COLORS = {
    "PENDING": "text-blue-700",
    "ACTIVE": "text-emerald-700",
    "SUSPENDED": "text-amber-800",
    "ARCHIVED": "text-slate-600",
}
TRANSITIONS = {
    "PENDING": ("activate",),
    "ACTIVE": ("suspend", "archive"),
    "SUSPENDED": ("activate", "archive"),
    "ARCHIVED": (),
}
BUTTONS = {"activate": "激活", "suspend": "暂停", "archive": "归档"}

CALLS = {
    name: load_sql(f"tenants/{name}")
    for name in ("search", "detail", "create", "rename", "options", *BUTTONS)
}


def list_tenants(connection, data: TenantListInput):
    page = connection.execute(CALLS["search"], {
        **data.model_dump(), "page_size": int(data.page_size),
    }).fetchone()
    return {"tenants": page["items"], **pagination_context(page, data)}


def tenant_options(connection):
    rows = fetch_all_pages(connection, CALLS["options"], status=None)
    return [(row["id"], f'{row["name"]} · {row["code"]}') for row in rows]


def get_tenant(connection, code):
    tenant = connection.execute(CALLS["detail"], {"code": code}).fetchone()
    if tenant is None:
        raise HTTPException(404, "租户不存在")
    return tenant


def execute_tenant_operation(statement, connection, data: TenantInput):
    tenant = get_tenant(connection, data.code)
    execute_operation(connection, statement, {"tenant_id": tenant["id"], **data.model_dump(exclude={"code"})})
    return {"code": data.code}


def tenant_detail(connection, data: TenantInput):
    return {"tenant": get_tenant(connection, data.code)}


def create_tenant(connection, data: TenantNameInput):
    connection.execute(CALLS["create"], data.model_dump())
    return {"code": data.code}


def rename_tenant(connection, data: TenantNameInput):
    tenant = get_tenant(connection, data.code)
    result = connection.execute(CALLS["rename"], {"id": tenant["id"], "name": data.name})
    if result.fetchone() is None:
        raise HTTPException(404, "租户不存在")
    return {"code": data.code}


def activate_tenant(connection, data: TenantInput):
    tenant = get_tenant(connection, data.code)
    connection.execute(CALLS["activate"], {"id": tenant["id"]})
    return {"code": data.code}


def suspend_tenant(connection, data: TenantInput):
    tenant = get_tenant(connection, data.code)
    connection.execute(CALLS["suspend"], {"id": tenant["id"]})
    return {"code": data.code}


def archive_tenant(connection, data: TenantInput):
    tenant = get_tenant(connection, data.code)
    connection.execute(CALLS["archive"], {"id": tenant["id"]})
    return {"code": data.code}


def prepare_rename(connection, context, fixed):
    return FormValues(defaults={"name": context["tenant"]["name"]})


READ_ACTIONS = {
    "tenant.list": ReadAction(TenantListInput, list_tenants, "pages/tenants/list.html"),
    "tenant.detail": ReadAction(TenantInput, tenant_detail, "pages/tenants/detail.html"),
}
WRITE_ACTIONS = {
    "tenant.create": WriteAction(TenantNameInput, create_tenant, "tenant.detail"),
    "tenant.rename": WriteAction(
        TenantNameInput, rename_tenant, "tenant.detail",
        Operation("tenant.detail", "编辑租户", ("name",), prepare=prepare_rename),
    ),
    "tenant.activate": WriteAction(TenantInput, activate_tenant, "tenant.detail"),
    "tenant.suspend": WriteAction(TenantInput, suspend_tenant, "tenant.detail"),
    "tenant.archive": WriteAction(TenantInput, archive_tenant, "tenant.detail"),
}
