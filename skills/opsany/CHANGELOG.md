# 更新记录

## 1.2.0 — 2026-12-03

**新增能力：SaaS 开发指南**（原 Skill 只覆盖「用 MCP 工具做运维」，本次补上「用开发框架建设并交付 SaaS」）

- `SKILL.md` 新增第 8 节「SaaS 开发（建设与交付）」：入口判断（运维 or 开发）、六份文档导航、
  五条红线（RBAC 注册 / 只走 ESB 且带 token / 前端产物必提交 / UI 只认 antd-vue4 + 主题变量 / 不擅改版本号与不擅部署生产）、
  新 SaaS 最短路径。
- `description` 扩充开发侧关键词（SaaS 开发、开发框架、ESB、RBAC、菜单注册、数据权限、Vue3、Django、Go、上线部署），
  保证「帮我开发一个 XX 平台」能命中本 Skill。
- 新增 `references/saas-dev/` 六篇：
  - `00-index.md`：导航、五条红线、关键接口速查、参考实现对照。
  - `01-overview.md`：四条基本约定（Vue3 + Django/Go、APPID/Secret、SaaS 间只走 ESB、权限归 RBAC）、
    PaaS 七服务（login/paas/esb/appengine/websocket/mcp-server/opsant）与版本策略、SaaS 仓库组成与五类运行机制。
  - `02-rbac-menus.md`：功能权限四级节点与两条链路、新增菜单+按钮的 4 处改动与迁移骨架、
    受保护策略自动跟随、前端 `$hasBtn`/`btnAuth` 联动、数据权限资源类型注册与判定口径（默认 deny、admin bypass）。
  - `03-esb.md`：组件类骨架（`Component` + `Form` + `handle` + `outgoing.http_client`）、
    `toolkit/configs.py` 与 `base_api_url`（指向 `esb/v0_1`）、`SYSTEMS`/`CHANNELS` 声明、
    两条落库路径（sync 命令 vs SQL 种子）、调用协议与 CMDB/管控常用通道、错误对照。
  - `04-ui-spec.md`：表格四角（搜索/新建刷新设置视图/批量/分页）、弹窗 vs 抽屉决策表与两套设计原则、
    树统计数字右对齐的三层实现与三个反例、概览页面板与卡片机制、上线前细节清单。
  - `05-workflow.md`：六阶段流程（准备环境 → 代码仓库 → 本地开发 → 建应用+部署测试 → 验收 → 上线）、
    每阶段检查点与失败对照、给 Agent 的「一句话交付」执行清单。
  - `06-api-spec.md`：三类接口分区（用户态/ESB/OpenAPI）、统一响应壳与错误码、分页与命名、
    幂等与异步、OpenAPI 文档现状与最小 spec 骨架、版本兼容。

**校正（以代码为准）**
- 平台序号占用表按 `rbac/init_data/init_data_v8.py` 现状整理（0~21 内置，14/17 已下线；新平台从 99 起）。
- ESB 组件调用的是 SaaS 的 `api/<app>/esb/v0_1/` 前缀（不是 `v0_1`），已在 03 明确。
- 「调 ESB 必须带当前用户 token」写成红线：2026-12 监控平台告警/通知规则全部失败即因 `EsbApi()` 漏传 token。

## 1.1.0 — 2026-10-23

按 `opsany-mcp-server`（VERSION 2.3.5，`tool_list.py` 的 `_get_tool()`）源码逐项核对后修订：

**修正**
- 11 处工具名缺 `opsany_` 前缀（`create_model`、`create_host`、`work_order_submit` 等），照原文调用会 `tool not found`。
- `description` 重写：补触发场景与英文关键词，提升被选中概率。
- 配置示例里写死的 `username: admin` 改为占位符，并注明必须与 token 同账号。

**新增**
- 「接入前检查」：先用 `opsany_rbac_get_my_user_info` 探活；失败时核对 4 项配置，不要换工具重试。
- 分页硬规则：默认 20 条，先读 `total`，禁止拿第一页当全量。
- 「从告警到处置」主线链路（事件中心 → 定位主机 → 查资产 → 处置脚本 → 知识库 → 提单）。
- 高频参数速查与枚举速查表（`host_info_list` 必填项、`run_script_by_id` 的 `server` 语义、各模块分页参数差异、枚举原始拼写）。
- `references/mcp-tools.md`：66 个小节标题补工具名，顶部加「工具名 → 小节」索引表。

**校正（以源码为准）**
- 工具数：社区版 60 / 企业标准版 63 / 企业版 64，与 `_get_tool()` 实跑一致。
- 容器平台、LLMOps、智能巡检、日志、APM 的工具字典为空 → 明确「本期不含堡垒机、云管」。
- `opsany_workbench_work_order_folder`、`opsany_job_run_script_by_script` 未注册 → 标为「不要调用」。
- 当前 `server.py` 只暴露 `/sse`，`config.yaml` 的 `streamable_http` 段未实现，客户端仍用 `/sse`。

**结构调整**
- `SKILL.md` 361 → 254 行：工具明细压缩为「模块 → 能力 → 常用工具」表，细节交给 references。
- references 每篇补「适用版本 / 最后更新 / 与 SKILL.md 冲突时以其为准」抬头。

## 1.0.0 — 初始版本

首个版本：九大 SaaS 的工具清单、8 个场景案例、返回结构与操作安全约定。
