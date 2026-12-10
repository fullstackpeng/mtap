import hashlib
import hmac
import secrets
from typing import Annotated
from uuid import UUID

from pydantic import BaseModel, StringConstraints

from web.db import load_sql, open_connection

LOGIN_USER = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=128)]
NEW_PASSWORD = Annotated[str, StringConstraints(min_length=12, max_length=128)]
PASSWORD = Annotated[str, StringConstraints(min_length=1, max_length=128)]


class AdminLogin(BaseModel):
    username: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=64)]
    password: PASSWORD


class PortalLogin(BaseModel):
    username: LOGIN_USER
    password: PASSWORD


class PortalSelection(BaseModel):
    tenant_id: UUID | None = None


CALLS = {
    key: load_sql(f"auth/{key}")
    for key in (
        "admin_hash", "admin_start", "admin_session", "admin_end",
        "member_hash", "member_start", "member_end", "member_workspace",
    )
}

SESSION_COOKIE = "mtap_member"
CSRF_COOKIE = "mtap_member_csrf"
SESSION_SECONDS = 8 * 60 * 60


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


def token_digest(token):
    return hashlib.sha256(token.encode()).hexdigest()


def start_session(data):
    with open_connection() as connection:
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
    with open_connection() as connection:
        return connection.execute(CALLS["member_workspace"], {
            "token_hash": token_digest(token), "tenant_id": tenant_id,
        }).fetchone()["workspace"]


def end_session(token):
    with open_connection() as connection:
        connection.execute(CALLS["member_end"], {"token_hash": token_digest(token)})


def set_cookie(response, request, name, value, lifetime):
    response.set_cookie(
        name, value, max_age=lifetime, httponly=True, samesite="strict",
        secure=request.url.scheme == "https", path="/app",
    )
