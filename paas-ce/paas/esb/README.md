# PaaS平台社区版之API网关

## 简介

API网关是PaaS平台中的API接口服务总线。它将底层原子平台或第三方系统接口，以自助对接的方式或编码的方式封装成一个个原子组件，以统一的云API规范为上层SaaS应用提供API服务。esb目录是API网关的源码目录。

API网关的主要作用是：

- 为SaaS应用开发者提供蓝鲸官方服务云API
- 为管理员提供自助接入API到API网关的服务
- 为管理员提供网关管理入口
- 提供组件开发模板，支持编码形式开发API组件对接API网关

## 技术栈

- framework: Django 1.8.11
- database: mysql
- cache: redis

## 依赖说明

- mysql: 平台数据库
- redis: 缓存服务
- login: 调用统一登录服务接口，判定用户登录态
- paas: 访问PaaS平台数据库，认证SaaS应用

## 支持的组件列表

项目默认支持的蓝鲸官方系统组件列表：

- bk_login: 统一登录
- bk_paas: 蓝鲸PaaS平台
- cc: 配置平台
- fta: 故障自愈
- sops: 标准运维

如要使用这些系统的组件，需要在项目配置文件 configs/default.py 中更新对应系统的服务域名地址


## ESB 组件接入指南（把 SaaS 接口开放给其他 SaaS 调用）

> 目标：把某个 SaaS（示例：工作台 workbench）的后端接口，通过 ESB 注册成标准通道，
> 让其他 SaaS 用 `POST /api/c/compapi/<通道路径>/` 统一调用。
>
> 本文所有结论均来自本仓库代码与真实提交记录，关键行号/文件已标注，可自行核对。

---

### 0. 一句话流程

```
① 写组件类（Python，负责参数校验 + 转发请求）  →  ② 注册系统（esb_component_system）
   →  ③ 注册通道（esb_channel）  →  ④ sync_api_docs 生成 API 文档  →  ⑤ 重启 esb 进程  →  ⑥ 验证
```

> ④ 必须在 ⑤ 之前执行，且必须在 ③ 之后：`sync_api_docs` 遍历的是**已落库的通道**，
> 通道没建就生成不出文档；同时它会 import 组件类，能顺带做一次上线前语法/文档预检。详见 §5.4。

三个对象的关系：

```
esb_channel.path            → 对外 URL：/api/c/compapi<path>
esb_channel.component_codename → generic.<sys_name>.<组件英文名>  → 落到某个组件类
组件类.handle()             → 用 configs.host + base_api_url + 后端相对路径 请求 SaaS 后端
```

---

### 1. 原理：组件是怎么被加载和匹配的

| 环节 | 代码位置 | 说明 |
|---|---|---|
| 扫描组件目录 | `paas-ce/paas/esb/components/esb_conf.py:42` | `component_groups` 里登记 `components/generic/apis/`，`name_prefix = 'generic.'` |
| 递归注册 | `paas-ce/paas/esb/esb/component/base.py:370-400` | `os.walk` 扫目录；**跳过 `toolkit/`、`apidoc/`、以 `_` 开头的文件**，其余每个 `.py` 自动 import 并注册 |
| 组件名生成 | `esb/component/base.py:216-224` | `name = generic. + sys_name.lower() + '.' + smart_lower(类名)` |
| 通道匹配 | `esb/routers.py:34-70` | 按 `path` 查 `esb_channel`，再 `get_comp_by_name(component_codename)` 取组件类 |
| 一个通道一个路径 | `esb/channel/base.py:284-310` | `ESBChannel.objects.filter(path=...)`，**每次请求实时查库**，所以通道改动不用重启 |

#### 结论（很关键）

1. **组件不用手写导入语句**，放进 `components/generic/apis/<系统>/` 就会被自动注册 —— 仅在**进程启动时**扫一次。
2. 因此：**新增/修改组件 `.py` 必须重启 esb 进程**；**新增/修改通道记录不需要重启**。
3. `component_codename` 必须与「目录名 + 文件名」严格对应，写错就是 `COMPONENT_NOT_FOUND`。

#### 组件类命名对照（必须一致）

| 项 | 值 | 来源 |
|---|---|---|
| 目录 | `workbench/` | = `configs.SYSTEM_NAME`，也 = 系统的 `name` 小写 |
| 文件 | `get_work_order_inst.py` | snake_case |
| 类名 | `GetWorkOrderInst` | CamelCase，`smart_lower` 后正好等于文件名 |
| `component_codename` | `generic.workbench.get_work_order_inst` | `generic.` + 目录 + `.` + 文件名 |
| 通道路径（惯例） | `/workbench/get_work_order_inst/` | 与 codename 后两段一致（也可用 kebab-case，见 §5.3） |

---

### 2. 步骤一：添加目录与组件文件

#### 2.1 目录（已存在则跳过）

```
paas-ce/paas/esb/components/generic/apis/workbench/          # 已存在
paas-ce/paas/esb/components/generic/apis/workbench/toolkit/  # 已存在，新系统才需要建
```

新系统时必须建的 toolkit 两个文件（照抄现有系统，只改 `SYSTEM_NAME`）：

```python
# components/generic/apis/<sys>/toolkit/configs.py
from esb.utils import SmartHost
import settings

SYSTEM_NAME = 'workbench'          # 必须等于目录名小写

host = SmartHost(
    host_prod=settings.PAAS_DOMAIN,
)
```

