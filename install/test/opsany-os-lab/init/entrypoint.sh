#!/bin/sh
# ============================================================================
# OpsAny OS Lab - 通用初始化脚本
# 在容器内「首次启动、systemd 接管 PID 1 之前」执行，把发行版 rootfs 变成
# 一台看起来独立的、可被 OpsAny 纳管的主机。
#
# 做的事：
#   1) 处理 EOL / 国内不可达的软件源
#      - CentOS 7 -> mirrors.aliyun.com/centos-vault（vault.centos.org 国内 403）
#      - Oracle Linux 9-slim 只有 microdnf，repo 含 OCI 内部变量 -> 固化 yum.oracle.com
#      - Fedora metalink 在国内会选到超时镜像 -> 切 mirrors.aliyun.com
#   2) 按包管理器补装 openssh-server / systemd / 常用运维工具
#   3) 重置 /etc/machine-id（关键！避免 CMDB 把 16 台合并成 1 台）
#   4) 重置 SSH host key、设置统一 root 密码、放开密码登录
#   5) 确保 systemd 起来后 sshd 会自启
#
# 由 docker-compose.yml 的 command 调用，只做初始化，不负责 exec PID 1。
# ============================================================================
set -u
export DEBIAN_FRONTEND=noninteractive
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

LAB_ROOT_PASS="${LAB_ROOT_PASS:-Opsany@2026}"
LAB_NO_SYSTEMD="${LAB_NO_SYSTEMD:-0}"

[ -r /etc/os-release ] && . /etc/os-release
OS_ID="${ID:-unknown}"
OS_VER="${VERSION_ID:-}"
OS_PRETTY="${PRETTY_NAME:-${ID:-unknown}}"

log() { echo "[lab-init][${OS_ID}${OS_VER:+ ${OS_VER}}] $*"; }
try() { "$@" >/dev/null 2>&1 || log "skip: $*"; }
has() { command -v "$1" >/dev/null 2>&1; }
# 核心包安装：失败必须暴露错误，不能像附加运维工具那样静默吞掉，
# 否则「装包失败 -> 写哨兵 -> 重启跳过装包 -> /sbin/init 不存在」会变成死循环。
install_core() {
  if "$@" >/tmp/lab-install.log 2>&1; then
    log "核心组件 OK: $*"
  else
    log "!! 核心组件安装失败: $*"
    tail -6 /tmp/lab-install.log 2>/dev/null | sed 's/^/      /' || true
  fi
}

# 幂等：docker restart 会重新执行 command，若再次初始化会重置 machine-id / host key，
# OpsAny 会把它当成一台新主机。首次初始化后留哨兵，重启直接交给 systemd。
if [ -f /etc/opsany-lab.initialized ]; then
  log "已初始化，跳过装包与身份重置（保持主机身份稳定）"
  exit 0
fi

# ---------------------------------------------------------------------------
# 1. EOL 发行版源处理
# ---------------------------------------------------------------------------
case "${OS_ID}:${OS_VER}" in
  centos:7*)
    log "CentOS 7 已 EOL，切换 yum 源到 mirrors.aliyun.com/centos-vault/7.9.2009"
    for f in /etc/yum.repos.d/CentOS-*.repo; do
      [ -f "$f" ] || continue
      sed -i \
        -e 's|^mirrorlist=|#mirrorlist=|' \
        -e 's|^#baseurl=|baseurl=|' \
        -e 's|mirror.centos.org/centos/\$releasever|mirrors.aliyun.com/centos-vault/7.9.2009|g' \
        -e 's|vault.centos.org/7.9.2009|mirrors.aliyun.com/centos-vault/7.9.2009|g' \
        "$f" 2>/dev/null || true
    done
    ;;

  debian:11*)
    # Debian 11 (bullseye) 已 EOL：deb.debian.org 与阿里云的 debian-security
    # 索引仍在但 .deb 已 404（下载阶段才失败）。main 走阿里云，security 走
    # 官方归档 archive.debian.org，并关闭 Release 过期检查（实测装包成功）。
    log "Debian 11 已 EOL：切换 apt 源到阿里云 main + archive.debian.org security"
    cat > /etc/apt/sources.list <<'EOF'
