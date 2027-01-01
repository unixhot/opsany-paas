#!/bin/bash
# =============================================================================
# Zabbix Agent 2 安装脚本（Linux，插件中心版本）—— 统一插件规范 v4（纯二进制）
#
# 部署位置：{proxy}/uploads/agent/zabbix-agent/{version}/zabbix-agent.sh
#   ⚠️ 与 uploads/agent/zabbix-agent/zabbix-agent.sh（无版本目录）不是同一个脚本：
#      后者服务于主机「配置监控 → Zabbix」老链路（ABI 是
#      install <zabbix_ip> <hostname> <url> <version>，带 11 个发行版的包矩阵），
#      **不要覆盖**，覆盖会让所有发行版的主机监控安装失效。
#
# ABI（与本目录 PLUGIN-ABI.md 一致）：
#   zabbix-agent.sh install <base_url> <version> <pkg_file>
#   zabbix-agent.sh remove | status | probe | plan
#
# 二进制包：musl 静态包，一个 arch 一个 tar.gz，跨发行版通用（见 build.sh / MATRIX.md）
#   zabbix-agent2-<version>-linux-<amd64|arm64>.tar.gz
#
# 平台策略：**只支持二进制部署，不做容器化**。
#   容器形态下 vfs.fs.* 读的是容器自己的挂载表，磁盘容量/分区/inode 全不准（实测
#   列出来的是 overlay、/etc/hosts、/proc…），采集类插件形态不统一会直接污染监控面板；
#   平台侧统一按二进制装，也不在脚本里装 Docker。
#
# 安装后配置是占位（Server=127.0.0.1），真实 Server/ServerActive/Hostname 由平台
# 「配置下发」（global -> /etc/zabbix/zabbix_agent2.conf）覆盖后重启生效。
# =============================================================================
set -uo pipefail

PLUGIN="zabbix-agent"
LABEL="Zabbix Agent"
SERVICE="zabbix-agent2"
DEFAULT_VERSION="7.0.32"
BASE="/etc/zabbix"
CONF="${BASE}/zabbix_agent2.conf"
CONF_D="${BASE}/zabbix_agent2.conf.d"
LIB_DIR="/var/lib/zabbix"
UNIT="/etc/systemd/system/${SERVICE}.service"
BIN="/usr/sbin/zabbix_agent2"
AGENT_PORT=10050
SHELL_LOG="/var/log/zabbix-agent2.install.log"

ACTION=""
BASE_URL=""
VERSION=""
PKG_FILE=""
ARCH="unknown"
MODE="binary"
CHECK="skip"
DETAIL=""
RC=0

log()  { local line="[$(date '+%Y-%m-%d %H:%M:%S')] ${PLUGIN} : $1"; echo "$line"; { echo "$line" >> "${SHELL_LOG}"; } 2>/dev/null || true; }
warn() { echo "[${PLUGIN}] WARN: $*" >&2; }

finish() {
    local status="$1" msg="${2:-}"
    if [ "$status" = "failed" ] && [ -n "$msg" ]; then
        echo "OPSANY_ERROR=${msg}"
    fi
    local line="OPSANY_RESULT=${status} action=${ACTION:-unknown} plugin=${PLUGIN} version=${VERSION:-} mode=${MODE:-none} arch=${ARCH} check=${CHECK}"
    [ "$status" = "failed" ] && line="${line} rc=${RC:-1}"
    echo "$line"
    [ -n "${DETAIL}" ] && echo "OPSANY_DETAIL=${DETAIL}"
    return 0
}

die() {
    warn "$*"
    CHECK="fail"
    [ "${RC:-0}" -ne 0 ] || RC=1
    finish failed "$*"
    exit "${RC}"
}

check_root() { [ "$(id -u)" -eq 0 ] || { RC=2; die "must run as root"; }; }

# ---------------------------------------------------------------------------
# 环境探测
# ---------------------------------------------------------------------------
detect_arch() {
    case "$(uname -m)" in
        x86_64|amd64)  ARCH="amd64" ;;
        aarch64|arm64) ARCH="arm64" ;;
        armv7l|armv6l) ARCH="armv7" ;;
        *)             ARCH="unknown" ;;
    esac
}

have_systemd() { command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; }

