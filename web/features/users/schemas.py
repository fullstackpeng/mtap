from uuid import UUID

from pydantic import BaseModel

from web.auth.identity import NEW_PASSWORD
from web.schemas import Text


class UserCreate(BaseModel):
    username: Text
    display_name: Text


class UserRename(BaseModel):
    user_id: UUID
    display_name: Text


class UserStatus(BaseModel):
    user_id: UUID
    enabled: bool


class MemberCredential(BaseModel):
    user_id: UUID
    password: NEW_PASSWORD
