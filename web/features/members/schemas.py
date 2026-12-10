from uuid import UUID

from web.features.tenants.schemas import TenantInput, TenantSearchInput


class MemberListInput(TenantSearchInput):
    active_only: bool = False
    user_id: UUID | None = None


class MembershipInput(TenantInput):
    user_id: UUID
