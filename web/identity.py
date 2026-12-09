import hashlib
import hmac
import os
import secrets
from typing import Annotated
from uuid import UUID

import psycopg
from fastapi import HTTPException
from psycopg.rows import dict_row
from pydantic import BaseModel, StringConstraints

from web.pages import SQL_ROOT

ADMIN_USER = Annotated[str, StringConstraints(strip_whitespace=True, pattern=r"^[a-z0-9_.-]{1,64}$")]
LOGIN_USER = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=128)]
NEW_PASSWORD = Annotated[str, StringConstraints(min_length=12, max_length=128)]
PASSWORD = Annotated[str, StringConstraints(min_length=1, max_length=128)]


class AdminCredential(BaseModel):
    username: ADMIN_USER
    password: NEW_PASSWORD


class AdminLogin(BaseModel):
    username: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=64)]
    password: PASSWORD


class AdminStatus(BaseModel):
    username: ADMIN_USER
    enabled: bool


class MemberCredential(BaseModel):
    user_id: UUID
    password: NEW_PASSWORD


class PortalLogin(BaseModel):
    username: LOGIN_USER
    password: PASSWORD


class PortalSelection(BaseModel):
    tenant_id: UUID | None = None


CALLS = {
    key: (SQL_ROOT / f"web_{key}.sql").read_text(encoding="ascii")
    for key in (
        "admin_hash", "admin_list", "admin_create", "admin_reset", "admin_toggle",
        "admin_start", "admin_session", "admin_end",
        "member_password", "member_hash", "member_start", "member_end",
        "member_workspace", "audit_context",
    )
}

WRITES = {
    "admin.create": AdminCredential,
    "admin.reset": AdminCredential,
    "admin.status": AdminStatus,
    "member.password": MemberCredential,
}

SESSION_COOKIE = "mtap_member"
CSRF_COOKIE = "mtap_member_csrf"
SESSION_SECONDS = 8 * 60 * 60


def open_database():
    dsn = os.environ.get("MTAP_WEB_DATABASE_DSN")
    if not dsn:
        raise HTTPException(503, "管理端数据库尚未配置")
    return psycopg.connect(dsn, row_factory=dict_row, connect_timeout=5)


def derive_password(password, salt):
    return hashlib.scrypt(password.encode(), salt=salt, n=32768, r=8, p=1, maxmem=64 * 1024 * 1024)


def hash_password(password):
    salt = secrets.token_bytes(16)
    return f"{salt.hex()}:{derive_password(password, salt).hex()}"


def check_password(password, stored):
    # Use the same derivation cost for unknown usernames.
    salt, expected = stored.split(":") if stored else ("00" * 16, "00" * 64)
    actual = derive_password(password, bytes.fromhex(salt))
    return hmac.compare_digest(actual, bytes.fromhex(expected)) and stored is not None


def mark_request(connection, username, request_id):
    connection.execute(CALLS["audit_context"], {"actor": username, "request_id": request_id})


def apply(connection, action, data, bootstrap_username):
    if action == "member.password":
        connection.execute(CALLS["member_password"], {
            "user_id": data.user_id, "password_hash": hash_password(data.password),
        })
        return "user.list"
    if data.username == bootstrap_username:
        raise HTTPException(409, "此管理员通过本地环境配置管理")
    if action == "admin.status":
        params = data.model_dump()
        command = "admin_toggle"
    else:
        params = {"username": data.username, "password_hash": hash_password(data.password)}
        command = "admin_create" if action == "admin.create" else "admin_reset"
    result = connection.execute(CALLS[command], params).fetchone()
    if result.get("updated") is False:
        raise HTTPException(404, "管理员不存在")
    return "admin.list"


def token_digest(token):
    return hashlib.sha256(token.encode()).hexdigest()


def start_session(data):
    with open_database() as connection:
        member = connection.execute(CALLS["member_hash"], {"username": data.username}).fetchone()
        stored = member["password_hash"] if member else None
        if not check_password(data.password, stored):
            return None
        token = secrets.token_urlsafe(32)
        result = connection.execute(CALLS["member_start"], {
            "user_id": member["user_id"], "password_hash": stored, "token_hash": token_digest(token),
        }).fetchone()
        return token if result["started"] else None


def workspace(token, tenant_id):
    with open_database() as connection:
        return connection.execute(CALLS["member_workspace"], {
            "token_hash": token_digest(token), "tenant_id": tenant_id,
        }).fetchone()["workspace"]


def end_session(token):
    with open_database() as connection:
        connection.execute(CALLS["member_end"], {"token_hash": token_digest(token)})


def set_cookie(response, request, name, value, lifetime):
    response.set_cookie(
        name, value, max_age=lifetime, httponly=True, samesite="strict",
        secure=request.url.scheme == "https", path="/app",
    )
