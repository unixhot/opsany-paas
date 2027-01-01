---
name: opsany
description: "OpsAny 平台的两件事：① 用 opsany-mcp-server 做运维操作——查询资产/主机清单与 CMDB 模型数据、纳管主机、批量执行脚本或作业、盘点或扫描网段 IP、查看 Zabbix/Prometheus/事件中心告警、提交或查询 ITSM 工单、检索知识库、管理平台用户；② 按 OpsAny 开发框架建设并交付新 SaaS——Vue3 + Django/Go 选型、在 RBAC 注册菜单与按钮及数据权限、ESB 接入（被别的 SaaS 调 / 调 CMDB 与管控平台）、表格/抽屉/树/概览页 UI 规范、从开发到上线的全流程、OpenAPI 接口规范。Keywords: OpsAny, CMDB, SaaS 开发, 开发框架, ESB, RBAC, 菜单注册, 数据权限, 功能权限, Vue3, Django, Go, 界面规范, 部署上线, OpenAPI."
license: MIT
metadata:
  version: 1.2.0
  author: OpsAny
  homepage: https://www.opsany.com
  docs: https://docs.opsany.com/
  requires: opsany-mcp-server 2.3.x
---

# OpsAny 运维平台

OpsAny 是「PaaS + SaaS」架构的智能运维平台。本 Skill 通过 `opsany-mcp-server` 暴露的 MCP 工具
操作平台数据：**只调工具、不碰平台内部接口**。

覆盖模块（括号内为工具名前缀）：CMDB 资源平台（`opsany_cmdb_`）、管控平台（`opsany_control_`）、
作业平台（`opsany_job_`）、ITSM 工作台（`opsany_workbench_`）、统一权限（`opsany_rbac_`）、
基础监控（`opsany_monitor_`）、应用监控（`opsany_prom_`）、事件中心（`opsany_event_`）、
知识库（`opsany_kbase_`）。

> 本期**不含**堡垒机、云管平台、容器平台、日志平台的 MCP 工具（服务端字典已预留但为空），
> 用户问这些请直接说明暂不支持，不要猜测工具名。

## 1. 接入前检查（先做这一步）

客户端配置（`DOMAIN_NAME` 换成平台地址，内网用 IP 即可）：

```json
{
  "mcpServers": {
    "opsany-mcp-server": {
      "url": "http://${DOMAIN_NAME}:8020/sse",
      "headers": {
        "username": "${OPSANY_USERNAME}",
        "user-api-token": "${USER_ACCESS_TOKEN}",
        "mcp-auth-token": "${MCP_AUTH_TOKEN}"
      }
    }
  }
}
```

| 占位符 | 取值 |
|---|---|
| `OPSANY_USERNAME` | **当前登录用户自己的用户名**，不能照抄 `admin`；必须与下面 token 属于同一账号 |
| `USER_ACCESS_TOKEN` | 工作台 → 个人设置 → API Token 中创建 |
| `MCP_AUTH_TOKEN` | 服务端 `config/config.yaml` 的 `server.auth_token`（安装时生成） |

🔴 **首次使用必须先探活**：调 `opsany_rbac_get_my_user_info`。

- 返回当前用户信息 → 链路正常，继续后续操作；
- 工具列表里**根本没有** `opsany_*`，或返回鉴权/连接错误 → **不要换工具重试**，
  直接告诉用户检查：① 用户名的拼写与账号；② `user-api-token` 是否过期；
  ③ `mcp-auth-token` 与服务端 `auth_token` 是否一致；④ 8020 端口是否可达。

安全提示：SSE 走 `http://` 时三个 header 是**明文传输**。仅限内网使用，
不要把 8020 暴露到公网；跨网段请在前面加 HTTPS 反向代理。

## 2. 工具地图

完整参数、枚举、返回说明见 [references/mcp-tools.md](references/mcp-tools.md)（按工具名索引）。

