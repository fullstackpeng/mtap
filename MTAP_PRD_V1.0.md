# 多租户多应用数据库平台 PRD

| 属性 | 内容 |
|---|---|
| 项目名称 | Multi-Tenant Application Platform（MTAP，暂定） |
| 版本 | V1.0 |
| 架构 | Database-Centric Architecture（厚数据库 / 薄应用） |
| 技术 | PostgreSQL 18、SQL、PL/pgSQL |
| 当前阶段 | Platform Core 基础平台 |
| 维护方式 | SQL 源码、Git、psql |

## 1. 项目概述

构建以 PostgreSQL 为核心的多租户、多应用企业级数据库平台，为未来 ERP、WMS、PMS、CRM、MES、OA 等独立应用提供统一基础设施。核心业务规则、数据权限、事务控制和完整性约束集中在数据库内部。

### 1.1 目标

- 统一租户、应用、用户、组织、角色及权限管理。
- 实现数据库级租户隔离和应用级业务权限隔离。
- 提供标准化数据库业务接口、审计和跨应用协同规范。
- 支持纯 SQL 初始化、升级、测试及扩展。
- 为未来任意语言的客户端和服务端预留接口。

### 1.2 范围

| 模块 | 范围 |
|---|---|
| PostgreSQL、SQL、PL/pgSQL | 当前实现 |
| 租户、应用、用户、组织、RBAC、RLS、配置、审计 | 当前实现 |
| SQL 迁移、测试、安全规范 | 当前实现 |
| 主数据、跨应用集成 | 预留 |
| ERP、WMS、PMS 等具体业务 | 后续建设 |
| 后端、Web、移动端 | 不考虑 |
| MQTT、WebSocket、Redis、消息中间件、微服务 | 不考虑 |

## 2. 核心架构

```mermaid
flowchart TD
    A[未来接入层：预留] --> B[Database API：Functions / Procedures / Views]
    B --> C[Platform Core]
    B --> D[独立业务应用：ERP / WMS / PMS]
    D --> C
    D --> E[Master Data / Integration：预留]
    C --> F[PostgreSQL：RLS / Constraints / Transactions / Roles]
    D --> F
    E --> F
    G[Git / SQL Migration / SQL Test] -.维护.-> F
```

设计原则：Database First、SQL First、Multi-Tenant、Application Isolation、API First、Security First、Transaction First、模块化、版本化、低依赖。

## 3. 数据库逻辑架构

| Schema | 职责 | 优先级 |
|---|---|---|
| platform | 租户、应用、组织、配置 | P0 |
| auth | 用户、角色、权限、身份上下文 | P0 |
| audit | 操作审计、数据变更 | P0 |
| common | 公共函数、类型、工具 | P0 |
| master_data | 共享主数据 | P1 |
| integration | 跨应用协调 | P1 |
| erp / wms / pms / crm | 独立业务应用 | P2 |

采用共享 Database + 按应用划分 Schema + tenant_id + RLS。所有租户级业务表必须明确租户归属，使用复合外键防止跨租户关联。全局用户和应用目录不强制包含 tenant_id。独立数据库部署留待特殊合规或大型客户需求明确后设计。

## 4. 功能需求

### 4.1 租户管理

| 编号 | 需求 | 优先级 |
|---|---|---|
| TEN-001 | 创建租户 | P0 |
| TEN-002 | 修改租户信息 | P0 |
| TEN-003 | 启用、停用租户 | P0 |
| TEN-004 | 唯一租户编码 | P0 |
| TEN-005 | 租户独立配置 | P0 |
| TEN-006 | 生命周期管理 | P0 |
| TEN-007 | 资源配额 | P1 |
| TEN-008 | 数据归档 | P1 |

状态：PENDING → ACTIVE ↔ SUSPENDED；ACTIVE 或 SUSPENDED 可进入 ARCHIVED。停用后拒绝业务操作，保留数据；禁止直接级联删除租户业务数据。

### 4.2 应用管理

| 编号 | 需求 | 优先级 |
|---|---|---|
| APP-001 | 注册应用 | P0 |
| APP-002 | 唯一应用编码 | P0 |
| APP-003 | 全局启用与停用 | P0 |
| APP-004 | 租户开通应用 | P0 |
| APP-005 | 租户关闭应用 | P0 |
| APP-006 | 租户应用独立配置 | P0 |
| APP-007 | 应用版本记录 | P1 |
| APP-008 | 应用依赖关系 | P1 |
| APP-009 | 应用初始化机制 | P1 |

租户与应用为多对多关系。应用统一安装、租户独立授权。关闭应用保留数据；未开通应用不得调用对应业务接口。应用不得直接修改其他应用的核心业务表。

