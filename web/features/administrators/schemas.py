from typing import Annotated

from pydantic import BaseModel, StringConstraints

from web.auth.identity import NEW_PASSWORD

AdminUsername = Annotated[str, StringConstraints(strip_whitespace=True, pattern=r"^[a-z0-9_.-]{1,64}$")]


class AdminCredential(BaseModel):
    username: AdminUsername
    password: NEW_PASSWORD


class AdminStatus(BaseModel):
    username: AdminUsername
    enabled: bool
