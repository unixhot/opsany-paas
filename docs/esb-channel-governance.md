# ESB 通道治理：安装用 SQL 灌种子，升级用管理命令增量同步

> 结论先行：**SQL 与命令不是替代关系，而是分工关系。**
> 全新安装用 SQL 一次性灌入（秒级）；版本升级用 `sync_system_and_channel_data` 增量同步
> （不 DROP 表，保留运行期改动）。

## 1. 两条链路的事实

| | SQL 种子 | 管理命令 |
|---|---|---|
| 入口 | `install/init/esb-init/esb_channel.sql` | `python manage.py sync_system_and_channel_data` |
| 使用场景 | **全新安装**（`paas-install.sh`、`paas-k8s-install.sh`） | **版本升级**（三个 update 脚本） |
| 数据源 | mysqldump 快照（459 条） | `components/esb_conf.py`（蓝鲸默认）+ `components/generic/apis/conf.py`（本项目 416 条） |
| 写入方式 | `DROP TABLE` + 全量 INSERT（显式 id） | 按 path 幂等 upsert，不删除其它行 |
| 耗时 | 一条 SQL，秒级 | 逐个 import 445 个组件模块后逐条写库，分钟级 |

## 2. 为什么必须两条都留

**只留命令**：首装要把 459 条通道逐条解析组件元信息再写库，明显拖慢安装；而且安装期
组件目录尚未完整时，缺一个组件就少一条通道。

**只留 SQL**：升级时 `DROP TABLE` 会清掉运行期新增或调整过的通道（界面新增、手工改过
timeout、运行中授权），且新增组件必须手改 400 多行 dump，漏一行就是「组件 404」——
本次数据权限迁移就因此返工三轮。

因此：**安装走 SQL（快、全量），升级走命令（增量、不破坏现状）。**

## 3. 历史遗留问题（实测数据，已处理）

| # | 问题 | 数量 | 处理 |
|---|---|---|---|
| 1 | `components/generic/apis/conf.py` 从未创建 → 命令管不到自有组件 | 全部 | 新增（416 条 / 22 系统） |
| 2 | 组件文件名拼写错误 `get_nav_and_colleciton.py` → codename 解析不到 | 1 | 改名 `get_nav_and_collection.py` |
| 3 | 路径不符合 `/sys/comp/`（`control/log-agent-*`、`repo` 的 `neuxs` 等） | 7 | 声明里 `allow_nonstandard_path` 豁免，不动调用方 |
| 4 | 系统名大小写不一致（组件 `cmdb` vs 库 `CMDB`） | 24/26 | 命令改 `name__iexact`，**无需改名** |
| 5 | 组件没有中文名，命令落库会用英文组件名 | 412 | 回填 `apiLabel {{ _("…") }}` |
| 6 | 组件没有 `api_type`，命令把 query 通道推断成 execute | 253 | 声明里逐条显式 `type` |
| 7 | 调用方用 `/workbench/get-nav-and-collection/`，种子里只有下划线路径 | 1 | 补该通道 |

## 4. 工具

```bash
# 从 SQL 种子生成/刷新声明文件（通道 + 系统 + timeout + type）
python scripts/gen_esb_channel_conf.py --write

# 比对 SQL 种子与声明文件，零差异才通过（可作发布门禁）
python scripts/gen_esb_channel_conf.py --check

# 组件中文名回填（保留 CRLF，幂等）
python scripts/inject_api_label.py --check
python scripts/inject_api_label.py --write
```

新增一个组件的完整动作（安装、升级两套路径都适用）：

1. 在 `components/generic/apis/<system>/<name>.py` 写组件，docstring 里写
   `apiMethod GET` 与 `apiLabel {{ _("中文名") }}`；
2. 需要非默认超时就在 `conf.py` 对应条目加 `'timeout_time': N`（未声明则沿用系统级默认 30s）；
3. 查询类接口加 `'type': 2`；
4. 跑 `gen_esb_channel_conf.py --check` 确认声明与 SQL 种子一致；
5. 全新安装无需额外操作（种子已含该行）；存量环境升级时命令自动补建。

## 5. 脚本与 SQL 的边界

| 脚本 | 行为 |
|---|---|
| `paas-install.sh` / `paas-k8s-install.sh` | **保留** `opsany-paas.sql` + `esb_api_doc.sql` + `esb_channel.sql` + `esb_component_system.sql` 导入 |
| `opsany-ce-update.sh` / `opsany-ce-k8s-update.sh` / `opsany-ee/opsany-ce-update.sh` | 拷贝组件 → 在 esb 容器/Pod 内执行 `sync_system_and_channel_data` + `sync_api_docs` → 重启 esb |

回滚方式：把 update 脚本里的命令换回 `install/init/esb-init/` 下的 4 条 mysql 导入
（SQL 文件保留至少一个版本）。

## 6. demo 验证结果（2026-12-01）

| 项 | 结果 |
|---|---|
| 通道总数 | 459（原 458 + 补的 workbench 连字符通道），**无丢失** |
| 系统总数 | 29，**无重复系统**（`iexact` 生效） |
| 组件名 | 已是中文，例如 `/cmdb/get_all_business/` → 「获取所有业务以及实例」 |
| 类型保真 | `type=2`（query）253 条，与历史一致，未被推断改写 |
| 幂等性 | 连续执行，第二次 `add channel / add system` 均为 **0** |
| 组件调用 | 重启 esb 后 `/c/compapi/rbac/data_migration_status/` 返回 200 |

## 7. 遗留动作

| 项 | 说明 |
|---|---|
| 观察一个版本 | 升级路径稳定后再考虑动 `esb_channel.sql` 的数据段；安装路径依赖它，短期不删 |
| `MONITOR` 系统 label | 种子里已是「OpsAny 监控平台」，demo 库仍是「蓝鲸监控」（历史漂移），下次重灌/同步即纠正 |
| `esb_function_controller.sql` | 安装脚本未导入该 SQL，依赖代码内默认值；如需调整白名单请走 `esb_function_controller` 或代码常量 |
