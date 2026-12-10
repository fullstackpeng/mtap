from typing import Literal

from pydantic import BaseModel

from web.schemas import SearchInput, Text


class TenantListInput(SearchInput):
    status: Literal["", "PENDING", "ACTIVE", "SUSPENDED", "ARCHIVED"] = ""


class TenantInput(BaseModel):
    code: Text


class TenantNameInput(TenantInput):
    name: Text


class TenantSearchInput(TenantInput, SearchInput):
    pass
