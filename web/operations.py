from dataclasses import dataclass
from typing import Any
from uuid import UUID

from fastapi import HTTPException
from psycopg.types.json import Jsonb
from pydantic import Json, create_model

from web.pages import SQL_ROOT, Text


@dataclass(frozen=True)
class Field:
    label: str
    type: Any
    default: Any = ...
    input_type: str = "text"


FIELDS = {
    "application_id": Field("应用", UUID, input_type="choice"),
    "app_code": Field("应用编码", Text),
    "name": Field("名称", Text),
    "enabled": Field("状态", bool, input_type="enabled"),
    "user_id": Field("用户", UUID, input_type="choice"),
    "username": Field("用户名", Text),
    "display_name": Field("显示名称", Text),
    "organization_code": Field("组织编码", Text),
    "organization_id": Field("组织", UUID, input_type="choice"),
    "parent_id": Field("父组织", UUID | None, None, input_type="choice"),
    "role_code": Field("角色编码", Text),
    "role_id": Field("角色", UUID, input_type="choice"),
    "permission_code": Field("权限编码", Text),
    "permission_id": Field("权限", UUID, input_type="choice"),
    "key": Field("配置项", Text, input_type="choice"),
    "value": Field("JSON 值", Json[Any], input_type="json"),
}


@dataclass(frozen=True)
class Operation:
    page: str
    label: str
    fields: tuple[str, ...]
    confirm: bool = False


OPERATIONS = {
    "app_register": Operation("application.list", "注册应用", ("app_code", "name")),
    "app_rename": Operation("application.list", "修改应用名称", ("application_id", "name")),
    "app_toggle": Operation("application.list", "全局启停应用", ("application_id", "enabled"), True),
    "app_open": Operation("tenant.applications", "开通应用", ("application_id",)),
    "app_close": Operation("tenant.applications", "关闭应用", ("application_id",), True),
    "user_create": Operation("user.list", "创建用户", ("username", "display_name")),
    "user_rename": Operation("user.list", "修改显示名称", ("user_id", "display_name")),
    "user_toggle": Operation("user.list", "启停用户", ("user_id", "enabled"), True),
    "member_add": Operation("tenant.members", "添加成员", ("user_id",)),
    "member_remove": Operation("tenant.members", "移除成员", ("user_id",), True),
    "org_create": Operation("tenant.organizations", "创建组织", ("organization_code", "name", "parent_id")),
    "org_rename": Operation("tenant.organizations", "修改组织名称", ("organization_id", "name")),
    "org_move": Operation("tenant.organizations", "移动组织", ("organization_id", "parent_id")),
    "org_toggle": Operation("tenant.organizations", "启停组织", ("organization_id", "enabled"), True),
    "org_member_add": Operation("tenant.organizations", "添加组织成员", ("organization_id", "user_id")),
    "org_member_remove": Operation("tenant.organizations", "移除组织成员", ("organization_id", "user_id"), True),
    "role_create": Operation("tenant.roles", "创建角色", ("role_code",)),
    "role_rename": Operation("tenant.roles", "修改角色编码", ("role_id", "role_code")),
    "role_delete": Operation("tenant.roles", "删除角色", ("role_id",), True),
    "role_assign": Operation("tenant.roles", "分配成员角色", ("user_id", "role_id")),
    "role_unassign": Operation("tenant.roles", "移除成员角色", ("user_id", "role_id"), True),
    "permission_register": Operation("application.permissions", "注册应用权限", ("permission_code",)),
    "permission_grant": Operation("tenant.roles", "授予角色权限", ("role_id", "application_id", "permission_id")),
    "permission_revoke": Operation("tenant.roles", "撤销角色权限", ("role_id", "application_id", "permission_id"), True),
    "config_set": Operation("tenant.config", "保存覆盖值", ("key", "value")),
    "config_clear": Operation("tenant.config", "恢复上级配置", ("key",), True),
    "system_config_set": Operation("config.system", "保存系统配置", ("key", "value")),
}

FIELDS["code"] = Field("租户编码", Text)
FIELDS["scope_application_id"] = Field("配置范围", UUID | None, None)

MODELS = {}
CALLS = {}
for name, operation in OPERATIONS.items():
    keys = list(operation.fields)
    if operation.page.startswith("tenant."):
        keys.append("code")
    if operation.page == "tenant.config":
        keys.append("scope_application_id")
    if operation.page == "application.permissions":
        keys.append("application_id")
    MODELS[name] = create_model(name, **{key: (FIELDS[key].type, FIELDS[key].default) for key in keys})
    filename = "config_set" if name == "system_config_set" else name
    CALLS[name] = (SQL_ROOT / f"{filename}.sql").read_text(encoding="ascii")


def execute(connection, name, data, tenant):
    params = data.model_dump()
    page = OPERATIONS[name].page
    target = {}
    if tenant:
        params["tenant_id"] = tenant["id"]
        target["code"] = data.code
        if page == "tenant.config" and data.scope_application_id:
            target["application_id"] = data.scope_application_id
    if page in ("tenant.config", "config.system"):
        params.setdefault("tenant_id", None)
        params["application_id"] = params.pop("scope_application_id", None)
        if "value" in params:
            params["value"] = Jsonb(params["value"])
    if page == "application.permissions":
        target["application_id"] = data.application_id
    cursor = connection.execute(CALLS[name], params)
    if cursor.fetchone() is None:
        raise HTTPException(404, "操作对象不存在")
    return page, target


FORM_OPERATIONS = {
    **OPERATIONS,
    "tenant.rename": Operation("tenant.detail", "编辑租户", ("name",)),
    "member.password": Operation("user.list", "设置租户登录密码", ("user_id", "password")),
    "admin.create": Operation("admin.list", "新增管理员", ("username", "password")),
    "admin.reset": Operation("admin.list", "修改管理员密码", ("username", "password")),
    "admin.status": Operation("admin.list", "启停管理员", ("username", "enabled"), True),
}
FIELDS["password"] = Field("密码（至少 12 个字符）", Text, input_type="password")