# ---------------------------------------------------------------------------
# 配置
# ---------------------------------------------------------------------------
write_placeholder_config() {
    mkdir -p "${CONF_D}"
    cat > "${CONF}" <<EOF
Server=127.0.0.1
ServerActive=127.0.0.1
Hostname=$(hostname 2>/dev/null || echo localhost)
Include=${CONF_D}/*.conf
EOF
    chmod 644 "${CONF}"
}

# ---------------------------------------------------------------------------
# 安装
# ---------------------------------------------------------------------------
pkg_url() {
    local name="${PKG_FILE}"
    if [ -z "${name}" ] || [ "${name}" = "-" ]; then
        [ "${ARCH}" != "unknown" ] || die "unsupported architecture: $(uname -m)"
        name="zabbix-agent2-${VERSION}-linux-${ARCH}.tar.gz"
    fi
    echo "${BASE_URL%/}/uploads/agent/${PLUGIN}/${VERSION}/${name}"
}

installed_version_binary() {
    [ -x "${BIN}" ] || return 0
    "${BIN}" -V 2>&1 | head -1 | sed -n 's/.*v\([0-9][0-9.]*\).*/\1/p'
}

install_unit() {
    have_systemd || die "systemctl not found（当前环境没有 systemd，二进制安装无法注册开机自启）"
    cat > "${UNIT}" <<EOF
[Unit]
Description=Zabbix Agent 2 (OpsAny)
After=network.target

[Service]
Type=simple
User=root
ExecStart=${BIN} -c ${CONF}
Restart=on-failure
RestartSec=5s

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
}

install_binary() {
    check_root
    [ -n "${BASE_URL}" ] || { RC=2; die "base_url is required"; }
    [ -n "${VERSION}" ]  || { RC=2; die "version is required"; }

    local url out
    url="$(pkg_url)"
    out="$(mktemp /tmp/zabbix-agent2.XXXXXX.tar.gz)"

    log "downloading ${url}"
    if ! curl -fsS --insecure --connect-timeout 10 --retry 2 -o "${out}" "${url}"; then
        rm -f "${out}"
        RC=4; die "download failed: ${url}"
    fi
    # 防 404 HTML 被当 tar.gz 解
    if ! gzip -t "${out}" 2>/dev/null; then
        rm -f "${out}"
        RC=4; die "downloaded file is not a valid gzip archive"
    fi

    local root
    root="$(mktemp -d)"
    tar xzf "${out}" -C "${root}" || { rm -rf "${root}" "${out}"; RC=4; die "extract failed"; }
    rm -f "${out}"
    local pkg_dir
    pkg_dir="$(find "${root}" -maxdepth 2 -type d -name 'zabbix-agent2-*' | head -1)"
    [ -n "${pkg_dir}" ] || { rm -rf "${root}"; RC=4; die "unexpected package layout: missing zabbix-agent2-* dir"; }

    # 停旧服务再替换二进制，避免 Text file busy（也停经典 agent，防端口冲突）
    systemctl stop "${SERVICE}" 2>/dev/null || true
    systemctl stop zabbix-agent 2>/dev/null || true

    install -m 0755 "${pkg_dir}/sbin/zabbix_agent2" "${BIN}" || { rm -rf "${root}"; RC=5; die "install binary failed"; }
    rm -rf "${root}"
    log "binary installed: ${BIN}"

    # 已有配置就保留（重装/升级不丢配置），全新安装写占位
    if [ ! -f "${CONF}" ]; then
        write_placeholder_config
        log "placeholder config written: ${CONF}"
    else
        log "existing config kept: ${CONF}"
    fi

    install_unit
    systemctl enable "${SERVICE}" >/dev/null 2>&1 || true
    if ! systemctl restart "${SERVICE}"; then
        journalctl -u "${SERVICE}" -n 20 --no-pager 2>/dev/null || true
        RC=7; die "systemctl restart ${SERVICE} failed"
    fi
    sleep 2
}

