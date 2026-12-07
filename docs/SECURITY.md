# 安全设计

| 数据库角色 | 职责 |
|---|---|
| `mtap_owner` | 持有对象，设为 NOLOGIN |
| `mtap_migrator` | 执行结构迁移 |
| `mtap_admin` | 使用平台管理接口 |
| `mtap_runtime` | 使用普通业务接口 |
| `mtap_readonly` | 访问受控查询 |
| `mtap_auditor` | 访问审计查询 |

数据库角色控制对象访问，业务 RBAC 控制租户和应用内的操作权限。普通角色只能使用受授权的接口和视图，禁止直接修改核心表、创建对象和绕过 RLS。

管理员通过 `auth.bind_login` 将受控数据库登录角色绑定到全局用户。调用方在显式读写事务中调用 `auth.set_context`，传入租户、应用和请求 ID。服务端从 `session_user` 取得身份，核验用户、租户、成员和应用授权。上下文匹配后端 PID、完整事务 ID 和登录角色，提交或回滚后失效。调用方也可用 `auth.clear_context` 提前清除。由于上下文需要写入受保护表，初始化上下文须使用读写事务。

权限编码全局唯一，授权检查按当前租户、用户和应用查找。运行和只读角色在持有 `platform.organization.read` 时可读取当前租户的组织。管理员管理接口采用独立授权，并使用固定 `search_path` 以对象所有者执行。对象所有者通过专用 RLS 策略访问内部表，低权限登录角色无权使用该策略。

上下文表按后端 PID 覆盖旧记录，已结束事务的记录无法恢复为有效上下文。长期运行的环境仍需规划失效记录清理，并在删除数据库登录角色前解除身份绑定。

租户数据表启用并强制 RLS，策略覆盖读取和写入。特权函数使用非超级用户所有者、固定安全 `search_path`、显式 Schema 和最小授权，撤销 `PUBLIC EXECUTE`。验证函数和视图的实际执行身份及其 RLS 行为。审计写入与成功操作同事务，失败日志由服务端日志补充。变更日志过滤敏感字段，普通角色无权修改或删除日志。

安全验收至少使用两个租户及低权限连接，验证跨租户读写、跨租户关联、上下文伪造、事务结束及连接复用、普通角色直写、停用状态、权限不足和审计篡改。使用 `postgres` 的本地连接仅用于管理与连接检查。

## 审计与恢复

核心表触发器逐行记录已经执行的 INSERT、UPDATE 和 DELETE。操作日志与对应变更快照和业务写入同事务提交。变更快照只包含明确列出的字段，配置值、默认值、用户显示名称和组织名称留在业务表。平台管理员的变更记录数据库登录名。存在有效业务上下文时同时记录关联用户及请求 ID。

`mtap_auditor` 可读取两个审计表。失败事务由 PostgreSQL 服务端日志补充。当前测试实例报告 `log_min_messages = warning`、`log_min_error_statement = error`、`logging_collector = off`。正式环境仍需确认服务端日志接收端、敏感信息处理和保留周期。

备份恢复演练采用 `pg_dump -Fc --exclude-table-data=auth.login_bindings --exclude-table-data=auth.transaction_contexts`。先在同版本 PostgreSQL 实例初始化角色与专用恢复库，再执行 `pg_restore --exit-on-error`。恢复后运行迁移入口核验版本与校验值，并运行 `scripts/test.sql`。需要接入的数据库登录通过 `auth.bind_login` 重新绑定，因为绑定使用实例内的角色 OID。
