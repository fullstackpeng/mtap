import hmac
import logging
import os
from pathlib import Path
from typing import Annotated, Literal
from urllib.parse import parse_qsl, urlencode
from uuid import UUID, uuid4

import psycopg
from fastapi import FastAPI, HTTPException, Request
from fastapi.responses import RedirectResponse
from fastapi.templating import Jinja2Templates
from psycopg.rows import dict_row
from starlette.concurrency import run_in_threadpool
from pydantic import BaseModel, StringConstraints, TypeAdapter, ValidationError

from web import admin_session, identity as accounts, operations, pages, portal

ROOT = Path(__file__).resolve().parents[1]
templates = Jinja2Templates(directory=ROOT / "web" / "templates")
app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)
logger = logging.getLogger(__name__)
STATUSES = {"PENDING": "待激活", "ACTIVE": "运行中", "SUSPENDED": "已暂停", "ARCHIVED": "已归档"}
STATUS_COLORS = {
    "PENDING": "text-blue-700",
    "ACTIVE": "text-emerald-700",
    "SUSPENDED": "text-amber-800",
    "ARCHIVED": "text-slate-600",
}
TRANSITIONS = {
    "PENDING": ("activate",),
    "ACTIVE": ("suspend", "archive"),
    "SUSPENDED": ("activate", "archive"),
    "ARCHIVED": (),
}
BUTTONS = {"activate": "激活", "suspend": "暂停", "archive": "归档"}

CALLS = {
    key: (ROOT / "sql" / "web" / f"tenant_{key}.sql").read_text(encoding="ascii")
    for key in ("search", "detail", "create", "rename", *BUTTONS)
}
Text = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1)]


class ListInput(pages.PageInput):
    q: Annotated[str, StringConstraints(strip_whitespace=True, max_length=160)] = ""
    status: Literal["", "PENDING", "ACTIVE", "SUSPENDED", "ARCHIVED"] = ""


class TenantInput(BaseModel):
    code: Text


class TenantNameInput(TenantInput):
    name: Text


READS = {
    "tenant.list": ListInput,
    "tenant.detail": TenantInput,
    "application.list": pages.EnabledListInput,
    **pages.READS,
}
WRITES = {
    **operations.MODELS,
    **accounts.WRITES,
    "tenant.create": TenantNameInput,
    "tenant.rename": TenantNameInput,
    **{f"tenant.{key}": TenantInput for key in BUTTONS},
}


def app_url(action: str, **params: object) -> str:
    return "/app?" + urlencode({"action": action, **params})


def read_page(connection, action: str, data: BaseModel) -> dict:
    if action == "application.list":
        page = pages.enabled_list(connection, "application_search", data)
        return {"applications": page["items"], **pages.pagination_context(page, data)}
    if action == "tenant.list":
        page = connection.execute(CALLS["search"], {
            **data.model_dump(), "page_size": int(data.page_size),
        }).fetchone()
        return {"tenants": page["items"], **pages.pagination_context(page, data)}
    if action in pages.READS and not action.startswith("tenant."):
        return pages.read_page(connection, action, data, None)
    tenant = get_tenant(connection, data.code)
    if action in pages.READS:
        return pages.read_page(connection, action, data, tenant)
    return {"tenant": tenant}


def get_tenant(connection, code):
    tenant = connection.execute(CALLS["detail"], {"code": code}).fetchone()
    if tenant is None:
        raise HTTPException(404, "租户不存在")
    return tenant


def write_tenant(connection, action: str, data: TenantInput) -> None:
    operation = action.removeprefix("tenant.")
    if operation == "create":
        connection.execute(CALLS[operation], data.model_dump())
        return
    tenant = get_tenant(connection, data.code)
    params = {"id": tenant["id"]}
    if operation == "rename":
        params["name"] = data.name
    result = connection.execute(CALLS[operation], params)
    if operation == "rename" and result.fetchone() is None:
        raise HTTPException(404, "租户不存在")


