# 数据库设计

以下是 V1.0 的逻辑设计，物理字段、索引和函数签名随迁移设计确定。

| 模块 | 数据与归属 |
|---|---|
| 租户与应用 | `platform.tenants` 和 `platform.applications` 为全局目录，`platform.tenant_applications` 按租户和应用记录授权 |
| 身份与成员 | `auth.users` 为全局身份，`auth.tenant_users` 按租户和用户记录成员身份及状态 |
| 组织 | `platform.organizations` 属于租户，`platform.organization_members` 将同租户的组织与租户成员关联 |
| RBAC | `auth.roles` 属于租户，`auth.permissions` 为应用权限目录，`auth.user_roles` 与 `auth.role_permissions` 记录授权关系 |
| 配置 | `platform.system_configs`、`platform.tenant_configs`、`platform.tenant_application_configs` 对应全局、租户及租户应用三级作用域 |
| 审计 | `audit.operation_logs` 和 `audit.data_change_logs` 保存操作归属与变更记录 |

租户编码和应用编码在各自的全局目录内唯一。租户内编码按租户约束唯一。关联租户对象时以包含 `tenant_id` 的复合外键引用对应唯一键，避免跨租户关联。组织树须拒绝跨租户父子关系和循环，循环检查需覆盖并发调整。

租户从 `PENDING` 进入 `ACTIVE`，可在 `ACTIVE` 与 `SUSPENDED` 之间切换，后两者均可进入 `ARCHIVED`。停用租户或关闭租户应用保留业务数据。状态转换、重复创建和并发更新须由数据库约束与事务共同保护。

主键采用 UUID，时间采用 TIMESTAMPTZ，金额采用 NUMERIC。按表需要设置审计字段、版本号和软删除字段。JSONB 用于扩展属性和带类型校验的配置值。配置解析从租户应用、租户到全局查找有效值，并校验上级的覆盖限制。

组织树变更按租户更新同一保护行，再检查祖先链。并发调整在默认隔离级别下依次检查最新组织树。快照隔离下发生写入冲突时，调用方重试事务。用户退出租户时将租户成员标记为失效，保留组织归属记录。新增组织归属要求用户、租户成员和组织均处于启用状态。

迁移历史和校验机制见 [SQL 工程规范](SQL_STANDARD.md)。审计保留周期、配额和归档策略待细化。
