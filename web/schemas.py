from typing import Annotated, Literal
from uuid import UUID

from pydantic import BaseModel, BeforeValidator, Field, StringConstraints

Text = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1)]
SearchText = Annotated[str, StringConstraints(strip_whitespace=True, max_length=160)]


class PageInput(BaseModel):
    page: int = Field(default=1, ge=1, le=85_899_346)
    page_size: Literal["5", "10", "20", "50", "100"] = "20"


class SearchInput(PageInput):
    q: SearchText = ""


class EnabledListInput(SearchInput):
    enabled: Literal["", "true", "false"] = ""

    @property
    def enabled_filter(self) -> bool | None:
        return {"": None, "true": True, "false": False}[self.enabled]


def empty_to_none(value):
    return None if value == "" else value


OptionalFormUUID = Annotated[UUID | None, BeforeValidator(empty_to_none)]