```python
# components/generic/apis/<sys>/toolkit/tools.py
import settings

# 注意：workbench 后端 ESB 视图是 /workbench/api/workbench/esb/v0_1/，带 esb 段
base_api_url = "/{}/workbench/api/workbench/esb/v0_1/".format(getattr(settings, "BK_ENV", "o"))
```

> `toolkit/` 目录不会被当成组件注册，可以放任意辅助代码。

#### 2.2 查询类组件模板（GET，只读）

参考实现：`components/generic/apis/workbench/get_work_order_inst.py`、`get_home_page_duty.py`

```python
# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class GetXxx(Component):
    """
    apiMethod GET

    ### 功能描述

    一句话说明这个接口做什么

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段 | 类型 | 必选 | 描述 |
    | --- | --- | --- | --- |
    | page | int | 否 | 页码 |

    ### 请求参数示例

    ```python
    {
        "bk_app_code": "esb-test-app",
        "bk_app_secret": "xxx",
        "bk_token": "xxx-xxx-xxx",
        "page": 1
    }
    ```

    ### 返回结果示例

    ```python
    {
        "code": 200,
        "apicode": 20000,
        "result": true,
        "request_id": "xxxxxxxx",
        "message": "信息获取成功",
        "data": {}
    }
    ```
    """

    sys_name = configs.SYSTEM_NAME

    class Form(BaseComponentForm):
        page = forms.IntegerField(required=False)

        def clean(self):
            # 白名单：不在 keys 里的入参会被静默丢弃
            return self.get_cleaned_data_when_exist(keys=["page"])

    def handle(self):
        params = self.form_data
        params['operator'] = self.current_user.username

        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}your-backend-path/'.format(base_api_url),
            params=params,
            data=None,
            cookies=self.request.wsgi_request.COOKIES,
        )

        code = response['code']
        if code == 200:
            result = {
                'code': response['code'],
                'api_code': response['successcode'],
                'message': response['message'],
                'result': True,
                'data': response.get('data', None),
            }
        else:
            result = {
                'api_code': response['errcode'],
                'result': False,
                'message': response['message'],
            }
        self.response.payload = result
```

#### 2.3 执行类组件模板（POST，有副作用）

参考实现：`components/generic/apis/workbench/work_order_submit.py`、`control/log_agent_deploy.py`

```python
# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class PostXxx(Component):
    """
    apiMethod POST

    ### 功能描述

    一句话说明这个写操作做什么

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段 | 类型 | 必选 | 描述 |
    | --- | --- | --- | --- |
    | name | str | 是 | 名称 |
    """

    sys_name = configs.SYSTEM_NAME

    class Form(BaseComponentForm):
        name = forms.CharField(required=True)          # Django Field 默认 required=True
        remark = forms.CharField(required=False)

        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["name", "remark"])

    def handle(self):
        params = self.form_data
        params['operator'] = self.current_user.username

        response = self.outgoing.http_client.post(
            host=configs.host,
            path='{}your-backend-path/'.format(base_api_url),
            params=None,
            data=json.dumps(params),                    # body 必须是 JSON 字符串
            cookies=self.request.wsgi_request.COOKIES,
        )

        code = response['code']
        if code == 200:
            result = {
                'code': response['code'],
                'api_code': response['successcode'],
                'message': response['message'],
                'result': True,
                'data': response.get('data', None),
            }
        else:
            result = {
                'api_code': response['errcode'],
                'result': False,
                'message': response['message'],
            }
        self.response.payload = result
```

#### 2.4 Form 三道闸门（最容易踩）

1. **`forms.Field()` 默认 `required=True`** —— 只想可选必须显式写 `required=False`，
   否则前端不传就直接 `400 参数错误`（`common/forms.py:83 get_cleaned_data_or_error()` 抛 `CommonAPIError`）。
2. **`clean()` 里的 `keys=[...]` 是白名单** —— 没列进去的入参会被静默丢弃，转发不到后端。
   无参接口写 `keys=[]`。
3. **`get_request_params`（`esb/common/base_utils.py:217-235`）只读一侧**：
   GET 只读 query string，POST 只读 JSON body。所以组件里 `http_client.get(params=...)` /
   `http_client.post(data=json.dumps(...))` 要成对，放错侧参数会丢。
   `bk_token` 也必须在被读取的那一侧，否则报 `Token [bk_token] and APP Secret [bk_app_secret] cannot be empty`。

---

### 3. 步骤二：添加系统（`esb_component_system`）

> **工作台已存在**：`id = 9, name = WORKBENCH, label = OpsAny 工作台, execute_timeout = 30, query_timeout = 30`。
> 已存在就跳过本节，直接用 `name = 'WORKBENCH'` 查 id。

#### 3.1 页面方式

地址：`https://<paas>/esb/embed/system/` → 「+ 添加系统」

| 页面字段 | 表字段 | 填写说明 |
|---|---|---|
| 系统名称 | `name` | 大写英文，唯一标识，如 `WORKBENCH`；**必须等于组件目录名的大写形式** |
| 系统标签 | `label` | 中文展示名，如 `OpsAny 工作台` |
| 系统接口负责人 | `interface_admin` | 负责人账号 |
| 执行类超时时长 | `execute_timeout` | 秒；空则默认 30 |
| 查询类超时时长 | `query_timeout` | 秒；空则默认 30 |
| 文档分类 | `doc_category_id` | 3（OpsAny 类系统常用），可空 |

