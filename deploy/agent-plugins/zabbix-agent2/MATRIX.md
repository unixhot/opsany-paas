# Zabbix Agent 2 支持矩阵（静态包路线）

> 目标：**一个 arch 一个 tar.gz，覆盖下面全部发行版**，不区分包格式、不依赖目标机源。
> 依据：Zabbix 8.0 官方 download 页的 11 个发行版 + 国内 3 个 RHEL 系发行版。

## 0 官方归档核实结论（2026-11-08 实测）

别再假设「官方有 agent2 的静态归档」，实测结果：

| 官方产物 | 是否存在 | 说明 |
|---|---|---|
| `zabbix_agent-8.0.0-linux-3.0-amd64-static.tar.gz` | ✅ 存在（2.2MB） | **经典 agent**，包内只有 `sbin/zabbix_agentd`，没有 agent2 |
| `zabbix_agent-8.0.0-linux-3.0-i386-static.tar.gz` | ✅ 存在 | 同上，32 位 |
| `zabbix_agent-8.0.0-*-arm64-*` | ❌ 不存在 | Linux 侧官方不发 arm64 归档 |
| `zabbix_agent2-8.0.0-linux-*-static.tar.gz` | ❌ 全部 404 | 8.0.0 的 `zabbix_agent2-*` 归档**只有 Windows**（msi/zip） |

官方对 Linux 的 agent2 只提供 **deb / rpm**（按发行版、按版本，走 repo.zabbix.com 或离线包）。
所以「agent2 + 一个包通吃 + arm64」这三件事要同时成立，只能自己编静态包。

构建方式（`build.sh`）：

| 目标 arch | 构建方式 | 说明 |
|---|---|---|
| amd64 | **原生编译**（x86_64 构建机上直接 make） | 最快 |
| arm64 | **musl 交叉编译**（musl.cc 的 `aarch64-linux-musl` 工具链） | 构建机不需要 qemu；速度接近原生 |

## 0.1 交付形态定稿（2026-11-24）

结论：**统一走 agent2 自建静态包**，按「操作系统 × 架构」各一个包，和 filebeat 一致。

| OS | arch | 交付文件 | 来源 |
|---|---|---|---|
| Linux | amd64 | `zabbix-agent2-<ver>-linux-amd64.tar.gz` | `build.sh` 原生编译 |
| Linux | arm64 | `zabbix-agent2-<ver>-linux-arm64.tar.gz` | `build.sh` musl 交叉编译 |
| Windows | amd64 | `zabbix_agent2-<ver>-windows-amd64-openssl.msi` | 官方 |

为什么不是经典 agent1（2026-11-24 实测 `cdn.zabbix.com` 7.0.25）：

- `zabbix_agent-7.0.25-linux-3.0-amd64-static.tar.gz` → 200（有）
- `zabbix_agent-7.0.25-linux-3.0-arm64-static.tar.gz` → **404（没有）**
- `zabbix_agent2-7.0.25-linux-arm64-static.tar.gz` → 404（官方确实不发，需自建）
- `zabbix_agent-7.0.25-windows-arm64-openssl.zip` → **404（Windows 侧两代都只有 amd64）**

也就是说：agent1 虽然 amd64 有官方静态包，但 **arm64 完全缺失**，做不到「一包/arch」；
agent2 自己编静态包反而能同时覆盖 amd64/arm64，且是唯一可行路径。
Windows arm64 两代都没有官方产物，与 filebeat 一致（filebeat Windows 也只有 amd64）。

历史遗留的 agent1 `.rpm` 版本（6.0.35 / 7.0.5）**不再新增、也不再修改**，
`saas/init_agent_packages.py` 的 `V4_UNSUPPORTED_PKG_TYPES` 会跳过它们的登记。

## 1 官方支持的 11 个发行版（Zabbix 8.0）

