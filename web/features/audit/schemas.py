from pydantic import Field

from web.schemas import OptionalFormUUID, PageInput


class AuditListInput(PageInput):
    tenant_id: OptionalFormUUID = None
    request_id: OptionalFormUUID = None
    user_id: OptionalFormUUID = None
    database_login: str = Field(default="", max_length=63)


class AuditDetailInput(AuditListInput):
    operation_id: OptionalFormUUID = None
