# 01 · 整体概念与 PaaS 服务

> 本文件是「OpsAny SaaS 开发指南」的总纲。读完应能回答：OpsAny 是什么、一个 SaaS 由什么组成、
> 依赖哪些 PaaS 服务、版本怎么管理、权限与菜单归谁管。

## 1. 一句话定位

OpsAny 是 **PaaS + SaaS** 架构的运维平台：PaaS 提供登录、网关、应用引擎、消息通道等基础能力，
每个 SaaS 是一个独立交付、独立部署的 Web 应用，通过 ESB 互相调用，通过统一权限（RBAC）共享用户与权限。

本指南面向**用 OpsAny 开发框架新建一个 SaaS 并交付上线**，不面向平台自身的运维（那部分见 SKILL.md 正文的 MCP 章节）。

## 2. 四条基本约定

| # | 约定 | 落地方式 |
|---|---|---|
| 1 | 前端统一 **Vue 3**，后端可选 **Django** 或 **Go** | 开发框架 `opsany-saas-framework` 一套前端 + 两套后端，接口契约完全一致 |
| 2 | 每个 SaaS 有**唯一 APPID + Secret Key** | 容器配置 `<app>-init.py`；ESB 调用时作 `bk_app_code` / `bk_app_secret` |
| 3 | SaaS 之间**只走 ESB**，不直连对方端口 | 调用 `/c/compapi/<system>/<path>/`；对端以 `esb/v0_1` 前缀暴露接口 |
| 4 | 权限与菜单**统一在 RBAC** | 功能权限（页面/按钮）+ 数据权限（资源范围）都在 `opsany-saas-rbac` 注册与授权 |

推论（最容易踩的）：

- 新 SaaS 的菜单**不注册就不显示**，即使前端路由写了页面；
- 新 SaaS 的按钮**不注册就收不到 `btnAuth`**，`v-if` 永远 false；
- 跨 SaaS 取数**不要**直接请求对方 `/o/<app>/api/...`（没有用户态、也没有统一鉴权），要走 ESB。

## 3. PaaS 服务一览

全部开源，源码在 `opsany-paas` 仓库（`paas-ce/paas/` 与 `paas-ce/paas/mcp-server`、`opsany-proxy` 另仓）。

| 服务 | 容器 | 端口 | 作用 | 版本策略 |
|---|---|---|---|---|
| **Login** | `opsany-paas-login` | 8003 | 统一登录、用户与会话（`bk_token`）、改密 | 统一管理 |
| **PaaS** | `opsany-paas-paas` | 8001 | 开发者中心：应用创建、环境（测试/生产）部署、代码仓库认证、主机管理 | 统一管理 |
| **ESB** | `opsany-paas-esb` | 8002 | API 网关：组件/通道/系统管理，SaaS 间调用的唯一入口 | 统一管理 |
| **AppEngine** | `opsany-paas-appengine` | 8000 | 应用引擎：把 SaaS 代码构建成容器并运行（`app.yml` 驱动） | 统一管理 |
| **Websocket** | `opsany-paas-websocket` | 8004 | 消息推送、站内信、大屏数据通道；`saas/`、`init/` 目录走 `docker cp` 更新，**不重建镜像** | 统一管理 |
| **MCP Server** | `opsany-paas-mcp-server` | 8020 | 把平台能力暴露为 MCP 工具（本 Skill 运维章节的底座） | **跟随 SaaS 版本** |
| **OpsAnt**（opsany-proxy） | `opsany-paas-proxy` | 8010 | 多机纳管代理（pull 模型，对标 Ansible/Prometheus 拉取） | **跟随 SaaS 版本** |

其余基础服务（非 PaaS 代码，属于部署栈）：MySQL 8.4、Redis、MongoDB、Nginx/OpenResty、Consul、
（可选）Prometheus / Alertmanager / Grafana / Zabbix / Nexus / Jenkins / SaltStack。

> 🔴 **版本口径**：只有 OpsAnt、MCP Server 的版本跟随 SaaS（等于 SaaS 发布版本）；其余 PaaS 服务用根目录
> `VERSION` 统一管理。改代码时**不要**顺手改 `app.yml` 或 `VERSION`，版本号由发布计划决定。

## 4. 一个 SaaS 的组成部分

```
<app-id>/                        # 仓库目录名 = APPID，如 opsany-saas-workbench
├── app.yml                      # 应用元数据（name/version/端口/依赖库/启动命令）
├── VERSION                      # 版本号（与 app.yml 保持一致）
├── docker/Dockerfile            # 镜像构建（前端产物直接 COPY，不在镜像里跑 npm）
├── settings.py / urls.py        # Django 入口（Go 版为 backend-go/cmd/server）
├── <app>/                       # 业务代码：views / models / urls / utils
├── frontend/                    # Vue3 源码（dist 构建后同步到 static/）
├── static/  templates/          # 运行期静态产物 + SPA 入口（后端渲染）
└── docs/                        # 平台内文档
```

