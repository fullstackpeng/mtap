from uuid import UUID

from pydantic import BaseModel

from web.features.tenants.schemas import TenantInput
from web.schemas import Text


class ApplicationCreate(BaseModel):
    app_code: Text
    name: Text


class ApplicationRename(BaseModel):
    application_id: UUID
    name: Text


class ApplicationStatus(BaseModel):
    application_id: UUID
    enabled: bool


class TenantApplicationInput(TenantInput):
    application_id: UUID