#### 3.2 SQL 方式（幂等，可重复执行）

```sql
-- 库：opsany_paas
INSERT INTO esb_component_system
    (name, label, component_admin, interface_admin, system_link, belong_to, remark,
     execute_timeout, query_timeout, doc_category_id)
SELECT 'WORKBENCH', 'OpsAny 工作台', '', 'admin', '', '', '', 30, 30, 3
FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM esb_component_system WHERE name = 'WORKBENCH');

-- 取 id（后面注册通道要用）
SELECT id, name FROM esb_component_system WHERE name = 'WORKBENCH';
```

> `name` 在本表**没有唯一索引**，所以用 `WHERE NOT EXISTS` 做幂等，别用 `ON DUPLICATE KEY`。

---

### 4. 步骤三：添加通道（`esb_channel`）

页面：`https://<paas>/esb/embed/channel/` → 「+ 添加通道」

#### 4.1 API 类型怎么选：执行 还是 查询

| 页面选项 | `type` 值 | 判定标准 | 例子 |
|---|---|---|---|
| **执行API** | `1` | **有副作用**：写库、改配置、删数据、触发任务、发消息/邮件、提单 | `/workbench/work_order_submit/`、`/control/log-agent-deploy/` |
| **查询API** | `2` | **只读**，幂等，重复调用无副作用 | `/workbench/get_work_order_inst/`、`/control/log-agent-package-list/` |

选错的后果是**实际可感知的**（`esb/routers.py:109-121`）：

```
超时优先级：通道 timeout_time（非空）
        → 组件类属性 api_type（API_TYPE_OP / API_TYPE_Q，多数组件未设置）
        → 回退到通道 type：1 用 system.execute_timeout，2 用 system.query_timeout
        → 系统未配置 → 默认 30 秒
```

即：一个耗时 5 分钟的部署动作，如果误标成「查询API」，就会按 `query_timeout`（30s）被掐断。
**写操作的默认超时时间必须按执行类来算。**

补充：组件 docstring 首行的 `apiMethod GET/POST` **只用于文档展示"建议请求方法"**
（`esb/management/utils/component_tools.py:91-102`），不影响真实请求方法；真实方法由
`http_client.get/post` 决定。

#### 4.2 页面字段对照

| 页面字段 | 表字段 | 说明 |
|---|---|---|
| 通道名称 | `name` | ≤64 字符中文描述，如 `获取工单实例列表` |
| 通道路径 | `path` | 以 `/` 开头和结尾，只能含字母/数字/`_`/`-`，**全表唯一** |
| 所属系统 | `component_system_id` | 选 `WORKBENCH`（id=9） |
| 对应组件代号 | `component_codename` | `generic.workbench.get_work_order_inst`，页面会校验前缀与系统名一致 |
| API类型 | `type` | 1 执行 / 2 查询 |
| 超时时长 | `timeout_time` | 秒，空则按系统超时 |
| 是否开启 | `is_active` | 1 |
| 权限级别 | `perm_level` | 0 无限制（其他 SaaS 直接可调）/ 1 普通权限 |
| 组件英文名 | `component_name` | 由页面自动从 codename 末段生成，如 `get_work_order_inst` |

#### 4.3 SQL 方式（推荐，幂等）

```sql
-- 库：opsany_paas
INSERT INTO esb_channel
    (name, path, method, component_codename, component_system_id, type, timeout_time,
     is_active, is_hidden, perm_level, rate_limit_required, comp_conf, component_name,
     rate_limit_conf, extra_info, created_time, last_modified_time)
SELECT '获取工单实例列表', '/workbench/get_work_order_inst/', '',
       'generic.workbench.get_work_order_inst',
       cs.id, 2, 90, 1, 0, 0, 0, '', 'get_work_order_inst', '', '', NOW(), NOW()
FROM esb_component_system cs
WHERE cs.name = 'WORKBENCH'
ON DUPLICATE KEY UPDATE
    name                 = VALUES(name),
    component_codename   = VALUES(component_codename),
    component_system_id  = VALUES(component_system_id),
    type                 = VALUES(type),
    timeout_time         = VALUES(timeout_time),
    is_active            = VALUES(is_active),
    component_name       = VALUES(component_name),
    last_modified_time   = NOW();
```

字段取值要点：

| 字段 | 取值 | 备注 |
|---|---|---|
| `method` | `''` | 空串表示不限；填了也只支持 GET/POST |
| `component_system_id` | 子查询 `cs.id` | 不写死 id，跨环境安全 |
| `is_hidden` | `0` | `1` 则不在 API 文档/权限申请里展示 |
| `perm_level` | `0` | 0 无限制；1 普通权限（需授权才能调） |
| `rate_limit_required` | `0` | 1 才校验频率 |
| `comp_conf` / `rate_limit_conf` / `extra_info` | `''` | 有自定义配置才填 |
| `created_time` / `last_modified_time` | `NOW()` | 不要省略；Django 的 `auto_now*` 只在 ORM 层生效，**裸 SQL 不会自动填**，非空约束会直接报错 |

> `VALUES()` 在 MySQL 8.0.20+ 标记为 deprecated 但仍可用；若目标库是严格模式禁用的版本，
> 改用 `AS new ON DUPLICATE KEY UPDATE col = new.col` 写法。

通道落库成功后就该进入文档同步：`python manage.py sync_api_docs`（详见 §5.4），
**跑完再重启 esb 进程**。

#### 4.4 写进安装包 SQL（`install/init/esb-init/esb_channel.sql`）

