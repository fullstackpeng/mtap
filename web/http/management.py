import os

from fastapi import HTTPException

from web.db import open_connection
from web.features.audit.actions import mark_request
from web.features.registry import READ_ACTIONS, WRITE_ACTIONS


def operation_return_params(action, values):
    return {
        field: values[f"return_{field}"]
        for field in READ_ACTIONS[action].return_fields
        if values.get(f"return_{field}") not in (None, "")
    }


def process(action, data, is_write, username=None, request_id=None, tenant_filters=None, return_filters=None):
    if is_write and os.environ.get("MTAP_WEB_READ_ONLY") == "1":
        raise HTTPException(403, "当前连接仅开放真实数据查询")
    audit = not is_write and READ_ACTIONS[action].audit
    with open_connection(audit=audit) as connection:
        target = {}
        if is_write:
            mark_request(connection, username, request_id)
            spec = WRITE_ACTIONS[action]
            target = spec.handler(connection, data)
            action = spec.return_action
            if tenant_filters is not None:
                action = "tenant.list"
                target = tenant_filters.model_dump()
            if return_filters:
                target.update(return_filters)
            data = READ_ACTIONS[action].schema.model_validate(target)
        context = READ_ACTIONS[action].handler(connection, data)
        if (tenant_filters or return_filters) and "pagination" in context:
            target["page"] = context["pagination"]["page_number"]
        return action, context, target
