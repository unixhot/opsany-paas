# OpsAny OS Lab —— 单机模拟多发行版纳管测试环境

在一台 Linux 测试机上，用 Docker Compose 模拟 19 种 Linux 发行版，供 OpsAny 做资源纳管、Agent 安装/注册、服务自启与采集链路的兼容性测试。

**每台主机都是完整用户空间 + systemd 作为 PID 1**，可以真正执行 `systemctl start / restart / enable`；同时开放 22 / 8888 / 9100 / 10050 四个端口，并且端口上有真实协议在监听（不是空映射）。

> 所有测试容器的用户名：`root`，密码：`Opsany@2026`（见 `.env`）。**仅供测试环境，请勿用于生产。**

---

## 一、与本目录既有方案的关系

本目录原有一套按发行版分目录的 `Dockerfile` + `opsany-test.sh`（ubuntu-16.04 ~ 24.04、rockylinux、almalinux 共 9 种），本方案是对它的扩展，**两套可以并存，旧文件均未改动**。

| 对比项 | 旧方案（各版本 Dockerfile） | 本方案（opsany-os-lab） |
|---|---|---|
| 启动方式 | `docker run` 逐个启动 | `docker compose` 统一编排 |
| systemd | 无，`sshd -D` 前台运行 | 有，`/sbin/init` 作为 PID 1 |
| 端口 | 仅 22 | 22 / 8888 / 9100 / 10050 四端口 |
| 发行版数量 | 9 | 19 |
| 主机唯一身份 | 同镜像 machine-id 相同，易被 CMDB 合并 | 每台重置 machine-id 与 SSH host key |
| 服务自启验证 | 不支持 | `opsany-probe.service` + `service-test` 可验证 |
| 静态 IP | 依赖 docker0 动态分配 | 自定义 bridge 固定 IP，可直接纳管 |

---

## 二、环境要求

| 项目 | 要求 |
|---|---|
| 宿主机 | **Linux**（macOS Docker Desktop 不支持 privileged systemd 容器） |
| Docker | 20.10+ 与 Docker Compose v2（`docker compose`） |
| cgroup | v2 或 v1 均可，`lab.sh` 自动判断并加载 override |
| 内存 | 建议 ≥ 4 GB 可用（19 台实测共耗约 730 MB，约 52 MB/台） |
| 磁盘 | 建议 ≥ 6 GB 可用（19 个基础镜像 + 装包缓存） |
| 网络 | 国内云主机通常无法访问 Docker Hub，需先跑 `pull-mirror.sh` |

---

## 三、快速开始

```bash
cd install/test/opsany-os-lab
cp .env.example .env        # 可选：按需修改密码 / 网段 / 时区

./pull-mirror.sh             # 国内源预拉全部 19 个镜像并 tag 回原名
./lab.sh up                  # 启动全部（首次装包约 1~6 分钟，视发行版源速度）
./lab.sh verify              # 发行版识别 / 4 端口 / machine-id 唯一性
./lab.sh systemd             # PID1=systemd、探针服务 active + enabled
./lab.sh service-test        # 逐台 systemctl restart 探针，验证服务可重启
LAB_DIRECT_IP=1 ./lab.sh hosts   # 输出可直接贴进 OpsAny 的纳管清单
```

只起部分主机：`./lab.sh up rocky9 ubuntu2204 debian12`。

> **不要在生产/已占用端口的机器上直接全量启动**，先对照第五节端口表检查冲突。
> `lab.sh pull` 走的是 `docker compose pull`（直连 Docker Hub），国内网络请用 `./pull-mirror.sh` 代替。

---

## 四、为什么要 `pull-mirror.sh`

Docker Hub（`registry-1.docker.io`）在国内云主机上常完全不通。该脚本通过 `docker.m.daocloud.io` 拉取镜像后 `docker tag` 回 compose 里的原始名字，**主配置、lab.sh、docker daemon 都不用改，也不需要重启 docker**（重启会中断宿主机上正在运行的 OpsAny 平台容器）。

前缀规则：

| compose 里的镜像 | 实际拉取地址 |
|---|---|
| `centos:7`、`ubuntu:22.04` | `docker.m.daocloud.io/library/<镜像>` |
| `openeuler/openeuler:...`、`opensuse/leap:15.6` | `docker.m.daocloud.io/<命名空间>/<镜像>` |
| `openanolis/anolisos:8` / `:23` | `registry.openanolis.cn/openanolis/anolisos:...`（龙蜥官方仓库，daocloud 无此命名空间） |
| `quay.io/centos/centos:stream9` | 直连 quay.io |
| `container-registry.oracle.com/os/oraclelinux:9-slim` | 直连 Oracle 仓库 |