| 模块 | 能力 | 常用工具 |
|---|---|---|
| CMDB | 资源模型/字段/实例的增删改查、关联关系、字段级授权 | `opsany_cmdb_api_resources`、`opsany_cmdb_get_resource_fields`、`opsany_cmdb_get_resource`、`opsany_cmdb_create_resource` |
| 管控平台 | 主机纳管、控制器/分组/监控插件、IP 地址管理（子网/IP/扫描） | `opsany_control_create_host`、`opsany_control_get_managed_host_list`、`opsany_control_*_ip_manager_*` |
| 作业平台 | 作业/脚本列表、按 ID 执行、查执行结果、脚本入库 | `opsany_job_get_script_list`、`opsany_job_run_script_by_id`、`opsany_job_get_run_result_by_log_id` |
| ITSM 工作台 | 工单查询、服务目录与表单、提单 | `opsany_workbench_work_order_inst`、`opsany_workbench_work_order_temp`、`opsany_workbench_work_order_submit` |
| 监控告警 | Zabbix 基础监控、Prometheus 应用监控、事件中心聚合 | `opsany_monitor_alert_info`、`opsany_prom_alert_info`、`opsany_event_alert_info` |
| 统一权限 | 用户查询/创建/启停/删除（管理员） | `opsany_rbac_get_or_search_all_user`、`opsany_rbac_create_user` |
| 知识库 | 知识库与文章检索 | `opsany_kbase_read_kbase_list`、`opsany_kbase_read_kbase_article` |

约束要点：

- CMDB 写数据前**必须先** `opsany_cmdb_get_resource_fields` 拿字段定义；字段 code 会被写成 `{model_code}_{code}`。
- IP 地址管理**仅支持 C 类网段**（掩码 24~31），传 B 类掩码会被服务端拒绝；这是双层校验，不要尝试绕过。
- 资源授权策略中 `auth_bind_user` 是**全量覆盖**，`auth_user_bind` 是**增量绑定**，别用错。
- `opsany_workbench_work_order_folder` 与 `opsany_job_run_script_by_script` **未注册**，不要调用；
  要执行一次性脚本，先用 `opsany_job_create_script_library` 入库再 `opsany_job_run_script_by_id`。

## 3. 高频参数速查（这些地方最容易错）

**分页参数每个模块都不一样**，照抄会报参数无效：

| 模块 | 分页参数 | 默认 |
|---|---|---|
| `opsany_cmdb_get_resource` | `page` / `limit` | 1 / **20** |
| `opsany_cmdb_get_resource_link_inst_list` 等关联类 | `current` / `pageSize` | 1 / 100 或 20 |
| `opsany_monitor_alert_info` | `page` / `page_size` | 1 / 50 |
| `opsany_event_alert_info` | `current` / `pageSize` | 1 / 10 |
| `opsany_workbench_work_order_inst` | `current` / `pageSize`（**字符串**） | - |

**`opsany_control_create_host` 只接受一个数组参数 `host_info_list`**，监控/堡垒机相关字段都写在
数组元素里。元素必填 9 项：`name`（唯一标识，执行脚本要用）、`show_name`、`ip`、`system_type`
（`Linux`/`Windows`）、`controller_id`、`control_type`（1 SSH / 2 Agent / 3 SSH|Agent / 4 Agent|SSH）、
`username`、`group_id`（取 `code`）、`host_type`（`SERVER` 物理机 / `VIRTUAL_SERVER` 虚拟机）。
可选：`ssh_port`、`password`、`privilege*`（sudo/su）、`monitor_type`（`Zabbix`/`Prometheus`）+
`controller_zabbix`/`controller_prom`、`template_list`（Zabbix 模板）、`reinstall_zabbix_agent`、
`is_bastion`。

**`opsany_job_run_script_by_id`**：`script_id` + `server`（**主机唯一标识 name，字符串**，不是 IP 也不是对象）
+ 可选 `parameter`、`time_out`（脚本超时，不是 `tool_timeout`）。

**`opsany_workbench_work_order_submit`**：`submit_from`、`work_order_id`、`field_dict`
（键取自 `opsany_workbench_work_order_temp` 的 `field_list`），可加 `follow`。

**枚举是后端原始拼写，不要"纠正"**：IP 状态 `Userd` / `Avacliable` / `Notcsan`；
扫描状态 `not_scan` / `scanning` / `scanned` / `scan_fail`；添加方式 `custom` / `csv`。

所有工具都支持 `tool_timeout`（秒，默认 10~120）。扫描类操作建议显式调大。

**枚举速查（"人话 → 取值"）**——以下取值均取自服务端实现，不要自行改写或翻译：

