from uuid import UUID

from pydantic import BaseModel

from web.features.tenants.schemas import TenantInput, TenantSearchInput
from web.schemas import SearchInput, Text


class RolePage(TenantSearchInput):
    role_id: UUID | None = None


class RoleCreate(TenantInput):
    role_code: Text


class RoleInput(TenantInput):
    role_id: UUID


class RoleRename(RoleInput):
    role_code: Text


class RoleAssignment(RoleInput):
    user_id: UUID


class RolePermission(RoleInput):
    application_id: UUID
    permission_id: UUID


class ApplicationPermissionsPage(SearchInput):
    application_id: UUID


class PermissionRegister(BaseModel):
    application_id: UUID
    permission_code: Text


class PermissionDetail(BaseModel):
    application_id: UUID
    permission_id: UUID
    code: Text | None = None
    role_id: UUID | None = None
