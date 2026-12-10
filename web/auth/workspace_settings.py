from collections import defaultdict
from typing import Annotated, Literal
from uuid import UUID, uuid4

from pydantic import BaseModel, StringConstraints, model_validator

from web.auth import identity
from web.db import load_sql, open_connection

AUDIT_RESOURCES = {
    "auth.tenant_invitations": "邀请",
    "auth.tenant_users": "租户成员",
    "auth.roles": "角色",
    "auth.user_roles": "成员角色",
    "auth.role_permissions": "角色权限",
    "platform.organizations": "组织",
    "platform.organization_members": "组织成员",
    "platform.tenants": "租户设置",
    "iot.sites": "厂区",
    "iot.device_types": "设备类型",
    "iot.template_points": "默认点位",
    "iot.devices": "设备",
    "iot.points": "设备点位",
}
AUDIT_PAGE_SIZE = 25
SHORT_TEXT = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=128)]


class OrganizationChange(BaseModel):
    tenant_id: UUID
    operation: Literal["create", "rename", "move", "enable", "disable", "add", "remove", "transfer"]
    org_id: UUID | None = None
    parent_id: UUID | None = None
    source_id: UUID | None = None
    user_id: UUID | None = None
    code: SHORT_TEXT | None = None
    name: SHORT_TEXT | None = None

    @model_validator(mode="after")
    def check_targets(self):
        if self.operation == "create":
            if not self.code or not self.name:
                raise ValueError("Organization name and code are required")
        elif not self.org_id:
            raise ValueError("Organization is required")
        if self.operation == "rename" and not self.name:
            raise ValueError("Organization name is required")
        if self.operation in ("add", "remove", "transfer") and not self.user_id:
            raise ValueError("Member is required")
        if self.operation == "transfer" and not self.source_id:
            raise ValueError("Source organization is required")
        return self


class TenantSettings(BaseModel):
    tenant_id: UUID
    name: SHORT_TEXT
    time_zone: SHORT_TEXT
    contact: Annotated[str, StringConstraints(strip_whitespace=True, max_length=250)] = ""


class SecurityChange(BaseModel):
    tenant_id: UUID | None = None
    operation: Literal["password", "logout_others"]
    current_password: identity.PASSWORD | None = None
    new_password: identity.NEW_PASSWORD | None = None
    confirm_password: identity.NEW_PASSWORD | None = None

    @model_validator(mode="after")
    def check_passwords(self):
        if self.operation == "password" and (
            not self.current_password or not self.new_password or self.current_password == self.new_password
            or self.new_password != self.confirm_password
        ):
            raise ValueError("A different new password is required")
        return self


def read_section(connection, selection, params, access):
    section = selection.section
    if section == "account":
        return connection.execute(load_sql("auth/workspace_security"), params).fetchone()["data"]
    if not access or not access["can_manage"]:
        return None
    if section in ("organizations", "members"):
        data = connection.execute(load_sql("auth/workspace_organizations"), params).fetchone()["data"]
        if data:
            data["tree"] = organization_tree(data["organizations"])
        return data
    if section == "settings":
        return connection.execute(load_sql("auth/workspace_settings"), params).fetchone()["data"]
    if section == "audit":
        data = connection.execute(load_sql("auth/workspace_audit"), {
            **params, "actor": selection.q, "resource": selection.resource,
            "audit_action": selection.audit_action,
            "date_from": selection.date_from, "date_to": selection.date_to,
            "offset": (selection.page - 1) * AUDIT_PAGE_SIZE,
        }).fetchone()["data"]
        if data:
            data["has_next"] = len(data["entries"]) > AUDIT_PAGE_SIZE
            data["entries"] = data["entries"][:AUDIT_PAGE_SIZE]
        return data
    return None


def organization_tree(organizations):
    children = defaultdict(list)
    for org in sorted(organizations, key=lambda item: (item["name"], item["code"])):
        children[org["parent_id"]].append(org)
    pending = [(org, 0) for org in reversed(children[None])]
    ordered = []
    while pending:
        org, depth = pending.pop()
        ordered.append({**org, "depth": depth})
        pending.extend((child, depth + 1) for child in reversed(children[org["id"]]))
    return ordered


def change(action, session, values):
    token = identity.token_digest(session)
    request = uuid4()
    if action == "portal.organization":
        data = OrganizationChange.model_validate({
            **values, "parent_id": values.get("parent_id") or None,
        })
        with open_connection() as connection:
            return connection.execute(load_sql("auth/workspace_change_organization"), {
                **data.model_dump(), "token": token, "request_id": request,
            }).fetchone()["org_id"]
    if action == "portal.settings":
        data = TenantSettings.model_validate(values)
        with open_connection() as connection:
            connection.execute(load_sql("auth/workspace_update_settings"), {
                **data.model_dump(), "token": token, "request_id": request,
            })
        return True

    data = SecurityChange.model_validate(values)
    old_hash = new_hash = None
    if data.operation == "password":
        with open_connection() as connection:
            old_hash = connection.execute(load_sql("auth/workspace_own_password"), {"token": token}).fetchone()["data"]
        if not identity.check_password(data.current_password, old_hash):
            return False
        new_hash = identity.hash_password(data.new_password)
    with open_connection() as connection:
        connection.execute(load_sql("auth/workspace_change_security"), {
            "token": token, "old_hash": old_hash, "new_hash": new_hash, "request_id": request,
        })
    return True
