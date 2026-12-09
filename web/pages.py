import os
from pathlib import Path
from typing import Annotated, Literal
from uuid import UUID

from fastapi import HTTPException
from pydantic import BaseModel, Field, StringConstraints

SQL_ROOT = Path(__file__).resolve().parents[1] / "sql" / "web"
Text = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1)]


class PageInput(BaseModel):
    page: int = Field(default=1, ge=1, le=85_899_346)
    page_size: Literal["5", "10", "20", "50", "100"] = "20"


class SearchInput(PageInput):
    q: Annotated[str, StringConstraints(strip_whitespace=True, max_length=160)] = ""


class EnabledListInput(SearchInput):
    enabled: Literal["", "true", "false"] = ""


class TenantInput(BaseModel):
    code: Text


class TenantSearchInput(TenantInput, SearchInput):
    pass


class MemberInput(TenantSearchInput):
    active_only: bool = False
    user_id: UUID | None = None


class OrganizationInput(TenantInput):
    organization_id: UUID | None = None


class RoleInput(TenantSearchInput):
    role_id: UUID | None = None


class ConfigInput(TenantSearchInput):
    application_id: UUID | None = None


class AuditInput(PageInput):
    tenant_id: UUID | None = None
    request_id: UUID | None = None
    user_id: UUID | None = None
    database_login: str = Field(default="", max_length=63)
    operation_id: UUID | None = None


class ApplicationPermissionsInput(SearchInput):
    application_id: UUID


READS = {
    "admin.list": SearchInput,
    "user.list": EnabledListInput,
    "tenant.applications": TenantSearchInput,
    "tenant.members": MemberInput,
    "tenant.organizations": OrganizationInput,
    "tenant.roles": RoleInput,
    "tenant.config": ConfigInput,
    "config.system": SearchInput,
    "application.permissions": ApplicationPermissionsInput,
    "audit.list": AuditInput,
}

CALLS = {
    key: (SQL_ROOT / f"{key}.sql").read_text(encoding="ascii")
    for key in (
        "user_list", "tenant_members", "tenant_organizations", "organization_members",
        "tenant_roles", "role_permissions", "user_roles", "application_permissions",
        "config_list", "audit_list", "audit_detail", "permission_choices", "application_list",
        "user_search", "application_search", "audit_count", "related_search", "tenant_options",
        "audit_logins", "role_members", "tenant_applications",
    )
}


def query(connection, name, **params):
    return connection.execute(CALLS[name], params).fetchall()


def pagination_context(page, data):
    current, last = page["page_number"], page["page_count"]
    numbers = sorted({1, last, *range(max(1, current - 2), min(last, current + 2) + 1)})
    return {"pagination": page, "page_numbers": numbers, "filters": data}


def enabled_list(connection, query_name, data):
    return query(connection, query_name, q=data.q, page=data.page, page_size=int(data.page_size),
                 enabled={"": None, "true": True, "false": False}[data.enabled])[0]


def read_page(connection, action, data, tenant):
    tenant_id = tenant["id"] if tenant else None
    context = {"section": action, "tenant": tenant}
    if action in ("admin.list", "tenant.applications", "tenant.members", "tenant.roles",
                  "tenant.config", "config.system", "application.permissions"):
        page = query(connection, "related_search", section=action, tenant_id=tenant_id,
                     application_id=getattr(data, "application_id", None),
                     q=data.q, active_only=getattr(data, "active_only", False),
                     page=data.page, page_size=int(data.page_size),
                     bootstrap=os.environ.get("MTAP_WEB_ADMIN_USER"))[0]
        context.update(records=page["items"], **pagination_context(page, data))
    if action == "user.list":
        page = enabled_list(connection, "user_search", data)
        context.update(records=page["items"], **pagination_context(page, data))
    elif action == "tenant.applications":
        context["bindings"] = context["records"]
    elif action == "tenant.members":
        if data.user_id is not None:
            records = query(connection, "tenant_members", tenant_id=tenant_id, active_only=False)
            context["detail"] = select_record(records, "user_id", data.user_id, "成员不存在")
            context["related"] = query(connection, "user_roles", tenant_id=tenant_id, user_id=data.user_id)
    elif action == "tenant.organizations":
        records = query(connection, "tenant_organizations", tenant_id=tenant_id)
        tree = {}
        for record in records:
            tree.setdefault(record["parent_id"], []).append(record)
        context["tree"] = tree
        if data.organization_id is not None:
            context["detail"] = select_record(records, "id", data.organization_id, "组织不存在")
            context["related"] = query(connection, "organization_members", tenant_id=tenant_id,
                                       organization_id=data.organization_id)
    elif action == "tenant.roles":
        if data.role_id is not None:
            records = query(connection, "tenant_roles", tenant_id=tenant_id)
            context["detail"] = select_record(records, "id", data.role_id, "角色不存在")
            context["related"] = query(connection, "role_permissions", tenant_id=tenant_id, role_id=data.role_id)
    elif action in ("tenant.config", "config.system"):
        application_id = data.application_id if tenant else None
        context["application_id"] = application_id
        if application_id:
            bindings = query(connection, "tenant_applications", id=tenant_id)
            context["application_name"] = next(
                (row["name"] for row in bindings if row["application_id"] == application_id), "当前应用"
            )
        context["config_types"] = {row["key"]: row["value_type"] for row in context["records"]}
    elif action == "application.permissions":
        context["application_id"] = data.application_id
    elif action == "audit.list":
        params = data.model_dump(exclude={"page", "page_size", "operation_id"})
        params["database_login"] = params["database_login"] or None
        size = int(data.page_size)
        page = query(connection, "audit_count", **params, page=data.page, page_size=size)[0]
        records = query(connection, "audit_list", **params, limit=size, offset=(page["page_number"] - 1) * size)
        context.update(records=records, **pagination_context(page, data))
        context["audit_logins"] = [row["login"] for row in query(connection, "audit_logins")]
        if data.operation_id is not None:
            changes = query(connection, "audit_detail", operation_id=data.operation_id)
            context["change"] = changes[0] if changes else None
    return context