该文件是 **mysqldump 快照**（`INSERT INTO esb_channel VALUES (...)` 多行一条语句），
新装环境靠它初始化。追加规则：

1. 在 `INSERT INTO` 末尾追加行，**id 取文件内 `MAX(id)+1`**，并同步把建表语句里的
   `AUTO_INCREMENT=451` 改成新值；
2. 原来最后一行的结尾 `;` 改成 `,`，新行以 `;` 结尾（否则语法错误）；
3. 值顺序必须严格匹配建表列序：
   `(id, name, path, method, component_codename, is_active, last_modified_time, created_time,
     component_system_id, timeout_time, type, comp_conf, component_name, is_hidden,
     perm_level, rate_limit_conf, rate_limit_required, extra_info)`

参考提交 `bd57fa9f`（一次追加 451-456 六条）：

```sql
(451,'日志平台-插件包与在线版本清单','/control/log-agent-package-list/','','generic.control.log_agent_package_list',1,'2026-11-05 13:55:00','2026-11-05 13:55:00',8,NULL,2,'','log_agent_package_list',0,0,'',0,''),
(452,'日志平台-安装/重装/卸载Filebeat','/control/log-agent-deploy/','','generic.control.log_agent_deploy',1,'2026-11-05 13:55:00','2026-11-05 13:55:00',8,NULL,2,'','log_agent_deploy',0,0,'',0,'');
```

> ⚠️ **实测差异（2026-11-19 核对 192.168.0.111）**：
> - 真正的 ESB 库是**容器里的 MySQL 8.4.10**（`@@hostname=110f151f2d96`），当时 `esb_channel` 共 **405 条、`MAX(id)=450`**；
> - 同一台机器上还有一个**本机 MariaDB（端口 3308）**，`mysql` 客户端**不带 `-P3306` 时会连到它**（`@@hostname=dev-paas`，380 条），
>   往里写通道不会有任何效果，ESB 完全看不到。
> - 本仓库 SQL 快照已到 **id=456**（含 451-456 的 log_agent 六条），比线上库超前，所以**同一批通道在线上和快照里的 id 一定不同**
>   （本次新增的两条：线上 451/452，快照 457/458）。
>
> 结论：**线上库用 §4.3 的列名 + 自增 INSERT；安装快照按文件内 id 递增**，两处分别补，别互相覆盖。
> 连库务必显式带端口：`mysql -h192.168.0.111 -P3306 -uopsany -p opsany_paas`。

---

### 5. 生效与验证

#### 5.1 生效范围

| 改动内容 | 是否需要重启 | 说明 |
|---|---|---|
| 新增/修改组件 `.py` | **需要重启 esb 进程** | 组件注册表在进程启动时构建一次（`get_components_manager()` 单例） |
| 新增/修改 `esb_channel`、`esb_component_system` 记录 | 不需要 | 每请求实时查库（`esb/channel/base.py:299`） |
| 新增/修改组件 docstring、想让 API 文档页更新 | **重启前跑 `sync_api_docs`** | 只写 `esb_api_doc` 表，不影响通道转发；详见 §5.4 |
| 修改 SaaS 后端接口 | 重启对应 SaaS | 与 ESB 无关 |

**标准执行顺序（上线时按此走，别颠倒）**：

```
组件文件就位 → 系统/通道落库 → python manage.py sync_api_docs → 重启 esb 进程 → curl 验证
```

重启方式（按部署形态区分）：

```bash
# A. 标准安装包（supervisor + gunicorn -w 8）
supervisorctl restart opsany-esb

# B. 开发机 192.168.0.111（screen 里跑 runserver，自带 autoreload）
#    改完 .py 会自己重启；不确定时手动重进会话
sudo screen -r esb        # Ctrl-C 后重新执行 manage.py runserver 0.0.0.0:8002
```

> 注意进程分工：`/api/c/compapi/*` 由 **esb 服务（8002）** 处理；
> `/esb/manager/*` 管理页面由 **paas 服务（8001）** 渲染。改组件只需重启 esb。

#### 5.2 冒烟验证

```bash
# 1) 通道是否注册成功（未注册会返回 "The content does not exist"）
curl -k -X POST 'https://192.168.0.111/api/c/compapi/workbench/get_work_order_inst/' \
  -H 'Content-Type: application/json' -d '{}'

# 2) 带鉴权真实调用（其他 SaaS 的标准调用方式）
curl -k -X POST 'https://<paas>/api/c/compapi/workbench/get_work_order_inst/' \
  -H 'Content-Type: application/json' \
  -d '{"bk_app_code":"xxx","bk_app_secret":"xxx","bk_token":"<用户登录态>"}'
```

返回码对照：

| 返回 | 含义 | 处置 |
|---|---|---|
| `The content does not exist` | 通道不存在（path 不匹配 / 未注册 / 漏写首尾斜杠） | 查 `esb_channel.path` |
| `Token [bk_token] and APP Secret [bk_app_secret] cannot be empty` | 通道已就绪，只是没带鉴权 | 补 `bk_app_secret` 或 `bk_token` |
| `bk_token authentication failed` | token 无效/过期 | 重新取 cookie 里的 `bk_token` |
| 组件不存在（`COMPONENT_NOT_FOUND`，`esb/routers.py:51-53`） | codename 写错，或组件文件没加载 | 核对 codename；重启 esb；查日志 `COMPONENT_REGISTER_ERROR` |
| `400` 参数错误 | Form 校验没过（字段默认必填） | 对照 Form 补参 / 加 `required=False` |

