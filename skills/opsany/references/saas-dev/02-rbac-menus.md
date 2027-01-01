# 02 · 权限与菜单：在 RBAC 注册

> 两件事必须在 `opsany-saas-rbac` 里做，否则新 SaaS「页面进不去、按钮不显示」：
> ① 菜单（平台/目录/菜单/按钮）注册；② 数据资源类型注册（需要数据权限时）。
> 参考实现：`opsany-saas-rbac/add_menu_button.md`（详细版，1687 行）、`docs/data-auth-design.md`。

## 1. 两类权限分工

| 类型 | 管什么 | 存在哪 | 谁判定 | 前端怎么用 |
|---|---|---|---|---|
| **功能权限** | 能不能看到某个菜单、某个按钮 | `rbac_menu` / `rbac_button` / `rbac_strategy` / `rbac_authorization` | RBAC 组装菜单树，SaaS 调 `get-menu` 拿 `auth` | `v-if="btnAuth.xxx"` |
| **数据权限** | 同一页面内能看到哪些**数据**（哪几台主机/哪几个应用） | `rbac_data_*` 五张表（与功能权限表完全隔离） | **SaaS 本地**拉策略快照 + 编译成查询条件 | 后端过滤 queryset |

> 功能权限「能不能进这个页面」，数据权限「进来后能看多少行」。两者不能互相替代：
> 只给页面权限不给数据权限 = 页面能开但列表为空（默认 deny）。

## 2. 功能权限：模型与两条链路

### 2.1 四级节点

| 层级 | `menu_type` | `priority` 形态 | 例子 |
|---|---|---|---|
| 平台 | `platform` | 单段 `7` | 应用平台 |
| 目录 | `directory` | 两段 `7.2` | 应用管理 |
| 菜单 | `menu` | 三段 `7.2.1` | 应用系统 |
| 按钮 | 不在菜单表 | — | 「新建应用」`devops_application_create` |

规则：

- `priority` **全局唯一**，层级由点号前缀决定（`7.2.1` 属于 `7.2`）；
- **按钮只能挂在叶子节点**（`children` 为空的菜单）；挂在目录上，前端 `btnAuth` 收不到；
- 平台序号 0~21 是内置占用（0 rbac、1 workbench、2 cmdb、3 control、4 job、5 monitor、6 cmp、
  7 devops、8 event、9 auto、10 bastion、11 deploy、12 pipeline、13 observe、15 k8s、16 kbase、
  18 apm、19 repo、20 code、21 llmops；14 prom、17 log 已下线）。**新平台从 99 起挑未占用号**。

### 2.2 两条链路（最容易混）

```
① 授权链路：管理员在 RBAC 勾按钮 → rbac_authorization → 策略绑定用户/用户组
② 下发链路：SaaS 调 GET get-menu/ → RBAC 返回菜单树（每个叶子带 auth 按钮数组）→ 前端 btnAuth
```

**改表不会自动生效**：中间还有一层「菜单/按钮是否入库」。所以下面的 4 处改动是「入库」，
策略勾选是「授权」，前端 `v-if` 是「使用」。

## 3. 功能权限：新增菜单 + 按钮（4 处必改）

所有路径相对 `opsany-saas-rbac/`。

| # | 文件 | 改什么 | 漏了会怎样 |
|---|---|---|---|
| ① | `rbac/init_data/init_data_v8.py` → `MENU_DICT` | 一行一个节点（平台/目录/菜单）：`menu_code`、`menu_name`、`priority`、`menu_type`、`parent`、`licence_type`（`ce`/`se`/`ee`） | 菜单不存在，前端路由无入口 |
| ② | 同文件 → 对应 `XxxButton` 类 | 每个叶子菜单的按钮清单：`button_code`、`button_name`、`is_required`（是否必备）、`api_list` | 按钮不存在，策略页勾不到 |
| ③ | `rbac/utils/return_menu.py` | 菜单显示名三语词条（简中/繁中/英） | 英文界面退化成中文（静默） |
| ④ | `rbac/migrations/02NN_init_script.py` | 新建迁移，调用 `init_script_v8.run()` 把上面写进库 | 代码改了但库里没有 |

```python
# ④ 迁移骨架（文件名按现有最大序号 +1）
# -*- coding: utf-8 -*-
from django.db import migrations

class Migration(migrations.Migration):
    dependencies = [("rbac", "0252_xxx")]
    operations = [migrations.RunPython(lambda apps, schema_editor: __import__(
        "rbac.utils.init_script_v8", fromlist=["run"]).run(), migrations.RunPython.noop)]
```

补充约定：

- **按钮 `button_code` 全局唯一**，命名用 `<平台>_<资源>_<动作>`：`devops_application_create`、
  `control_host_config`、`monitor_alert_rule_delete`。
- `is_required=1` 表示「进页面必备」（如 `xxx_review_xxx`），只读策略通常只勾这些。
- 新增按钮**不必**改 `BUILD_IN_STRATEGY_LIST`：受保护策略「全部平台所有菜单权限」（`admin` 强制绑定）
  会自动包含库里全部按钮；但普通内置策略（如「XX平台所有页面权限」）想要默认拥有，必须显式加进去，
  否则下次迁移做差集时会**删掉**该授权。
- 只加按钮、不加新页面时，前端路由不用动；加了**新页面**才需要改
  `frontend/src/router/generator-routers.js`（`menu_code → 组件` 映射）。

### 3.1 前端联动

