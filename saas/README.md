# OpsAny SaaS 相关脚本目录

该目录下的脚本用于 OpsAny SaaS 的注册、更新、部署、初始化。

| 脚本 | 用途 |
|---|---|
| `init_agent_packages.py` | **插件中心 Agent 插件包初始化（幂等）** —— 详见下文 |
| `init-ce-monitor-zabbix.py` | zabbix_add：Zabbix 集成到管控平台，并初始化监控面板数据源 |
| `init-ce-base.py` / `init-ce-prometheus.py` | 新装时初始化控制器、Prometheus 组件与数据接入 |
| `init_work_order.py` | 初始化服务目录与工单流程 |
| `register_online_saas.py` / `sync-user-script.py` | 注册 SaaS、同步用户 |
| `password-init.py` | 初始化管理员密码 |

---

# init_agent_packages.py —— 插件包初始化

## 这个脚本解决什么问题

插件中心有**两份真相**，谁也不管谁：

| 存放位置 | 存在形式 | 谁写 |
|---|---|---|
| `uploads/agent/<code>/<version>/` | 磁盘上的包文件与安装脚本 | 打包工具、手工上传、离线包解压 |
| `control` 库 `agent_package_version` / `agent_package_file` | 台账（版本、文件名、架构、大小） | 页面上的「插件管理」上传 |

装平台时只 `wget` 一个 `opsany-agent-vX.tar.gz` 解压，**台账一条不写**，结果是插件管理页面
「有包定义、没有版本」——版本列表空、装不了。反过来，台账里登记过的包如果把安装脚本
覆盖成老版本，页面照样能点安装，下发到主机才发现装的是旧脚本。

`init_agent_packages.py` 把两边收敛到一致：**每步都是「缺什么补什么」，不删记录、不覆盖人工维护的值**。

## 怎么用

在 `install` 目录下执行（安装包解压出来的那个 `./install`）：

```bash
cd /data/opsany/install        # INSTALL_PATH 下的 install 目录

# 1. 先看计划，什么都不改
python3 ../saas/init_agent_packages.py --dry-run

# 2. 确认无误后执行
python3 ../saas/init_agent_packages.py --upload-dir /data/opsany/uploads

# 3. 再跑一次，应该全是 [SKIP]（这就是幂等）
python3 ../saas/init_agent_packages.py --upload-dir /data/opsany/uploads
```

宿主机没有 `python3`（老系统、最小化安装）时，走容器内通道，效果一样：

```bash
docker cp /data/opsany/install/../saas/init_agent_packages.py opsany-saas-ce-control:/tmp/
docker exec -e BK_ENV=production opsany-saas-ce-control \
    python /tmp/init_agent_packages.py --in-container --upload-dir /opt/opsany/uploads
```

安装脚本已经集成好了，不需要手敲：

- `install/saas-ce-install.sh` 的 `saas_base_init()` 末尾调 `agent_package_init`
- `install/opsany-ce-update.sh` 的 `saas_control_update()` 末尾调 `agent_package_init`

两处都是同一套逻辑：有 `python3` 在宿主机跑，没有就 `docker cp` 进 `opsany-saas-ce-control`
用 `--in-container` 跑。

### 参数

| 参数 | 说明 |
|---|---|
| `--dry-run` | 只打印计划，不落盘、不写库（台账部分仍然只读地查一次库，才能算出「待新增几条」） |
| `--upload-dir` | `uploads` 目录或安装根目录，默认自动探测（`/data/opsany/uploads` → `/opt/opsany/uploads`） |
| `--script-source` | 权威安装脚本目录，默认 `deploy/agent-plugins` |
| `--container` | control 容器名，默认 `opsany-saas-ce-control` |
| `--manage-dir` | 容器内 control 工程目录，默认 `/opt/opsany/control` |
| `--in-container` | 当前进程就在 control 容器里，直接用 `django.setup()` 跑，不走 `docker` 命令 |
| `--offline-only` | 新建的版本记录一律留 `offline`（**默认**：过得了上线门槛的直接 `online`） |
| `--skip-unpack` / `--skip-scripts` / `--skip-ledger` / `--skip-verify` | 跳过对应阶段 |
| 只登记 v4 支持的包形态 | zabbix-agent 的 `.rpm/.deb`（经典 agent1 发行版包）不再新登记，只认 agent2 静态 `tar.gz` 与 Windows `msi`；**已存在的历史版本不删不改**（见 `V4_UNSUPPORTED_PKG_TYPES`） |
| `--edition ce\|ee` | 插件集：`ce` 只处理社区版插件（跳过 docker/cadvisor/filebeat/metricbeat/otel-collector），`ee` 全量（默认）。社区版安装/更新脚本已固定传 `ce`；企业版手工执行时用默认值 |
| `--prune-unsupported` | 清理 v4 不再分发的包形态（当前只有 zabbix-agent 的 agent1 `rpm/deb` 版本目录），默认演练并打印可释放体积，加 `--yes` 才移动到 `uploads/.agent-plugin-prune/<时间戳>/`（不硬删，可回滚） |
| `--prune-legacy-layout` | 连历史布局目录（`zabbix-agent/ubuntu`、`centos`… 这类 per-distro 包）一起清理；这些是「配置监控 → Zabbix」老链路的下载源，确认老链路已废弃后再用 |
| `--create-missing-scripts` | 把权威源里有、但**版本目录缺失**的脚本补进去（默认只覆盖已有脚本，不新增）；用于「发布时漏带了脚本」的场景，例如 otel-collector 0.165.0 Windows 少了 `.ps1` |
| `--unpack-archive` | 解压 uploads 下遗留的 `opsany-agent*.tar.gz`（默认不扫描，见下） |
| `--files-only` | 等价 `--skip-ledger --skip-verify`，只做文件层 |
| `--only-code` | 只处理指定插件包（逗号分隔，如 `filebeat,zabbix-agent`），用于单个插件的增量发布 |
| `--audit` | 只读审计：台账缺文件 / 不可上线版本 / 空壳包 / 磁盘多余文件（**不做任何变更**） |
| `--prune-orphans` | 删除磁盘上不在台账里的文件；不加 `--yes` 只打印清单，加了才真删（不可恢复） |