OPERATION_RETURN_KEYS = {
    "application.list": ("q", "enabled", "page", "page_size"),
    "user.list": ("q", "enabled", "page", "page_size"),
    "tenant.applications": ("q", "page", "page_size"),
    "tenant.members": ("q", "page", "page_size", "active_only"),
    "admin.list": ("q", "page", "page_size"),
    "tenant.config": ("q", "page", "page_size"),
    "config.system": ("q", "page", "page_size"),
    "application.permissions": ("q", "page", "page_size"),
    "tenant.organizations": ("organization_id",),
    "tenant.roles": ("q", "page", "page_size", "role_id"),
}


def operation_return_params(action, values):
    return {
        field: values[f"return_{field}"]
        for field in OPERATION_RETURN_KEYS.get(action, ())
        if values.get(f"return_{field}") not in (None, "")
    }


def process(action, data, is_write, username=None, request_id=None, tenant_filters=None, return_filters=None):
    dsn_key = "MTAP_WEB_AUDIT_DSN" if action == "audit.list" else "MTAP_WEB_DATABASE_DSN"
    dsn = os.environ.get(dsn_key)
    if not dsn:
        raise HTTPException(503, "审计数据库连接尚未配置" if action == "audit.list" else "管理端数据库尚未配置")
    read_only = os.environ.get("MTAP_WEB_READ_ONLY") == "1"
    if is_write and read_only:
        raise HTTPException(403, "当前连接仅开放真实数据查询")
    target = {}
    with psycopg.connect(dsn, row_factory=dict_row, connect_timeout=5) as connection:
        if is_write:
            accounts.mark_request(connection, username, request_id)
        if action in accounts.WRITES:
            action = accounts.apply(connection, action, data, os.environ.get("MTAP_WEB_ADMIN_USER"))
            data = READS[action]()
        elif action in operations.OPERATIONS:
            tenant = get_tenant(connection, data.code) if hasattr(data, "code") else None
            action, target = operations.execute(connection, action, data, tenant)
            data = READS[action].model_validate(target)
        elif is_write:
            write_tenant(connection, action, data)
            if tenant_filters is None:
                action, target = "tenant.detail", {"code": data.code}
            else:
                action, data = "tenant.list", tenant_filters
                target = tenant_filters.model_dump()
        if return_filters:
            target.update(return_filters)
            data = READS[action].model_validate(target)
        context = read_page(connection, action, data)
        if action == "audit.list" and os.environ.get("MTAP_WEB_DATABASE_DSN"):
            with accounts.open_database() as management_connection:
                context["audit_choices"] = pages.audit_filter_options(management_connection)
        if (tenant_filters or return_filters) and "pagination" in context:
            target["page"] = context["pagination"]["page_number"]
        return action, context, target