### 4.3 用户管理

| 编号 | 需求 | 优先级 |
|---|---|---|
| USR-001 | 创建全局用户 | P0 |
| USR-002 | 启用与停用用户 | P0 |
| USR-003 | 用户加入租户 | P0 |
| USR-004 | 用户退出租户 | P0 |
| USR-005 | 不同租户独立权限 | P0 |
| USR-006 | 租户成员状态 | P0 |
| USR-007 | 外部身份绑定 | P1 |

全局身份与租户成员分离。当前不实现终端登录服务、JWT 签发或密码找回。

### 4.4 组织管理

| 编号 | 需求 | 优先级 |
|---|---|---|
| ORG-001 | 创建组织 | P0 |
| ORG-002 | 多级组织树 | P0 |
| ORG-003 | 启用与停用组织 | P0 |
| ORG-004 | 用户加入组织 | P0 |
| ORG-005 | 用户归属多个组织 | P0 |
| ORG-006 | 组织负责人 | P1 |
| ORG-007 | 组织级数据权限 | P1 |

禁止跨租户父子组织关联及循环引用。

### 4.5 RBAC

| 编号 | 需求 | 优先级 |
|---|---|---|
| RBAC-001 | 权限注册 | P0 |
| RBAC-002 | 租户自定义角色 | P0 |
| RBAC-003 | 角色绑定权限 | P0 |
| RBAC-004 | 用户绑定角色 | P0 |
| RBAC-005 | 应用级权限隔离 | P0 |
| RBAC-006 | 统一权限校验 | P0 |
| RBAC-007 | 预置角色模板 | P1 |
| RBAC-008 | 组织级数据范围 | P1 |
| RBAC-009 | 字段级权限 | P2 |

权限编码示例：`platform.tenant.manage`、`erp.sales_order.approve`、`wms.outbound.confirm`。权限校验在数据库接口内部执行。

## 5. 核心数据模型

```mermaid
erDiagram
    TENANTS ||--o{ TENANT_USERS : contains
    USERS ||--o{ TENANT_USERS : joins
    TENANTS ||--o{ TENANT_APPLICATIONS : enables
    APPLICATIONS ||--o{ TENANT_APPLICATIONS : grants
    TENANTS ||--o{ ROLES : owns
    TENANT_USERS ||--o{ USER_ROLES : receives
    ROLES ||--o{ USER_ROLES : assigned
    ROLES ||--o{ ROLE_PERMISSIONS : contains
    PERMISSIONS ||--o{ ROLE_PERMISSIONS : grants
    APPLICATIONS ||--o{ PERMISSIONS : defines
```

| Schema | Table | 说明 |
|---|---|---|
| platform | tenants | 租户 |
| platform | applications | 应用目录 |
| platform | tenant_applications | 租户应用授权 |
| platform | organizations | 组织 |
| platform | organization_members | 组织成员 |
| platform | system_configs | 全局配置 |
| platform | tenant_configs | 租户配置 |
| platform | tenant_application_configs | 租户应用配置 |
| auth | users | 全局用户 |
| auth | tenant_users | 租户成员 |
| auth | roles | 租户角色 |
| auth | permissions | 权限目录 |
| auth | role_permissions | 角色权限关系 |
| auth | user_roles | 用户角色关系 |
| audit | operation_logs | 操作日志 |
| audit | data_change_logs | 数据变更日志 |

P1 预留 `platform.application_dependencies`。迁移历史表属于工程基础设施，详细设计阶段确定。

### 5.1 公共字段

```sql
id          UUID        NOT NULL,
tenant_id   UUID        NOT NULL,
created_at  TIMESTAMPTZ NOT NULL,
created_by  UUID,
updated_at  TIMESTAMPTZ NOT NULL,
updated_by  UUID,
version     BIGINT      NOT NULL DEFAULT 1
```

按需使用 status、deleted_at、deleted_by 和乐观锁，不强制所有表软删除。主键 UUID，时间 TIMESTAMPTZ，金额 NUMERIC。JSONB 用于扩展属性，不替代核心关系模型。

```sql
UNIQUE (tenant_id, code)
-- 跨表关联示例（被引用表需有对应唯一约束）
FOREIGN KEY (tenant_id, organization_id)
REFERENCES platform.organizations (tenant_id, id)
```

## 6. 数据库安全体系

| 数据库角色 | 职责 |
|---|---|
| mtap_owner | 对象所有者，NOLOGIN |
| mtap_migrator | 结构迁移 |
| mtap_admin | 平台管理接口 |
| mtap_runtime | 普通业务接口 |
| mtap_readonly | 受控查询 |
| mtap_auditor | 审计查询 |

