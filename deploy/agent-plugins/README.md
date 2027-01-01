# Agent 插件脚本（权威源）

这个目录是 **zabbix-agent / node-exporter 等主机侧插件安装脚本的唯一权威源**。

## 为什么要有这个目录

真实发布链路是：

```
本目录脚本(这里)  →  打进 opsany-agent-vX.tar.gz  →  上传阿里云 OSS
                  →  安装时 wget + tar zxf 到 ${INSTALL_PATH}/uploads/
                  →  ${INSTALL_PATH}/uploads/agent/<code>/...  （proxy 与 control 共享同一目录）
                  →  目标机 curl http://<proxy>:8011/uploads/agent/... 执行
```

而 `opsany-paas/install/opsany-ee/scripts/` 下的同名脚本 **只是历史备用副本，不参与发布**，
且已与线上严重分叉（例如 node-exporter.sh 备用版 636 行 / 1.x，线上是 721 行 / 2.0.0，
后者多了 cAdvisor 与依赖检测）。**不要再去改那份，改了不会生效。**

## 目录约定

```
deploy/agent-plugins/<package_code>/
├── <package_code>.sh     # Linux 安装脚本
├── <package_code>.ps1    # Windows 安装脚本（只有支持 Windows 的插件才有）
└── manifest.json         # （规划中）脚本名、ABI、通道参数、离线包矩阵、verify 规则
```

Linux 脚本当前覆盖：`filebeat`、`metricbeat`、`node-exporter`、`otel-collector`、`zabbix-agent`（v4 在 `zabbix-agent2/`）、`docker`（安装引擎）。

当前带 Windows 脚本的插件：`node-exporter`（node-exporter.ps1）、
`otel-collector`（otel-collector.ps1，2026-11 补）、`zabbix-agent2`（zabbix-agent.ps1）。

### zabbix-agent 有两个脚本（ABI 不同，都在用）

| 路径 | 谁在调用 | ABI |
|---|---|---|
| `zabbix-agent2/zabbix-agent.sh` | 插件中心（v4） | `install <base_url> <version> <pkg_file>` |
| `zabbix-agent/zabbix-agent.sh` | control「配置监控 → Zabbix」老链路 | `install <zabbix_ip> <hostname> <proxy_url> [version]` |

2026-11-24 起**两者都装 agent2 静态包**（同一份产物）：
老链路脚本不再按发行版下发 `.deb/.rpm`，改为从
`uploads/agent/zabbix-agent/<version>/zabbix-agent2-<version>-linux-<arch>.tar.gz` 安装，
版本/架构由 `uploads/agent/zabbix-agent/agent2-VERSIONS.txt`（发布时生成）解析。
`init_agent_packages.py` 会把老链路入口脚本同步到 `uploads/agent/zabbix-agent/zabbix-agent.sh`，
所以升级后不需要单独替换这个文件。

## ABI 约定

**完整规范见 [PLUGIN-ABI.md](./PLUGIN-ABI.md)（v4，2026-11）**，这里只留速查表。

| 子命令 | 参数 | 说明 |
|---|---|---|
| `install` | `<base_url> <version> <pkg_file>` | 二进制安装，`pkg_file` 为 `-` 时按 arch 推导 |
| `remove` | 无 | 卸载，保留配置目录 |
| `status` | 无 | 打印版本/形态/服务状态（只读） |
| `probe` | 无 | 只输出可解析的版本号 |
| `plan` | 同 `install` | 只打印解析出的 arch/路径/命令，不执行（无需 root） |

**只支持二进制安装，不做容器化**（v4 起彻底移除 Docker 分支，也不再在目标机装 Docker）。
原因见 PLUGIN-ABI.md §7：zabbix-agent 容器化后 `vfs.fs.*` 报的是容器挂载表、磁盘容量不准；
Beats 挂载/权限坑逐台排查成本高；而采集器本身就是单文件静态二进制，装二进制比拉镜像更快更稳。

