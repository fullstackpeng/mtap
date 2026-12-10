import hmac
import logging
from urllib.parse import parse_qsl
from uuid import uuid4

import psycopg
from fastapi import HTTPException, Request
from fastapi.responses import RedirectResponse
from pydantic import ValidationError
from starlette.concurrency import run_in_threadpool

from web.auth import admin_session, portal
from web.features.registry import FORM_OPERATIONS, READ_ACTIONS, WRITE_ACTIONS
from web.features.tenants.schemas import TenantListInput
from web.http.details import open_detail
from web.http.forms import open_operation
from web.http.management import operation_return_params, process
from web.http.render import app_url, navigation_params, render, templates
from web.schemas import EnabledListInput

logger = logging.getLogger(__name__)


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


async def dispatch(request: Request):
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
    request.state.tenant_return = navigation_params(values, "list_", TenantListInput)
    request.state.application_return = navigation_params(values, "application_list_", EnabledListInput)
    audit_deep_link = action == "audit.list" and values.get("operation_id")
    if not is_write and (action == "operation.detail" or audit_deep_link):
        detail_values = dict(values, source="audit") if audit_deep_link else values
        try:
            context, section = await run_in_threadpool(open_detail, detail_values)
        except (HTTPException, ValidationError) as exc:
            message = exc.detail if isinstance(exc, HTTPException) else "详情参数无效"
            status = exc.status_code if isinstance(exc, HTTPException) else 422
            return render(request, identity, status=status, error=message)
        except psycopg.Error as exc:
            logger.warning("Request %s could not open detail (SQLSTATE %s)", request_id, exc.sqlstate)
            return render(request, identity, status=503, error="数据库查询失败，请稍后重试")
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
    allowed = WRITE_ACTIONS if is_write else READ_ACTIONS
    spec = allowed.get(action)
    if spec is None:
        status = 405 if action in READ_ACTIONS or action in WRITE_ACTIONS else 404
        response = render(request, identity, status=status, error="操作不可用")
        if status == 405:
            response.headers["Allow"] = "GET" if action in READ_ACTIONS else "POST"
        return response
    if is_write and not hmac.compare_digest(str(values.get("csrf", "")).encode(), identity[1].encode()):
        return render(request, identity, status=403, error="表单校验失败，请刷新页面后重试")
    try:
        payload = dict(values)
        data = spec.schema.model_validate(payload)
        tenant_filters = TenantListInput.model_validate(payload) if from_tenant_list else None
        form_spec = FORM_OPERATIONS.get(action) if is_write else None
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
        if spec.reauthenticate and spec.reauthenticate(data, identity[0]):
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