#### 5.3 通道路径的两种惯例（都可）

| 风格 | 例子 | 出处 |
|---|---|---|
| 与组件文件名一致（下划线） | `/workbench/get_work_order_inst/` | workbench 全部历史通道 |
| 与 SaaS 后端 URL 一致（kebab-case） | `/control/log-agent-deploy/` | `bd57fa9f` 日志平台通道 |

`path` 只要满足「`/` 开头结尾、字符集合法、全表唯一」，与 codename 没有强绑定。

#### 5.4 同步 API 文档（重启前必做）

**这一步不是可选的**，官方引导（`paas-ce/paas/paas/esb/apps/guide/mdfiles/zh-hans/add_new_component.md`）
把它列为「注册通道之后、重启服务之前」的标准动作。

##### 为什么必须在「通道落库之后、重启 esb 之前」

`paas-ce/paas/esb/esb/management/commands/sync_api_docs.py:42` 的遍历条件是：

```python
for channel in ESBChannel.objects.filter(is_active=True, is_hidden=False):
```

1. **通道没建 → 不会生成文档**：命令是按 `esb_channel` 记录逐条渲染 docstring 的，
   只加了组件文件没加通道，跑完什么都不会多。
2. **`is_hidden=1` 的通道也会被跳过**，所以隐藏通道不用指望它出文档。
3. **命令会 import 组件类**（`APIDoc(channel)` → `get_components_manager()`），
   因此可以当成一次**上线前预检**：组件有语法错误/import 失败，会打
   `COMPONENT_REGISTER_ERROR` 日志并跳过，比等重启后线上 500 更早发现问题。
4. 它读的是**磁盘上的组件代码 + 库里的通道**，与 esb 进程是否已重载无关，
   所以必须在部署新代码之后、重启之前跑（重启后再跑也不会错，但预检意义就没了）。

##### 执行命令

```bash
# 目录与 venv 必须与 esb 服务一致（代码同源、库同源）
cd /opt/opsany-paas/paas-ce/paas/esb
source /opt/opsany-paas/.runtime/esb/bin/activate        # 标准安装包：workon esb

python manage.py sync_api_docs        # 增量：只处理 docstring md5 变化的通道
python manage.py sync_api_docs --all  # 全量：强制重写全部通道文档
```

两种模式的区别（`sync_api_docs.py:34`）：

| 命令 | 行为 | 适用 |
|---|---|---|
| `sync_api_docs` | 比对 `doc_md_md5`，只更新变化的（其余抛 `DocNotChangedException` 跳过） | 日常单接口接入 |
| `sync_api_docs --all` | 无视 md5，全部重写 | 批量接入、首次上线、模板/通用参数改过、怀疑文档不齐时 |

##### 生成文档 SQL（给安装包用）

该命令**只写数据库表 `esb_api_doc`**（`ComponentAPIDoc.update_or_create`），
不会自己落盘成文件。`install/init/esb-init/esb_api_doc.sql` 是这个表导出的快照，
更新方式就是「跑完命令 → 导出该表」：

```bash
# 1) 先让表数据变新
python manage.py sync_api_docs

# 2) 导出单表（含 DROP TABLE / CREATE TABLE，与仓库文件同格式）
mysqldump -h<db_host> -P3306 -u<db_user> -p opsany_paas esb_api_doc > esb_api_doc.sql

# 3) 覆盖到安装包
cp esb_api_doc.sql /path/to/opsany-paas/install/init/esb-init/esb_api_doc.sql
```

**全新安装**走 `install/paas-install.sh` 与 `install/paas-k8s-install.sh`，
直接 `mysql ... opsany_paas < esb_api_doc.sql` 导入；
**升级**走 `install/opsany-ce-update.sh` 的 `esb_update`，改用管理命令
（`sync_system_and_channel_data` / `sync_api_docs`）按 path 幂等增量同步，不再灌种子。

因此这个文件**过期就等于新装环境的 API 文档页缺接口**（升级环境不受影响，会按组件 docstring 同步）。

##### 校验是否生成成功

```sql
-- 应能查到本次通道的 component_id（= esb_channel.id）且有非空 doc_md
SELECT d.component_id, c.path, CHAR_LENGTH(d.doc_md) AS md_len, d.doc_md_md5
FROM esb_api_doc d JOIN esb_channel c ON c.id = d.component_id
WHERE c.path = '/workbench/get_work_order_inst/';
```

页面侧：`https://<paas>/esb/api_docs/`（系统维度入口 `/esb/api_docs/system/`）。

> 若查询为空，按顺序排查：通道是否 `is_active=1`、`is_hidden=0`；组件 codename 是否可解析；
> 命令输出里是否有该 path 的 `COMPONENT_REGISTER_ERROR` 或
> `No api document define found in component ...`（后者说明 docstring 格式没被识别）。

---

### 6. 参考提交记录（真实操作样本）

