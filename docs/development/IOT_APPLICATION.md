# 设备监控应用

## 开通和授权

升级已有数据库时，先运行 `sql/bootstrap/001_roles.sql` 创建接收服务角色，再用 `scripts/Invoke-MtapMigration.ps1` 执行迁移。应用目录会登记「设备监控」及权限。平台管理员在租户详情的「应用」开通设备监控。使用租户工作区管理成员角色时，也需开通「MTAP Platform Core」。

| 权限 | 能力 |
|---|---|
| `iot.device.read` | 进入应用，查看本租户的设备档案 |
| `iot.device.manage` | 查看并维护厂区、设备类型、设备和点位 |
| `iot.telemetry.read` | 配合设备查看或维护权限，查看和订阅实时值 |

设备管理和实时数据授权分别分配。第一版的授权范围为当前租户的所有厂区。平台全局关闭应用、租户关闭应用或租户停用时，接收服务忽略该租户的上报，已保存的配置和当前值保留。

## 配置设备

1. 在租户工作区的「应用」进入「设备监控」，创建厂区和设备类型。
2. 在设备类型中配置默认点位。创建设备时复制这些点位，已有设备的点位可以分别编辑。
3. 在设备详情的「设备与点位配置」中绑定 MQTT key。key 全局唯一，区分大小写。更换 key 或值类型会清除该点的旧当前值。
4. 在「实时数据」查看当前值、采集时间和更新时间。过期阈值按最近一次有效接收时间计算，适合定时上报的点。留空用于按变化上报的点。

## 运行 MQTT 接收服务

在目标数据库为接收服务配置专用 PostgreSQL 登录，授予数据库的 `CONNECT` 权限及 `mtap_iot_ingest` 成员资格。该角色只可调用受限的上报函数。MQTT broker 对上报主题的发布权限授予采集程序，对接收账号授予订阅权限。当前接入约定由受信任的采集程序发布至同一主题。

安装 Web 基础依赖和 MQTT 客户端，再单独启动接收进程。在以下 PowerShell 配置中替换服务名和主机名。MQTT 用户名、密码和证书路径通过实际部署环境注入。

```powershell
python -m pip install -r requirements.txt -r requirements-mqtt.txt
$env:MTAP_IOT_INGEST_DSN = 'service=mtap_iot_ingest'
$env:MTAP_MQTT_HOST = '<broker 主机名>'
$env:MTAP_MQTT_TLS = '1'
python -m web.features.iot.mqtt
```

| 环境变量 | 用途 |
|---|---|
| `MTAP_IOT_INGEST_DSN` | PostgreSQL 接收服务连接 |
| `MTAP_MQTT_HOST` | MQTT broker 主机 |
| `MTAP_MQTT_TLS`、`MTAP_MQTT_CA_FILE` | 启用 TLS 及配置自定义 CA |
| `MTAP_MQTT_PORT` | 端口。TLS 默认 8883，普通连接默认 1883 |
| `MTAP_MQTT_USERNAME`、`MTAP_MQTT_PASSWORD` | MQTT 凭据 |
| `MTAP_MQTT_TOPIC` | 上报主题，默认 `mtap/iot/telemetry` |
| `MTAP_MQTT_CLIENT_ID` | 持久 MQTT 会话 ID，默认 `mtap-iot-ingest`。同一个 broker 上的独立接收部署使用不同 ID |

消息使用 UTF-8 JSON。发布 QoS 1，接收端在数据库事务完成后确认消息。

```json
{"key":"factory-a/pump-003/pressure","value":0.72,"timestamp":"2026-12-11T08:30:00+08:00"}
```

`value` 支持数字、布尔或文本，须匹配点位配置。`timestamp` 可选，有值时需要时区偏移或 UTC 标记。连续两次上报都带采集时间时，迟到或重复的时间戳不会覆盖较新的值；缺少采集时间时使用数据库接收顺序。未绑定的 key、停用的设备或点位，以及类型不匹配的上报会被忽略。建议采集程序使用非保留消息推送连续实时数据。

页面通过 SSE 约每两秒检查一次当前值和访问权限，变化时更新表格。第一版存储每个点的最后一条有效值。

## 业务应用接入约定

应用迁移负责登记数据库对象和受限接口，种子脚本维护应用编码与权限目录。平台现有应用开通和租户角色界面继续管理授权。工作区根据应用编码和业务权限显示入口。每个 HTTP 查询、配置写入和实时订阅都校验有效租户会话、成员、应用开通和应用权限。设备监控使用独立的 `iot` Schema 及带租户标识的复合外键，MQTT 进程只获得上报能力。
