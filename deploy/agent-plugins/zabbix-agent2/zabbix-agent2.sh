#!/bin/bash
#==========================================================
# Zabbix Agent 2 安装脚本（静态包版）
#
# 设计前提：
#   1. 主体包由管控平台下发（静态 musl 二进制，零依赖，跨发行版通用）
#   2. 不在目标机上 yum/apt 装 zabbix 包 —— 版本由平台锁定
#   3. 不启用 TLS/PSK
#
# 用法（与 proxy 拼的命令完全对齐，5 个位置参数）：
#   zabbix-agent2.sh install <server_ip> <hostname> <proxy_url> <version>
#   zabbix-agent2.sh remove
#   zabbix-agent2.sh status
#
# version 允许两种形态：
#   7.0        —— zabbix server 的大版本，脚本向平台查该大版本对应的具体包版本
#   7.0.3      —— 直接指定具体包版本
#==========================================================
set -uo pipefail

PKG_CODE="zabbix-agent"          # 与 proxy 现有 url 前缀一致，避免改 proxy
VERSION_FALLBACK="8.0.0"
SHELL_LOG="/var/log/zabbix-agent2.install.log"
CONF="/etc/zabbix/zabbix_agent2.conf"
UNIT="/etc/systemd/system/zabbix-agent2.service"
BIN="/usr/sbin/zabbix_agent2"
AGENT_PORT=10050

ZABBIX_SERVER=""
AGENT_HOSTNAME=""
PROXY_URL=""
VERSION=""
PKG_VERSION=""
WORK_DIR=""

log() {
    local level="${2:-INFO}"
    local line="[${level}] $(date '+%Y-%m-%d %H:%M:%S') zabbix-agent2.sh : $1"
    echo "${line}"
    { mkdir -p "$(dirname "${SHELL_LOG}")" 2>/dev/null && echo "${line}" >> "${SHELL_LOG}"; } 2>/dev/null || true
}

die() {
    log "$1" "ERROR"
    exit 1
}

cleanup() {
    [ -n "${WORK_DIR}" ] && [ -d "${WORK_DIR}" ] && rm -rf "${WORK_DIR}"
    return 0
}

usage() {
    cat <<EOF
Usage: $0 {install|remove|status}

  install <server_ip> <hostname> <proxy_url> <version>
      安装并启动 Zabbix Agent 2（静态包，从管控平台下发）
  remove
      停止并卸载（保留 /etc/zabbix 备份）
  status
      显示服务状态、端口与版本
EOF
}

# ---------- 环境检测 ----------

detect_arch() {
    local m
    m="$(uname -m)"
    case "${m}" in
        x86_64|amd64)   echo "amd64" ;;
        aarch64|arm64)  echo "arm64" ;;
        armv7l|armv7)   echo "arm" ;;
        i386|i686)      echo "386" ;;
        *)              echo "" ;;
    esac
}

check_root() {
    [ "$(id -u)" -eq 0 ] || die "must run as root"
}

check_systemd() {
    command -v systemctl >/dev/null 2>&1 || die "systemctl not found (container without systemd?)"
}

# ---------- 包版本解析 ----------

# control 传下来的是 zabbix server 的大版本（7.0 / 8.0），
# 而包名带具体小版本（7.0.3 / 8.0.0）。平台在 <PKG_CODE>/latest-<大版本>.txt
# 里放一行具体版本号，脚本读它；读不到就按传进来的值兜底。
resolve_pkg_version() {
    local want="$1" major="" resolved=""

    case "${want}" in
        [0-9]*.[0-9]*.[0-9]*)   # 已是 x.y.z
            PKG_VERSION="${want}"
            return 0
            ;;
        [0-9]*.[0-9]*)          # x.y
            major="${want}"
            ;;
        *)
            major="${VERSION_FALLBACK%.*}"
            ;;
    esac

    resolved="$(curl -fsS --insecure --connect-timeout 5 --max-time 10 \
        "${PROXY_URL}/uploads/agent/${PKG_CODE}/latest-${major}.txt" 2>/dev/null \
        | head -1 | tr -d ' \r\n')"
    if [ -n "${resolved}" ]; then
        PKG_VERSION="${resolved}"
        log "版本解析: server ${major}.x -> 包 ${PKG_VERSION}"
    else
        PKG_VERSION="${VERSION_FALLBACK}"
        log "版本解析: 平台无 latest-${major}.txt，回退 ${PKG_VERSION}" "WARN"
    fi
}

pkg_url() {
    local arch="$1"
    echo "${PROXY_URL}/uploads/agent/${PKG_CODE}/${PKG_VERSION}/zabbix-agent2-${PKG_VERSION}-linux-${arch}.tar.gz"
}

# ---------- 配置 ----------