换备用源：`LAB_MIRROR=hub.rat.dev ./pull-mirror.sh`；只拉指定镜像：`./pull-mirror.sh centos:7 rockylinux:9`。

---

## 五、19 台主机清单与端口对照

宿主机端口规则：`seq = 11..30`（与容器 IP 末段一致），分别为 `2200+seq` / `8800+seq` / `9100+seq` / `10000+seq`。

| 服务名 | 基础镜像 | 容器 IP | SSH 22 | OpsMini 8888 | Node 9100 | Zabbix 10050 |
|---|---|---|---|---|---|---|
| centos7 | centos:7 | 172.28.50.11 | 2211 | 8811 | 9111 | 10011 |
| centos-stream9 | quay.io/centos/centos:stream9 | 172.28.50.12 | 2212 | 8812 | 9112 | 10012 |
| rocky8 | rockylinux:8 | 172.28.50.13 | 2213 | 8813 | 9113 | 10013 |
| rocky9 | rockylinux:9 | 172.28.50.14 | 2214 | 8814 | 9114 | 10014 |
| alma9 | almalinux:9 | 172.28.50.15 | 2215 | 8815 | 9115 | 10015 |
| oracle9 | oraclelinux:9-slim | 172.28.50.16 | 2216 | 8816 | **9131** | 10016 |
| amzn2023 | amazonlinux:2023 | 172.28.50.17 | 2217 | 8817 | 9117 | 10017 |
| fedora41 | fedora:41 | 172.28.50.18 | 2218 | 8818 | 9118 | 10018 |
| ubuntu2004 | ubuntu:20.04 | 172.28.50.19 | 2219 | 8819 | 9119 | 10019 |
| ubuntu2204 | ubuntu:22.04 | 172.28.50.20 | 2220 | 8820 | 9120 | 10020 |
| ubuntu2404 | ubuntu:24.04 | 172.28.50.21 | 2221 | 8821 | 9121 | 10021 |
| debian12 | debian:12 | 172.28.50.22 | 2222 | 8822 | 9122 | 10022 |
| opensuse15 | opensuse/leap:15.6 | 172.28.50.23 | 2223 | 8823 | 9123 | 10023 |
| openeuler22 | openeuler/openeuler:22.03-lts-sp4 | 172.28.50.24 | 2224 | 8824 | 9124 | 10024 |
| anolis8 | openanolis/anolisos:8 | 172.28.50.25 | 2225 | 8825 | 9125 | 10025 |
| alma8 | almalinux:8 | 172.28.50.26 | 2226 | 8826 | 9126 | 10026 |
| anolis23 | openanolis/anolisos:23 | 172.28.50.27 | 2227 | 8827 | 9127 | 10027 |
| openeuler24 | openeuler/openeuler:24.03-lts-sp4 | 172.28.50.28 | 2228 | 8828 | 9128 | 10028 |
| debian11 | debian:11 | 172.28.50.30 | 2230 | 8830 | 9130 | 10030 |

**两处编号特例（刻意保留，避免已有纳管清单整体重排）：**

- `172.28.50.29` / `2229 / 8829 / 9129 / 10029` **空缺**：原 Huawei Cloud EulerOS 2.0（HCE）已移除。HCE 2.0 基于 openEuler 22.03 构建且无官方公共容器镜像，保留 openEuler 22.03 即可。
- `oracle9` 的 9100 映射为 **9131**：宿主机 `9116` 已被 `opsany-base-snmp-exporter` 占用。

---

## 六、纳管到 OpsAny

推荐 **直连容器 IP 模式**（Linux 宿主机）：

```bash
LAB_DIRECT_IP=1 ./lab.sh hosts
```

每个主机使用 `容器IP : {22, 8888, 9100, 10050}` 原生端口，账号 `root` / 密码 `Opsany@2026`。

> **重要**：默认端口映射模式下 19 台都表现为同一个宿主机 IP，若 OpsAny 以 IP 作为资产主键，会被判重合并成 1 台。请务必用 `LAB_DIRECT_IP=1`，或在 hosts 输出中直接填容器 IP。

---

## 七、命令速查