数据库角色与业务 RBAC 分离。普通角色禁止直接修改核心表、创建对象或绕过 RLS。

### 6.1 可信上下文

上下文包含 user_id、tenant_id、application_id、request_id，优先采用事务级生命周期。

规划接口：`auth.set_context(...)`、`auth.clear_context()`、`auth.current_user_id()`、`auth.current_tenant_id()`、`auth.current_application_id()`、`auth.has_permission(...)`、`auth.require_permission(...)`。

自定义 GUC 不是可信身份凭证。纯 SQL 阶段采用受控数据库登录身份绑定，校验租户成员关系；不能信任调用者自行设置的身份变量。具体身份绑定实现及防伪造方案须在详细设计阶段验证。

### 6.2 RLS

```sql
-- 示意：依赖已实现的可信上下文
ALTER TABLE wms.inventory ENABLE ROW LEVEL SECURITY;
ALTER TABLE wms.inventory FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_isolation ON wms.inventory
USING (tenant_id = auth.current_tenant_id())
WITH CHECK (tenant_id = auth.current_tenant_id());
```

业务接口依次校验可信身份、用户状态、租户状态、成员关系、应用授权、业务权限和数据范围，再执行操作并记录审计。平台管理接口使用独立授权规则。

### 6.3 特权函数

SECURITY DEFINER 使用非超级用户所有者、安全固定 search_path、显式 Schema、最小授权；撤销 PUBLIC EXECUTE，禁止未验证动态 SQL，验证函数身份不会意外绕过 RLS。查询视图同样必须验证执行身份及隔离策略。

## 7. 数据库业务接口规范

Table 负责存储；Constraint 负责完整性；Policy 负责隔离；View 负责受控查询；Function 负责业务操作；Procedure 用于特殊批处理；Trigger 用于必要保护与审计；Index 用于性能优化。

```sql
-- 规划接口，非已实现代码
platform.create_tenant(...)
platform.update_tenant(...)
platform.suspend_tenant(...)
platform.activate_tenant(...)
platform.register_application(...)
platform.enable_application(...)
platform.disable_application(...)
auth.create_user(...)
auth.add_tenant_user(...)
auth.remove_tenant_user(...)
auth.create_role(...)
auth.assign_role(...)
auth.grant_permission(...)
auth.revoke_permission(...)
```

统一 snake_case。创建返回 UUID 或实体；修改返回实体或 VOID；查询使用 Composite Type、RETURNS TABLE 或 SETOF；权限判断 BOOLEAN；动态结构 JSONB。不强制模拟 HTTP JSON 响应。

| SQLSTATE（暂定） | 含义 |
|---|---|
| MT001 | 租户不存在 |
| MT002 | 租户停用 |
| MT003 | 应用未开通 |
| MT004 | 用户未授权 |
| MT005 | 权限不足 |
| MT006 | 状态不合法 |
| MT007 | 版本冲突 |
| MT008 | 上下文无效 |

```sql
RAISE EXCEPTION USING ERRCODE = 'MT003',
    MESSAGE = 'Application is not enabled for tenant';
```

事务由调用方控制，业务函数保证原子性，失败抛出异常，不自行提交。

## 8. 配置管理

全局配置 → 租户配置 → 租户应用配置。下级只能覆盖允许覆盖的上级配置。采用 key + JSONB value，支持类型校验、默认值、描述、作用域和审计。

接口：`platform.get_config(...)`、`platform.set_config(...)`、`platform.resolve_config(...)`。禁止普通明文配置存储密码及密钥。

## 9. 审计管理

操作日志记录 id、tenant_id、application_id、user_id、request_id、action、resource_type、resource_id、metadata、created_at。重要业务表按需记录 INSERT、UPDATE、DELETE 的前后数据，过滤敏感字段。

普通业务用户不得修改或删除审计日志。成功操作日志与业务同事务；失败回滚日志通过 PostgreSQL 服务端日志补充，具体日志配置与保留策略待设计。

## 10. 跨应用协同

应用拥有独立 Schema、数据模型、权限及接口。通过公开业务接口交互，不直接修改其他应用的表。跨应用协调集中在 integration Schema，校验相关应用授权和权限。

例如 `integration.process_sales_outbound()` 协调 ERP 订单确认和 WMS 出库创建，同数据库内可使用原子事务。可选应用未开通时不得破坏其他应用的独立运行能力。V1.0 仅定义规范。

## 11. SQL 工程结构

