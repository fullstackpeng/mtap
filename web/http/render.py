import os
from pathlib import Path
from urllib.parse import urlencode

from fastapi.templating import Jinja2Templates
from pydantic import ValidationError

from web.features.registry import FORM_OPERATIONS, READ_ACTIONS
from web.features.tenants import actions as tenants
from web.http.form_fields import FIELDS

templates = Jinja2Templates(directory=Path(__file__).resolve().parents[1] / "templates")

def app_url(action: str, **params: object) -> str:
    return "/app?" + urlencode({"action": action, **params})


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
    action = READ_ACTIONS.get(context.get("current_action"))
    page_template = action.template if action else None
    tenant_template = page_template if context.get("tenant") is not None else None
    if tenant_template:
        page_template = "pages/tenants/frame.html"
    response = templates.TemplateResponse(
        request=request,
        name="components/operation_form.html" if modal_fragment else (
            "layouts/workspace.html" if partial else "layouts/platform.html"
        ),
        context={
            "username": identity[0], "csrf": identity[1], "url": app_url,
            "tenant_nav": tenant_nav, "tenant_back": app_url("tenant.list", **tenant_return),
            "application_back": app_url("application.list", **application_return),
            "application_nav": {f"application_list_{key}": value for key, value in application_return.items()},
            "page_template": page_template, "tenant_template": tenant_template,
            "statuses": tenants.STATUSES, "status_colors": tenants.STATUS_COLORS,
            "transitions": tenants.TRANSITIONS, "buttons": tenants.BUTTONS,
            "error": error, "operation_specs": FORM_OPERATIONS,
            "fields": FIELDS,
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
