import asyncio
import json
import os
from typing import Annotated, Literal
from urllib.parse import urlencode
from uuid import UUID, uuid4

import psycopg
from fastapi import HTTPException, Request
from fastapi.responses import RedirectResponse, StreamingResponse
from psycopg.types.json import Jsonb
from pydantic import BaseModel, Field, StringConstraints, ValidationError, field_validator, model_validator
from starlette.concurrency import run_in_threadpool

from web.auth import identity
from web.db import load_sql, open_connection

PAGE_SIZE = 25
POLL_SECONDS = 2
Label = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=128)]
View = Literal["devices", "sites", "types", "type", "device", "points"]
Operation = Literal["site_create", "site_update", "type_create", "type_update", "template_create",
                    "template_update", "template_delete", "device_create", "device_update", "point_create", "point_update"]
NOTICES = {
    "saved": "已保存。",
    "invalid": "请检查输入的字段。",
    "forbidden": "当前账号无法执行此操作。",
    "duplicate": "编码已存在，或此 MQTT key 已绑定到其他点位。",
    "related": "厂区、设备类型或关联记录无法使用。",
    "unavailable": "暂时无法保存，请稍后重试。",
}


class Selection(BaseModel):
    view: View = "devices"
    site_id: UUID | None = None
    type_id: UUID | None = None
    device_id: UUID | None = None
    q: Annotated[str, StringConstraints(strip_whitespace=True, max_length=128)] = ""
    page: Annotated[int, Field(ge=1, le=100000)] = 1
    iot_notice: str = ""

    @field_validator("site_id", "type_id", "device_id", mode="before")
    @classmethod
    def normalize_selection(cls, value):
        return value or None


class Configuration(Selection):
    tenant_id: UUID
    operation: Operation
    id: UUID | None = None
    parent_id: UUID | None = None
    code: Label | None = None
    name: Label | None = None
    value_type: Literal["number", "boolean", "text"] = "number"
    unit: Annotated[str, StringConstraints(strip_whitespace=True, max_length=32)] = ""
    mqtt_key: Annotated[str, StringConstraints(max_length=256)] = ""
    stale_after_seconds: Annotated[int, Field(ge=1, le=604800)] | None = None
    enabled: bool = True

    @field_validator("stale_after_seconds", mode="before")
    @classmethod
    def normalize_stale_seconds(cls, value):
        return None if value == "" else value

    @model_validator(mode="after")
    def check_targets(self):
        if self.operation.endswith("_create"):
            if not self.code or not self.name:
                raise ValueError("Code and name are required")
        elif not self.id or (self.operation != "template_delete" and not self.name):
            raise ValueError("Object and name are required")
        if self.operation.startswith(("template_", "point_")) and not self.parent_id:
            raise ValueError("Parent object is required")
        if self.operation.startswith("device_") and not self.site_id:
            raise ValueError("Site is required")
        if self.operation == "device_create" and not self.type_id:
            raise ValueError("Device type is required")
        return self


def url(tenant, view="devices", **filters):
    query = {"action": "portal", "section": "iot", "tenant_id": tenant, "view": view}
    query.update({key: value for key, value in filters.items() if value is not None and value != ""})
    return "/app?" + urlencode(query)


def can_open(connection, params):
    return connection.execute(load_sql("iot/can_open"), params).fetchone()["allowed"]


