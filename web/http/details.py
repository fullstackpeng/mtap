from fastapi import HTTPException

from web.db import open_connection
from web.features.registry import DETAIL_ACTIONS, READ_ACTIONS
from web.features.tenants.schemas import TenantListInput
from web.http.management import operation_return_params
from web.http.render import app_url, navigation_params
from web.schemas import EnabledListInput


def open_detail(values):
    source = values.get("source")
    spec = DETAIL_ACTIONS.get(source)
    if spec is None:
        raise HTTPException(404, "详情不存在")
    payload = {key: values[key] for key in spec.schema.model_fields if values.get(key)}
    data = spec.schema.model_validate(payload)
    with open_connection(audit=spec.audit) as connection:
        detail = spec.handler(connection, data)

    parent = detail.parent_action
    extra = operation_return_params(parent, values)
    scope = READ_ACTIONS[parent].schema.model_validate({**extra, **detail.parent_params})
    filters = scope.model_dump(include=set(extra))
    target = {**filters, **detail.parent_params}
    if parent.startswith("tenant."):
        target.update({f"list_{key}": value for key, value in navigation_params(values, "list_", TenantListInput).items()})
    elif parent == "application.permissions":
        parent_filters = navigation_params(values, "application_list_", EnabledListInput)
        target.update({f"application_list_{key}": value for key, value in parent_filters.items()})

    return dict(detail.context, detail_view=source, detail_back=app_url(parent, **target)), parent