# 只改「行首未注释」的项，整行替换；缺项则追加。
# 不用 s#Server=127.0.0.1#...# 这种子串替换：配置一旦被改过就不再匹配，
# 且 Server / ServerActive 互相包含，子串替换会写错行。
apply_config() {
    mkdir -p /etc/zabbix/zabbix_agent2.conf.d

    if [ ! -f "${CONF}" ]; then
        cat > "${CONF}" <<'EOF'
Server=127.0.0.1
ServerActive=127.0.0.1
Hostname=Zabbix server
Include=/etc/zabbix/zabbix_agent2.conf.d/*.conf
EOF
    else
        local stamp
        stamp="$(date '+%Y%m%d%H%M%S')"
        cp -a "${CONF}" "${CONF}.bak.${stamp}"
        log "existing config backed up to ${CONF}.bak.${stamp}"
    fi

    set_kv() {
        local key="$1" val="$2" file="$3"
        if grep -qE "^[[:space:]]*${key}=" "${file}"; then
            sed -i -E "s|^[[:space:]]*${key}=.*|${key}=${val}|" "${file}"
        else
            echo "${key}=${val}" >> "${file}"
        fi
    }

    # Server 允许追加 docker 网段，供容器内 agent 主动回连
    set_kv "Server"       "${ZABBIX_SERVER},172.17.0.0/16" "${CONF}"
    set_kv "ServerActive" "${ZABBIX_SERVER}" "${CONF}"
    set_kv "Hostname"     "${AGENT_HOSTNAME}" "${CONF}"

    log "config applied: $(grep -E '^Server=' "${CONF}" | head -1) | $(grep -E '^ServerActive=' "${CONF}" | head -1) | $(grep -E '^Hostname=' "${CONF}" | head -1)"
}

install_unit() {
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

# ---------- 安装 ----------

download_package() {
    local url="$1" out="$2"

    log "downloading ${url}"
    if ! curl -fsS --insecure --connect-timeout 10 --retry 2 -o "${out}" "${url}"; then
        die "download failed: ${url} (检查 proxy 上是否存在该 arch/版本的包)"
    fi
    # 防 404 HTML 被当 tar.gz 解
    if ! gzip -t "${out}" 2>/dev/null; then
        die "downloaded file is not a valid gzip archive: ${url}"
    fi
    log "downloaded $(du -h "${out}" | awk '{print $1}')"
}

do_install() {
    check_root
    check_systemd

    [ -n "${ZABBIX_SERVER}" ] || die "server_ip is required"
    [ -n "${AGENT_HOSTNAME}" ] || die "hostname is required"

    local arch url root
    arch="$(detect_arch)"
    [ -n "${arch}" ] || die "unsupported architecture: $(uname -m)"

    resolve_pkg_version "${VERSION}"
    log "arch=${arch} requested=${VERSION} package=${PKG_VERSION}"

    url="$(pkg_url "${arch}")"
    WORK_DIR="$(mktemp -d)"
    trap cleanup EXIT
    trap 'exit 1' INT TERM

    download_package "${url}" "${WORK_DIR}/pkg.tar.gz"

    tar xzf "${WORK_DIR}/pkg.tar.gz" -C "${WORK_DIR}" || die "extract failed"
    root="$(find "${WORK_DIR}" -maxdepth 2 -type d -name 'zabbix-agent2-*' | head -1)"
    [ -n "${root}" ] || die "unexpected package layout: missing zabbix-agent2-* dir"

    # 停旧服务再替换二进制，避免 Text file busy
    systemctl stop zabbix-agent2 2>/dev/null || true
    systemctl stop zabbix-agent  2>/dev/null || true

    install -m 0755 "${root}/sbin/zabbix_agent2" "${BIN}" || die "install binary failed"
    log "binary installed: ${BIN}"

    apply_config
    install_unit
    log "service unit installed: ${UNIT}"

    systemctl enable zabbix-agent2 >/dev/null 2>&1 || true
    if ! systemctl restart zabbix-agent2; then
        log "service failed to start, recent log:" "ERROR"
        journalctl -u zabbix-agent2 -n 20 --no-pager 2>/dev/null || true
        die "systemctl restart zabbix-agent2 failed"
    fi

    sleep 2
    local state
    state="$(systemctl is-active zabbix-agent2 2>/dev/null || true)"
    [ "${state}" = "active" ] || die "service is ${state}, expected active"

    # 端口必须真的在听，不能只看 is-active
    if ! ss -lnt 2>/dev/null | grep -q ":${AGENT_PORT} "; then
        log "port ${AGENT_PORT} is not listening" "ERROR"
        journalctl -u zabbix-agent2 -n 20 --no-pager 2>/dev/null || true
        die "agent started but port ${AGENT_PORT} not listening"
    fi

    local ver
    ver="$("${BIN}" -V 2>&1 | head -1)"
    log "install succeeded: ${ver} (port ${AGENT_PORT} listening)"

    # 机器可解析的结果行，proxy 只认这一行
    echo "OPSANY_RESULT=success method=static version=${PKG_VERSION} arch=${arch} port=${AGENT_PORT}"
}

do_remove() {
    check_root
    systemctl disable --now zabbix-agent2 2>/dev/null || true
    rm -f "${UNIT}"
    systemctl daemon-reload 2>/dev/null || true
    rm -f "${BIN}"
    if [ -f "${CONF}" ]; then
        mv "${CONF}" "${CONF}.removed.$(date '+%Y%m%d%H%M%S')"
    fi
    log "removed"
    echo "OPSANY_RESULT=success action=remove"
}

do_status() {
    local state ver
    state="$(systemctl is-active zabbix-agent2 2>/dev/null || echo unknown)"
    ver="$("${BIN}" -V 2>&1 | head -1 || echo 'not installed')"
    echo "service=${state}"
    echo "version=${ver}"
    ss -lnt 2>/dev/null | grep ":${AGENT_PORT} " || echo "port ${AGENT_PORT}: not listening"
    grep -E "^[[:space:]]*(Server|ServerActive|Hostname)=" "${CONF}" 2>/dev/null || true
}

# ---------- 入口 ----------

main() {
    local cmd="${1:-}"

    case "${cmd}" in
        install)
            ZABBIX_SERVER="${2:-}"
            AGENT_HOSTNAME="${3:-}"
            PROXY_URL="${4:-}"
            VERSION="${5:-${VERSION_FALLBACK}}"
            PROXY_URL="${PROXY_URL%/}"   # 兼容 proxy 传 https://xxx:8011/ 带尾斜杠
            [ -n "${PROXY_URL}" ] || die "proxy_url is required"
            do_install
            ;;
        remove)
            do_remove
            ;;
        status)
            do_status
            ;;
        *)
            usage
            exit 2
            ;;
    esac
}

main "$@"