**收尾必须打印这两行**（管控平台与 opsant 都按第 1 行判定成败）：

```
OPSANY_RESULT=success action=install plugin=metricbeat version=8.12.0 mode=binary arch=amd64 check=ok
OPSANY_DETAIL=mode=binary arch=amd64 service=active modules=1 config=/etc/metricbeat/metricbeat.yml
```

字段：`mode` 实际形态（binary/none）、`arch` amd64/arm64、`check` 安装后自检结果
（ok/fail/skip）。失败行额外带 `rc`，并在其上打印一行 `OPSANY_ERROR=<原因>`。

安装后**必须自检**，不能只看 service active：filebeat/metricbeat 校验
`test config` + 服务 + 模块开关；node-exporter 要求 `/metrics` 出现
`node_cpu_seconds_total`；zabbix-agent 要求 `agent.ping` 返回 1；otel-collector 要求
health_check 端点 200。

历史 marker（`Filebeat Install Succeed` 等）保留，proxy 的 `install_marker` 仍在匹配，
两行并存不影响解析。

⚠️ **文件名必须是 `<package_code>.sh` / `.ps1`**。proxy 按 `package_code` 拼脚本名，
包中心台账里登记成别的名字（例如 `filebeat-install.sh`）会导致下载 404。

⚠️ **`zabbix-agent` 有两个脚本，别搞混**：

| 路径 | 用途 | ABI |
|---|---|---|
| `zabbix-agent2/zabbix-agent.sh` | 插件中心（上传到 `uploads/agent/zabbix-agent/<version>/`） | v4（本文件） |
| `zabbix-agent/zabbix-agent.sh` | 主机「配置监控 → Zabbix」老链路（`uploads/agent/zabbix-agent/` 根目录） | `install <zabbix_ip> <hostname> <url> <version>` + 11 个发行版包矩阵 |

后者**不要覆盖成 v4**，否则所有发行版的主机监控安装全废。它的标准化是独立议题（见 §待办）。

## 改脚本的正确姿势

1. 改这里 → `bash -n` + `shellcheck -S warning`
2. **同时**同步到 `install/opsany-ee/scripts/`（备份副本，保持一致）
3. 重新打 `opsany-agent-vX.tar.gz` 上传 OSS（镜像/包构建由人工执行）
4. 只想临时验证：直接把脚本 `scp` 到 proxy 的
   `/opt/opsany/uploads/agent/<code>/` 下（与 control 共享目录，立即生效，但**下次装平台会被 tar 包覆盖**）

## 已修问题记录

### otel-collector.sh（2.0.0，新增）

比通用 ABI 多一个动作：`test [service_name]`——往本机采集器投一条 OTLP/JSON 自检
span，用于验收「应用 → 主机采集器 → 平台网关 → ClickHouse」整条链路。

- **endpoint 解析顺序**：位置参数 4 > `OBSERVE_OTLP_ENDPOINT` 环境变量 >
  `/etc/opsany/otel-collector/agent.env` > 默认 `http://127.0.0.1:4318`。
- **端口与平台网关同机时必须错开**：用 `OTEL_AGENT_*_PORT` 指定（如 4327/4328/13143），
  脚本安装前会用 `ss` 检查占用并给出明确报错，否则只表现为"健康检查不通过"。
- **自检 span 的时间戳必须是 19 位 UnixNano**（秒+9 位纳秒），位数不够会被
  解析成离谱时间，Duration 出现小时级垃圾值，直接污染监控面板延迟轴。
- hostmetrics（CPU/内存/磁盘/网络）默认关闭（`OTEL_AGENT_HOST_METRICS=1` 开），
  平台侧指标入库是三期能力，提前打开只会空转。
- v4 起移除 `install-docker` 与 `OTEL_AGENT_MODE` 分支；历史 `agent.env` 里残留
  `MODE=docker` 时按二进制重装。