退出码：`0` 表示文件层与台账层都成功（体检发现「某版本不可上线」**不算失败**）；`1` 表示有阶段抛错。

## 它到底做了哪五件事

```
1 解包（可选，默认不做）  uploads/opsany-agent*.tar.gz → 就地解压到 uploads/
         · 平台已不再下发整包（改为按插件增量分发），默认既不扫描也不提示；
           只有显式加 --unpack-archive 才处理本地遗留的旧压缩包
         · 按成员判断是否已解压，已存在的文件一律跳过
         · 解压成功写标记文件 .agent-unpacked-<size>-<mtime>，二次执行 0 秒跳过
         · 拒绝 tar 内路径穿越（../）

2 补位   历史布局 → 标准布局（硬链接，不占额外空间）
         · docker/docker-28.4.0-amd64.tgz      → docker/28.4.0/docker-28.4.0-amd64.tgz
         · zabbix-agent/centos/*.rpm、ubuntu/*.deb → zabbix-agent/<version>/*.rpm|deb

3 对齐   权威源 deploy/agent-plugins/<code>/<code>.sh → uploads/agent/<code>/<ver>/<code>.sh
         · 只更新「目标目录里已经存在」的脚本，不凭空新增
         · 按 LF 归一化比对内容（仓库是 CRLF、线上是 LF），一致就不落盘
         · 落盘统一转 LF（.sh 带 CRLF 在 Linux 上是 bad interpreter: /bin/bash^M）
         · 覆盖前备份到 uploads/.agent-plugin-backup/<code>/<ver>/

4 登记   在 control 容器里用 Django ORM 幂等补台账
         · agent_package_version 唯一键 (package, version, os_type)
         · agent_package_file    唯一键 (version, file_name)
         · os_type 按文件形态拆分：.msi / .ps1 → Windows，其余 → Linux
         · 所以 zabbix-agent 7.0.25 会正确落成两条：
             Linux   (zabbix-agent.sh   + zabbix-agent2-7.0.25-linux-amd64.tar.gz)
             Windows (zabbix-agent.ps1  + zabbix_agent2-7.0.25-windows-amd64-openssl.msi)
         · 新建的版本按「上线门槛」定初始状态：过得了就直接 online，过不了留 offline
           （新装环境全留 offline 的话，页面十几个版本全灰、每个都要手点上线，实际不可用；
             想保持旧行为加 --offline-only）
         · 已存在的记录只补空字段（pkg_file_path / install_script_path / default_config_dir…），
           不覆盖人工维护过的值，也不改 status

5 体检   按插件中心「上线门槛」（control.agent.package_views.online_blockers）逐条检查
         · 安装包 ≥ 1MB、安装脚本 ≥ 100 字节、必须登记了 install_script_path
         · 列出还不能安装的版本与具体原因，不改任何状态
```

## 幂等是怎么保证的

| 阶段 | 判据 | 二次执行 |
|---|---|---|
| 解包 | 标记文件 + 逐成员比对是否存在 | 0 秒跳过 |
| 补位 | 目标文件是否存在 | 全 [SKIP] |
| 对齐 | LF 归一化哈希 + 是否含 CRLF | 全 [SKIP] |
| 登记 | `(package, version, os_type)` / `(version, file_name)` | 0 新增 |
| 体检 | 只读 | 结果一致 |

