import os

from fastapi import HTTPException
from pydantic import TypeAdapter

from web.actions import FormValues
from web.db import open_connection
from web.features.registry import FORM_OPERATIONS, READ_ACTIONS
from web.http.form_fields import FIELDS
from web.http.management import operation_return_params


def open_operation(values):
    action = values.get("operation")
    operation = FORM_OPERATIONS.get(action)
    if operation is None:
        raise HTTPException(404, "操作不存在")
    if os.environ.get("MTAP_WEB_READ_ONLY") == "1":
        raise HTTPException(403, "当前连接仅开放真实数据查询")
    page = READ_ACTIONS[operation.page]
    scope_fields = page.schema.model_fields
    scope_params = {key: values[key] for key in scope_fields if values.get(key)}
    return_params = operation_return_params(operation.page, values)
    scope = page.schema.model_validate({**scope_params, **return_params})
    fixed = {
        key: TypeAdapter(FIELDS[key].type).validate_python(values[key])
        for key in operation.fields if values.get(key) and key != "password"
    }
    with open_connection() as connection:
        context = page.handler(connection, scope)
        form_values = operation.prepare(connection, context, fixed) if operation.prepare else FormValues()
        context.update(form_values.context, operation_options=form_values.options)
    modal = len(operation.fields) - len(fixed) < 3
    action_label = operation.label
    if "enabled" in fixed and operation.subject:
        action_label = ("启用" if fixed["enabled"] else "停用") + operation.subject
    return dict(context, form_view=True, form_action=action, operation=operation, form_label=action_label, fixed=fixed,
                defaults=form_values.defaults, form_modal=modal, form_scope=scope.model_dump(exclude_none=True),
                return_params=return_params)
