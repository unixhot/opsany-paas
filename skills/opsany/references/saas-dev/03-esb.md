# 03 · ESB 接入手册

> ESB 是 SaaS 之间**唯一**的调用入口。本文件回答两个方向：
> **A. 我的 SaaS 怎么被别的 SaaS 调**（注册系统 + 组件 + 通道）；**B. 我的 SaaS 怎么调别人**（CMDB / 管控最常用）。
> 参考实现：`opsany-paas/paas-ce/paas/esb/components/generic/apis/`（400+ 组件）。

## 1. 先理解四层概念

| 层 | 是什么 | 落在哪 |
|---|---|---|
| **系统**（system） | 被调用的 SaaS，`name` 大写（`CMDB`/`CONTROL`） | `esb_component_system` 表 |
| **组件**（component） | 一个可调用 API 的实现（Python 类） | `components/generic/apis/<system>/<path>.py` |
| **通道**（channel） | 组件对外暴露的路径 + 类型 + 超时 | `esb_channel` 表（声明在 `conf.py` 的 `CHANNELS`） |
| **系统级默认** | 该系统的执行/查询默认超时 | `execute_timeout` / `query_timeout` 字段 |

调用方看到的永远是 **`/c/compapi/<system 小写>/<通道路径>/`**，看不到 SaaS 真实地址。

## 2. 方向 A：注册一个组件，被别人调用

### 2.1 组件文件骨架

新建 `components/generic/apis/<system>/<name>.py`：

```python
# -*- coding: utf-8 -*-
from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class GetSomething(Component):
    """apiMethod GET   apiLabel {{ _("获取某数据") }}

    ### 功能描述
    给其他 SaaS 调用的说明（会显示在 ESB 文档页）。

    ### 请求参数
    {{ common_args_desc }}

    ### 返回结果示例
    {"code": 200, "api_code": 20001, "result": true, "message": "", "data": {...}}
    """

    sys_name = configs.SYSTEM_NAME          # 所属系统，小写，与目录名一致

    class Form(BaseComponentForm):
        # 声明入参（会被校验 + clean）；无参可留空
        host_id = forms.IntegerField(required=True)

        def clean(self):
            return self.get_cleaned_data_when_exist()

    def handle(self):
        params = self.form_data
        params["operator"] = self.current_user.username   # 透传当前操作者

        response = self.outgoing.http_client.get(
            host=configs.host,
            path="{}get-something/".format(base_api_url),
            params=params,
            data=None,
            cookies=self.request.wsgi_request.COOKIES,     # 用户态透传给 SaaS
        )

        if response["code"] == 200:
            self.response.payload = {
                "code": 200, "api_code": response["successcode"],
                "result": True, "message": response["message"], "data": response["data"],
            }
        else:
            self.response.payload = {
                "api_code": response["errcode"], "result": False, "message": response["message"],
            }
```

配套两个文件（同目录 `toolkit/`，通常抄现有系统改一行）：

```python
# toolkit/configs.py
SYSTEM_NAME = "myapp"                                    # 与目录名一致
host = SmartHost(host_prod=settings.PAAS_DOMAIN)

# toolkit/tools.py
base_api_url = "/{}/myapp/api/myapp/esb/v0_1/".format(getattr(settings, "BK_ENV", "o"))
```

🔴 `base_api_url` 指向的是**本 SaaS 的 ESB 专用前缀** `api/<app>/esb/v0_1/`，不是 `/api/<app>/v0_1/`。
所以 SaaS 必须同时提供这两个视图前缀：普通用户态接口 + `esb` 接口（走 `APP_CODE + APP_TOKEN`，没有用户 cookie）。

### 2.2 声明系统与通道

| 系统 | 声明位置 |
|---|---|
| 蓝鲸标准系统（`BK_LOGIN`/`BK_PAAS`/`CC`/`GSE`/`JOB`/`CMSI`/`SOPS`） | `esb/common/constants.py` 的 `BK_SYSTEMS` |
| OpsAny 自有系统 | `components/generic/apis/conf.py` 的 `SYSTEMS`（`name`/`label`/`remark`） |

