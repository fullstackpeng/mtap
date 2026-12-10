from psycopg.types.json import Jsonb

from web.actions import DetailAction, DetailResult, FormValues, Operation, ReadAction, WriteAction
from web.db import execute_operation, load_sql, require_record
from web.features.applications.actions import list_bindings
from web.features.config.schemas import ConfigDetail, ConfigValue, TenantConfigClear, TenantConfigPage, TenantConfigValue
from web.features.tenants.actions import get_tenant
from web.pagination import pagination_context
from web.schemas import SearchInput

SYSTEM_PAGE = "config.system"
TENANT_PAGE = "tenant.config"
CALLS = {name: load_sql(f"config/{name}") for name in ("list", "search", "set", "clear")}


def list_configs(connection, tenant_id=None, application_id=None):
    return connection.execute(CALLS["list"], {
        "tenant_id": tenant_id, "application_id": application_id,
    }).fetchall()


def config_page(connection, data, *, tenant=None, application_id=None):
    section = TENANT_PAGE if tenant else SYSTEM_PAGE
    tenant_id = tenant["id"] if tenant else None
    page = connection.execute(CALLS["search"], {
        "section": section, "tenant_id": tenant_id, "application_id": application_id,
        "q": data.q, "page": data.page, "page_size": int(data.page_size),
    }).fetchone()
    context = {"section": section, "tenant": tenant, "application_id": application_id,
               "records": page["items"], **pagination_context(page, data)}
    if application_id is not None:
        bindings = list_bindings(connection, tenant_id)
        context["application_name"] = next(
            (row["name"] for row in bindings if row["application_id"] == application_id), "当前应用"
        )
    return context


def system_configs(connection, data: SearchInput):
    return config_page(connection, data)


def tenant_configs(connection, data: TenantConfigPage):
    return config_page(connection, data, tenant=get_tenant(connection, data.code), application_id=data.application_id)


def config_detail(connection, data: ConfigDetail):
    tenant = get_tenant(connection, data.code) if data.code else None
    configs = list_configs(connection, tenant["id"] if tenant else None, data.application_id)
    record = require_record(configs, "key", data.key, "配置不存在")
    params = {"code": data.code} if tenant else {}
    if data.application_id:
        params["application_id"] = data.application_id
    return DetailResult(TENANT_PAGE if tenant else SYSTEM_PAGE, params, {
        "detail_title": record["key"],
        "detail_rows": [("说明", record["description"]), ("类型", record["value_type"])],
        "config": record,
    })


def set_system_config(connection, data: ConfigValue):
    execute_operation(connection, CALLS["set"], {
        "key": data.key, "value": Jsonb(data.value), "tenant_id": None, "application_id": None,
    })
    return {}


def tenant_scope(connection, data: TenantConfigClear):
    tenant = get_tenant(connection, data.code)
    target = {"code": data.code}
    if data.scope_application_id:
        target["application_id"] = data.scope_application_id
    return {"tenant_id": tenant["id"], "application_id": data.scope_application_id, "key": data.key}, target


def set_tenant_config(connection, data: TenantConfigValue):
    params, target = tenant_scope(connection, data)
    execute_operation(connection, CALLS["set"], {**params, "value": Jsonb(data.value)})
    return target


def clear_tenant_config(connection, data: TenantConfigClear):
    params, target = tenant_scope(connection, data)
    execute_operation(connection, CALLS["clear"], params)
    return target


def prepare_config(connection, context, fixed):
    tenant = context.get("tenant")
    rows = list_configs(connection, tenant["id"] if tenant else None, context["application_id"])
    record = next((row for row in rows if row["key"] == fixed.get("key")), None)
    return FormValues(
        options={"key": [(row["key"], row["description"] or row["key"]) for row in rows]},
        defaults={"value": record["value"]} if record else {},
        context={"config_types": {row["key"]: row["value_type"] for row in rows}},
    )


READ_ACTIONS = {
    SYSTEM_PAGE: ReadAction(SearchInput, system_configs, "pages/config/list.html",
                            return_fields=("q", "page", "page_size")),
    TENANT_PAGE: ReadAction(TenantConfigPage, tenant_configs, "pages/config/list.html",
                            return_fields=("q", "page", "page_size")),
}
DETAIL_ACTIONS = {"config": DetailAction(ConfigDetail, config_detail)}
WRITE_ACTIONS = {
    "system_config_set": WriteAction(
        ConfigValue, set_system_config, SYSTEM_PAGE,
        Operation(SYSTEM_PAGE, "保存系统配置", ("key", "value"), prepare=prepare_config),
    ),
    "config_set": WriteAction(
        TenantConfigValue, set_tenant_config, TENANT_PAGE,
        Operation(TENANT_PAGE, "保存覆盖值", ("key", "value"), prepare=prepare_config),
    ),
    "config_clear": WriteAction(
        TenantConfigClear, clear_tenant_config, TENANT_PAGE,
        Operation(TENANT_PAGE, "恢复上级配置", ("key",), confirm=True, prepare=prepare_config),
    ),
}