| 命令 | 作用 |
|---|---|
| `./pull-mirror.sh` | 国内源预拉全部镜像并 tag 回原名 |
| `./lab.sh up [名称...]` | 启动全部或指定发行版 |
| `./lab.sh down` / `clean` | 停止移除 / 连卷一起清理 |
| `./lab.sh status` | 查看容器状态 |
| `./lab.sh verify` | 发行版识别、4 端口、machine-id 唯一性 |
| `./lab.sh systemd` | 逐台验证 PID1=systemd、探针 active + enabled |
| `./lab.sh service-test [名称...]` | 逐台 `systemctl restart` 探针，靠 counter 递增判定成功 |
| `./lab.sh ports` | 输出完整四端口对照表 |
| `./lab.sh hosts` | 输出纳管清单 |
| `./lab.sh ssh <名称>` | SSH 进入某台 |
| `./lab.sh exec <名称> <命令>` | 在容器内执行命令 |
| `./lab.sh fix-ssh <名称>` | 手动重启 sshd |
| `./lab.sh reset <名称>` | 清除初始化哨兵并重启（会重置 machine-id） |
| `./lab.sh logs <名称>` | 跟踪容器日志 |

---

## 八、目录结构

```
install/test/opsany-os-lab/
├── README.md                        # 本文档
├── .env.example                     # 配置模板（复制为 .env 后按需修改）
├── docker-compose.yml               # 19 台主机定义、静态 IP、四端口映射
├── docker-compose.cgroupv1.yml      # cgroup v1 老宿主机 override（自动加载）
├── lab.sh                           # 管理 / 验证脚本
├── pull-mirror.sh                   # 国内镜像源预拉脚本
└── init/
    ├── entrypoint.sh                # 通用初始化：装包、换源、重置主机身份、启用服务
    ├── opsany-probe.service         # systemd 探针服务（验证 start/restart）
    ├── opsany-lab-ports.service     # 四端口占位服务的 unit
    └── ports-probe.py               # 8888/9100/10050 协议占位服务
```

> `opsany-lab-sshd.service`（22 端口开机兜底）由 `entrypoint.sh` 在容器内动态生成并 enable，不作为独立文件入库。

---

## 九、实现要点

1. **systemd 真正可用**：`privileged + /sbin/init` 作为 PID 1，配合 `stop_signal: SIGRTMIN+3`、`tmpfs /run`、放开 seccomp/apparmor。基础镜像大多不含 systemd，由 `entrypoint.sh` 先装包再 `exec /sbin/init`。
2. **不要手动 bind 挂载 `/sys/fs/cgroup`（cgroup v2）**：Docker 已为容器创建私有 cgroup2 层级（`rw,nsdelegate`），手动挂载会覆盖它，导致 systemd 无法创建 `/init.scope`、PID 1 退出 255 并无限重启。cgroup v1 宿主机的挂载只放在 `docker-compose.cgroupv1.yml` 里。
3. **初始化哨兵**：`/etc/opsany-lab.initialized` 存在则跳过装包，`docker restart` 不会重复初始化、不会重置 machine-id（OpsAny 不会误判为新主机）。仅当 systemd、sshd 等关键组件都就绪才写哨兵，否则退出让容器重启重试，避免"装包失败被固化成死循环"。
4. **主机唯一身份**：每台重置 `/etc/machine-id` 与 SSH host key，避免 19 台同镜像的资产被 CMDB 合并。
5. **四端口真有服务**：`ports-probe.py` 让 8888 返回主机身份 JSON、9100 返回 Prometheus `/metrics`（含 `node_os_info`）、10050 实现 ZBXD 协议（支持 `agent.ping` 等）。**装真实 Agent 前需先释放端口**（见第十一节）。
6. **systemd 可验证**：`opsany-probe.service` 开机自启并写 counter；`./lab.sh service-test` 逐台 `systemctl restart` 后检查 counter 递增，证明服务管理链路真的通。

---

## 十、实机验证结论（2026-12-10）

验证环境：一台运行 **OpsAny CE 2.4.0** 的宿主机（Ubuntu 26.04 / 内核 7.0 / Docker 29 / cgroup v2 / 无 swap），机上同时运行 29 个 `opsany-*` 平台容器。

| 项目 | 结果 |
|---|---|
| 容器启动 | 19/19 台 Up，按 3/3/3/3/2 分 5 批拉起，逐批设置 1500 MB 内存闸门 |
| 全绿主机 | **18/19**（4/4 端口、systemd PASS、`systemctl restart` 探针 counter 递增、machine-id 全唯一） |
| 端到端协议 | 8888 返回真实 `os-release` JSON；9100 返回带 hostname 的 `node_os_info`；10050 ZBXD 回 `agent.ping=1`；22 为各发行版不同版本的 OpenSSH banner |
| SSH 纳管 | `root / Opsany@2026` 密码登录实测 PASS（取得 hostname 与 PRETTY_NAME） |
| 资源 | 19 台容器约 +730 MB 内存（≈52 MB/台），结束时 MemAvailable 约 4.1 GB、磁盘可用 5.2 GB；全程无 OOM、无 swap 压力、0 个 Restarting |
| 平台安全 | **全程未重启 docker daemon、未改动任何 OpsAny 平台容器**，29 个平台容器始终健康 |

