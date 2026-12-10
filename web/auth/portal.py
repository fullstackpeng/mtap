import hmac
import os
import secrets
from datetime import date
from typing import Annotated, Literal
from urllib.parse import urlencode
from uuid import UUID, uuid4

import psycopg
from fastapi import HTTPException
from fastapi.responses import RedirectResponse
from pydantic import BaseModel, StringConstraints, ValidationError, field_validator, model_validator
from starlette.concurrency import run_in_threadpool

from web.auth import identity, invitations, workspace_settings
from web.db import load_sql, open_connection
from web.features.iot import workspace as iot

WORKSPACE_ACTIONS = {"portal.organization": "organizations", "portal.settings": "settings", "portal.account": "account"}
ACTIONS = {"portal", "portal.login", "portal.logout", "portal.access", "portal.invite", "portal.invitation", "portal.iot"} | WORKSPACE_ACTIONS.keys()
INVITE_ERRORS = {
    "existing": "该账号已有本租户的成员记录，请检查成员状态。",
    "invalid": "请输入有效的受邀用户名。",
    "forbidden": "当前账号无法邀请成员。",
    "unavailable": "暂时无法生成邀请，请稍后重试。",
}
WORKSPACE_NOTICES = {
    "saved": ("success", "已保存变更。"),
    "sessions": ("success", "其他登录会话已退出。"),
    "password": ("success", "密码已更新，请重新登录。"),
    "wrong_password": ("error", "当前密码不正确。"),
    "invalid": ("error", "请检查输入或选中的记录。"),
    "duplicate": ("error", "组织编码已存在。"),
    "organization": ("error", "无法执行此组织调整，请检查上下级关系、组织或成员状态。"),
    "timezone": ("error", "请填写有效的时区名称，例如 Asia/Taipei。"),
    "forbidden": ("error", "当前账号无法执行此操作。"),
    "unavailable": ("error", "暂时无法保存，请稍后重试。"),
}


class AccessSelection(identity.PortalSelection, iot.Selection):
    section: Literal["home", "organizations", "members", "invitations", "roles", "audit", "settings", "account", "iot"] = "home"
    role_id: UUID | None = None
    member_id: UUID | None = None
    org_id: UUID | None = None
    status: Literal["all", "active", "inactive", "pending", "accepted", "expired", "revoked"] = "all"
    invite_error: Literal["existing", "invalid", "forbidden", "unavailable"] | None = None
    date_from: date | None = None
    date_to: date | None = None
    resource: Annotated[str, StringConstraints(max_length=64)] = ""
    audit_action: Literal["", "INSERT", "UPDATE", "DELETE"] = ""
    notice: str = ""

    @field_validator("date_from", "date_to", "org_id", mode="before")
    @classmethod
    def normalize_empty_filter(cls, value):
        return value or None

    @model_validator(mode="after")
    def check_dates(self):
        if self.date_from and self.date_to and self.date_from > self.date_to:
            raise ValueError("Invalid date range")
        return self


class AccessChange(BaseModel):
    tenant_id: UUID
    operation: Literal["create", "rename", "delete", "assign", "unassign", "grant", "revoke",
                       "profile", "suspend", "restore", "revoke_invite"]
    role_id: UUID | None = None
    target_id: UUID | None = None
    code: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=128)] | None = None
    name: Annotated[str, StringConstraints(strip_whitespace=True, max_length=128)] = ""
    description: Annotated[str, StringConstraints(strip_whitespace=True, max_length=500)] = ""
    return_section: Literal["roles", "members", "invitations"] = "roles"

    @model_validator(mode="after")
    def validate_operation(self):
        if self.operation in ("rename", "delete", "assign", "unassign", "grant", "revoke", "profile") and self.role_id is None:
            raise ValueError("缺少角色")
        if self.operation in ("create", "rename") and self.code is None:
            raise ValueError("缺少角色编码")
        if self.operation in ("assign", "unassign", "grant", "revoke", "suspend", "restore", "revoke_invite") and self.target_id is None:
            raise ValueError("缺少操作对象")
        return self


def portal_url(tenant_id=None, section="home", role_id=None, member_id=None, **filters):
    query = {"action": "portal", "section": section}
    if tenant_id:
        query["tenant_id"] = tenant_id
    if role_id:
        query["role_id"] = role_id
    if member_id:
        query["member_id"] = member_id
    query.update({key: value for key, value in filters.items() if value is not None and value != ""})
    return "/app?" + urlencode(query)


def invitation_redirect(tenant_id=None, *, error=None, invitation=None):
    url = portal_url(tenant_id, "invitations")
    if error:
        url += "&" + urlencode({"invite_error": error})
    if invitation:
        url += "#invitation=" + invitation
    return RedirectResponse(url, status_code=303, headers={"Cache-Control": "no-store"})


