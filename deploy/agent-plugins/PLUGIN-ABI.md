# 插件安装脚本统一规范（v4 · 纯二进制）

> 适用于：`zabbix-agent` / `node-exporter` / `filebeat` / `metricbeat` / `otel-collector`。
> 这 5 个脚本必须**同一套骨架、同一套输出、同一套动作名**，管控平台与 opsant 只按本文件
> 解析，不再对每个插件写特例。

## 1 两个决定性约定

1. **只支持二进制部署，不做容器化。** 脚本里不再出现任何 `docker` 调用，
   也不在目标机上安装 Docker。平台侧不会给"容器安装"这个选项。
2. **安装后必须自检，并且用统一格式回传结果。** 成败判据是 `OPSANY_RESULT` 一行，
   不是 `systemctl is-active` 的退出码，也不是各脚本自己的成功文案。

改这条策略的原因写在 §7，都是实测数据，不是推断。

## 2 为什么不能再各写各的

历史上每个脚本的入参顺序、动作名、成功判据都不一样：

| 脚本 | 动作 | 成功判据 | arch 取值 |
|---|---|---|---|
| filebeat | `install` | `Filebeat Install Succeed` | `x86_64` |
| node-exporter | `install` / `install-all` / `docker-install` | `OPSANY_RESULT=success` | 内部 `amd64` |
| zabbix-agent | `install` | `OPSANY_RESULT=success` | `x86_64` |
| otel-collector | `install`（历史上会自动选 docker） | `OTel Collector Install Succeed` | `amd64` |

后果是：同一份"安装插件"逻辑，平台要为每个插件写一套判据；某个插件改了文案，
平台就判失败。统一之后 ABI 只有一套。

## 3 动作（子命令）

| 动作 | 参数 | 语义 |
|---|---|---|
| `install` | `<base_url> <version> <pkg_file>` | 二进制安装。`pkg_file` 为 `-`/空时按 arch 推导默认包名 |
| `remove` | 无 | 卸载，**保留配置目录**（配置是平台资产，重装复用） |
| `status` | 无 | 只读，输出 `key=value` 明细，不改变任何状态 |
| `probe` | 无 | 只做版本探测，供控制台「检测版本」登记 |
| `plan` | 同 `install` | 只解析不执行，打印最终的 arch / 路径 / 命令 |

无条件附加动作（按插件能力，不属于通用 ABI）：`otel-collector test`（投一条自检 span）、
`node-exporter install-all`（连带 cAdvisor）。

> ⚠️ proxy 侧 `PluginComponent._install_command` 只会拼 `install`，其它动作名等于不可达。

## 4 架构探测

```bash
uname -m        ->  ARCH
x86_64 | amd64  ->  amd64
aarch64 | arm64 ->  arm64
armv7l | armv6l ->  armv7      （node-exporter / filebeat 有 32 位包，其余直接报不支持）
```

包名一律用 `amd64` / `arm64`（Elastic、Prometheus、OTel 官方约定），**不要**混用 `x86_64`。
脚本内部如需 `x86_64` 形态（Elastic 的 tar 包名就是），在拼 URL 时单独转换（`pkg_arch()`），
不要污染 `ARCH`。

## 5 输出契约（管控平台 / opsant 只认这一段）

无论怎么结束，**最后两行必须存在**：

```
OPSANY_RESULT=success action=install plugin=metricbeat version=8.12.0 mode=binary arch=amd64 check=ok
OPSANY_DETAIL=mode=binary arch=amd64 service=active modules=1 config=/etc/metricbeat/metricbeat.yml
```

失败时：

```
OPSANY_RESULT=failed action=install plugin=metricbeat version=8.12.0 mode=binary arch=amd64 check=fail rc=7
OPSANY_ERROR=安装未通过自检（metricbeat 未能正常采集，见上面日志）
```

字段约定：

| 字段 | 取值 | 说明 |
|---|---|---|
| `OPSANY_RESULT` | `success` \| `failed` | **唯一**成败判据，必须排在行首 |
| `action` | `install`/`remove`/`status`/`probe`/`plan` | 本次动作 |
| `plugin` | 包代码 | 与 `package_code` 一致 |
| `version` | 版本号 | 未安装时为空 |
| `mode` | `binary` \| `none` | 实际形态；v4 起不存在 `docker` |
| `arch` | `amd64`\|`arm64`\|`armv7`\|`unknown` | 探测结果 |
| `check` | `ok`\|`fail`\|`skip` | 安装后自检结果；`status`/`probe`/`plan` 为 `skip` |
| `rc` | 整数 | 仅失败时出现，脚本退出码 |

`OPSANY_DETAIL` 是给人看的明细，键值不固定，控制台原样展示即可。

**兼容旧判据**：保留各脚本原有的成功文案（`Metricbeat Install Succeed`、
`Filebeat Install Succeed`、`Zabbix Agent Install Succeed`、`OTel Collector Install Succeed`），
因为 proxy 的 `PLUGIN_SPECS[*].install_marker` 还在按老文案匹配。两行都打不影响解析。