# ---------------------------------------------------------------------------
# 自检
# ---------------------------------------------------------------------------
self_check() {
    CHECK="fail"
    DETAIL="mode=binary arch=${ARCH} service=${SERVICE} config=${CONF}"
    local state
    state="$(systemctl is-active "${SERVICE}" 2>/dev/null || true)"
    [ "${state}" = "active" ] || {
        journalctl -u "${SERVICE}" -n 20 --no-pager >&2 2>/dev/null || true
        RC=7; return 1
    }
    # 端口必须真的在听，不能只看 is-active
    ss -lnt 2>/dev/null | grep -q ":${AGENT_PORT} " || { RC=8; return 1; }
    # agent.ping 是最小可用性验证：能返回 1 说明 agent 本体在正常应答
    "${BIN}" -c "${CONF}" -t agent.ping 2>/dev/null | grep -q '1' || { RC=8; return 1; }
    DETAIL="${DETAIL} state=${state} port=${AGENT_PORT}"
    CHECK="ok"
    return 0
}

# ---------------------------------------------------------------------------
# 动作
# ---------------------------------------------------------------------------
do_plan() {
    log "arch=${ARCH} mode=binary systemd=$(have_systemd && echo yes || echo no)"
    log "cmd=${BIN} -c ${CONF}；包 $(pkg_url)"
    CHECK="skip"
    DETAIL="arch=${ARCH} mode=binary systemd=$(have_systemd && echo yes || echo no)"
    finish success
}

do_install() {
    VERSION="${VERSION:-$DEFAULT_VERSION}"
    [ "${ARCH}" != "unknown" ] || { RC=2; die "unsupported architecture: $(uname -m)"; }
    log "version=${VERSION} mode=binary arch=${ARCH}"

    install_binary

    if ! self_check; then
        die "agent 未能通过自检（服务/端口/应答任一不通过）"
    fi

    local ver
    ver="$(installed_version_binary)"
    [ -n "$ver" ] || ver="${VERSION}"
    log "install succeeded: ${ver} (binary, self-check ok)"
    echo "Zabbix Agent Install Succeed"
    finish success
}

do_remove() {
    check_root
    if have_systemd; then
        systemctl disable --now "${SERVICE}" 2>/dev/null || true
        rm -f "${UNIT}"
        systemctl daemon-reload 2>/dev/null || true
    fi
    rm -f "${BIN}"
    # 配置文件保留为 .removed.<时间戳>，便于回滚
    if [ -f "${CONF}" ]; then
        mv "${CONF}" "${CONF}.removed.$(date '+%Y%m%d%H%M%S')"
    fi
    MODE="none"; CHECK="skip"
    DETAIL="kept_dir=${BASE}"
    log "removed"
    echo "Zabbix Agent Uninstall Succeed"
    finish success
}

do_status() {
    local state="absent" ver mode="none"
    ver="$(installed_version_binary)"
    if [ -n "${ver}" ]; then
        mode="binary"; state="$(systemctl is-active "${SERVICE}" 2>/dev/null || echo unknown)"
    fi
    MODE="${mode}"; CHECK="skip"
    DETAIL="version=${ver:-none} mode=${mode} state=${state} port=${AGENT_PORT}"
    echo "version=${ver:-none} mode=${mode} service=${state}"
    grep -E "^[[:space:]]*(Server|ServerActive|Hostname)=" "${CONF}" 2>/dev/null || true
    finish success
}

do_probe() {
    local ver
    ver="$(installed_version_binary)"
    VERSION="${ver:-}"
    CHECK="skip"
    if [ -n "${ver}" ]; then
        echo "${PLUGIN} version ${ver}"
        DETAIL="version=${ver} mode=binary"
        finish success
    else
        echo "${PLUGIN} not installed"
        DETAIL="version=none"
        RC=1
        finish failed "未检测到已安装的 ${LABEL}"
    fi
}

main() {
    ACTION="${1:-}"
    BASE_URL="${2:-}"
    VERSION="${3:-}"
    PKG_FILE="${4:-}"
    detect_arch

    case "${ACTION}" in
        install)   do_install ;;
        remove)    do_remove ;;
        status)    do_status ;;
        probe)     do_probe ;;
        plan)      VERSION="${VERSION:-$DEFAULT_VERSION}"; do_plan ;;
        *)
            echo "Usage: $0 {install <base_url> <version> <pkg_file>|remove|status|probe|plan}" >&2
            RC=2; CHECK="fail"
            finish failed "未知动作：${ACTION}"
            exit 2
            ;;
    esac
}

main "$@"