def read_workspace(token, selection):
    params = {"token": identity.token_digest(token), "tenant": selection.tenant_id}
    with open_connection() as connection:
        connection.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
        workspace = connection.execute(identity.CALLS["member_workspace"], {
            "token_hash": params["token"], "tenant_id": params["tenant"],
        }).fetchone()["workspace"]
        if not workspace:
            return None, None, None
        params["tenant"] = workspace["tenant_id"]
        access = connection.execute(load_sql("auth/tenant_access"), params).fetchone()["access"] if params["tenant"] else None
        if selection.section == "iot" and params["tenant"]:
            section_data = iot.read(connection, selection, params)
        else:
            section_data = workspace_settings.read_section(connection, selection, params, access)
        if selection.section == "home" and any(app["code"] == "iot" for app in workspace["applications"]):
            workspace["can_open_iot"] = iot.can_open(connection, params)
        if selection.section == "organizations" and section_data is None and workspace["may_read_organizations"]:
            section_data = {"tree": workspace_settings.organization_tree(workspace["organizations"])}
    return workspace, access, section_data


def change_access(token, change):
    statement = {
        "profile": "auth/update_role_profile",
        "suspend": "auth/change_member_status",
        "restore": "auth/change_member_status",
        "revoke_invite": "auth/revoke_invitation",
    }.get(change.operation, "auth/change_tenant_access")
    with open_connection() as connection:
        connection.execute(load_sql(statement), {
            **change.model_dump(), "tenant": change.tenant_id, "token": identity.token_digest(token),
            "request_id": uuid4(), "active": change.operation == "restore",
        })


def redirect():
    return RedirectResponse("/app?action=portal", status_code=303, headers={"Cache-Control": "no-store"})