实测（demo 环境，9 个包 / 13 个版本目录 / 49 个文件）：

| 场景 | 结果 |
|---|---|
| 台账已完整时跑 | 新增 0 版本 / 0 文件、已存在跳过 49 条，全 [SKIP] |
| 手工删 1 条版本 + 2 条文件后跑 | 自动补回 1 版本 + 2 文件，再跑又全 [SKIP] |
| **清空 `agent_package_version` + `agent_package_file`（模拟全新安装）后跑** | 一次建出 15 条版本 + 49 条文件；其中 10 条过门槛直接 `online`、5 条留 `offline` 并逐条给出原因；**重建后的 online/offline 分布与清空前人工维护的状态完全一致**（10 online / 5 offline），`agent_package_instance` 17 行未受影响 |

## 什么时候需要改这个脚本

**版本号、插件数量都不写死在脚本里**：版本目录是从 `uploads/agent/` 现扫的，包定义是从
control 库 `agent_package` 现读的。所以——

### 大多数情况：不用改

| 场景 | 操作 |
|---|---|
| 新增一个插件**版本**（如 filebeat 8.13.0） | 把文件放进 `uploads/agent/filebeat/8.13.0/`（含 `filebeat.sh`），跑脚本，过门槛会自动上线 |
| 上一个新版本的安装包 | 同上 |
| 更新某个插件的安装脚本 | 改 `deploy/agent-plugins/<code>/<code>.sh`，重新打包离线包，跑脚本（会按 LF 覆盖版本目录里的旧脚本并留备份） |
| 重装 / 升级平台 | 安装脚本自动调用，不用管 |

### 只有这两种情况要改脚本

**① 新增一种「历史布局」的包** —— 即文件不在 `<code>/<version>/` 下，而是散在
`<code>/<发行版>/` 或包根目录，得从文件名解析版本。改 `LEGACY_LAYOUT`：

```python
LEGACY_LAYOUT = {
    "docker": {...},
    "zabbix-agent": {...},
    # 新加：<code> 下的文件按这个正则解析版本，再硬链接进 <code>/<version>/
    "你的包code": {
        "subdirs": [""],                                        # 要扫的子目录，空串=包根目录
        "name_re": re.compile(r"^你的包-(\d+(?:\.\d+)+)-"),       # 第 1 个分组必须是版本号
        "script_names": ["你的包-install.sh"],                    # 老链路脚本，不参与补位
    },
}
```

**② 新增一个需要「对齐安装脚本」的包** —— 即希望脚本去纠正版本目录里的安装脚本。
改 `SCRIPT_SOURCE_MAP`：

```python
SCRIPT_SOURCE_MAP = {
    "filebeat": ("filebeat", ("filebeat.sh",)),
    # 包 code -> (deploy/agent-plugins 下的子目录, 会被同步的脚本文件名)
    "你的包code": ("你的包code", ("你的包code.sh", "你的包code.ps1")),
}
```

> ⚠️ `zabbix-agent` 的映射指向 `zabbix-agent2/` 而不是 `zabbix-agent/`：前者是插件中心的
> v4 ABI（`install <base> <version> <pkg_file>`），后者是「配置监控 → Zabbix」老链路的 ABI
> （`install <zabbix_ip> <hostname> <url> <version>`），覆盖过去会让所有发行版的主机监控安装全废。
> 详见 `deploy/agent-plugins/README.md`。

**不需要改脚本**、但要做数据侧动作的：新增一个**插件包**（不是版本）。包定义在
`agent_package` 表里，由 control 的 migration seed 或页面上「新建插件包」产生；本脚本只登记
版本与文件，遇到「磁盘上有包、库里没有包定义」会在日志里打
`文件有包但库里没有包定义（未登记）`，不会自己造孤儿记录。

## 增量发布（不再整包替换 uploads）

从本次开始，agent 插件包**不再用 `opsany-agent-vX.tar.gz` 整包替换**。整包的问题是：一个插件升级
就要重传 1G+，线上还得再解压一遍，且无法只对某个插件回滚。

新做法是**只发布新增的那个版本目录**：

```
发布物（单个插件单版本）
  <code>/<version>/<安装包 + <code>.sh（Windows 为 <code>.ps1）>
例如
  zabbix-agent/7.0.26/zabbix-agent2-7.0.26-linux-amd64.tar.gz
  zabbix-agent/7.0.26/zabbix-agent.sh
```

上线三步：