```python
# conf.py（由 scripts/gen_esb_channel_conf.py --write 从 SQL 种子生成，改前先改 SQL 或改完重跑）
SYSTEMS = [
    {'name': 'MYAPP', 'label': 'OpsAny我的平台', 'remark': 'OpsAny我的平台'},
]

CHANNELS = [
    # path, {组件代号, 类型(1=执行 2=查询), 超时(秒，可选)}
    ('/myapp/get_something/', {'comp_codename': 'generic.myapp.get_something', 'type': 2, 'timeout_time': 30}),
]
```

约定：

- `type=1` 执行类 / `type=2` 查询类；未显式给 `timeout_time` 时按系统的 `execute_timeout`/`query_timeout` 取默认；
- 通道路径与组件代号必须能对上（脚本 `--check` 会校验，8 个历史遗留路径显式豁免）；
- 组件代号规则：`generic.<system>.<下划线路径>`，与文件名一致。

### 2.3 落库（两条路径，别混）

| 场景 | 做法 |
|---|---|
| **升级/增量** | `cd /opt/opsany/paas/esb && python manage.py sync_system_and_channel_data`（按 path 幂等 upsert，**不删**旧通道） |
| **全新安装** | 灌 SQL 种子：`install/init/esb-init/esb_component_system.sql` + `esb_channel.sql`（先 TRUNCATE 再 INSERT，秒级） |

```bash
# 生成/校验（改完 SQL 种子后）
python scripts/gen_esb_channel_conf.py --check --conf paas-ce/paas/esb/components/generic/apis/conf.py
python scripts/gen_esb_channel_conf.py --write        # 从 SQL 种子反向生成 conf.py
```

> 只改 `conf.py` 不灌 SQL：新装环境没有你的系统/通道；只改 SQL 不动 `conf.py`：升级环境看不到。
> **两份都要改**，并用上面的 `--check` 保证一致。

### 2.4 自检清单（注册方）

- [ ] 组件类能被 import（`python manage.py shell -c "import components.generic.apis.myapp.get_something"`）
- [ ] `SYSTEMS` 有本系统、`CHANNELS` 有本通道，`--check` 通过
- [ ] `sync_system_and_channel_data` 跑完无 warning，ESB「系统管理/通道管理」能看到
- [ ] 用另一个 SaaS 的 APP_CODE 实际调一次 `/c/compapi/myapp/get_something/` 成功
- [ ] SaaS 侧 `esb/v0_1` 接口对**无 cookie** 的请求也放行（走 APP_TOKEN 鉴权）

## 3. 方向 B：调用别人的服务（最常用）

### 3.1 调用协议

```
POST /c/compapi/<system 小写>/<通道路径>/
Content-Type: application/x-www-form-urlencoded

bk_app_code=<调用方 APPID>
bk_app_secret=<调用方 Secret>
bk_token=<当前用户 bk_token>      # 用户态调用必带
bk_username=<当前用户名>
<业务参数...>
```

返回壳：

```json
{"code": 200, "api_code": 20001, "result": true, "message": "成功", "data": {}}
```

失败时 `result=false`、`api_code=<errcode>`（如 `40300` 无权限、`40100` 登录态失效）。
**判断成功要看 `result`/`code`，不要只看 HTTP 200**（ESB 常以 200 返回业务错误）。

### 3.2 SaaS 内怎么封装（照抄现网写法）

每个 SaaS 都有自己的 `utils/esb_api.py`，核心是「构造参数 + 统一解析」：

```python
class EsbApi:
    def __init__(self, token=None, language="chinese_simplified"):
        self.token = token or ""          # 🔴 必须由调用方传入当前用户 token
        self.app_code = APP_CODE
        self.app_secret = SECRET_KEY
        self.url = ESB_INNER_URL
        self.headers = {"Cookie": "bk_token={}; opsany_language={}".format(self.token, language)}

    def get_agent_list(self, **kwargs):
        return self._post("/c/compapi/control/get_agent_list/", kwargs)
```