| 参数 | 人话 | 取值 |
|---|---|---|
| `opsany_event_alert_info` `status` | 待处理 / 处理中 / 已关闭 | `1` / `2` / `3`（默认 `1`） |
| `opsany_event_alert_info` `alert_type` | 分派给我的 / 全部 | `my_alert` / `all_alert` |
| `opsany_event_alert_info` `alert_source` | 应用监控 / 基础监控 / 拨测 | `Prometheus` / `Zabbix` / `alert_service` |
| `opsany_cmdb_api_resources` `resource_type` | 资产 / 组织 / 业务 / 其他 | `zc` / `zz` / `yw` / `gl`（默认四类全取） |
| `opsany_cmdb_create_model` `model_type` | 资产 / 业务 / 组织 / 其他 | `zc` / `yw` / `zz` / `gl` |
| 资源授权 `condition` | 等于 / 不等于 / 存在 / 不存在 | `1` / `2` / `3` / `4` |
| 资源授权 `group_relationship`、`field_relationship` | 且 / 或 | `1` / `2` |
| `opsany_control_create_host` `control_type` | SSH / Agent / SSH优先 / Agent优先 | `1` / `2` / `3` / `4` |
| `opsany_control_create_host` `host_type` | 物理机 / 虚拟机 | `SERVER` / `VIRTUAL_SERVER` |
| `opsany_control_create_host` `system_type` | Linux / Windows | `Linux` / `Windows` |
| `opsany_job_create_script_library` `script_type` | Shell / Python / PowerShell / Bat | `sh` / `py` / `ps1` / `bat` |
| `opsany_job_create_script_library` `visible` | 私有 / 公开 | `1` / `2` |
| IP 状态 `state` | 已使用 / 可用 / 未扫描 | `Userd` / `Avacliable` / `Notcsan` |
| 扫描状态 `scan_status` | 未扫描 / 扫描中 / 已扫描 / 失败 | `not_scan` / `scanning` / `scanned` / `scan_fail` |

工单类（`opsany_workbench_work_order_inst`）的 `data_type` 默认 `page`、`data` 默认 `will`（待办）；
其它取值以服务端返回为准，不要凭猜。

## 4. 典型链路

### 4.1 从告警到处置（最常用主线）

1. **取告警**：`opsany_event_alert_info`（`alert_type=all_alert`，`status=1` 待处理），
   或 `opsany_monitor_alert_info` / `opsany_prom_alert_info` 按 `severity` 过滤；记下 `host_ip`。
2. **定位主机**：`opsany_control_get_managed_host_list`，用 `ip_search` 传该 IP，拿到 `id`、`name`
   （`name` 是后续执行脚本的主机唯一标识）。
3. **查资产详情**：`opsany_cmdb_api_resources` 找到主机模型 `model_code` →
   `opsany_cmdb_get_resource`（`search` 传 IP）拿到资源明细与所属业务。
4. **处置**：`opsany_job_get_script_list` 找对应处置脚本 → `opsany_job_run_script_by_id`
   （`server=name`）→ `opsany_job_get_run_result_by_log_id` 轮询结果。
5. **查处置方案**：`opsany_kbase_read_kbase_article`（`search_data` 传故障关键词）。
6. **留痕提单**：`opsany_workbench_work_order_temp` 取服务目录与 `field_list` →
   `opsany_workbench_work_order_submit`。

### 4.2 资产盘点

1. `opsany_cmdb_api_resources`（可传 `output=extend` 带实例数/字段数、`resource_type=zc,zz,yw,gl` 过滤）。
2. `opsany_cmdb_get_resource`（`model_code` + `search` + 分页）拿明细。
3. 关心关联关系（网络设备/业务）：`opsany_cmdb_get_resource_fields` 找 `is_relationship_field`
   字段 → `opsany_cmdb_get_resource_link_inst_list`。

### 4.3 批量纳管主机

1. `opsany_control_get_controller_list` → `controller_id`；
   `opsany_control_get_host_group_list` → `group_id`（取 `code`）；
   需要监控时 `opsany_control_get_zabbix_list` + `opsany_control_get_zabbix_temp_list`。
2. `opsany_control_create_host`，一次传多台（`host_info_list`），按 3 节的必填项构造。
3. 回读核对：`opsany_control_get_managed_host_list` 按 IP 查，确认状态；部分失败时逐条重试，
   不要整批重跑（会造成重复纳管）。