def open_operation(values):
    action = values.get("operation")
    operation = operations.FORM_OPERATIONS.get(action)
    if operation is None:
        raise HTTPException(404, "操作不存在")
    if os.environ.get("MTAP_WEB_READ_ONLY") == "1":
        raise HTTPException(403, "当前连接仅开放真实数据查询")
    scope_fields = READS[operation.page].model_fields
    scope_params = {key: values[key] for key in scope_fields if values.get(key)}
    return_params = operation_return_params(operation.page, values)
    scope = READS[operation.page].model_validate({**scope_params, **return_params})
    fixed = {
        key: TypeAdapter(operations.FIELDS[key].type).validate_python(values[key])
        for key in operation.fields if values.get(key) and key != "password"
    }
    with accounts.open_database() as connection:
        context = read_page(connection, operation.page, scope)
        options = pages.operation_options(connection, operation.page, context, action, fixed)
        if operation.page in ("tenant.config", "config.system"):
            tenant = context.get("tenant")
            configs = pages.query(connection, "config_list", tenant_id=tenant["id"] if tenant else None,
                                  application_id=context["application_id"])
            context["config_types"] = {row["key"]: row["value_type"] for row in configs}
            options["key"] = [(row["key"], row["description"] or row["key"]) for row in configs]
        if "username" in fixed and operation.page == "admin.list":
            options["username"] = [(row["username"], row["username"])
                                   for row in connection.execute(accounts.CALLS["admin_list"]).fetchall()]
        context.update(operation_options=options)
    modal = len(operation.fields) - len(fixed) < 3
    defaults = {}
    if action == "tenant.rename":
        defaults["name"] = context["tenant"]["name"]
    elif action == "app_rename" and "application_id" in fixed:
        defaults["name"] = dict(options.get("application_id", [])).get(fixed["application_id"], "")
    elif action == "user_rename" and "user_id" in fixed:
        user = next((row for row in context["records"] if row["id"] == str(fixed["user_id"])), None)
        if user:
            defaults["display_name"] = user["display_name"]
    elif action == "org_rename" and context.get("detail"):
        defaults["name"] = context["detail"]["name"]
    elif action == "role_rename" and context.get("detail"):
        defaults["role_code"] = context["detail"]["code"]
    elif action in ("config_set", "system_config_set") and "key" in fixed:
        config = next((row for row in configs if row["key"] == fixed["key"]), None)
        if config:
            defaults["value"] = config["value"]
    action_label = operation.label
    if "enabled" in fixed:
        action_label = ("启用" if fixed["enabled"] else "停用") + {
            "app_toggle": "应用", "user_toggle": "用户", "org_toggle": "组织", "admin.status": "管理员",
        }.get(action, "记录")
    return dict(context, form_view=True, form_action=action, operation=operation, form_label=action_label, fixed=fixed,
                defaults=defaults, form_modal=modal, form_scope=scope.model_dump(exclude_none=True),
                return_params=return_params)


def open_detail(values):
    source = values.get("source")
    if source == "audit":
        payload = {key: values[key] for key in pages.AuditInput.model_fields if values.get(key)}
        data = pages.AuditInput.model_validate(payload)
        if not data.operation_id:
            raise HTTPException(422, "请选择审计记录")
        _, context, _ = process("audit.list", data, False)
        back = app_url("audit.list", **data.model_dump(exclude_none=True, exclude={"operation_id"}))
        return {"detail_view": source, "detail_title": "变更快照", "detail_back": back,
                "change": context.get("change"), "detail_rows": []}, "audit.list"
    with accounts.open_database() as connection:
        if source == "permission":
            app_id = TypeAdapter(UUID).validate_python(values.get("application_id"))
            permission_id = TypeAdapter(UUID).validate_python(values.get("permission_id"))
            records = pages.query(connection, "application_permissions", application_id=app_id)
            permission = pages.select_record(records, "id", permission_id, "权限不存在")
            parent_filters = navigation_params(values, "application_list_", pages.EnabledListInput)
            app_nav = {f"application_list_{key}": value for key, value in parent_filters.items()}
            return {"detail_view": source, "detail_title": permission["code"],
                    "detail_back": app_url("application.permissions", application_id=app_id, **app_nav),
                    "detail_rows": [("权限编码", permission["code"])]}, "application.permissions"
        if source == "config":
            code = values.get("code")
            app_id = TypeAdapter(UUID).validate_python(values["application_id"]) if values.get("application_id") else None
            tenant = get_tenant(connection, code) if code else None
            scope = {"tenant_id": tenant["id"] if tenant else None, "application_id": app_id}
            records = pages.query(connection, "config_list", **scope)
            config = pages.select_record(records, "key", values.get("key"), "配置不存在")
            page = "tenant.config" if tenant else "config.system"
            target = {"code": code} if tenant else {}
            if app_id:
                target["application_id"] = app_id
            target.update({f"list_{key}": value for key, value in navigation_params(values, "list_", ListInput).items()})
            return {"detail_view": source, "detail_title": config["key"], "detail_back": app_url(page, **target),
                    "detail_rows": [("说明", config["description"]), ("类型", config["value_type"])],
                    "config": config}, page
    raise HTTPException(404, "详情不存在")


def navigation_params(values, prefix, model_type):
    payload = {key: values[f"{prefix}{key}"] for key in model_type.model_fields if f"{prefix}{key}" in values}
    if not payload:
        return {}
    try:
        model = model_type.model_validate(payload)
    except ValidationError:
        return {}
    return model.model_dump()


