import hashlib
import hmac
import os
import secrets
from urllib.parse import urlencode, urlsplit

import psycopg
from fastapi import HTTPException
from fastapi.responses import RedirectResponse, Response
from pydantic import ValidationError
from starlette.concurrency import run_in_threadpool

from web.auth import identity
from web.db import open_connection

ACTIONS = {"admin.login", "admin.logout"}
COOKIE = "mtap_admin_session"
LOGIN_CSRF_COOKIE = "mtap_admin_login_csrf"


def session_token(request):
    token = request.cookies.get(COOKIE, "")
    return token if len(token) == 43 else ""


def bootstrap_marker(username, password, token):
    message = f"mtap-admin-session:{username}:{token}".encode()
    return hmac.new(password.encode(), message, hashlib.sha256).hexdigest()


def session_csrf(token):
    return hmac.new(token.encode(), b"mtap-admin-csrf", hashlib.sha256).hexdigest()


def current_identity(token):
    if not token:
        return None
    with open_connection() as connection:
        session = connection.execute(identity.CALLS["admin_session"], {
            "token_hash": identity.token_digest(token),
        }).fetchone()
    if not session:
        return None
    username = session["username"]
    if marker := session["bootstrap_marker"]:
        password = os.environ.get("MTAP_WEB_ADMIN_PASSWORD")
        if not password or username != os.environ.get("MTAP_WEB_ADMIN_USER"):
            return None
        if not hmac.compare_digest(marker, bootstrap_marker(username, password, token)):
            return None
    return username, session_csrf(token)


def start_session(data, previous_token):
    initial_user = os.environ.get("MTAP_WEB_ADMIN_USER")
    initial_password = os.environ.get("MTAP_WEB_ADMIN_PASSWORD")
    token = secrets.token_urlsafe(32)
    with open_connection() as connection:
        if initial_user and initial_password and data.username == initial_user:
            if not hmac.compare_digest(data.password.encode(), initial_password.encode()):
                return None
            marker = bootstrap_marker(data.username, initial_password, token)
            stored = None
        else:
            marker = None
            stored = connection.execute(identity.CALLS["admin_hash"], {
                "username": data.username,
            }).fetchone()["password_hash"]
            if not identity.check_password(data.password, stored):
                return None
        result = connection.execute(identity.CALLS["admin_start"], {
            "username": data.username, "token_hash": identity.token_digest(token),
            "password_hash": stored, "bootstrap_marker": marker,
        }).fetchone()
        if not result["started"]:
            return None
        if previous_token:
            connection.execute(identity.CALLS["admin_end"], {"token_hash": identity.token_digest(previous_token)})
        return token


def end_session(token):
    with open_connection() as connection:
        connection.execute(identity.CALLS["admin_end"], {"token_hash": identity.token_digest(token)})


def local_destination(target):
    if not 0 < len(target) <= 2048 or chr(92) in target or any(ord(char) < 32 or ord(char) == 127 for char in target):
        return "/app"
    try:
        parts = urlsplit(target)
    except ValueError:
        return "/app"
    if parts.scheme or parts.netloc or parts.path != "/app" or parts.fragment:
        return "/app"
    return f"/app?{parts.query}" if parts.query else "/app"


def redirect(request, destination):
    response = RedirectResponse(destination, status_code=303, headers={"Cache-Control": "no-store"})
    if request.headers.get("HX-Request") == "true":
        return Response(headers={"Cache-Control": "no-store", "HX-Redirect": response.headers["location"]})
    return response


def login_redirect(request, *, preserve_destination=False):
    target = "/app?action=admin.login"
    if preserve_destination and request.method == "GET":
        destination = local_destination(f"{request.url.path}?{request.url.query}")
        if destination not in ("/app", "/app?"):
            target += "&" + urlencode({"next": destination})
    response = redirect(request, target)
    response.delete_cookie(COOKIE, path="/app")
    return response


async def handle(request, action, values, templates):
    token = session_token(request)
    login_csrf = request.cookies.get(LOGIN_CSRF_COOKIE, "")
    next_page = local_destination(values.get("next", ""))

    def page(*, status=200, error=None):
        csrf = login_csrf or secrets.token_urlsafe(32)
        response = templates.TemplateResponse(
            request=request, name="pages/administrators/login.html",
            context={"error": error, "csrf": csrf, "next_page": next_page},
            status_code=status, headers={"Cache-Control": "no-store"},
        )
        if not login_csrf:
            identity.set_cookie(response, request, LOGIN_CSRF_COOKIE, csrf, 3600)
        return response

    if action == "admin.logout":
        if request.method != "POST":
            raise HTTPException(405, "请求方法不适用", headers={"Allow": "POST"})
        if not token:
            return login_redirect(request)
        if not hmac.compare_digest(session_csrf(token).encode(), values.get("csrf", "").encode()):
            return page(status=403, error="退出请求校验失败，请返回管理端重试。")
        try:
            await run_in_threadpool(end_session, token)
        except psycopg.Error:
            return page(status=503, error="暂时无法退出，请稍后重试。")
        response = login_redirect(request)
        response.delete_cookie(LOGIN_CSRF_COOKIE, path="/app")
        return response

    if request.method == "GET":
        return page()
    if not login_csrf or not hmac.compare_digest(login_csrf.encode(), values.get("csrf", "").encode()):
        return page(status=403, error="登录表单已失效，请刷新后重试。")
    try:
        data = identity.AdminLogin.model_validate(dict(values))
        new_token = await run_in_threadpool(start_session, data, token)
    except ValidationError:
        return page(status=422, error="请检查用户名和密码。")
    except psycopg.Error:
        return page(status=503, error="登录暂不可用，请稍后重试。")
    if new_token is None:
        return page(status=401, error="用户名或密码错误。")
    response = redirect(request, next_page)
    identity.set_cookie(response, request, COOKIE, new_token, identity.SESSION_SECONDS)
    response.delete_cookie(LOGIN_CSRF_COOKIE, path="/app")
    return response
