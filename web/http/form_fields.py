from dataclasses import dataclass
from typing import Any
from uuid import UUID

from pydantic import Json

from web.schemas import Text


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
    "password": Field("密码（至少 12 个字符）", Text, input_type="password"),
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