def render(request, identity, *, status=200, error=None, modal_fragment=False, **context):
    partial = request.headers.get("HX-Request") == "true" and not request.headers.get("HX-History-Restore-Request")
    tenant_return = getattr(request.state, "tenant_return", {})
    application_return = getattr(request.state, "application_return", {})
    tenant_nav = {f"list_{key}": value for key, value in tenant_return.items()}
    response = templates.TemplateResponse(
        request=request,
        name="management_form.html" if modal_fragment else ("workspace.html" if partial else "layout.html"),
        context={
            "username": identity[0], "csrf": identity[1], "url": app_url,
            "tenant_nav": tenant_nav, "tenant_back": app_url("tenant.list", **tenant_return),
            "application_back": app_url("application.list", **application_return),
            "application_nav": {f"application_list_{key}": value for key, value in application_return.items()},
            "statuses": STATUSES, "status_colors": STATUS_COLORS, "transitions": TRANSITIONS, "buttons": BUTTONS,
            "error": error, "operation_specs": operations.FORM_OPERATIONS,
            "fields": operations.FIELDS, "bootstrap_username": os.environ.get("MTAP_WEB_ADMIN_USER"),
            "readonly": os.environ.get("MTAP_WEB_READ_ONLY") == "1",
            **context,
        },
        status_code=status,
        headers={"Cache-Control": "no-store", "Vary": "HX-Request, HX-History-Restore-Request"},
    )
    if error and partial:
        response.headers["HX-Retarget"] = getattr(request.state, "feedback_target", "#feedback")
        response.headers["HX-Reswap"] = "innerHTML"
    return response


async def read_form(request: Request) -> dict[str, str]:
    content_type = request.headers.get("content-type", "").split(";", maxsplit=1)[0].strip().lower()
    if content_type != "application/x-www-form-urlencoded":
        raise HTTPException(415, "表单格式不受支持")
    body = bytearray()
    async for chunk in request.stream():
        if len(body) + len(chunk) > 16_384:
            raise HTTPException(413, "表单内容过大")
        body.extend(chunk)
    try:
        return dict(parse_qsl(body.decode(), keep_blank_values=True, max_num_fields=16, errors="strict"))
    except ValueError:
        raise HTTPException(400, "表单编码无效")