### 4.4 创建自定义资源模型

`opsany_cmdb_get_model_group`（取 `model_group`）→ `opsany_cmdb_create_model`
（`code`/`name`/`model_type`，可 `clone_model` 克隆已有模型）→ `opsany_cmdb_get_resource_fields`
取 `field_group_code` → `opsany_cmdb_create_model_fields`（仅普通字段，不支持关联关系字段）→
`opsany_cmdb_create_resource` 写数据。

### 4.5 IP 盘点与扫描

1. 定位子网：`opsany_control_get_ip_manager_subnet`（`search_type=subnet_addr` + `search_data`）；
   不确定分组先 `opsany_control_get_ip_manager_group`（`flat=true`）。
2. `opsany_control_scan_ip_manager_subnet`（`scan_type=ip`），大网段调大 `tool_timeout`。
3. 轮询 `opsany_control_get_ip_manager_subnet_scan`（`id` 或 `cache_key`）直到 `scanned`；
   卡住则用 `scan_type=ip_stop` 停止。
4. 取明细：`opsany_control_get_ip_manager_address`（`ip_manager`=子网 ID，`state=Avacliable` 查可用）。
5. 新建子网：`name` 全局唯一、`subnet_addr` 必须是网络地址、掩码仅 C 类；
   `opsany_control_delete_ip_manager_subnet` **会连带删除子网下所有 IP 记录**，删前必须与用户确认。

## 5. 返回结构与分页规则

统一返回 JSON 文本：`{"success": ..., "error": ..., "data": ...}`。

列表类 `data` 有两种形态（取决于服务端 `config.yaml` 的 `realDataType`）：

| 配置 | `data` 形态 |
|---|---|
| `table_header`（默认） | `{"columns": {"英文字段": "中文表头"}, "rows": [{...}], "total": N}` |
| 其他 | 以中文表头为键的列表 |

嵌套对象会被拍平成点号键（`controller.id`、`agent_info.ip`），与 `columns` 键一致。

🔴 **分页硬规则**：列表类工具默认只返回 20 条（部分 10/50/100）。先读 `total`：

- `total > 本次返回条数` → 必须继续翻页，或明确告诉用户"以下是前 N 条，共 M 条"；
- **不要**拿第一页直接汇总成"一共就这些"。

**空结果 ≠ 调用失败**：

```json
{"success": false, "error": "获取当前资源数据为空", "data": {"total": 0, "data": []}}
```

表示查询成功但没命中。不要用同样参数重试，应放宽条件或确认平台侧确实没数据
（例如子网未扫描时 IP 列表就是空的）。

## 6. 操作安全

- 默认只读：查询类工具可放心调用；写操作没有明确指令时不要做。
- 破坏性操作**必须先确认**：`opsany_cmdb_delete_model`（仅空模型可删）、
  `opsany_cmdb_delete_model_field`（连带字段数据）、`opsany_cmdb_delete_resource`、
  `opsany_cmdb_resource_auth_delete`、`opsany_control_delete_ip_manager_subnet`、
  `opsany_rbac_delete_user`。
- 批量操作先小样本验证 1 条，再放量。
- 返回里出现 `无操作权限` 时，说明是 RSS/权限问题，不是参数问题——换参数重试没有意义。

## 7. 工具可见性（按授权版本）

服务启动时探测平台授权版本并据此裁剪工具，**看不到某个工具通常是被授权版本挡住了**：

| 授权 | 工具数 | 额外模块 |
|---|---|---|
| 社区版 ce | 60 | CMDB / 管控 / 作业 / 工作台 / RBAC / 基础监控 |
| 企业标准版 se | 63 | + 应用监控、知识库 |
| 企业版 ee | 64 | + 事件中心 |

容器平台、LLMOps、智能巡检、日志、应用监控（APM）的工具字典目前为**空**，即使企业版也不会出现。

## 8. SaaS 开发（建设与交付）

> 本 Skill 的另一半：用 OpsAny 开发框架**新建一个 SaaS**并交付上线，而不是操作已有平台的数据。
> 详细内容在 [references/saas-dev/](references/saas-dev/00-index.md)，本节只给入口与红线。

### 8.1 先判断用户要哪件事