## 6 安装后自检（必须做，不能只看 service 是否 active）

| 插件 | 自检项 | 判定 |
|---|---|---|
| filebeat | `filebeat test config` + 服务 active | 两条都过才 `check=ok` |
| metricbeat | `metricbeat test config` + 服务 active + `modules.d` 至少一个 `enabled: true` | 同上 |
| node-exporter | `curl 127.0.0.1:9101/metrics` 含 `node_cpu_seconds_total` | 返回码与内容都要过 |
| zabbix-agent | 服务 active + 10050 在 listen + `zabbix_agent2 -t agent.ping` 返回 1 | 三条都要过 |
| otel-collector | `curl 127.0.0.1:<health_port>/` 返回 200 | 同上 |

「服务 active 但采集器没起来」是最常见的假成功：`metricbeat` 配置语法错时，systemd 可能
先返回 active 再 flap；`node-exporter` 端口被占时进程活着但 `/metrics` 404。所以每个插件
都必须打一次真实数据面。

`plan` 动作（`PLUGIN_DRY_RUN=1` 亦可）不做任何改动，只打印 `arch` / 程序路径 / 配置路径 /
数据路径 / 将要执行的命令，然后 `OPSANY_RESULT=success action=plan`。用于：

- 上线前在目标机预检（不需要 root）
- 用户报「装不上」时先看计划对不对

## 7 为什么放弃容器化（实测记录，勿重复踩）

2026-11-11 在 Docker 29.9.3 上把 5 个插件全部容器化跑过一遍，结论是**技术上能采，但工程上不该采**：

| 插件 | 容器形态实测结果 |
|---|---|
| filebeat | 能读宿主日志（挂 `/var/log` 后 5 行测试日志采到 5 条），但还要额外挂 `/var/lib/docker/containers`、`/var/log/pods`，且必须开 `prospector.scanner.symlinks` |
| metricbeat | 能采全量主机指标（30s 21 条事件），但必须 `--system.hostfs=/hostfs` + 挂 `/proc`、`/sys/fs/cgroup`、`/`，少一个就变成采容器自己 |
| node-exporter | 能采全量（2387 行、49 个文件系统），但 `--path.rootfs=/host` + `-v /:/host:ro` 不能写 `rslave`，否则 Docker Desktop 直接起不来 |
| otel-collector | 能采（hostmetrics 302 个数据点），但 `root_path: /hostfs` 与挂载必须严格配对 |
| zabbix-agent | **不能**：`vfs.fs.discovery` 列的是容器自己的挂载表（`/` 是 overlay、`/etc/hosts`、`/proc`…），挂宿主根后涨到 297 条仍不是"宿主磁盘" |

放弃的四个理由：

1. **同一个插件两种形态 → 监控面板不可信。** zabbix-agent 磁盘容量类指标容器化后是错的，
   而用户看不出区别，会直接拿错误容量做告警阈值。
2. **权限/挂载语义要逐台排查。** Beats 拒绝加载组/其他人可写的配置（
   `config file ... can only be writable by the owner`，容器会无限重启且日志只有这一行）；
   `-v /:/host:ro,rslave` 在不同宿主上行为不同；`--net host` 与 `-p` 互斥。
   这些都是"能起来但不对"的坑，装机量一大就没法收。
3. **采集器本来就要读宿主全局信息。** 容器化的唯一好处是环境隔离，而采集类插件恰恰
   需要打破隔离，等于自找麻烦。
4. **二进制静态包已经零依赖。** zabbix-agent2 用 musl 静态包跨发行版通用；
   node-exporter / filebeat / metricbeat / otel-collector 官方都是单文件二进制。
   装一个二进制比拉镜像更快更稳，离线环境也不用传镜像 tar。

所以脚本里**不留任何 docker 分支**，平台也不给 Docker 选项 —— 留一条永远走不通的路，
下次还会有人去点它。

> **补充（2026-11-24）**：上面结论只针对**采集插件**（filebeat / metricbeat / node-exporter /
> otel-collector / zabbix-agent），不要把它们跑在容器里。插件中心里的 `docker` 包是另一件事：
> 它在主机上安装 Docker **引擎**（用户自己要跑容器业务），安装脚本是 `docker/docker.sh`，
> 属于可选能力。装了 Docker 不会让任何采集插件改走容器形态。

## 8 新增插件怎么办

复制任一现有脚本改 4 处即可：

1. `PLUGIN` / `SERVICE` / 目录常量
2. `pkg_url()` 里的包名规则
3. `self_check()` 里的数据面探测命令（**必须打真实数据面**）
4. `main()` 里的动作分派（保持 §3 的动作名不变）

骨架部分（`finish` / `die` / `detect_arch` / `pkg_arch` / `have_systemd` / `service_state` /
`download_pkg` / `write_unit` / `service_action` / `service_enable`）直接复用，不要重写。