@app.api_route("/app", methods=["GET", "POST"])
async def manage(request: Request):
    is_write = request.method == "POST"
    values = await read_form(request) if is_write else request.query_params
    action = values.get("action", "" if is_write else "tenant.list")
    if action in portal.ACTIONS:
        return await portal.handle(request, action, values, templates)
    if action in admin_session.ACTIONS:
        return await admin_session.handle(request, action, values, templates)
    try:
        identity = await run_in_threadpool(admin_session.current_identity, admin_session.session_token(request))
    except psycopg.Error as exc:
        raise HTTPException(503, "管理端身份验证暂不可用") from exc
    if identity is None:
        return admin_session.login_redirect(request, preserve_destination=True)
    request_id = uuid4()
    request.state.tenant_return = navigation_params(values, "list_", ListInput)
    request.state.application_return = navigation_params(values, "application_list_", pages.EnabledListInput)
    audit_deep_link = action == "audit.list" and values.get("operation_id")
    if not is_write and (action == "operation.detail" or audit_deep_link):
        detail_values = dict(values, source="audit") if audit_deep_link else values
        try:
            context, section = await run_in_threadpool(open_detail, detail_values)
        except (HTTPException, ValidationError) as exc:
            message = exc.detail if isinstance(exc, HTTPException) else "详情参数无效"
            status = exc.status_code if isinstance(exc, HTTPException) else 422
            return render(request, identity, status=status, error=message)
        return render(request, identity, current_action=section, **context)
    if action == "operation.form" and not is_write:
        try:
            context = await run_in_threadpool(open_operation, values)
        except (HTTPException, ValidationError) as exc:
            message = exc.detail if isinstance(exc, HTTPException) else "操作参数无效"
            status = exc.status_code if isinstance(exc, HTTPException) else 422
            if request.headers.get("HX-Target") == "management-editor":
                request.state.feedback_target = "#management-editor"
            return render(request, identity, status=status, error=message)
        except psycopg.Error as exc:
            logger.warning("Request %s could not open form (SQLSTATE %s)", request_id, exc.sqlstate)
            request.state.feedback_target = "#management-editor"
            return render(request, identity, status=503, error="数据库查询失败，请稍后重试")
        modal = context["form_modal"] and request.headers.get("HX-Target") == "management-editor"
        return render(request, identity, modal_fragment=modal, current_action=context["operation"].page, **context)
    from_tenant_list = is_write and action.startswith("tenant.") and values.get("return_to") == "tenant.list"
    if from_tenant_list and action in ("tenant.create", "tenant.rename"):
        request.state.feedback_target = "#tenant-form-feedback"
    elif is_write and values.get("form_feedback") == "management":
        request.state.feedback_target = "#management-form-feedback"
    allowed = WRITES if is_write else READS
    if action not in allowed:
        status = 405 if action in READS or action in WRITES else 404
        response = render(request, identity, status=status, error="操作不可用")
        if status == 405:
            response.headers["Allow"] = "GET" if action in READS else "POST"
        return response
    if is_write and not hmac.compare_digest(str(values.get("csrf", "")).encode(), identity[1].encode()):
        return render(request, identity, status=403, error="表单校验失败，请刷新页面后重试")
    try:
        payload = dict(values)
        if is_write and action in operations.OPERATIONS:
            payload = {key: value for key, value in payload.items()
                       if value != "" or key not in ("parent_id", "scope_application_id")}
        if action == "audit.list":
            payload = {key: value for key, value in payload.items()
                       if value != "" or key not in ("tenant_id", "user_id", "request_id", "operation_id")}
        data = allowed[action].model_validate(payload)
        tenant_filters = ListInput.model_validate(payload) if from_tenant_list else None
        form_spec = operations.FORM_OPERATIONS.get(action) if is_write else None
        return_filters = operation_return_params(form_spec.page, values) if form_spec else None
        page, context, target = await run_in_threadpool(
            process, action, data, is_write, identity[0], request_id, tenant_filters, return_filters,
        )
    except ValidationError:
        return render(request, identity, status=422, error="请检查必填字段、筛选条件或页码")
    except HTTPException as exc:
        return render(request, identity, status=exc.status_code, error=exc.detail)
    except psycopg.Error as exc:
        errors = {
            "23505": (409, "编码或名称已存在"),
            "23503": (409, "关联对象不存在，或仍被其他记录引用"),
            "23514": (422, "输入不符合数据库约束"),
            "MT004": (409, "成员或账号状态不允许此操作"),
            "MT001": (404, "租户不存在"),
            "MT006": (409, "当前状态或参数不允许此操作"),
            "42501": (403, "数据库账号无权执行此操作"),
        }
        status, message = errors.get(exc.sqlstate, (503, "数据库操作失败，请稍后重试"))
        if status == 503:
            logger.warning("Request %s action %s failed (SQLSTATE %s)", request_id, action, exc.sqlstate)
        return render(request, identity, status=status, error=message)

    if is_write:
        if action == "admin.reset" and data.username == identity[0]:
            return admin_session.login_redirect(request)
        if page.startswith("tenant.") and page != "tenant.list":
            target.update({f"list_{key}": value for key, value in request.state.tenant_return.items()})
        if page == "application.permissions":
            target.update({f"application_list_{key}": value for key, value in request.state.application_return.items()})
        location = app_url(page, **target)
        if request.headers.get("HX-Request") != "true":
            return RedirectResponse(location, status_code=303, headers={
                "Cache-Control": "no-store", "X-Request-ID": str(request_id),
            })
        response = render(request, identity, **context, current_action=page, notice="操作已保存")
        response.headers["HX-Push-Url"] = location
        response.headers["X-Request-ID"] = str(request_id)
        return response
    return render(request, identity, **context, current_action=page)