async def handle(request, action, values, templates):
    token = request.cookies.get(identity.SESSION_COOKIE, "")
    csrf = request.cookies.get(identity.CSRF_COOKIE, "")
    csrf_valid = bool(csrf and hmac.compare_digest(csrf.encode(), str(values.get("csrf", "")).encode()))
    if action == "portal.invitation":
        return await invitations.handle(request, values, templates, csrf, csrf_valid)

    def render(*, status=200, error=None, workspace=None, access=None, selection=None, section_data=None, success=None):
        new_csrf = csrf or secrets.token_urlsafe(32)
        selected = str(selection.role_id) if selection and selection.role_id else None
        role = next((role for role in access["roles"] if role["id"] == selected), None) if access else None
        member_id = str(selection.member_id) if selection and selection.member_id else None
        member = next((row for row in access["members"] if row["user_id"] == member_id), None) if access else None
        member_roles = {row["role_id"] for row in access["assignments"] if row["user_id"] == member_id} if access else set()
        response = templates.TemplateResponse(
            request=request, name="pages/portal/index.html",
            context={
                "workspace": workspace, "csrf": new_csrf, "error": error, "access": access,
                "section": selection.section if selection else "home", "role": role, "portal_url": portal_url,
                "selection": selection, "member": member, "member_roles": member_roles,
                "section_data": section_data, "success": success, "audit_resources": workspace_settings.AUDIT_RESOURCES,
                "iot_url": iot.url,
                "readonly": os.environ.get("MTAP_WEB_READ_ONLY") == "1",
                "assigned": {row["user_id"] for row in access["assignments"] if row["role_id"] == selected} if access else set(),
                "granted": {row["permission_id"] for row in access["grants"] if row["role_id"] == selected} if access else set(),
            },
            status_code=status, headers={"Cache-Control": "no-store"},
        )
        if not csrf:
            identity.set_cookie(response, request, identity.CSRF_COOKIE, new_csrf, identity.SESSION_SECONDS)
        return response

    method = "GET" if action == "portal" else "POST"
    if request.method != method:
        raise HTTPException(405, "请求方法不适用", headers={"Allow": method})
    if method == "POST":
        if not csrf_valid:
            if action == "portal.invite":
                return invitation_redirect(error="forbidden")
            return render(status=403, error="表单校验失败，请刷新页面")
    try:
        if action == "portal.login":
            data = identity.PortalLogin.model_validate(dict(values))
            new_token = await run_in_threadpool(identity.start_session, data)
            if new_token is None:
                return render(status=401, error="用户名或密码无效")
            if token:
                await run_in_threadpool(identity.end_session, token)
            response = redirect()
            identity.set_cookie(response, request, identity.SESSION_COOKIE, new_token, identity.SESSION_SECONDS)
            identity.set_cookie(response, request, identity.CSRF_COOKIE, secrets.token_urlsafe(32), identity.SESSION_SECONDS)
            return response
        if action == "portal.logout":
            if token:
                await run_in_threadpool(identity.end_session, token)
            response = redirect()
            response.delete_cookie(identity.SESSION_COOKIE, path="/app")
            return response
        if not token:
            if action == "portal.invite":
                return invitation_redirect(error="forbidden")
            if action in ("portal.access", "portal.iot"):
                return render(status=403, error="请先登录租户工作区")
            notice = WORKSPACE_NOTICES.get(values.get("notice", ""))
            return render(success=notice[1] if notice and notice[0] == "success" else None)
        if action == "portal.iot":
            return await iot.handle_change(token, values)
        if action in WORKSPACE_ACTIONS:
            section = WORKSPACE_ACTIONS[action]
            try:
                tenant = identity.PortalSelection.model_validate(values).tenant_id
            except ValidationError:
                return RedirectResponse(portal_url(section=section, notice="invalid"), status_code=303)
            if os.environ.get("MTAP_WEB_READ_ONLY") == "1":
                return RedirectResponse(portal_url(tenant, section, notice="forbidden"), status_code=303)
            org_id = None
            try:
                result = await run_in_threadpool(workspace_settings.change, action, token, values)
                if section == "account" and values.get("operation") == "password" and result:
                    response = RedirectResponse(portal_url(tenant, notice="password"), status_code=303)
                    response.delete_cookie(identity.SESSION_COOKIE, path="/app")
                    return response
                if section == "organizations":
                    org_id = result
                notice = "saved" if section != "account" else ("sessions" if result else "wrong_password")
            except ValidationError:
                notice = "invalid"
            except psycopg.Error as exc:
                notice = {
                    "MT008": "forbidden", "23505": "duplicate", "23503": "organization",
                    "MT004": "organization", "MT006": "timezone" if section == "settings" else "organization",
                }.get(exc.sqlstate, "unavailable")
            return RedirectResponse(portal_url(tenant, section, org_id=org_id, notice=notice), status_code=303)
        if action == "portal.invite":
            try:
                tenant = identity.PortalSelection.model_validate(values).tenant_id
            except ValidationError:
                return invitation_redirect(error="invalid")
            if os.environ.get("MTAP_WEB_READ_ONLY") == "1":
                return invitation_redirect(tenant, error="forbidden")
            try:
                data = invitations.InviteMember.model_validate(values)
                invitation = await run_in_threadpool(invitations.issue, token, data)
            except ValidationError:
                return invitation_redirect(tenant, error="invalid")
            except psycopg.Error as exc:
                if exc.sqlstate == "MT008":
                    return invitation_redirect(error="forbidden")
                return invitation_redirect(tenant, error="existing" if exc.sqlstate == "MT009" else "unavailable")
            return invitation_redirect(tenant, invitation=invitation)
        if action == "portal.access":
            if os.environ.get("MTAP_WEB_READ_ONLY") == "1":
                return render(status=403, error="当前连接仅开放查询")
            change = AccessChange.model_validate(values)
            member_id = change.target_id if change.return_section == "members" else None
            selection = AccessSelection(tenant_id=change.tenant_id, section=change.return_section,
                                        role_id=change.role_id, member_id=member_id)
            try:
                await run_in_threadpool(change_access, token, change)
            except psycopg.errors.IntegrityError as exc:
                workspace, access, section_data = await run_in_threadpool(read_workspace, token, selection)
                error = {
                    "23505": "角色编码已存在",
                    "23503": "请先解除角色的成员分配与权限绑定",
                }.get(exc.sqlstate, "配置未保存，请检查输入")
                return render(status=409, error=error, workspace=workspace, access=access,
                              selection=selection, section_data=section_data)
            role_id = None if change.operation == "delete" else change.role_id
            return RedirectResponse(portal_url(change.tenant_id, change.return_section,
                                               role_id if change.return_section == "roles" else None,
                                               member_id), status_code=303)
        data = AccessSelection.model_validate(dict(values))
        workspace, access, section_data = await run_in_threadpool(read_workspace, token, data)
        forbidden = workspace and (
            (data.section in ("members", "invitations") and access is None)
            or (data.section == "roles" and (access is None or not access["can_manage"]))
            or (data.section == "organizations" and not workspace["may_read_organizations"] and section_data is None)
            or (data.section in ("audit", "settings", "account") and section_data is None)
            or (data.section == "iot" and (
                section_data is None or (data.view in ("sites", "types", "type", "points") and not section_data["manage"])
            ))
        )
        error = INVITE_ERRORS.get(data.invite_error)
        notice = WORKSPACE_NOTICES.get(data.notice)
        if notice and notice[0] == "error":
            error = notice[1]
        missing = data.section == "iot" and section_data and section_data.get("missing")
        success = notice[1] if notice and notice[0] == "success" else None
        if data.section == "iot" and data.iot_notice:
            if data.iot_notice == "saved":
                success = iot.NOTICES["saved"]
            else:
                error = iot.NOTICES.get(data.iot_notice)
        response = render(workspace=workspace, access=access, selection=data,
                          status=403 if forbidden else 404 if missing else 200,
                          error="当前账号无权访问此页面" if forbidden else "设备或设备类型不存在" if missing else error,
                          section_data=None if forbidden else section_data, success=success)
        if workspace is None:
            response.delete_cookie(identity.SESSION_COOKIE, path="/app")
        return response
    except ValidationError:
        return render(status=422, error="请检查表单内容")
    except psycopg.Error as exc:
        if exc.sqlstate == "MT008":
            return render(status=403, error="当前账号无权执行该操作")
        return render(status=503, error="开发库暂时不可用")