def select_record(records, key, value, message):
    for record in records:
        if record[key] == value:
            return record
    raise HTTPException(404, message)


def all_records(connection, name, **params):
    records = []
    while True:
        batch = query(connection, name, **params, limit=1000, offset=len(records))
        records.extend(batch)
        if len(batch) < 1000:
            return records


def audit_filter_options(connection):
    tenants = all_records(connection, "tenant_options", status=None)
    users = all_records(connection, "user_list", enabled=None)
    return {
        "tenant_id": [(row["id"], f'{row["name"]} · {row["code"]}') for row in tenants],
        "user_id": [(row["id"], f'{row["display_name"]} · {row["username"]}') for row in users],
    }


def operation_options(connection, action, context, operation=None, fixed=None):
    tenant = context.get("tenant")
    tenant_id = tenant["id"] if tenant else None
    options = {}
    fixed = fixed or {}

    if action in ("application.list", "tenant.applications", "tenant.roles"):
        applications = all_records(connection, "application_list", enabled=True if operation == "app_open" else None)
        if operation == "app_open" and not fixed.get("application_id"):
            open_ids = {row["application_id"] for row in query(connection, "tenant_applications", id=tenant_id)
                        if row["tenant_enabled"]}
            applications = [row for row in applications if row["id"] not in open_ids]
        options["application_id"] = [(row["id"], f'{row["name"]} · {row["code"]}') for row in applications]

    if action in ("user.list", "tenant.members"):
        users = all_records(connection, "user_list", enabled=None)
        if operation == "member_add" and not fixed.get("user_id"):
            active_ids = {row["user_id"] for row in query(connection, "tenant_members", tenant_id=tenant_id, active_only=True)}
            users = [row for row in users if row["id"] not in active_ids]
        options["user_id"] = [(row["id"], f'{row["display_name"]} · {row["username"]}') for row in users]
    elif action in ("tenant.organizations", "tenant.roles"):
        members = query(connection, "tenant_members", tenant_id=tenant_id, active_only=False)
        if operation == "org_member_add" and not fixed.get("user_id"):
            assigned = {row["user_id"] for row in context.get("related", [])}
            members = [row for row in members
                       if row["user_enabled"] and row["membership_active"] and row["user_id"] not in assigned]
        elif operation in ("role_assign", "role_unassign") and fixed.get("role_id") and not fixed.get("user_id"):
            assigned = {row["user_id"] for row in query(connection, "role_members", tenant_id=tenant_id, role_id=fixed["role_id"])}
            members = [row for row in members if (
                row["user_id"] in assigned if operation == "role_unassign"
                else row["user_id"] not in assigned and row["membership_active"] and row["user_enabled"]
            )]
        options["user_id"] = [(row["user_id"], f'{row["display_name"]} · {row["username"]}') for row in members]

    if action == "tenant.organizations":
        organizations = [
            (row["id"], f'{row["name"]} · {row["code"]}')
            for siblings in context["tree"].values() for row in siblings
        ]
        excluded_parents = set()
        if operation == "org_move" and fixed.get("organization_id"):
            pending = [fixed["organization_id"]]
            while pending:
                organization_id = pending.pop()
                if organization_id not in excluded_parents:
                    excluded_parents.add(organization_id)
                    pending.extend(row["id"] for row in context["tree"].get(organization_id, []))
        options.update(organization_id=organizations,
                       parent_id=[(key, label) for key, label in organizations if key not in excluded_parents])
    elif action == "tenant.roles":
        options["role_id"] = [(row["id"], row["code"]) for row in query(connection, "tenant_roles", tenant_id=tenant_id)]
        if operation in ("permission_grant", "permission_revoke"):
            groups = {}
            permissions = query(connection, "permission_choices", application_ids=[row["id"] for row in applications])
            options["permission_id"] = []
            for row in permissions:
                groups.setdefault(str(row["application_id"]), []).append((str(row["id"]), row["code"]))
                options["permission_id"].append((row["id"], row["code"]))
            context["permission_groups"] = groups
            if operation == "permission_grant":
                options["application_id"] = [(key, label) for key, label in options["application_id"] if str(key) in groups]
    elif action in ("config.system", "tenant.config"):
        options["key"] = [(row["key"], row["description"] or row["key"]) for row in context["records"]]

    return options