```text
mtap/
├── README.md
├── docs/
│   ├── PRD.md
│   ├── ARCHITECTURE.md
│   ├── DATABASE_DESIGN.md
│   ├── SECURITY.md
│   └── SQL_STANDARD.md
├── sql/
│   ├── bootstrap/
│   │   ├── 001_roles.sql
│   │   └── 002_database.sql
│   ├── migrations/
│   │   ├── V0001__init_schemas.sql
│   │   ├── V0002__init_common.sql
│   │   ├── V0003__init_platform.sql
│   │   ├── V0004__init_auth.sql
│   │   ├── V0005__init_audit.sql
│   │   ├── V0006__init_rls.sql
│   │   └── V0007__init_grants.sql
│   ├── repeatable/
│   │   ├── R__common_functions.sql
│   │   ├── R__platform_functions.sql
│   │   ├── R__auth_functions.sql
│   │   ├── R__audit_functions.sql
│   │   └── R__platform_views.sql
│   ├── seeds/
│   │   ├── applications.sql
│   │   ├── permissions.sql
│   │   └── system_configs.sql
│   └── tests/
│       ├── platform/
│       ├── auth/
│       ├── security/
│       ├── audit/
│       └── integration/
└── scripts/
    ├── install.sql
    ├── migrate.sql
    ├── seed.sql
    └── test.sql
```

已发布迁移禁止修改，结构变更新增迁移文件。Repeatable 管理函数与视图；Seed 必须可安全重复执行。维护迁移历史、校验及执行状态，避免并发迁移。暂不引入 Flyway 或 Liquibase。

```bash
# 数据库及角色已完成 bootstrap 后执行（规划命令）
psql -X -v ON_ERROR_STOP=1 -d mtap -f scripts/install.sql
```

```sql
\set ON_ERROR_STOP on
\ir ../sql/migrations/V0001__init_schemas.sql
\ir ../sql/migrations/V0002__init_common.sql
\ir ../sql/migrations/V0003__init_platform.sql
```

## 12. 非功能性需求

| 类别 | 需求 |
|---|---|
| 安全 | 禁止未经授权的跨租户访问 |
| 一致性 | 核心操作满足 ACID |
| 维护性 | 所有数据库对象由 SQL 源码维护 |
| 扩展性 | 独立增加应用 Schema 与接口 |
| 可移植性 | 不绑定应用层语言 |
| 可追溯性 | 核心操作审计 |
| 可测试性 | 独立 SQL 自动化测试 |
| 可部署性 | 空数据库完整初始化 |
| 可升级性 | 增量迁移 |
| 可恢复性 | 备份、恢复及升级失败处理 |
| 并发安全 | 防止重复创建、覆盖和非法状态流转 |

QPS、TPS、租户容量等指标待业务模型及硬件明确后基准测试。

## 13. 验收标准

### 基础平台
- [ ] 空数据库完整初始化。
- [ ] 支持增量升级。
- [ ] 初始化数据安全重复执行。

### 租户与应用
- [ ] 创建多个独立租户。
- [ ] 同一租户开通多个应用。
- [ ] 不同租户拥有不同应用组合。
- [ ] 停用租户后拒绝业务操作。
- [ ] 关闭应用后拒绝对应操作。

### 身份与权限
- [ ] 同一用户加入多个租户。
- [ ] 不同租户独立角色。
- [ ] 无权限用户无法调用受限接口。
- [ ] 普通角色无法直接修改核心表。

### 数据安全
- [ ] 租户 A 无法查询租户 B 数据。
- [ ] 租户 A 无法修改租户 B 数据。
- [ ] 禁止跨租户外键关联。
- [ ] 禁止伪造上下文越权。
- [ ] 事务结束后无上下文污染。

### 事务与审计
- [ ] 失败操作正确回滚。
- [ ] 并发操作不破坏约束。
- [ ] 重要操作产生审计记录。
- [ ] 普通角色无法篡改审计日志。

## 14. 开发路线

| 阶段 | 交付内容 |
|---|---|
| Phase 01 | Schema、角色、公共函数、迁移机制、命名规范 |
| Phase 02 | 租户、应用、授权、配置 |
| Phase 03 | 用户、成员、组织 |
| Phase 04 | RBAC、可信上下文、RLS、接口授权 |
| Phase 05 | 审计、安全测试、事务测试 |
| Phase 06 | 主数据、跨应用接口及具体业务（后续） |

安全规范从 Phase 01 开始执行，不能将安全推迟到 Phase 04。

## 15. 技术选型

PostgreSQL 18（暂定）、SQL、PL/pgSQL、psql、UUID、RBAC、RLS、原生事务、JSONB、Git、原生 SQL 迁移、SQL / PL/pgSQL 断言测试、DataGrip / DBeaver、Markdown。初期不引入非必要扩展。

## 16. 最终交付目标

交付一套不依赖应用程序即可独立部署、运行、管理和测试的数据库业务平台。后续应用通过数据库公开接口复用核心业务规则。