```js
// 页面里按按钮码控制显隐（按钮码来自 get-menu 的 auth 数组，已灌进 Pinia）
<a-button v-if="$hasBtn('devops_application_create')">新建应用</a-button>
<a-button v-if="btnAuth.devops_application_create">新建应用</a-button>  // 老写法，等价
```

🔴 管理员判定只对**统一权限平台**豁免策略；其它平台（cmdb/control/repo…）admin 同样受策略限制。
所以新平台上线时，**必须**给 admin 之外的角色建策略，也要确认 admin 绑的是受保护策略。

## 4. 功能权限：验证（不用起服务）

```bash
# ① 静态自检：priority 唯一、button_code 不重复、三语词条齐全
cd /data/opsany/paas/paas && python manage.py shell -c "..."   # 或直接跑仓库自带校验脚本

# ② 库内验证（迁移后）
docker exec opsany-base-mysql mysql -uroot -p*** \
  -e "select menu_code,menu_name,priority,menu_type from rbac.rbac_menu where menu_code like '<app>%' order by priority;"

# ③ 下发验证：用真实用户 token 调 SaaS 的 get-menu，确认叶子节点带 auth
curl -s 'http://<saas>/o/<app>/api/<app>/v0_1/get-menu/' \
  -H 'Cookie: bk_token=<token>; bk_token_username=<user>' | python -m json.tool | grep -A3 button_code

# ④ 权限矩阵：至少要跑「admin / 有策略 / 无策略」三种账号，确认「菜单可见 + 按钮可见 + 接口 403」三者一致
```

## 5. 数据权限：什么时候需要

新 SaaS 的列表如果「不同人应看到不同数据」（如只能看自己负责的主机/应用/工单），就要接数据权限。
纯配置类、全量公开的数据（字典、模板、系统设置）不需要。

判定口径（务必先对齐，否则会出现「页面能开、列表全空」的投诉）：

| 口径 | 规则 |
|---|---|
| 默认 | **deny**：没有任何策略 = 看不到任何数据（不是「不限制」） |
| 管理员 | `role == 1` 或 RBAC 判定为管理员 → bypass，看全量；建议收敛成一个 SDK 函数 + 平台开关 |
| 策略生效 | RBAC 维护「策略 → 资源类型 → 范围（all / rule / instances）→ 动作」，SaaS 拉快照后本地过滤 |
| 生效延迟 | 版本号变化才回拉（通常 10s 级缓存），改权限后需要提示用户稍等或主动清缓存 |

## 6. 数据权限：注册与接入（三步）

### 6.1 声明资源类型（注册表）

在 RBAC 的 `rbac_data_resource_type` 注册一行（`(app_code, code)` 唯一）：

| 字段 | 填什么 | 例（控制平台主机） |
|---|---|---|
| `app_code` | 本 SaaS 的 APPID | `control` |
| `code` | 资源类型编码（大写） | `HOST` |
| `name` | 中文名（**只存中文**，展示层翻译） | `主机` |
| `action_schema` | 可用动作 | `[{"code":"read","name":"查看"},{"code":"operation","name":"操作"}]` |
| `scope_schema` | 支持的范围与回调 | `{"all":true,"rule":{"fields":[...]},"instances":{"search_api":"/api/control/v0_1/host-search/"}}` |
| `provider_base_url` | 供 RBAC 回调的地址（内网直连或 ESB 组件名） | `http://opsany-saas-ce-control/o/control` |
| `protocol_version` | 协议版本 | `1` |

> 目的是让「管理员配数据权限时」能选到你的资源类型、能搜到实例、能选分组 —— 都是 RBAC 代理回调你的接口。

### 6.2 提供两个回调接口（RBAC 代理调用）

| 用途 | 契约要点 |
|---|---|
| 实例搜索 / 枚举 | 入参 `keyword`、分页；返回 `[{id, name}]`；**必须按调用者权限过滤**，不要返回全量 |
| 分组 / 树 | 返回可选的分组节点（`id`、`name`、`parent_id`），供「按分组授权」 |

两个接口都**不能信任前端**：RBAC 代理过来时带的是管理员身份，但过滤逻辑仍要复用本 SaaS 的鉴权代码。

### 6.3 判定侧：拉快照 + 编译条件

- 拉取：`GET /o/rbac/api/rbac/v0_1/data-policy/`（返回全局策略版本 + 与当前用户相关的策略）；
- 缓存：按「全局版本号 + 用户名」缓存，版本不变不重拉；
- 编译：把策略编译成查询条件（Django `Q` / GORM `Where`），**只作用于列表与详情**，
  导出/统计接口同样要过一遍（这是最常见的漏网点）；
- 兜底：拿不到快照（RBAC 不可达）时按 **deny** 处理并记日志，不能默默放全量。

## 7. 新 SaaS 接入检查清单

- [ ] 平台序号未占用（≥99 且不与现有冲突），`priority` 全局唯一
- [ ] 所有按钮挂在**叶子**菜单，`button_code` 全局唯一、命名规整
- [ ] 三语词条齐全（简中/繁中/英），英文界面无中文残留
- [ ] 迁移已生成并执行，库里能查到新节点
- [ ] 受保护策略已自动包含新按钮（admin 能看到）；普通内置策略按需补进 `BUILD_IN_STRATEGY_LIST`
- [ ] 前端 `$hasBtn` / `btnAuth` 已接；未授权时按钮**不显示**（不是点了才 403）
- [ ] 三种账号验证过：admin 全通、有策略的账号按策略、无策略的账号看不到菜单
- [ ] 需要数据权限时：资源类型已注册、两个回调接口可用、列表/详情/导出都做了过滤