**唯一 FAIL：CentOS 7** —— systemd 219 早于 cgroup v2 支持，在该宿主机上 D-Bus 不通、`freezing`，试过 tmpfs cgroup（含 `rw,mode=755`）仍无法启动。这是内核/版本硬限制，配置保留，在 cgroup v1 宿主机或 VM 上可用。

---

## 十一、实机踩坑与已固化修复

以下问题均在真实环境复现后修复并固化到脚本中，换一台机器直接跑即可：

| # | 问题 | 修复 |
|---|---|---|
| 1 | cgroup v2 上 bind 挂 `/sys/fs/cgroup` 覆盖 Docker 私有层级，systemd 报 `Failed to create /init.scope`、PID 1 退出 255 | 主 compose 移除该挂载，v1 挂载只在 override 中补 |
| 2 | Ubuntu/Debian 只装 `systemd` 没有 `/sbin/init`（exec 报 127） | 核心包补 `systemd-sysv` |
| 3 | `vault.centos.org` 国内返回 403，CentOS 7 yum 全失败 | 换 `mirrors.aliyun.com/centos-vault/7.9.2009` |
| 4 | 装包失败也写哨兵 → 重启跳过装包 → 死循环 | 缺关键组件不写哨兵并 `exit 1`，让重启重试 |
| 5 | openSUSE 15.6 自带 Python 3.6，无 `ThreadingHTTPServer` → 探针反复重启 | 加 `ThreadingMixIn + HTTPServer` 兼容分支 |
| 6 | daocloud 无 `openanolis` 命名空间，Anolis 拉取失败 | `pull-mirror.sh` 改走官方 `registry.openanolis.cn` |
| 7 | Oracle Linux 9-slim 只有 `microdnf`，repo 含 OCI 内部变量拼出无效 URL | 固化 `yum.oracle.com`，PM 选择加 microdnf 分支 |
| 8 | Fedora 41 metalink 选到国外镜像超时 | 禁用 metalink，写阿里云 `fedora-lab.repo` |
| 9 | Debian 11 EOL：security 包 404 + `libsystemd0` 版本冲突 | 阿里云 main + `archive.debian.org` security + 关闭 Release 过期检查（装包约 6 分钟，是慢不是卡死） |
| 10 | OL9 的 `sshd-keygen.target` 依赖导致 22 不自启 | 新增 `opsany-lab-sshd.service` oneshot 兜底，全主机生效 |
| 11 | 多台 systemd 容器耗尽 `fs.inotify.max_user_instances`（141 > 128），D-Bus 起不来 | `sysctl -w fs.inotify.max_user_instances=1024`（**运行时调整，宿主机重启后失效**；需持久化请写入 `/etc/sysctl.conf`） |
| 12 | 宿主机 `9116` 被 `opsany-base-snmp-exporter` 占用 | `oracle9` 的 9100 映射改为 9131 |
| 13 | Docker Hub 完全不通 | 预拉后 tag 回原名，不重启 docker daemon |

---

## 十二、注意事项

1. **装真实 Agent 前先释放端口**：`docker exec lab-<名称> systemctl disable --now opsany-lab-ports`，或在 `.env` 设 `LAB_PORT_PROBE=0`。否则 8888 / 9100 / 10050 会被占位服务占用，真实 OpsMini / node_exporter / zabbix-agent 无法绑定。
2. **inotify 上限是运行时调整**，宿主机重启后需重新执行或写入 `/etc/sysctl.conf` 持久化。
3. **容器共享宿主机内核**：`uname -r`、`/proc/cpuinfo`、`/proc/meminfo`、DMI `product_uuid` 在 19 台上完全相同。涉及内核版本判断、内核模块、SELinux 内核态的测试，需另配 1~2 台 VM。
4. **测试密码勿用于生产**；`.env` 与部署用 SSH 私钥不纳入版本库（见仓库 `.gitignore`）。
5. **清理**：`./lab.sh down` 移除容器与网络，`./lab.sh clean` 连卷一起清理（镜像保留，可随时重新拉起）。
6. `docker-compose.cgroupv1.yml` 由 `lab.sh` 自动判断加载，无需手动指定。