def read(connection, selection, params):
    filter_devices = selection.view == "devices"
    directory = connection.execute(load_sql("iot/directory"), {
        **params, "q": selection.q if filter_devices else "",
        "site_id": selection.site_id if filter_devices else None,
        "type_id": selection.type_id if filter_devices else None,
        "offset": (selection.page - 1) * PAGE_SIZE if filter_devices else 0,
    }).fetchone()["directory"]
    if directory is None:
        return None
    directory["has_next"] = len(directory["devices"]) > PAGE_SIZE
    directory["devices"] = directory["devices"][:PAGE_SIZE]
    detail = None
    if selection.view == "type":
        detail = connection.execute(load_sql("iot/type"), {**params, "type_id": selection.type_id}).fetchone()["detail"]
    elif selection.view in ("device", "points"):
        detail = connection.execute(load_sql("iot/device"), {
            **params, "device_id": selection.device_id,
        }).fetchone()["detail"]
    if selection.view in ("type", "device", "points") and detail is None:
        directory["missing"] = True
    directory["detail"] = detail
    if detail and selection.view == "device" and detail["read_values"]:
        directory["snapshot"] = read_values(connection, params, selection.device_id)
    return directory


def read_values(connection, params, device):
    return connection.execute(load_sql("iot/values"), {
        **params, "device_id": device,
    }).fetchone()["points"]


def change(session, configuration):
    payload = configuration.model_dump(mode="json", include={
        "id", "parent_id", "site_id", "type_id", "code", "name",
        "value_type", "unit", "mqtt_key", "stale_after_seconds", "enabled",
    })
    with open_connection() as connection:
        return connection.execute(load_sql("iot/change"), {
            "token": identity.token_digest(session), "tenant": configuration.tenant_id,
            "operation": configuration.operation, "data": Jsonb(payload), "request_id": uuid4(),
        }).fetchone()["id"]


async def handle_change(session, values):
    try:
        selection = Selection.model_validate(values)
        tenant = identity.PortalSelection.model_validate(values).tenant_id
        if tenant is None:
            raise HTTPException(422, "请选择租户")
    except ValidationError as exc:
        raise HTTPException(422, "请检查租户及设备信息") from exc
    filters = {
        "device_id": selection.device_id, "type_id": selection.type_id if selection.view == "type" else None,
    }
    view = selection.view
    if os.environ.get("MTAP_WEB_READ_ONLY") == "1":
        notice = "forbidden"
    else:
        try:
            config = Configuration.model_validate(values)
            result = await run_in_threadpool(change, session, config)
            if config.operation == "device_create":
                view, filters = "device", {"device_id": result}
            elif config.operation == "type_create":
                view, filters = "type", {"type_id": result}
            notice = "saved"
        except ValidationError:
            notice = "invalid"
        except psycopg.Error as exc:
            notice = {
                "MT008": "forbidden", "23505": "duplicate", "23503": "related", "MT006": "related",
                "23514": "invalid",
            }.get(exc.sqlstate, "unavailable")
    return RedirectResponse(url(tenant, view, iot_notice=notice, **filters), status_code=303,
                            headers={"Cache-Control": "no-store"})


def snapshot(token, tenant, device):
    with open_connection() as connection:
        return read_values(connection, {"token": token, "tenant": tenant}, device)


async def events(request: Request, tenant_id: UUID, device_id: UUID):
    session = request.cookies.get(identity.SESSION_COOKIE, "")
    if not session:
        raise HTTPException(403, "当前账号无法读取实时值")
    token = identity.token_digest(session)
    first = await run_in_threadpool(snapshot, token, tenant_id, device_id)
    if first is None:
        raise HTTPException(403, "当前账号无法读取实时值")

    async def stream():
        previous = None
        points = first
        while not await request.is_disconnected():
            if points is None:
                yield "event: denied\ndata: {}\n\n"
                break
            content = json.dumps(points, ensure_ascii=False, separators=(",", ":"))
            if content != previous:
                yield f"event: values\ndata: {content}\n\n"
                previous = content
            else:
                yield ": keep-alive\n\n"
            await asyncio.sleep(POLL_SECONDS)
            if await request.is_disconnected():
                break
            try:
                points = await run_in_threadpool(snapshot, token, tenant_id, device_id)
            except psycopg.Error:
                break

    return StreamingResponse(stream(), media_type="text/event-stream", headers={
        "Cache-Control": "no-store", "X-Accel-Buffering": "no",
    })
