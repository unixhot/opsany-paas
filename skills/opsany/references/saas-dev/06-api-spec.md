# 06 · SaaS 接口规范（OpenAPI）

> 每个 SaaS 除了在 ESB 注册系统，**自身也要有对外可用的 API**：同一套业务逻辑，三种出口
> （用户态 / ESB / OpenAPI），契约一致、鉴权不同。

## 1. 三类接口分区（不能混）

| 分区 | 路径 | 鉴权 | 调用方 |
|---|---|---|---|
| **用户态** | `/o/<app>/api/<app>/v0_1/...` | `bk_token` cookie + RBAC 按钮/数据权限 | 本 SaaS 前端 |
| **ESB 专用** | `/o/<app>/api/<app>/esb/v0_1/...` | `bk_app_code` + `bk_app_secret`（+ 可选透传 `bk_token`） | ESB 组件回调 |
| **OpenAPI** | `/o/<app>/api/<app>/open/v0_1/...` | `X-OpenAPI-Token`（长期令牌，可吊销） | 第三方系统 / 自动化 |

规则：

- 三套**共用 service 层**，不要复制业务逻辑；鉴权在视图层做差异。
- ESB 分区**不能**依赖用户 cookie（服务间调用没有），必须走 APP_CODE/APP_TOKEN；
  需要用户身份时由调用方把 `bk_token` 显式传进来。
- OpenAPI 分区用于「没有 OpsAny 登录态」的外部系统，令牌可绑定用户身份，审计里能追溯。

## 2. 响应壳（全平台统一）

```json
{
  "code": 200,
  "successcode": 20001,
  "message": "信息获取成功",
  "data": {}
}
```

| 字段 | 说明 |
|---|---|
| `code` | HTTP 语义码（200/401/403/404/422/500） |
| `successcode` | 成功时的业务码（`2xxxx`）；失败时换成 `errcode`（`4xxxx`/`5xxxx`） |
| `message` | 给用户看的中文/多语言文案 |
| `data` | 业务数据；无数据用 `null` 或 `[]`，**不要省略字段** |

失败时：

```json
{"code": 422, "message": "唯一标识不能为空", "errcode": 42212}
```

约定：

- **成功与失败不要用同一套字段**（成功 `successcode`、失败 `errcode`），前端靠 `code` 分支；
- 失败必须是**可读文案**，禁止把 traceback / 异常类名直接返回给用户；
- 批量操作返回 `{"success": n, "failed": m, "errors": [{"id":..., "message":...}]}`。

### 2.1 核心错误码

| code / errcode | 含义 | 前端动作 |
|---|---|---|
| `401` / `40100` | 登录态失效 | 跳登录，不要重试 |
| `403` / `40300` | 无操作权限 | 提示「无操作权限」，**换参数无用** |
| `404` / `40400` | 数据不存在 | 提示并刷新列表 |
| `422` / `422xx` | 参数/业务校验失败 | 展示 `message`，定位到字段 |
| `500` / `50000` | 服务异常 | 提示 + 记录日志，附 traceback 到服务端日志 |

## 3. 分页 / 筛选 / 排序

历史 SaaS 里两套分页参数并存（`current/pageSize` 与 `page/limit`），**新 SaaS 统一**：

| 参数 | 类型 | 默认 | 说明 |
|---|---|---|---|
| `current` | int | 1 | 页码，从 1 开始 |
| `pageSize` | int | 10 | 每页条数，上限 200（导出另走异步） |
| `search_type` | str | - | 搜索字段名 |
| `search_data` | str | - | 搜索值（模糊） |
| `order_by` | str | `-create_time` | 排序字段，`-` 前缀表示倒序 |

返回：

```json
{"current": 1, "pageSize": 10, "total": 137, "data": []}
```

要点：

- `total` 必返回（前端分页器要用）；`total` 与 `data.length` 不等是正常的；
- 大表分页**不要用 OFFSET 深翻**（>1 万条会慢），改用「上一页最后一条的 id」游标；
- 列表默认不带大字段（详情才带），避免 20000 条列表返回 10MB。

## 4. 资源与命名