| 提交 | 做了什么 | 说明 |
|---|---|---|
| `6b744f7e` | 一次新增 9 个 control 组件（子网增删改查/扫描） | 组件文件批量落地，含 `delete_/get_/post_/put_` 四类，对应执行/查询不同类型 |
| `100abd01` | 新增 3 个 workbench 组件（概览页最新消息/待办/值班） | **只提交组件文件，通道走页面/DB 补录** —— 印证「组件与通道分离」 |
| `bd57fa9f` | 新增 6 个 log_agent 组件 **+ `esb_channel.sql` 注册 451-456** | 组件与通道 SQL 同提交的标准范式 |
| `9e68b208` | 新增「获取工单实例列表」组件 | 单接口最小改动样本 |
| `55232193` | 组件调用地址加 `/esb/` 段，区分「页面调用」与「ESB 调用」 | 后端路由隔离的既有做法 |
| `621347c2` | 全部接口增加 `tool_timeout` 参数 | Form 白名单与后端参数保持一致的重要性 |
| `4aeeb4c6` | 资源授权增删改查 + 绑定解绑 | 复杂执行类组件的组织方式 |

---

### 7. 常见坑清单

1. **只加组件不加通道** → 访问 404 `The content does not exist`（组件在，但没有入口）。
2. **只加通道不加组件 / 没重启** → `COMPONENT_NOT_FOUND`；runserver 会自动 reload，gunicorn 必须手动重启。
3. **codename 大小写或下划线错**：类 `GetWorkOrderInst` → `get_work_order_inst`；写成 `getworkorderinst` 匹配不到。
4. **`Form` 字段默认必填**：可选字段忘写 `required=False`，第三方调用直接 400。
5. **`clean(keys=[...])` 漏字段**：新加的参数没进白名单，转发时为 `None`，后端报缺参。
6. **GET/POST 放错侧**：GET 只读 query，POST 只读 body；`bk_token` 与业务参数要同侧。
7. **`timeout_time`/`created_time` 裸 SQL 漏填** → 非空约束报错；`last_modified_time` 建议给 `NOW()`。
8. **`path` 重复** → `Duplicate entry`；先 `SELECT` 确认，或用 `ON DUPLICATE KEY UPDATE`。
9. **`perm_level=1` 但没授权** → 其他 SaaS 调用被 `ComponentPermValidator` 拦；对外开放用 `0`。
10. **两套环境只改一处**：线上库与 `install/init/esb-*` 快照是两件事，升级包/新装环境会回退你的线上改动。
11. **不要在 `toolkit/` 里放组件类**：该目录被显式跳过，永远不会注册。
12. **`apiMethod` 写成 `Get`/`POST` 只是文档展示**，别指望它改变实际请求方法。
13. **通道没落库就跑 `sync_api_docs`** → 一条文档都不会生成（命令按 `esb_channel` 记录遍历），
    事后还得补跑一次。
14. **`is_hidden=1` 的通道不生成文档**：想上文档页就不能隐藏。
15. **只跑命令不导 SQL** → 线上文档页有了，但新装/升级环境导入的还是旧 `esb_api_doc.sql`，
    表现为「新环境文档页找不到这个接口」。跑完命令要重新 `mysqldump` 覆盖该文件。
16. **用错的 venv/目录跑 `sync_api_docs`** → 连到别的库或 import 不到组件，静默跳过（日志里只有 warning），
    命令退出码仍是 0，容易误判成功。
17. **`mysql` 客户端连错实例**（0.111 上本机 MariaDB :3308 与容器 MySQL :3306 并存）：不带 `-P3306` 写进去的通道，
    ESB 一条都看不到，`sync_api_docs` 也生成不出文档 —— 表现为「SQL 明明插成功了，接口却 404」。
18. **执行类接口内部用 PUT/DELETE，对外必须用 POST**：ESB 通道只放行 GET/POST（`esb/channel/base.py:301`），
    PUT 由组件内部 `http_client.put()` 转发；对外仍走 `/api/c/compapi/...` 的 POST。

---

### 8. 落地检查清单（新接口接入）

- [ ] 组件文件放在 `components/generic/apis/<sys>/xxx.py`，类名 = 文件名 CamelCase
- [ ] `sys_name = configs.SYSTEM_NAME`，`toolkit/configs.py` 的 `SYSTEM_NAME` 与目录名一致
- [ ] `toolkit/tools.py` 的 `base_api_url` 指向该 SaaS 的 ESB 专用路由
- [ ] `Form` 字段 `required` 与后端一致；`clean(keys=[...])` 覆盖全部入参
- [ ] 查询用 `http_client.get(params=...)`，执行用 `http_client.post(data=json.dumps(...))`
- [ ] 系统记录存在（`SELECT id FROM esb_component_system WHERE name='<SYS>'`）
- [ ] 通道记录 `type` 选对（1 执行 / 2 查询），`timeout_time` 按最坏耗时给，`is_hidden=0`
- [ ] 通道落库后跑 `python manage.py sync_api_docs`（批量/首次用 `--all`），确认无 `COMPONENT_REGISTER_ERROR`
- [ ] 查 `esb_api_doc` 能查到本次 `component_id` 且有 `doc_md`
- [ ] **再**重启 esb 进程
- [ ] curl 冒烟通过（含 400/鉴权/正常三条路径）
- [ ] 同步 `install/init/esb-init/esb_channel.sql` 与 `esb_api_doc.sql`（新装/升级环境需要）

---

### 9. 实战案例：工作台用户信息（查询 + 执行各一条）

以下两条通道于 **2026-11-19 在 192.168.0.111 实机接入并验证通过**，可作为照抄模板。

#### 9.0 目标接口与路径关系

