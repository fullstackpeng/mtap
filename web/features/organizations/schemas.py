from uuid import UUID

from web.features.tenants.schemas import TenantInput
from web.schemas import OptionalFormUUID, Text


class OrganizationPage(TenantInput):
    organization_id: UUID | None = None


class OrganizationCreate(TenantInput):
    organization_code: Text
    name: Text
    parent_id: OptionalFormUUID = None


class OrganizationInput(TenantInput):
    organization_id: UUID


class OrganizationRename(OrganizationInput):
    name: Text


class OrganizationMove(OrganizationInput):
    parent_id: OptionalFormUUID = None


class OrganizationStatus(OrganizationInput):
    enabled: bool


class OrganizationMember(OrganizationInput):
    user_id: UUID
