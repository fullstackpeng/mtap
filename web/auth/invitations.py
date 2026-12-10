import os
import secrets
from typing import Annotated, Literal
from urllib.parse import urlencode
from uuid import UUID, uuid4

import psycopg
from fastapi.responses import JSONResponse, RedirectResponse
from pydantic import BaseModel, StringConstraints, ValidationError
from starlette.concurrency import run_in_threadpool

from web.auth import identity
from web.db import load_sql, open_connection

ACCEPT_ERRORS = {
    "csrf": "表单校验失败，请重新打开邀请链接。",
    "readonly": "当前连接仅开放查询。",
    "password": "新账号需要显示名称及至少 12 位的密码。",
    "account": "无法用此账号接受邀请，请检查现有账号的密码。",
    "invalid": "请检查表单，或重新打开完整的邀请链接。",
    "unavailable": "邀请无法使用。请联系邀请人检查账号状态或重新发出邀请。",
    "retry": "暂时无法接受邀请，请稍后重试。",
}


class InviteMember(BaseModel):
    tenant_id: UUID
    username: identity.LOGIN_USER


class InvitationToken(BaseModel):
    invitation: Annotated[str, StringConstraints(pattern=r"^[A-Za-z0-9_-]{43}$")]


class AcceptInvitation(InvitationToken):
    mode: Literal["existing", "new"]
    password: identity.PASSWORD
    display_name: Annotated[str, StringConstraints(strip_whitespace=True, max_length=128)] = ""


def issue(session, data):
    token = secrets.token_urlsafe(32)
    with open_connection() as connection:
        connection.execute(load_sql("auth/issue_invitation"), {
            "session": identity.token_digest(session), "tenant": data.tenant_id,
            "username": data.username, "token": identity.token_digest(token), "request_id": uuid4(),
        })
    return token


def accept(data):
    params = {"token": identity.token_digest(data.invitation), "request_id": uuid4(),
              "display_name": data.display_name, "existing_hash": None, "new_hash": None}
    if data.mode == "new":
        params["new_hash"] = identity.hash_password(data.password)
    else:
        with open_connection() as connection:
            stored = connection.execute(load_sql("auth/invitation_account"), params).fetchone()["password_hash"]
        if not identity.check_password(data.password, stored):
            return False
        params["existing_hash"] = stored
    with open_connection() as connection:
        connection.execute(load_sql("auth/accept_invitation"), params)
    return True


def preview(data):
    with open_connection() as connection:
        return connection.execute(load_sql("auth/preview_invitation"), {
            "token": identity.token_digest(data.invitation),
        }).fetchone()["invitation"]


async def handle(request, values, templates, csrf, csrf_valid):
    def fail(code):
        query = urlencode({"action": "portal.invitation", "error": code})
        token = ""
        if csrf_valid:
            try:
                token = "#" + InvitationToken.model_validate(values).invitation
            except ValidationError:
                pass
        return RedirectResponse("/app?" + query + token, status_code=303,
                                headers={"Cache-Control": "no-store", "Referrer-Policy": "no-referrer"})

    if request.method == "GET":
        form_csrf = csrf or secrets.token_urlsafe(32)
        response = templates.TemplateResponse(
            request=request, name="pages/portal/invitation.html",
            context={"csrf": form_csrf, "error": ACCEPT_ERRORS.get(values.get("error")),
                     "joined": values.get("joined") == "1"},
            headers={"Cache-Control": "no-store", "Referrer-Policy": "no-referrer"},
        )
        if not csrf:
            identity.set_cookie(response, request, identity.CSRF_COOKIE, form_csrf, identity.SESSION_SECONDS)
        return response

    if not csrf_valid:
        if values.get("preview") == "1":
            return JSONResponse(None, status_code=403, headers={"Cache-Control": "no-store"})
        return fail("csrf")
    if values.get("preview") == "1":
        try:
            invitation = await run_in_threadpool(preview, InvitationToken.model_validate(values))
        except ValidationError:
            invitation = None
        except psycopg.Error:
            return JSONResponse(None, status_code=503, headers={"Cache-Control": "no-store"})
        return JSONResponse(invitation, status_code=200 if invitation else 404,
                            headers={"Cache-Control": "no-store"})
    if os.environ.get("MTAP_WEB_READ_ONLY") == "1":
        return fail("readonly")
    try:
        data = AcceptInvitation.model_validate(values)
        if data.mode == "new" and (not data.display_name or len(data.password) < 12):
            return fail("password")
        if await run_in_threadpool(accept, data):
            return RedirectResponse("/app?action=portal.invitation&joined=1", status_code=303,
                                    headers={"Cache-Control": "no-store"})
        return fail("account")
    except ValidationError:
        return fail("invalid")
    except psycopg.Error as exc:
        if exc.sqlstate in ("MT008", "MT009"):
            return fail("unavailable")
        return fail("retry")