| 项 | 规范 |
|---|---|
| 路径 | 全小写 + 连字符：`/alert-rule/`、`/host-group/`；**集合用复数不加 s**（平台惯例），保持同仓一致 |
| 方法 | `GET` 查、`POST` 建、`PUT` 改、`DELETE` 删；批量用 `POST /batch-delete/` 或 `DELETE` 带 `id_list` |
| 单资源 | 路径参数或 query 都支持：`/alert-rule/<id>/` 与 `/alert-rule/?id=`（平台历史两种都有，**新接口优先路径参数**） |
| 字段命名 | 小写下划线（`create_time`）；模型中文字段 code 用 `{MODEL}_{FIELD}` |
| 时间 | `YYYY-MM-DD HH:MM:SS`（字符串，本地时区）；需要时区信息时用 ISO8601 带偏移 |
| 布尔 | 用 `true/false`；库里 `1/0` 的字段在接口层转换 |

## 5. 幂等、超时、批量

- **写接口要幂等**：重复提交（网络重试/双击）不能产生两条记录 —— 用唯一键或 `request_id` 去重；
- 长任务（构建/扫描/导出）**不要同步等**：返回 `task_id`，前端轮询状态接口；
- 批量接口单次上限（建议 200 条），超限返回明确错误而不是静默截断；
- 所有外部调用（ESB/HTTP）都要设超时，默认 30s；批量/扫描类在通道声明与调用方同时调大。

## 6. OpenAPI 文档

**现状**：平台内已有 `swagger/` 目录（如 cmdb），是**手写文档页**（渲染 `docs/index.html`），
不是自动生成的 spec。新 SaaS 不要指望"框架自动出文档"。

**推荐做法**（二选一）：

| 方式 | 做法 | 适合 |
|---|---|---|
| 自动生成 | Django：`drf-spectacular`（`/api/schema/` + Swagger UI）；Go：`swaggo/swag` 注解生成 `swagger.json` | 接口多、迭代快 |
| 手写 spec | 仓库根放 `openapi.yaml`（OpenAPI 3.0），用静态 Swagger UI 渲染 | 接口少、要对外交付 |

最小 spec 骨架（手写时照这个填）：

```yaml
openapi: 3.0.3
info:
  title: OpsAny 巡检平台 API
  version: 1.0.0
  description: 认证方式见 securitySchemes；所有响应统一为 {code, successcode|errcode, message, data}
servers:
  - url: https://<域名>/o/<app>/api/<app>/v0_1
security:
  - bkToken: []
paths:
  /alert-rule/:
    get:
      summary: 告警规则列表
      parameters:
        - {name: current, in: query, schema: {type: integer, default: 1}}
        - {name: pageSize, in: query, schema: {type: integer, default: 10}}
      responses:
        '200':
          description: 成功
          content:
            application/json:
              schema:
                $ref: '#/components/schemas/Page'
components:
  securitySchemes:
    bkToken: {type: apiKey, in: cookie, name: bk_token}
    openApiToken: {type: apiKey, in: header, name: X-OpenAPI-Token}
  schemas:
    Page:
      type: object
      properties:
        current: {type: integer}
        pageSize: {type: integer}
        total: {type: integer}
        data: {type: array, items: {type: object}}
```

要求：

- spec 与代码**同一次提交**更新（改接口不改 spec = 文档失效）；
- 每个接口写清：鉴权方式、必填参数、错误码、分页；
- 有 ESB 通道的接口，在 spec 里标注「已注册 ESB 通道：`/system/path/`」，方便对端查。

## 7. 版本与兼容

- 路径版本 `v0_1` 保持不动；破坏性变更（删字段/改语义）**新建 `v0_2`**，旧版至少保留一个大版本；
- 加字段是兼容的（前端要容忍未知字段）；删字段/改类型不兼容；
- 接口下线前先在 `docs/` 与 CHANGELOG 标注「弃用 + 替代接口 + 预计移除版本」。

## 8. 自检清单

- [ ] 三类分区路径正确，ESB 分区不依赖 cookie
- [ ] 响应壳统一（`code` + `successcode/errcode` + `message` + `data`），失败文案可读
- [ ] `40100` / `40300` 已在前端统一处理
- [ ] 分页参数用 `current/pageSize`，`total` 必返回
- [ ] 写接口幂等；长任务异步 + 轮询
- [ ] `openapi.yaml` 或自动 spec 已生成，与代码同批提交
- [ ] 每个写接口都有按钮码，未授权时返回 403 且前端隐藏按钮
- [ ] 导出/批量等旁路接口同样过数据权限（最常见的漏网点）
