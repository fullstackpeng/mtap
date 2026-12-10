from typing import Any
from uuid import UUID

from pydantic import BaseModel, Json

from web.features.tenants.schemas import TenantInput, TenantSearchInput
from web.schemas import OptionalFormUUID, Text


class TenantConfigPage(TenantSearchInput):
    application_id: UUID | None = None


class ConfigValue(BaseModel):
    key: Text
    value: Json[Any]


class TenantConfigClear(TenantInput):
    key: Text
    scope_application_id: OptionalFormUUID = None


class TenantConfigValue(TenantConfigClear):
    value: Json[Any]


class ConfigDetail(BaseModel):
    key: Text | None = None
    code: Text | None = None
    application_id: OptionalFormUUID = None
