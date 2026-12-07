SET LOCAL client_encoding = 'UTF8';

COMMENT ON FUNCTION common.touch_updated_at()
IS '更新行时，将 updated_at 设为当前语句的开始时间。';

COMMENT ON FUNCTION platform.enforce_tenant_status()
IS '校验租户初始状态和生命周期流转，非法流转抛出 MT006。';

COMMENT ON FUNCTION platform.enforce_organization_tree()
IS '按租户串行检查组织树变更，禁止循环引用和修改组织标识。';

COMMENT ON FUNCTION platform.set_tenant_status(uuid, text)
IS '内部函数，按租户 UUID 修改状态。租户不存在时抛出 MT001。';

COMMENT ON FUNCTION platform.set_tenant_application_enabled(uuid, uuid, boolean)
IS '内部函数，开通或关闭租户应用。开通要求租户有效且应用全局启用，关闭保留绑定记录和配置。';

COMMENT ON FUNCTION platform.resolve_config(text, uuid, uuid)
IS '按租户应用、租户、全局的顺序解析配置值。键不存在时返回 NULL。';

COMMENT ON FUNCTION platform.get_config(text, uuid, uuid)
IS '读取指定作用域的有效配置。省略租户或应用 UUID 时，按可用作用域解析。';

COMMENT ON FUNCTION platform.set_config(text, jsonb, uuid, uuid)
IS '写入全局、租户或租户应用配置，受配置类型及覆盖规则约束。';

COMMENT ON FUNCTION platform.create_tenant(text, text)
IS '按编码和名称创建待激活租户，返回租户 UUID。';

COMMENT ON FUNCTION platform.update_tenant(uuid, text)
IS '按租户 UUID 修改名称，并返回更新后的租户记录。';

COMMENT ON FUNCTION platform.register_application(text, text)
IS '按编码和名称注册全局应用，返回应用 UUID。';

COMMENT ON FUNCTION platform.set_application_enabled(uuid, boolean)
IS '设置应用的全局启用状态，并返回更新后的应用记录。';

COMMENT ON FUNCTION platform.activate_tenant(uuid)
IS '激活待激活或已停用的租户。已激活时可重复调用。';

COMMENT ON FUNCTION platform.suspend_tenant(uuid)
IS '停用已激活的租户，保留已有数据。已停用时可重复调用。';

COMMENT ON FUNCTION platform.archive_tenant(uuid)
IS '归档已激活或已停用的租户。归档状态不可恢复。';

COMMENT ON FUNCTION platform.enable_application(uuid, uuid)
IS '为指定租户开通或重新启用应用。';

COMMENT ON FUNCTION platform.disable_application(uuid, uuid)
IS '关闭指定租户的应用，保留绑定和配置。';

COMMENT ON FUNCTION platform.create_organization(uuid, text, text, uuid)
IS '在租户内创建组织并返回组织 UUID。父组织为空时创建根组织。';

COMMENT ON FUNCTION platform.move_organization(uuid, uuid, uuid)
IS '调整组织的父节点，父组织为空时移到根层。返回更新后的组织记录。';

COMMENT ON FUNCTION platform.set_organization_enabled(uuid, uuid, boolean)
IS '设置租户内组织的启用状态，并返回更新后的组织记录。';

COMMENT ON FUNCTION platform.remove_organization_member(uuid, uuid, uuid)
IS '移除用户与指定组织的归属关系，保留租户成员关系。';

COMMENT ON FUNCTION platform.add_organization_member(uuid, uuid, uuid)
IS '将有效租户成员加入同租户的启用组织；已有归属时可重复调用。';

COMMENT ON FUNCTION auth.create_user(text, text)
IS '按用户名和显示名称创建全局用户，返回用户 UUID。';

COMMENT ON FUNCTION auth.set_user_enabled(uuid, boolean)
IS '设置全局用户的启用状态，并返回更新后的用户记录。';

COMMENT ON FUNCTION auth.add_tenant_user(uuid, uuid)
IS '为全局用户建立或重新激活指定租户的成员关系。';

COMMENT ON FUNCTION auth.remove_tenant_user(uuid, uuid)
IS '将指定租户的成员关系标记为失效，保留已有组织归属记录。';

COMMENT ON FUNCTION auth.bind_login(regrole, uuid)
IS '将符合条件的 PostgreSQL 登录角色绑定到指定全局用户。';

COMMENT ON FUNCTION auth.unbind_login(regrole)
IS '解除 PostgreSQL 登录角色与全局用户的绑定。';

COMMENT ON FUNCTION auth.register_permission(uuid, text)
IS '为指定应用注册全局唯一的权限编码，返回权限 UUID。';

COMMENT ON FUNCTION auth.create_role(uuid, text)
IS '在指定租户内创建自定义业务角色，返回角色 UUID。';

COMMENT ON FUNCTION auth.assign_role(uuid, uuid, uuid)
IS '将同一租户的业务角色授予指定租户成员。';

COMMENT ON FUNCTION auth.unassign_role(uuid, uuid, uuid)
IS '移除指定租户成员与业务角色的关联。';

COMMENT ON FUNCTION auth.grant_permission(uuid, uuid, uuid, uuid)
IS '将指定应用的权限授予租户业务角色，并校验租户与应用的绑定关系。';

COMMENT ON FUNCTION auth.revoke_permission(uuid, uuid, uuid, uuid)
IS '撤销指定租户业务角色的应用权限。';

COMMENT ON FUNCTION auth.set_context(uuid, uuid, uuid)
IS '根据会话登录身份校验租户、应用和请求 UUID，为当前事务建立可信上下文。';

COMMENT ON FUNCTION auth.clear_context()
IS '清除当前会话在本事务中的可信上下文。';

COMMENT ON FUNCTION auth.current_context()
IS '内部函数，返回有效事务上下文中的用户、租户、应用和请求 UUID；无效时返回空结果。';

COMMENT ON FUNCTION auth.current_user_id()
IS '返回当前可信上下文中的全局用户 UUID，无有效上下文时返回 NULL。';

COMMENT ON FUNCTION auth.current_tenant_id()
IS '返回当前可信上下文中的租户 UUID，无有效上下文时返回 NULL。';

COMMENT ON FUNCTION auth.current_application_id()
IS '返回当前可信上下文中的应用 UUID，无有效上下文时返回 NULL。';

COMMENT ON FUNCTION auth.has_permission(text)
IS '检查当前用户在当前租户及应用内是否拥有指定权限；无有效上下文时返回 false。';

COMMENT ON FUNCTION auth.require_permission(text)
IS '要求当前上下文具有指定权限；上下文无效抛出 MT008，权限不足抛出 MT005。';

COMMENT ON FUNCTION audit.capture_row_change()
IS '审计触发器，记录行操作和白名单字段快照。审计记录与业务写入同事务提交。';
