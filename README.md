# MTAP 多租户多应用数据库平台

MTAP 以 PostgreSQL 承载业务规则、租户隔离和事务。当前提供版本迁移入口、基础数据库对象，以及租户生命周期、应用管理和三级配置。

## 本地连接

在项目根目录打开 PowerShell，使用 PostgreSQL 的 `psql` 客户端连接已有数据库：

```powershell
$env:PGSERVICEFILE = (Resolve-Path .pg_service.conf).Path
& 'C:\Users\FTI-HB71\AppData\Local\com.tinyapp.DBngin\Binaries\postgresql\18.4\bin\psql.exe' -X -w 'service=mtap_local'
```

`mtap_local` 使用 `127.0.0.1:5432/mtap`、用户 `postgres` 和 `sslmode=disable`。配置省略密码，`-w` 禁止客户端提示输入密码。该连接用于本地开发，权限验收使用各自的低权限数据库角色。其他开发环境可将命令中的路径替换为本机的 `psql` 路径。

## 安装与升级

从项目根目录执行以下命令。将目标连接指向使用 UTF-8 编码的专用 MTAP 数据库，以支持中文对象注释。角色初始化作用于整个 PostgreSQL 实例，数据库初始化会设置目标库所有者并撤销该库与 `public` Schema 的 PUBLIC 权限。

```powershell
$env:PGSERVICEFILE = (Resolve-Path .pg_service.conf).Path
$psql = 'C:\Users\FTI-HB71\AppData\Local\com.tinyapp.DBngin\Binaries\postgresql\18.4\bin\psql.exe'
$connection = 'service=mtap_local'

& $psql -X -w -d $connection -f sql/bootstrap/001_roles.sql
if ($LASTEXITCODE -ne 0) { throw '角色初始化失败' }
& $psql -X -w -d $connection -f sql/bootstrap/002_database.sql
if ($LASTEXITCODE -ne 0) { throw '数据库初始化失败' }
& ./scripts/Invoke-MtapMigration.ps1 -PsqlPath $psql -Connection $connection -Mode install
```

升级时将模式改为 `migrate`，使用能够切换到 `mtap_owner` 的连接。迁移会校验已执行文件的 SHA-256，串行执行待应用版本。若某个版本失败，修复原因后重新运行迁移。已提交的版本会跳过。

在测试库运行 `& $psql -X -w -d $connection -f scripts/test.sql` 可验证平台功能。测试在事务中执行并回滚。

## 平台管理查询

使用具有 `mtap_admin` 权限的连接，可统计租户、查应用绑定和租户成员。以下示例使用测试库中的演示租户编码。

```sql
SELECT platform.count_tenants();
SELECT * FROM platform.list_tenants('ACTIVE', 25, 0);
SELECT * FROM platform.list_tenant_applications((platform.get_tenant('demo-retail')).id);
SELECT * FROM auth.list_tenant_users((platform.get_tenant('demo-retail')).id);
```

审计查询使用 `mtap_auditor` 角色。通过 `audit.list_operations` 按租户、登录角色、请求或业务用户筛选，再用 `audit.get_operation_change` 查看指定操作的变更快照。

## 项目文档

| 文档 | 内容 |
|---|---|
| [PRD](docs/PRD.md) | 根目录 V1.0 PRD 的原文副本 |
| [架构](docs/ARCHITECTURE.md) | 模块边界、调用路径和实施顺序 |
| [数据库设计](docs/DATABASE_DESIGN.md) | 数据归属、约束和生命周期 |
| [安全设计](docs/SECURITY.md) | 数据库角色、可信上下文与隔离验收 |
| [SQL 工程规范](docs/SQL_STANDARD.md) | 脚本分工、迁移及测试约定 |
| [开发计划](docs/development/DEVELOPMENT_PLAN.md) | 六个开发阶段、完成条件及 Phase 01 执行顺序 |