| 用户说的 | 走哪条线 |
|---|---|
| 「查一下资产 / 纳管主机 / 跑个脚本 / 看告警」 | 本文第 2~4 节的 MCP 工具 |
| 「开发一个 XX 平台 / 给平台加个页面 / 接入 ESB」 | 本节 + `references/saas-dev/` |

### 8.2 六份文档

| 文档 | 解决什么 |
|---|---|
| [saas-dev/01-overview.md](references/saas-dev/01-overview.md) | 整体概念、PaaS 七服务、SaaS 组成、开发框架（Vue3 + Django/Go） |
| [saas-dev/02-rbac-menus.md](references/saas-dev/02-rbac-menus.md) | 功能权限（菜单/按钮 4 处注册）与数据权限（资源类型注册 + 判定口径） |
| [saas-dev/03-esb.md](references/saas-dev/03-esb.md) | ESB 接入手册：注册系统/组件/通道，以及调 CMDB、管控的常用通道 |
| [saas-dev/04-ui-spec.md](references/saas-dev/04-ui-spec.md) | 表格四角、弹窗 vs 抽屉、树统计数字、概览页、其它细节 |
| [saas-dev/05-workflow.md](references/saas-dev/05-workflow.md) | 从「一句话需求」到测试环境、验收、上线的完整流程与失败对照 |
| [saas-dev/06-api-spec.md](references/saas-dev/06-api-spec.md) | 响应壳、错误码、分页、三类接口分区、OpenAPI 文档 |

### 8.3 五条红线（违反必返工）

1. **菜单与按钮在 RBAC 注册**（平台/目录/菜单/按钮 4 处 + 迁移），不注册就进不去、按钮永远不显示；
   按钮必须挂在**叶子**节点。
2. **SaaS 间只走 ESB**，不直连对方端口；调 ESB **必须带当前用户 `bk_token`**，
   否则报「token认证失败」（漏传 `EsbApi(token)` 是最高频事故）。
3. **前端产物必须提交**：镜像构建不跑 npm，`static/` 是什么线上就是什么；改完跑
   `scripts/qa/check_dist_freshness.py <app>`，并同步 `templates/index.html` 与 `static/index.html`。
4. **UI 只用 Ant Design Vue 4 + 主题变量**；表格四角、抽屉三段式、树统计数字全层级右对齐，
   照 04 的骨架抄，不要自创布局。
5. **不擅自改版本号、不擅自部署生产**；生产发布必须用户明确确认。

### 8.4 新 SaaS 最短路径

```
准备（社区版 + 主机 SSH 纳管并激活 + 平台 Redis 注册为第三方服务）
  → 代码组 OpsAny + 仓库
  → 本地铺框架（opsany-saas-framework）、改 APPID、跑通
  → 开发者中心建应用 → 部署测试环境
  → RBAC 注册菜单/按钮 + 建策略（admin 走受保护策略自动覆盖）
  → 验收：三账号 × 三语 × 性能 × 权限 403 一致性
  → 生产部署（需确认）
```

## 9. 参考资料

`references/` 下为背景资料，**与本文冲突时以本文为准**：

| 文档 | 内容 |
|---|---|
| [mcp-tools.md](references/mcp-tools.md) | 全部工具的参数表、枚举、返回说明（顶部有「工具名 → 小节」索引） |
| [cmdb.md](references/cmdb.md) | 资源模型与业务建模说明 |
| [agent.md](references/agent.md) | 管控 Agent 原理与部署 |
| [access-arch.md](references/access-arch.md) | 统一权限与访问架构 |
| [opsany-paas.md](references/opsany-paas.md) | PaaS 平台架构 |
| [opsany-saas.md](references/opsany-saas.md) | SaaS 应用说明 |
| [deploy-arch.md](references/deploy-arch.md) | 部署架构 |
| [getting_started.md](references/getting_started.md) | 平台快速开始 |
| [saas-dev/00-index.md](references/saas-dev/00-index.md) | **SaaS 开发指南索引**（概念 / RBAC / ESB / UI 规范 / 流程 / API 六篇） |

## 10. 相关资源

- 官网：https://www.opsany.com/
- 文档：https://docs.opsany.com/
- 在线演示：https://demo.opsany.com/
- 更新记录：[CHANGELOG.md](CHANGELOG.md)
- 问题反馈：见平台「建议反馈」入口，或通过官网「联系我们」获取技术支持