🔴 **最容易踩的坑**：`EsbApi()` 不传 token → 空 `bk_token` 发给 ESB → 返回「token认证失败」。
2026-12 就因此在监控平台踩过一次（告警规则/通知规则全部创建失败）。凡是在**请求上下文**里调的，
一律 `EsbApi(request.COOKIES.get("bk_token"))`；只有纯服务间（cron/回调）才用 APP_CODE 身份。

### 3.3 常用通道速查（CMDB / 管控）

**CMDB（资源平台）**

| 通道 | 类型 | 用途 |
|---|---|---|
| `/cmdb/get_business_tree/` | 查 | 业务树（左侧树、下拉） |
| `/cmdb/get_all_business/` | 查 | 业务 + 应用 + 主机全景 |
| `/cmdb/get_all_host/`、`/cmdb/get_all_host_v2/` | 查 | 主机清单（注意资源授权过滤） |
| `/cmdb/get_agent_by_business_code/` | 查 | 按业务取主机（Agent 维度） |
| `/cmdb/get_cmdb_data_by_model_code/`、`..._v2/` | 查 | 按模型取实例（通用查询） |
| `/cmdb/get_cmdb_model_tree/` | 查 | 模型树 |
| `/cmdb/get_host_by_instance/` | 查 | 实例反查主机 |
| `/cmdb/import_server_from_control/` | 执行 | 从管控导入主机（跨平台写） |
| `/cmdb/check_model_data_operation/` | 执行 | 写前校验 |

**管控平台（control）**

| 通道 | 类型 | 用途 |
|---|---|---|
| `/control/get_agent_list/`、`/control/get_agent_v2/` | 查 | 纳管主机列表 |
| `/control/get_agent_info_by_group/` | 查 | 按分组取主机 |
| `/control/get_agent_group_list/`、`/control/get_all_host_group/` | 查 | 主机分组树 |
| `/control/delete_agent/` | 执行 | 移除纳管 |
| `/control/get_all_zabbix_agent/`、`/control/get_all_host_group_prom/` | 查 | 监控侧数据（Zabbix/Prometheus） |
| `/control/get_host_info/`、`/control/get_database_info_for_prom/` | 查 | 主机/库监控信息 |

> 完整清单看 `install/init/esb-init/esb_channel.sql`（413 条），或 ESB「通道管理」页按系统筛选。

### 3.4 跨平台取数三条硬规矩

1. **不直连**：不要 `requests.get("http://opsany-saas-ce-cmdb/o/cmdb/...")`，端口/域名/鉴权都会漂。
2. **不绕权限**：ESB 会用你传的 `bk_token` 走对端鉴权。用 admin 的 token 代取数据 = 越权，
   审计能查出来；确实需要系统身份时用 `APP_CODE`（对端要显式放行 `api_from_esb`）。
3. **超时要显式**：批量/扫描类（如 `get_all_host`、`import_grains_from_control`）通道默认可能只有 30s，
   调用方要传更大的 `tool_timeout`/请求超时，并在通道声明里调大 `timeout_time`。

## 4. 常见错误对照

| 返回 | 含义 | 处理 |
|---|---|---|
| `token认证失败` | 调 ESB 时 `bk_token` 为空/过期 | 传当前用户 token；检查 `EsbApi()` 是否漏传 |
| `APP_CODE/APP_SECRET 不合法` | `-init.py` 里的 Secret 与平台不一致 | 核对 `<app>-init.py`，重启服务 |
| `系统不存在` / `通道不存在` | 注册没落库 | 跑 `sync_system_and_channel_data`；查 `esb_component_system`/`esb_channel` |
| `无操作权限` / `errcode=40300` | 对端 RBAC 拒绝 | 是权限问题，换参数无用；查策略 |
| 超时 | 通道默认超时太小 | 通道声明加 `timeout_time`，调用方调大超时 |
| `result=false` 但 HTTP 200 | 业务失败 | 读 `api_code` + `message`，别只看状态码 |
