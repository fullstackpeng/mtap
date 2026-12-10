from functools import partial

from fastapi import HTTPException

from web.actions import DetailAction, DetailResult, Operation, ReadAction, WriteAction
from web.db import execute_operation, require_record
from web.features.applications.actions import list_bindings
from web.features.roles.forms import prepare_assignment, prepare_permission, prepare_role
from web.features.roles.queries import CALLS, list_role_permissions, list_roles, query
from web.features.roles.schemas import (
    ApplicationPermissionsPage, PermissionDetail, PermissionRegister, RoleAssignment,
    RoleCreate, RoleInput, RolePage, RolePermission, RoleRename,
)
from web.features.tenants.actions import execute_tenant_operation, get_tenant
from web.pagination import pagination_context

ROLE_PAGE = "tenant.roles"
PERMISSIONS_PAGE = "application.permissions"


def role_page(connection, data: RolePage):
    tenant = get_tenant(connection, data.code)
    tenant_id = tenant["id"]
    page = query(connection, "search", tenant_id=tenant_id, q=data.q,
                 page=data.page, page_size=int(data.page_size))[0]
    context = {"section": ROLE_PAGE, "tenant": tenant, "records": page["items"],
               **pagination_context(page, data)}
    if data.role_id is not None:
        context["detail"] = require_record(list_roles(connection, tenant_id), "id", data.role_id, "角色不存在")
        context["related"] = list_role_permissions(connection, tenant_id, data.role_id)
    return context


def permissions_page(connection, data: ApplicationPermissionsPage):
    page = query(connection, "search_application_permissions", application_id=data.application_id,
                 q=data.q, page=data.page, page_size=int(data.page_size))[0]
    return {"section": PERMISSIONS_PAGE, "application_id": data.application_id, "records": page["items"],
            **pagination_context(page, data)}


def permission_detail(connection, data: PermissionDetail):
    parent = PERMISSIONS_PAGE
    params = {"application_id": data.application_id}
    if data.code and data.role_id:
        tenant = get_tenant(connection, data.code)
        rows = list_role_permissions(connection, tenant["id"], data.role_id)
        rows = [row for row in rows if row["application_id"] == data.application_id]
        parent, params = ROLE_PAGE, {"code": data.code, "role_id": data.role_id}
    else:
        rows = query(connection, "list_application_permissions", application_id=data.application_id)
    permission = require_record(rows, "id", data.permission_id, "权限不存在")
    return DetailResult(parent, params, {
        "detail_title": permission["code"], "detail_rows": [("权限编码", permission["code"])],
    })


def register_permission(connection, data: PermissionRegister):
    execute_operation(connection, CALLS["register_permission"], data.model_dump())
    return {"application_id": data.application_id}


def grant_role_permission(connection, data: RolePermission):
    tenant = get_tenant(connection, data.code)
    if not any(row["application_id"] == data.application_id and row["effective_enabled"]
               for row in list_bindings(connection, tenant["id"])):
        raise HTTPException(409, "该应用尚未对当前租户生效。请到租户详情的「应用」检查开通状态。")
    return execute_tenant_operation(CALLS["grant_permission"], connection, data)


READ_ACTIONS = {
    ROLE_PAGE: ReadAction(
        RolePage, role_page, "pages/roles/list.html",
        return_fields=("q", "page", "page_size", "role_id"),
    ),
    PERMISSIONS_PAGE: ReadAction(
        ApplicationPermissionsPage, permissions_page, "pages/roles/application_permissions.html",
        return_fields=("q", "page", "page_size"),
    ),
}
DETAIL_ACTIONS = {"permission": DetailAction(PermissionDetail, permission_detail)}
WRITE_ACTIONS = {
    "role_create": WriteAction(
        RoleCreate, partial(execute_tenant_operation, CALLS["create"]), ROLE_PAGE,
        Operation(ROLE_PAGE, "创建角色", ("role_code",)),
    ),
    "role_rename": WriteAction(
        RoleRename, partial(execute_tenant_operation, CALLS["rename"]), ROLE_PAGE,
        Operation(ROLE_PAGE, "修改角色编码", ("role_id", "role_code"), prepare=prepare_role),
    ),
    "role_delete": WriteAction(
        RoleInput, partial(execute_tenant_operation, CALLS["delete"]), ROLE_PAGE,
        Operation(ROLE_PAGE, "删除角色", ("role_id",), confirm=True, prepare=prepare_role),
    ),
    "role_assign": WriteAction(
        RoleAssignment, partial(execute_tenant_operation, CALLS["assign"]), ROLE_PAGE,
        Operation(ROLE_PAGE, "分配成员角色", ("user_id", "role_id"), prepare=partial(prepare_assignment, removing=False)),
    ),
    "role_unassign": WriteAction(
        RoleAssignment, partial(execute_tenant_operation, CALLS["unassign"]), ROLE_PAGE,
        Operation(ROLE_PAGE, "移除成员角色", ("user_id", "role_id"),
                  confirm=True, prepare=partial(prepare_assignment, removing=True)),
    ),
    "permission_register": WriteAction(
        PermissionRegister, register_permission, PERMISSIONS_PAGE,
        Operation(PERMISSIONS_PAGE, "注册应用权限", ("permission_code",)),
    ),
    "permission_grant": WriteAction(
        RolePermission, grant_role_permission, ROLE_PAGE,
        Operation(ROLE_PAGE, "授予角色权限", ("role_id", "application_id", "permission_id"),
                  prepare=partial(prepare_permission, granting=True)),
    ),
    "permission_revoke": WriteAction(
        RolePermission, partial(execute_tenant_operation, CALLS["revoke_permission"]), ROLE_PAGE,
        Operation(ROLE_PAGE, "撤销角色权限", ("role_id", "application_id", "permission_id"),
                  confirm=True, prepare=partial(prepare_permission, granting=False)),
    ),
}