### node-exporter.sh（2.0.0）

- `check_required_commands()` 内 `for cmd in tar` 未声明 `local`，bash 动态作用域直接改写
  `main()` 的 `local cmd="$1"` → 返回后 `case "${cmd}"` 拿到 `tar` → 落到 `*)` 打印 Usage 退出。
  **任何 install 都装不上**。修法：函数内加 `local cmd`。

### zabbix-agent.sh

- `install_deb_pkg()`：先 `dpkg -i` 再补依赖，且**装包前先修正配置**。
  原因：deb 的 postinst 会在 unpack 后立刻 `systemctl restart`，配置里残留非法值
  （典型 `ServerActive=IP,172.17.0.0/16`，ServerActive 不接受 CIDR）会让 postinst 返回 1，
  dpkg 判定「包配置失败」。若不区分就无脑 `apt-get install -f`，只会再失败一次，
  且永远走不到「改配置」那一步。
  现在按 stderr 区分：`dependency problems` → apt 补依赖；否则 → 修配置 + `dpkg --configure -a` 重试。
- `NEEDRESTART_MODE=l` / `NEEDRESTART_SUSPEND=1`：Ubuntu 22.04+ 的 needrestart 在非 TTY
  （ansible/salt）下会卡在 `needrestart/dpkg-status`，表现为安装「卡死几十分钟」。
  必须关闭交互与挂起。
- `apply_agent_config()`：只匹配**行首未注释**的选项并整行替换。
  旧的 `sed "s#Server=127.0.0.1#...#g"` 是子串替换，配置一旦被改过就不再匹配，
  且替换值里带 `172.17.0.0/16` 时会被误写进 `ServerActive`。

### metricbeat.sh（v4，新增）

按统一规范实现，与 filebeat 同一套骨架：`install` / `remove` / `status` / `probe` / `plan`。

- **Beats 拒绝加载组/其他人可写的配置文件**：实测报
  `config file ... can only be writable by the owner but the permissions are "-rwxrwxrwx"`，
  服务会起不来且日志只有这一行。脚本在启动前统一 `chmod 644` 主配置、`chmod -R go-w` 模块目录。
- 官方包里模块开关是 `modules.d/<name>.yml.disabled`，脚本改名并把 `enabled` 置 true；
  若安装包里没带该模块模板，写最小定义 `- module: system / enabled: true / period: 30s`。
  **不要写 `metricsets: []`** —— 显式空列表等于「不采任何指标」，省略才用模块默认 metricsets。
- 自检额外要求 `modules.d` 里至少一个 `enabled: true`：服务 active 但一个模块都没开，
  等于装了个不采数据的进程。

### node-exporter.sh（v4）

- 去掉脚本内 `install_docker()`（下载 Docker 二进制并注册 docker.service）以及
  `docker-install` / `docker-install-all` 动作 —— 平台不再走容器安装，留着只会误导。
- 补 `status` / `probe` / `plan` 三个只读动作（v3 只有 `plan`），控制台「检测版本」不再
  依赖 `systemctl` 退出码。
- 安装后打 `/metrics` 校验 `node_cpu_seconds_total`，不再只看进程是否在跑。
- `check_required_commands()` 内 `for cmd in tar` 必须声明 `local`（bash 动态作用域会改写
  `main()` 的 `cmd`，导致 install 直接落进 `*)` 打印 Usage 退出）。

### zabbix-agent.sh（v4，插件中心版）

- 移除 `install-docker`、`zabbix_image()` 与整套容器分支。
- 自检三条都要过：服务 active + 10050 在 listen + `zabbix_agent2 -c <conf> -t agent.ping` 返回 1。
- 配置保留策略：已有 `/etc/zabbix/zabbix_agent2.conf` 不覆盖（重装/升级不丢平台下发配置），
  卸载时改名 `.removed.<时间戳>` 便于回滚。