| 层 | 地址 |
|---|---|
| SaaS 直连（真实后端） | `GET/PUT https://192.168.0.111/t/workbench/api/workbench/v0_1/user-info/` |
| ESB 组件转发目标 | `https://192.168.0.111/t/workbench/api/workbench/esb/v0_1/user-info/` |
| 对外开放（其他 SaaS 调用） | `POST https://192.168.0.111/api/c/compapi/workbench/get_user_info/`<br>`POST https://192.168.0.111/api/c/compapi/workbench/put_user_info/` |

> `/t/` 是 **paas_agent 测试路由**（nginx `location ~ ^/t/`），直连应用容器，**绕过 ESB**。
> 它只用于对照后端真实行为，不是 ESB 通道路径。

请求链路：

```
其他 SaaS
  └─ POST /api/c/compapi/workbench/put_user_info/     （ESB 只放行 GET/POST）
       └─ 组件 PutUserInfo.handle()  → http_client.put
            └─ /t/workbench/api/workbench/esb/v0_1/user-info/   （后端 ESB 专用路由）
                 └─ UserInfoView.put → rbac 更新用户
```

#### 9.1 步骤 1：写两个组件文件

目录 `paas-ce/paas/esb/components/generic/apis/workbench/`（已存在）。

**查询类：`get_user_info.py`**

```python
# -*- coding: utf-8 -*-
from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class GetUserInfo(Component):
    """
    apiMethod GET

    ### 功能描述

    获取当前用户信息（工作台 user-info 接口，供其他 SaaS 调用）

    ### 请求参数
    {{ common_args_desc }}

    无接口参数，用户身份由 bk_token（或 ESB 调用方的 operator）决定。
    """

    sys_name = configs.SYSTEM_NAME

    class Form(BaseComponentForm):
        pass

        def clean(self):
            return self.get_cleaned_data_when_exist(keys=[])

    def handle(self):
        params = self.form_data
        # ESB 调用时后端靠 operator 识别用户（中间件写入 bk_esb_username）
        params['operator'] = self.current_user.username

        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}user-info/'.format(base_api_url),
            params=params,
            data=None,
            cookies=self.request.wsgi_request.COOKIES,
        )

        code = response['code']
        if code == 200:
            result = {
                'code': response['code'],
                'api_code': response['successcode'],
                'message': response['message'],
                'result': True,
                'data': response.get("data", None),
            }
        else:
            result = {
                'api_code': response['errcode'],
                'result': False,
                'message': response['message'],
            }
        self.response.payload = result
```

**执行类：`put_user_info.py`**

```python
class PutUserInfo(Component):
    """
    apiMethod POST

    ### 功能描述

    修改当前用户信息；对外统一 POST，内部以 PUT 转发到后端 user-info/ 视图。

    ### 请求参数
    {{ common_args_desc }}

    | 字段 | 类型 | 必选 | 描述 |
    | --- | --- | --- | --- |
    | ch_name | str | 是 | 中文名 |
    | phone | str | 否 | 手机号 |
    | email | str | 否 | 邮箱 |
    """

    sys_name = configs.SYSTEM_NAME

    class Form(BaseComponentForm):
        ch_name = forms.CharField(required=True)
        phone = forms.CharField(required=False)
        email = forms.CharField(required=False)

        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["ch_name", "phone", "email"])

    def handle(self):
        params = self.form_data
        params['operator'] = self.current_user.username

        response = self.outgoing.http_client.put(
            host=configs.host,
            path='{}user-info/'.format(base_api_url),
            params=None,
            data=json.dumps(params),          # 后端 PUT 读 JSON body
            cookies=self.request.wsgi_request.COOKIES,   # 必须透传 bk_token
        )
        # ……返回值解析与上面一致
```

两个文件完整内容见仓库：
`paas-ce/paas/esb/components/generic/apis/workbench/get_user_info.py`、`put_user_info.py`。

#### 9.2 步骤 2：通道落库

```sql
-- 线上库执行（务必显式 -P3306）
INSERT INTO esb_channel
    (name, path, method, component_codename, component_system_id, type, timeout_time,
     is_active, is_hidden, perm_level, rate_limit_required, comp_conf, component_name,
     rate_limit_conf, extra_info, created_time, last_modified_time)
SELECT '获取用户信息', '/workbench/get_user_info/', '',
       'generic.workbench.get_user_info', cs.id, 2, 60, 1, 0, 0, 0, '', 'get_user_info', '', '', NOW(), NOW()
FROM esb_component_system cs WHERE cs.name = 'WORKBENCH'
ON DUPLICATE KEY UPDATE name=VALUES(name), type=VALUES(type), is_active=VALUES(is_active), last_modified_time=NOW();

INSERT INTO esb_channel
    (name, path, method, component_codename, component_system_id, type, timeout_time,
     is_active, is_hidden, perm_level, rate_limit_required, comp_conf, component_name,
     rate_limit_conf, extra_info, created_time, last_modified_time)
SELECT '修改用户信息', '/workbench/put_user_info/', '',
       'generic.workbench.put_user_info', cs.id, 1, 60, 1, 0, 0, 0, '', 'put_user_info', '', '', NOW(), NOW()
FROM esb_component_system cs WHERE cs.name = 'WORKBENCH'
ON DUPLICATE KEY UPDATE name=VALUES(name), type=VALUES(type), is_active=VALUES(is_active), last_modified_time=NOW();
```

实测结果（线上库）：

| id | name | path | type |
|---|---|---|---|
| 451 | 获取用户信息 | `/workbench/get_user_info/` | 2 |
| 452 | 修改用户信息 | `/workbench/put_user_info/` | 1 |