| # | 发行版 | 8.0 支持版本 | 包格式 | 静态包可用 |
|---|---|---|---|---|
| 1 | AlmaLinux | 8 / 9 / 10 | rpm | ✅ |
| 2 | Amazon Linux | 2 / 2023 | rpm | ✅ |
| 3 | CentOS | 8 / 9 / 10（Stream） | rpm | ✅ |
| 4 | Debian | 10 buster / 11 bullseye / 12 bookworm / 13 trixie | deb | ✅ |
| 5 | OpenSUSE Leap | 15.x | rpm | ✅ |
| 6 | Oracle Linux | 8 / 9 / 10 | rpm | ✅ |
| 7 | Raspberry Pi OS | 10 / 11 / 12 / 13 | deb | ⚠️ armhf 需 armv7 构建 |
| 8 | RHEL | 7 / 8 / 9 / 10 | rpm | ✅（7 也 OK，静态不受 glibc 2.17 限制） |
| 9 | Rocky Linux | 8 / 9 / 10 | rpm | ✅ |
| 10 | SLES | 12 / 15 / 16 | rpm | ✅ |
| 11 | Ubuntu | 16.04 / 18.04 / 20.04 / 22.04 / 24.04 / 26.04 | deb | ✅ |

## 2 额外要求支持（Zabbix 官方不单独出包）

| # | 发行版 | 建议支持版本 | 实际做法 |
|---|---|---|---|
| 12 | Anolis OS（龙蜥） | 8 / 23 | 直接用静态包（RHEL 系，systemd）；arm64 用 arm64 包 |
| 13 | openEuler | 20.03 / 22.03 / 24.03 | 同上 |
| 14 | Huawei Cloud EulerOS | 2.0 / 2.9 | 同上 |

这三个 Zabbix 不发 rpm，但都是 glibc + systemd，静态 musl 二进制直接可跑，**不需要单独构建**。

## 3 构建矩阵（实际要打的包）

| arch | GOARCH | 适用 | 说明 |
|---|---|---|---|
| x86_64 | amd64 | 绝大多数 x86 服务器 | 主力 |
| aarch64 | arm64 | 鲲鹏 / 飞腾 / 倚天 / Graviton / Ampere | 主力 |
| armv7l | arm (GOARM=7) | 树莓派 3/4 32 位 | 可选，按需构建 |
| i686 | 386 | 老 32 位 | 可选，按需构建 |

**包数量 = 版本数 × arch 数**。8.0.0 做 amd64+arm64 就是 2 个文件，覆盖上面 14 个发行版的全部版本。

## 4 静态包为什么能省掉依赖逻辑

| 问题 | deb/rpm 路线 | 静态包路线 |
|---|---|---|
| 缺 libmodbus5 / libpcre2 / libssl | 需 `apt-get install -f` 或 `dnf install` | 不存在，二进制已内置 |
| dpkg postinst 启动失败导致包半装 | 会出现 | 不适用（我们自己装 unit） |
| needrestart 在非 TTY 卡死 | 会出现 | 不适用 |
| 发行版源里版本偏老 | 需要版本窗口判定 | 版本由平台锁定 |
| 完全离线环境 | 需随包带依赖矩阵 | 天然满足 |

结论：**主体包单一来源（平台静态包）+ 零依赖**，之前设计的「在线补依赖 / 依赖探测 / 半装清理」全部不需要了。

## 5 安装脚本要做的事（只剩 4 步）

1. 选包：`uname -m` → amd64 / arm64（armv7l → arm）
2. 下载：`<proxy>/uploads/agent/zabbix-agent2/<version>/zabbix-agent2-<version>-linux-<arch>.tar.gz`
3. 落盘：二进制 → `/usr/sbin/zabbix_agent2`；配置 → `/etc/zabbix/zabbix_agent2.conf`（已存在则备份）；unit → `/etc/systemd/system/zabbix-agent2.service`
4. 启动：`systemctl daemon-reload && enable --now zabbix-agent2`，然后校验 `systemctl is-active` + 10050 监听 + `zabbix_agent2 -V`

## 6 已知边界

- **TLS/PSK 不启用**（当前决策）。若以后要加密，需重新构建带 OpenSSL 的版本，且要注意 openssl3 对老系统的 glibc 要求。
- **agent2 插件**（mongodb / postgresql / mssql 等）不含在包内，需要时单独下发并放在 `/usr/lib/zabbix/agent2/plugins/`。
- **Windows**：官方有 agent2 的 msi/zip，走独立的 Windows 安装链路（msiexec），不在本矩阵内。
- **容器**（无 systemd）：静态包可用，但要用 `docker run` 方式启动，不带 unit。