关键机制：

| 机制 | 说明 |
|---|---|
| **部署前缀** | 平台用 `/o/<app-id>/` 反向代理到该 SaaS 容器端口（如 `/o/workbench/` → 7002） |
| **接口前缀** | `/o/<app-id>/api/<app-id>/v0_1/`；供 ESB 回调的专用前缀是 `/o/<app-id>/api/<app-id>/esb/v0_1/`（无用户态，走 APP_CODE/APP_TOKEN） |
| **配置外挂** | `${INSTALL_PATH}/conf/opsany-saas/<app-id>/` 下 5 个文件：`<app>-init.py`（APPID/Secret）、`<app>-prod.py`（DB 等）、`<app>-nginx.conf`、`<app>-supervisor.ini`、`<app>-uwsgi.ini` |
| **登录态** | 复用平台 `bk_token` cookie，无需自建登录；`errcode=40100` 表示登录态失效 |
| **主题/水印/语言** | 平台通过用户信息下发（`userInfo.theme`、水印配置、`opsany_language` cookie） |
| **公共头部** | 顶栏、平台导航、消息、公告由 workbench 以 UMD 组件 `<opsany-header>` 提供，各 SaaS 共用 |

## 5. 开发框架：一套前端、两套后端

`opsany-saas-framework` 是官方脚手架，**接口契约一致**，可任选后端，也可同时跑、随时切换。

| | Python 版（默认） | Go 版（`backend-go/`） |
|---|---|---|
| 语言/框架 | Python 3.12 · Django 4.2.16 · BlueApps | Go 1.22+ · Gin · GORM |
| 交付物 | Django 工程（容器内 uWSGI 承载） | 单个静态二进制（`CGO_ENABLED=0`） |
| 本地启动 | `python manage.py runserver 127.0.0.1:8888` | `cd backend-go && go run ./cmd/server`（:8000） |
| 适用 | 要用 Celery / blueapps / 富 Python 生态 | 要单二进制、启动快、运行依赖少 |

前端栈：Vue `3.5.x` + Vite `6.x` + **Ant Design Vue `4.2.x`** + Pinia `3.x` + vue-i18n `9.x` + Less。
包管理器用 **npm**（仓库里有 `pnpm-lock.yaml` 但已被忽略，不要用 pnpm）。

框架已集成的平台能力：统一认证、统一权限（菜单/按钮下发）、消息通知、动态主题、背景水印、三语国际化。

## 6. SaaS 清单与参考实现

新建 SaaS 时，**优先抄最接近的现网 SaaS**，而不是从零写：

| 场景 | 参考仓库 |
|---|---|
| 通用 CRUD + 树 + 概览 | `opsany-saas-workbench`（工单）、`opsany-saas-cmdb`（模型/实例） |
| 主机/资源操作类 | `opsany-saas-control`（纳管、采控、IP 管理） |
| 编排执行类 | `opsany-saas-job`（脚本/文件/作业）、`opsany-saas-pipeline` |
| 代码/制品/部署 | `opsany-saas-code`（Go 后端）、`opsany-saas-repo`、`opsany-saas-deploy` |
| 知识/文档类 | `opsany-saas-kbase` |
| 告警/事件类 | `opsany-saas-monitor`、`opsany-saas-event` |

> 这 20+ 个 SaaS 就是「规范的可执行版本」。UI 规范的每一条都能在上面找到实现，
> 遇到本文没写清的细节，去对应仓库看真实代码，不要凭想象。

## 7. 术语对照

| 词 | 含义 |
|---|---|
| APPID | SaaS 的仓库名与平台标识（如 `workbench`、`control`），也是 `/o/<app>/` 前缀 |
| 系统（system） | ESB 里的一个「被调用方」，通常是某个 SaaS；`name` 大写（`CMDB`/`CONTROL`），通道路径用小写 |
| 组件（component） | ESB 里一个可被调用的 API 定义（`generic.<system>.<path>`） |
| 通道（channel） | 组件的对外路径与类型（执行类 1 / 查询类 2）、超时 |
| 平台/目录/菜单/按钮 | RBAC 的四级节点，见 [02-rbac-menus.md](02-rbac-menus.md) |
| 策略（strategy） | 一组按钮授权的集合，绑给用户或用户组 |
