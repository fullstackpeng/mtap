import hmac
import secrets

import psycopg
from fastapi import HTTPException
from fastapi.responses import RedirectResponse
from pydantic import ValidationError
from starlette.concurrency import run_in_threadpool

from web import identity

ACTIONS = {"portal", "portal.login", "portal.logout"}


def redirect():
    return RedirectResponse("/app?action=portal", status_code=303, headers={"Cache-Control": "no-store"})


async def handle(request, action, values, templates):
    token = request.cookies.get(identity.SESSION_COOKIE, "")
    csrf = request.cookies.get(identity.CSRF_COOKIE, "")

    def render(*, status=200, error=None, workspace=None):
        new_csrf = csrf or secrets.token_urlsafe(32)
        response = templates.TemplateResponse(
            request=request, name="portal.html",
            context={"workspace": workspace, "csrf": new_csrf, "error": error},
            status_code=status, headers={"Cache-Control": "no-store"},
        )
        if not csrf:
            identity.set_cookie(response, request, identity.CSRF_COOKIE, new_csrf, identity.SESSION_SECONDS)
        return response

    method = "GET" if action == "portal" else "POST"
    if request.method != method:
        raise HTTPException(405, "请求方法不适用", headers={"Allow": method})
    if method == "POST":
        if not csrf or not hmac.compare_digest(csrf.encode(), str(values.get("csrf", "")).encode()):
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
            return render()
        data = identity.PortalSelection.model_validate(dict(values))
        workspace = await run_in_threadpool(identity.workspace, token, data.tenant_id)
        response = render(workspace=workspace)
        if workspace is None:
            response.delete_cookie(identity.SESSION_COOKIE, path="/app")
        return response
    except ValidationError:
        return render(status=422, error="请检查用户名、密码或租户")
    except psycopg.Error as exc:
        if exc.sqlstate == "MT008":
            return render(status=403, error="当前账号无权访问该租户")
        return render(status=503, error="开发库暂时不可用")