```bash
# 1. 只拷这一个版本目录（保留原有目录，不要 rm -rf 整个 agent/）
mkdir -p /data/opsany/uploads/agent/zabbix-agent/7.0.26
cp zabbix-agent2-7.0.26-linux-amd64.tar.gz zabbix-agent.sh    /data/opsany/uploads/agent/zabbix-agent/7.0.26/

# 2. 只同步这一个插件（不动其它插件，几秒钟）
cd /data/opsany/install
python3 ../saas/init_agent_packages.py --only-code zabbix-agent --dry-run   # 先看计划
python3 ../saas/init_agent_packages.py --only-code zabbix-agent             # 登记（过门槛直接 online）

# 3. 审计确认
python3 ../saas/init_agent_packages.py --audit
```

要点：

- 只需传**目标架构**的包（列如只传 amd64），arm64 可按需补；缺哪个架构页面会提示。
- 版本目录里必须带安装脚本（`<code>.sh` / `<code>.ps1`），否则该版本会被判为「不可上线」。
- 平台**不再下发** `opsany-agent-*.tar.gz` 整包，安装/升级时的插件初始化也不会再去检查或下载它；
  如果现场还留着旧的整包想让它自动解压，显式加 `--unpack-archive`。

## 审计与清理

```bash
# 只读审计：缺文件 / 不可上线 / 空壳包 / 磁盘多余
python3 ../saas/init_agent_packages.py --audit

# 只看某个包
python3 ../saas/init_agent_packages.py --audit --only-code rabbitmq-exporter

# 清理磁盘上不在台账里的文件（先看清单，确认后再删）
python3 ../saas/init_agent_packages.py --prune-orphans            # 只打印清单
python3 ../saas/init_agent_packages.py --prune-orphans --yes      # 真删，并清理空目录
```

审计会额外提示「历史布局的安装脚本」（如 `agent/docker/docker-install.sh`）：这类文件删掉后
对应插件就永远上不了线，应先登记到版本目录（`agent/docker/<version>/`）再决定。

## 新版本上线的标准动作（照做即可）

```bash
# 1. 放包：标准布局，脚本必须是 <code>.sh（Windows 是 <code>.ps1）
mkdir -p /data/opsany/uploads/agent/filebeat/8.13.0
cp filebeat-8.13.0-linux-x86_64.tar.gz filebeat-8.13.0-linux-arm64.tar.gz \
   filebeat.sh /data/opsany/uploads/agent/filebeat/8.13.0/

# 2. 预览
cd /data/opsany/install && python3 ../saas/init_agent_packages.py --dry-run

# 3. 登记（过得了上线门槛的版本会直接 online，过不了的留 offline 并打出原因）
python3 ../saas/init_agent_packages.py --upload-dir /data/opsany/uploads

# 4. 看最后两段日志：
#    · 「新建版本直接上线 N 条」 → 页面里已经可选，无需手点
#    · 「新建版本保持 offline」 → 按给出的原因补文件（缺脚本 / 包太小），补好再跑一次
```

如果想把「上线」留成纯人工动作，加 `--offline-only`（新建记录一律 `offline`）。

## 常见问题

**「版本缺少安装脚本，不能上线」**
版本目录里没有 `<code>.sh`（Windows 版没有 `<code>.ps1`）。脚本只更新已存在的脚本、不凭空
新增，因为老版本包未必吃新 ABI。确认该版本确实支持通用通道后，手工把脚本放进去再跑一次。

**「安装包只有 xxx 字节（下限 1048576）」**
`zabbix-agent` 的 5.0.44 / 6.0.35 / 7.0.5 是 rpm/deb 包，天然小于 1MB。这条门槛是给
「几十字节的占位包」准备的，这几条记录都是 `offline`，不影响使用。

**台账里有重复版本记录**
唯一键是 `(package, version, os_type)`，同版本同时有 Linux/Windows 两条是**正常**的
（zabbix-agent 7.0.25 就是这样）。真重复（同 os_type 两条）需要人工清理：先删
`agent_package_file` 再删 `agent_package_version`（DB 层外键没有 ON DELETE CASCADE）。

**脚本对齐没生效，日志说「未找到权威脚本目录」**
`deploy/agent-plugins` 不在安装包里（它是仓库目录，不随 `install` 包分发）。三种解法：
把 `deploy/agent-plugins` 拷到安装机、用 `--script-source` 指定路径、或设置环境变量
`AGENT_PLUGIN_SCRIPT_DIR`。没有权威源时只跳过这一个阶段，台账照常登记。

**和 `manage.py sync_agent_packages` 什么关系**
那个命令是 control 自带的「按 uploads 补台账」，只处理 docker / zabbix-agent 两个历史布局，
`(package, version)` 为键、不分 os_type，遇到 zabbix-agent 7.0.25 这种 Linux+Windows 双记录
会取 `first()` 把 Windows 的文件挂到 Linux 版本下。本脚本是它的超集，装了平台就用本脚本，
不要再手工跑 `sync_agent_packages`。