deb http://mirrors.aliyun.com/debian bullseye main
deb http://mirrors.aliyun.com/debian bullseye-updates main
deb [check-valid-until=no] http://archive.debian.org/debian-security bullseye-security main
EOF
    mkdir -p /etc/apt/apt.conf.d
    echo 'Acquire::Check-Valid-Until "false";' > /etc/apt/apt.conf.d/99-opsany-lab.conf
    ;;

  ol:*|oraclelinux:*)
    # Oracle Linux 9-slim 镜像：只有 microdnf（无 yum/dnf），且 repo 里写成
    # https://yum$ociregion.$ocidomain/repo/... —— 这俩是 OCI 内部变量，在普通
    # 容器里为空，拼出的 URL 无效。固化成公网 yum.oracle.com（实测 200 可达）。
    log "Oracle Linux slim：固化 yum.oracle.com 源"
    for f in /etc/yum.repos.d/*.repo; do
      [ -f "$f" ] || continue
      sed -i -e 's|yum\$ociregion\.\$ocidomain|yum.oracle.com|g' "$f" 2>/dev/null || true
    done
    ;;

  fedora:*)
    # Fedora 的 metalink 会随机选到境外镜像（实测选到 ftp-stud.hs-esslingen.de，
    # 3 分钟只下 13.5 MiB 后 Curl error 28）。禁用全部 metalink repo，
    # 用阿里云 releases 镜像作为唯一源。
    log "Fedora：切换软件源到 mirrors.aliyun.com（避开境外 metalink）"
    for f in /etc/yum.repos.d/fedora*.repo; do
      [ -f "$f" ] || continue
      sed -i -e 's|^metalink=|#metalink=|' -e 's|^enabled=1|enabled=0|' "$f" 2>/dev/null || true
    done
    cat > /etc/yum.repos.d/fedora-lab.repo <<'FED'
[fedora-lab]
name=Fedora $releasever - $basearch (aliyun lab mirror)
baseurl=https://mirrors.aliyun.com/fedora/releases/$releasever/Everything/$basearch/os/
enabled=1
gpgcheck=0
skip_if_unavailable=False
FED
    ;;
esac

# ---------------------------------------------------------------------------
# 2. 包管理器 -> 安装核心组件（核心必须成功，附加工具失败不影响）
# ---------------------------------------------------------------------------
SSHD_SVC="sshd"
case "$OS_ID" in
  ubuntu|debian|linuxmint)
    SSHD_SVC="ssh"
    try apt-get update
    # systemd-sysv 提供 /sbin/init：Debian/Ubuntu 官方镜像只装 systemd 不会有这个文件，
    # 会导致 command 里 exec /sbin/init 报 "No such file or directory"（实测确认）。
    install_core apt-get install -y --no-install-recommends \
      openssh-server systemd systemd-sysv dbus python3 ca-certificates
    for p in curl procps iproute2 net-tools sudo vim-tiny; do
      try apt-get install -y --no-install-recommends "$p"
    done
    ;;

  centos|rhel|rocky|almalinux|ol|oraclelinux|fedora|amzn|openeuler|anolis|openEuler|Anolis*)
    if has dnf; then PM=dnf; elif has microdnf; then PM=microdnf; else PM=yum; fi
    install_core "$PM" install -y openssh-server systemd dbus python3
    for p in openssh-clients curl procps-ng iproute net-tools sudo vim-minimal; do
      try "$PM" install -y "$p"
    done
    ;;

  opensuse-leap|opensuse|sles)
    try zypper --non-interactive refresh
    install_core zypper --non-interactive install openssh systemd systemd-sysvinit dbus-1 python3
    for p in curl procps iproute2 net-tools sudo vim; do
      try zypper --non-interactive install "$p"
    done
    ;;

  alpine)
    try apk add --no-cache openssh bash curl procps iproute2 net-tools sudo python3
    ;;

  *)
    log "未识别的发行版 ${OS_ID}，假定 sshd/systemd 已存在"
    ;;
esac

# ---------------------------------------------------------------------------
# 3. 独立的主机身份（最关键的一步）
#    同一个镜像启动 N 次，/etc/machine-id 与 SSH host key 会完全一样；
#    OpsAny / 多数 CMDB 与 Agent 用 machine-id 做主机唯一键，不重置就会资产合并。
# ---------------------------------------------------------------------------
log "生成唯一 machine-id / SSH host key"
rm -f /etc/machine-id /var/lib/dbus/machine-id
if has systemd-machine-id-setup; then
  systemd-machine-id-setup >/dev/null 2>&1 || true
fi
if [ ! -s /etc/machine-id ]; then
  MID=$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')
  echo "$MID" > /etc/machine-id
fi
mkdir -p /var/lib/dbus /etc/ssh /run/sshd /var/run/sshd
try ln -sf /etc/machine-id /var/lib/dbus/machine-id

rm -f /etc/ssh/ssh_host_*_key /etc/ssh/ssh_host_*_key.pub
if has ssh-keygen; then
  ssh-keygen -A >/dev/null 2>&1 || true
fi

# ---------------------------------------------------------------------------
# 4. 账号 + sshd 配置
# ---------------------------------------------------------------------------
log "设置 root 密码与 sshd 密码登录"
echo "root:${LAB_ROOT_PASS}" | chpasswd >/dev/null 2>&1 || \
  { printf '%s\n%s\n' "$LAB_ROOT_PASS" "$LAB_ROOT_PASS" | passwd root >/dev/null 2>&1; } || \
  log "root 密码设置失败，请 docker exec 后手工 passwd root"
# Ubuntu/Debian 官方镜像里 root 默认锁定（/etc/shadow 以 ! 开头）
sed -i 's/^root:!/root:/' /etc/shadow 2>/dev/null || true
# RHEL 系（Rocky/Alma/openEuler）镜像 /etc/shadow 默认 000，sshd 的 PAM 读取 shadow 会认证失败，这里统一修正
chmod 640 /etc/shadow 2>/dev/null || true
chgrp shadow /etc/shadow 2>/dev/null || true

mkdir -p /etc/ssh/sshd_config.d
cat > /etc/ssh/sshd_config.d/99-opsany-lab.conf <<'EOF'
# opsany-lab: 测试环境，允许 root + 密码登录
PermitRootLogin yes
PasswordAuthentication yes
PubkeyAuthentication yes
UsePAM yes
PermitEmptyPasswords no
X11Forwarding no
EOF

# 老发行版（CentOS 7 等）主配置没有 Include 指令，drop-in 不生效 -> 直接追加
SSHD_CFG=/etc/ssh/sshd_config
if [ -f "$SSHD_CFG" ] && ! grep -Eq '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config.d/' "$SSHD_CFG"; then
  cat >> "$SSHD_CFG" <<'EOF'

# opsany-lab
PermitRootLogin yes
PasswordAuthentication yes
UsePAM yes
EOF
fi

# ---------------------------------------------------------------------------
# 5. 保证 systemd 接管 PID 1 后 sshd 会自启
#    systemctl enable 在离线状态通常可用；再加一层 symlink 兜底。
# ---------------------------------------------------------------------------
WANT=/etc/systemd/system/multi-user.target.wants
mkdir -p "$WANT"
if has systemctl; then
  systemctl enable "$SSHD_SVC" >/dev/null 2>&1 || true
  systemctl enable opsany-probe >/dev/null 2>&1 || true
  systemctl enable opsany-lab-ports >/dev/null 2>&1 || true
fi
FOUND=$(ls -A "$WANT" 2>/dev/null | grep -E "^(${SSHD_SVC}|ssh|sshd)\.service$" || true)
if [ -z "$FOUND" ]; then
  for base in /usr/lib/systemd/system /lib/systemd/system; do
    for unit in "${SSHD_SVC}.service" ssh.service sshd.service; do
      if [ -f "$base/$unit" ]; then
        ln -sf "$base/$unit" "$WANT/$unit"
        log "兜底启用 $unit"
        break 2
      fi
    done
  done
fi

# 探针服务：直接建 symlink，不依赖离线 systemctl enable 是否成功。
# 这个服务用来证明「systemd 能真正启动/重启服务」，见 lab.sh systemd / service-test
if [ -f /etc/systemd/system/opsany-probe.service ]; then
  ln -sf /etc/systemd/system/opsany-probe.service "$WANT/opsany-probe.service"
  log "opsany-probe.service 已设为开机自启"
fi

# 兜底：实测 Oracle Linux 9-slim 的 sshd.service 依赖 sshd-keygen.target，
# 容器启动早期该 target 未就绪时 sshd 会一直 inactive（22 端口缺失）。
# 在 multi-user.target 达成后再检查一次并按需拉起，保证纳管链路可用。
cat > /etc/systemd/system/opsany-lab-sshd.service <<'EOF'
[Unit]
Description=OS Lab: ensure sshd is running
After=multi-user.target

[Service]
Type=oneshot
ExecStart=/bin/sh -c 'systemctl is-active --quiet sshd || systemctl is-active --quiet ssh || systemctl start sshd || systemctl start ssh || /usr/sbin/sshd'
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
ln -sf /etc/systemd/system/opsany-lab-sshd.service "$WANT/opsany-lab-sshd.service"
log "opsany-lab-sshd.service 已设为开机自启（22 端口兜底）"

# 端口占位服务：让 8888 / 9100 / 10050 真的监听，OpsAny 采集链路才能跑通。
# 装真实 OpsMini / node_exporter / zabbix-agent 前，先 disable --now 本服务释放端口。
if [ "${LAB_PORT_PROBE:-1}" = "1" ] && has python3 \
   && [ -f /etc/systemd/system/opsany-lab-ports.service ]; then
  ln -sf /etc/systemd/system/opsany-lab-ports.service "$WANT/opsany-lab-ports.service"
  log "opsany-lab-ports.service 已启用（8888/9100/10050）"
else
  log "未启用端口占位服务（LAB_PORT_PROBE=0 或缺少 python3）"
fi

# ---------------------------------------------------------------------------
# 6. 就绪校验 + 哨兵
#    关键组件缺失时【绝不】写哨兵：否则一次装包失败会被固化，容器陷入
#    「跳过装包 -> /sbin/init 不存在 -> PID1 退出 -> 重启」的死循环。
#    不写哨兵并以非 0 退出，command 的 && 短路，容器重启后会重新尝试装包。
# ---------------------------------------------------------------------------
INIT_BIN=""
for p in /sbin/init /lib/systemd/systemd /usr/lib/systemd/systemd; do
  [ -x "$p" ] && { INIT_BIN="$p"; break; }
done
if [ "${LAB_NO_SYSTEMD}" != "1" ] && [ -z "$INIT_BIN" ]; then
  log "!! 未找到 systemd 可执行文件（/sbin/init 等），本次不写初始化哨兵"
  log "!! 常见原因：软件源不可达 / Debian 系漏装 systemd-sysv。重启后将重试装包"
  exit 1
fi
if ! has sshd && [ ! -x /usr/sbin/sshd ]; then
  log "!! 未找到 sshd，本次不写初始化哨兵（重启后重试装包）"
  exit 1
fi

: > /etc/opsany-lab.initialized
log "OK  ${OS_PRETTY} | hostname=$(hostname) | machine-id=$(cat /etc/machine-id) | systemd=enabled | init=${INIT_BIN:-none}"
exit 0