> 安装包 `esb_channel.sql` 里同一批记录是 **457 / 458**（因为文件内 451-456 已被 log_agent 占用）。
> 两边 id 不同是正常的，各自编号、不要互相覆盖。

#### 9.3 步骤 3：同步 API 文档（重启前）

```bash
cd /opt/opsany-paas/paas-ce/paas/esb
/opt/opsany-paas/.runtime/esb/bin/python manage.py sync_api_docs
```

实测输出：

```
[INFO] Document synced for api [workbench](get_user_info)
[INFO] Document synced for api [workbench](put_user_info)
```

落库校验：

```sql
SELECT d.component_id, c.path, CHAR_LENGTH(d.doc_md) md_len
FROM esb_api_doc d JOIN esb_channel c ON c.id = d.component_id
WHERE c.id IN (451, 452);
-- 451 /workbench/get_user_info/  3937
-- 452 /workbench/put_user_info/  4553
```

> 注意：日志文件 `logs/esb_api.log` 属主是 root，非 root 用户跑命令会 `PermissionError`；
> 用 root（或 sudo）执行，或先确认该文件对当前用户可写。

#### 9.4 步骤 4：重启 esb（0.111 是 screen 管理）

```bash
# 停
screen -S esb -X quit; lsof -ti:8002 | xargs -r kill -9

# 起（与原来的启动方式一致）
screen -dmS esb bash -c 'cd /opt/opsany-paas/paas-ce/paas/esb && \
  source /opt/opsany-paas/.runtime/esb/bin/activate && \
  python manage.py runserver 0.0.0.0:8002; exec bash'

# 确认
ss -ltn | grep 8002 && screen -ls | grep esb
```

#### 9.5 步骤 5：按 `esb_api.py` 的方式调用验证

`component/esb_api.py`（各 SaaS 通用）的调用形态：

```python
import json
import requests

app_code, app_secret = "workbench", "<workbench 的 app_token>"
token = "<当前用户 bk_token>"
headers = {"Cookie": "bk_token={}".format(token)}
base = "https://192.168.0.111/api"

# GET 型通道：params 走 query string
req = {"bk_app_code": app_code, "bk_app_secret": app_secret, "bk_token": token}
resp = requests.get(base + "/c/compapi/workbench/get_user_info/",
                    params=req, headers=headers, verify=False)
print(json.loads(resp.text))

# POST 型通道：JSON body
req = {"bk_app_code": app_code, "bk_app_secret": app_secret, "bk_token": token,
       "ch_name": "管理员", "phone": "183xxxxxxxx", "email": ""}
resp = requests.post(base + "/c/compapi/workbench/put_user_info/",
                     data=json.dumps(req), headers=headers, verify=False)
print(json.loads(resp.text))
```

**查询通道实测（未传 bk_token，靠应用凭证 + `bk_username`）**

```bash
curl -sk -X POST 'https://192.168.0.111/api/c/compapi/workbench/get_user_info/' \
  -H 'Content-Type: application/json' \
  -d '{"bk_app_code":"workbench","bk_app_secret":"<app_token>","bk_username":"admin"}'
```

```json
{
  "code": 200, "api_code": 20001, "result": true,
  "message": "信息获取成功",
  "data": {"id": 1, "username": "admin", "ch_name": "管理员",
           "phone": "183xxxxxxxx", "email": "", "role": 1, "licence_type": "企业版"}
}
```

**执行通道实测（必须带 bk_token）**

```bash
curl -sk -X POST 'https://192.168.0.111/api/c/compapi/workbench/put_user_info/' \
  -H 'Content-Type: application/json' \
  -H 'Cookie: bk_token=<用户 bk_token>' \
  -d '{"bk_app_code":"workbench","bk_app_secret":"<app_token>",
       "bk_token":"<用户 bk_token>",
       "ch_name":"管理员","phone":"183xxxxxxxx","email":""}'
```

```json
{
  "code": 200, "api_code": 20018, "result": true,
  "message": "信息更新成功",
  "data": {"id": 1, "username": "admin", "ch_name": "管理员", "phone": "183xxxxxxxx", "email": ""}
}
```

#### 9.6 两条通道的差异（本次实测结论）

| 项 | 获取用户信息 | 修改用户信息 |
|---|---|---|
| 通道 `type` | 2 查询 | 1 执行 |
| 组件内请求 | `http_client.get(params=...)` | `http_client.put(data=json.dumps(...))` |
| 对外方法 | POST（也可 GET） | **POST**（ESB 不放行 PUT） |
| `bk_token` | **可省略**：靠应用凭证 + `operator`（`bk_esb_username`）识别用户 | **必须**：后端 `EsbApi(request.COOKIES.get("bk_token")).get_user_id()` 取 user_id，缺 token 返回 `40103 没有相应用户信息` |
| 凭证方式 | `bk_app_code` + `bk_app_secret` + `bk_username`（需该 app 在 `user_auth::skip_user_auth` 白名单） | 同上 + `bk_token`（body 与 Cookie 各一份最稳） |

结论：**读接口可以只靠应用凭证；写接口必须带上真实用户登录态**。
原因是后端 `UserInfoView.put` 强依赖 `bk_token` 反查用户，这不是 ESB 的限制，而是接口本身的设计。
若其他 SaaS 需要在无人值守场景改用户资料，应先推动后端支持 `operator` 直取 user_id，而不是在 ESB 侧绕过。
