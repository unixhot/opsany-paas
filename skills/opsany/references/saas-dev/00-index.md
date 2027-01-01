# OpsAny SaaS 开发指南 · 索引

> 面向「用 OpsAny 开发框架新建 SaaS 并交付上线」。运维操作（查资产、执行脚本、查告警）见
> [../../SKILL.md](../../SKILL.md) 的 MCP 章节，两者互不替代。

## 1. 我该看哪篇

| 你现在要做的 | 看这篇 |
|---|---|
| 搞清 OpsAny 是什么、PaaS 有哪些服务、一个 SaaS 由什么组成 | [01-overview.md](01-overview.md) |
| 让菜单出现、让按钮显示、给不同人不同权限（含数据权限） | [02-rbac-menus.md](02-rbac-menus.md) |
| 我的 SaaS 要**被**别人调 / 我要**调** CMDB、管控平台 | [03-esb.md](03-esb.md) |
| 做列表页 / 弹窗还是抽屉 / 树 / 概览页，要和内置 SaaS 长得一样 | [04-ui-spec.md](04-ui-spec.md) |
| 从「一句话需求」到「测试环境可访问」「上线」 | [05-workflow.md](05-workflow.md) |
| 定接口：响应壳、错误码、分页、OpenAPI 文档 | [06-api-spec.md](06-api-spec.md) |

## 2. 五条红线（先记这五条，能避掉 80% 的返工）

1. **菜单/按钮在 RBAC，不在你的仓库**：不注册 = 页面进不去、按钮永远不显示。
   功能权限与数据权限都归 `opsany-saas-rbac`（[02](02-rbac-menus.md)）。
2. **SaaS 之间只走 ESB**：不直连对方端口；调 ESB 必须带**当前用户 `bk_token`**，
   否则返回「token认证失败」（[03](03-esb.md)）。
3. **前端产物必须提交**：镜像构建不跑 npm，仓库 `static/` 里是什么，线上就是什么；
   改完跑 `scripts/qa/check_dist_freshness.py <app>`（[05](05-workflow.md)）。
4. **UI 只用 Ant Design Vue 4 + 主题变量**，表格四角、抽屉三段式、树统计数字右对齐，
   照 [04](04-ui-spec.md) 的骨架做，不要自己发明布局。
5. **不擅自改版本号、不擅自部署生产**：`app.yml`/`VERSION` 由发布计划定；
   上生产必须用户明确确认。

## 3. 最短路径（新 SaaS）

```
准备（社区版 + SSH 纳管主机 + Redis 第三方服务激活）
  → 建代码组 OpsAny + 仓库
  → 本地铺框架、改 APPID、跑通
  → 开发者中心建应用、部署测试环境
  → RBAC 注册菜单/按钮 + 建策略
  → 验收（三账号 × 三语 × 性能）
  → 生产部署（需确认）
```

## 4. 关键接口速查

| 动作 | 入口 |
|---|---|
| 开发者中心建应用 | `/o/paas/`（页面）→ `app/`、`app/<code>/env/` |
| 应用引擎发布 | `POST /o/appengine/api/appengine/v0_1/apps/<code>/<test|prod>/releases/` |
| 用户态接口 | `/o/<app>/api/<app>/v0_1/` |
| ESB 回调接口 | `/o/<app>/api/<app>/esb/v0_1/` |
| 调别人（ESB） | `POST /c/compapi/<system>/<path>/` |
| 菜单下发 | `GET /o/<app>/api/<app>/v0_1/get-menu/` |
| 数据权限快照 | `GET /o/rbac/api/rbac/v0_1/data-policy/` |
| ESB 落库（升级） | `cd /opt/opsany/paas/esb && python manage.py sync_system_and_channel_data` |

## 5. 参考实现（照抄比从零写快）

| 类型 | 仓库 |
|---|---|
| 通用 CRUD / 工单 | `opsany-saas-workbench` |
| 模型与实例 / 标签 | `opsany-saas-cmdb` |
| 主机与采控 | `opsany-saas-control` |
| 编排执行 | `opsany-saas-job`、`opsany-saas-pipeline` |
| Go 后端示例 | `opsany-saas-code`（`backend-go/`） |
| 脚手架 | `opsany-saas-framework` |
