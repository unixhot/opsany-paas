#!/bin/bash
# ---------------------------------------------------------------------------
# Filebeat 安装脚本（Linux）—— 统一插件规范 v4（纯二进制）
#
# ABI（与 deploy/agent-plugins/PLUGIN-ABI.md 一致，位置参数不可改）：
#   filebeat.sh install <base_url> <version> <pkg_file>
#   filebeat.sh remove | status | probe | plan
#
# 平台策略：**只支持二进制部署，不做容器化**。采集类插件需要完整读取宿主机
#   /proc、/sys、/var/log、磁盘挂载表，容器化虽然有各种挂载技巧能"看起来能采"，
#   但形态不统一、权限/挂载语义难排查，平台侧一律按二进制装，不给第二个选项。
#
# 目录布局：
#   程序 /usr/share/filebeat      配置 /etc/filebeat/filebeat.yml
#   数据 /var/lib/filebeat        日志 /var/log/filebeat
#   采集规则 /etc/filebeat/inputs.d/*.yml
#
# 输出契约：最后两行固定为
#   OPSANY_RESULT=success|failed action=... plugin=filebeat version=... mode=binary arch=... check=...
#   OPSANY_DETAIL=...
# 另保留历史 marker "Filebeat Install Succeed"（proxy PLUGIN_SPECS 仍在匹配）。
# ---------------------------------------------------------------------------
set -uo pipefail

PLUGIN="filebeat"
LABEL="Filebeat"
SERVICE="filebeat"
DEFAULT_VERSION="8.12.0"
HOME_DIR="/usr/share/filebeat"
ETC_DIR="/etc/filebeat"
DATA_DIR="/var/lib/filebeat"
LOG_DIR="/var/log/filebeat"
INPUTS_DIR="${ETC_DIR}/inputs.d"
MODULES_DIR="${ETC_DIR}/modules.d"
CFG_FILE="${ETC_DIR}/filebeat.yml"
UNIT_FILE="/etc/systemd/system/${SERVICE}.service"
INIT_FILE="/etc/init.d/${SERVICE}"

ACTION=""
BASE_URL=""
VERSION=""
PKG_FILE=""
ARCH="unknown"
MODE="binary"
CHECK="skip"
DETAIL=""
RC=0

log()  { echo "[${PLUGIN}] $*"; }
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

require_root() {
    [ "$(id -u)" = "0" ] || { RC=2; die "需要 root 权限执行"; }
}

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

# Elastic 官方 tar 包里的 arch 段用的是 x86_64 / arm64 / armv7
pkg_arch() {
    case "${ARCH}" in
        amd64) echo "x86_64" ;;
        *)     echo "${ARCH}" ;;
    esac
}

have_systemd() {
    command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]
}

service_state() {
    if have_systemd; then
        systemctl is-active "${SERVICE}" 2>/dev/null || echo "inactive"
    elif [ -x "${INIT_FILE}" ]; then
        "${INIT_FILE}" status 2>/dev/null || echo "inactive"
    else
        echo "absent"
    fi
}

# ---------------------------------------------------------------------------
# 下载
# ---------------------------------------------------------------------------
download_pkg() {
    local url="$1" dest="$2"
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --insecure --connect-timeout 15 --max-time 900 -o "$dest" "$url" || return 1
    elif command -v wget >/dev/null 2>&1; then
        wget -q --no-check-certificate --timeout=900 -O "$dest" "$url" || return 1
    else
        RC=3
        die "目标机没有 curl 也没有 wget，无法下载安装包"
    fi
    [ -s "$dest" ] || return 1
    return 0
}

# ---------------------------------------------------------------------------
# 配置 / 服务
# ---------------------------------------------------------------------------
installed_version_binary() {
    if [ -x "${HOME_DIR}/filebeat" ]; then
        "${HOME_DIR}/filebeat" version 2>/dev/null | awk '/^filebeat version/ {print $3}' | head -1
    fi
}

write_default_config() {
    # 占位配置：保证服务能起来但不出数据，真实配置由日志平台整篇覆盖下发。
    #
    # 两个坑（都在 8.12 官方包上实测过）：
    #   1. output 必须至少有一个，否则 `Exiting: no outputs are defined`。
    #      不能用 output.discard —— 那是测试构建专属，OSS 包报 `output type discard undefined`。
    #   2. input 也必须至少有一个启用的，否则
    #      `Exiting: no modules or inputs enabled and configuration reloading disabled`。
    mkdir -p "${ETC_DIR}" "${LOG_DIR}"
    cat > "${CFG_FILE}" <<'YAML'
# managed-by: OpsAny bootstrap
# 安装占位配置：日志平台会在安装完成后整篇覆盖下发。
filebeat.inputs:
- type: filestream
  id: opsany-bootstrap
  enabled: true
  paths:
    - /var/log/opsany-bootstrap.log
output.console: {}
logging.level: info
logging.to_files: true
logging.files:
  path: /var/log/filebeat
  name: filebeat
  keepfiles: 7
  permissions: 0644
YAML
}

ensure_config() {
    if [ ! -f "$CFG_FILE" ]; then
        write_default_config
        return 0
    fi
    if grep -q "managed-by: OpsAny bootstrap" "$CFG_FILE"; then
        write_default_config
        return 0
    fi
    if ! "${HOME_DIR}/filebeat" test config -c "$CFG_FILE" >/dev/null 2>&1; then
        local bak="${CFG_FILE}.bak.$(date +%Y%m%d%H%M%S)"
        cp -a "$CFG_FILE" "$bak"
        warn "现有配置校验不通过，已备份到 ${bak}，改用占位配置"
        write_default_config
    fi
}

write_unit() {
    if have_systemd; then
        cat > "${UNIT_FILE}" <<UNIT
[Unit]
Description=Filebeat sends log files to Logstash or directly to Elasticsearch.
Documentation=https://www.elastic.co/beats/filebeat
Wants=network-online.target
After=network-online.target

[Service]
UMask=0027
Environment="BEAT_LOG_OPTS="
Environment="BEAT_CONFIG_OPTS=-c ${CFG_FILE}"
Environment="BEAT_PATH_OPTS=--path.home ${HOME_DIR} --path.config ${ETC_DIR} --path.data ${DATA_DIR} --path.logs ${LOG_DIR}"
ExecStart=${HOME_DIR}/filebeat --environment systemd \$BEAT_LOG_OPTS \$BEAT_CONFIG_OPTS \$BEAT_PATH_OPTS
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT
        systemctl daemon-reload >/dev/null 2>&1 || true
    else
        cat > "${INIT_FILE}" <<INIT
#!/bin/sh
### BEGIN INIT INFO
# Provides:          ${SERVICE}
# Required-Start:    \$network \$remote_fs
# Required-Stop:     \$network \$remote_fs
# Default-Start:     2 3 4 5
# Default-Stop:      0 1 6
### END INIT INFO
DAEMON=${HOME_DIR}/filebeat
ARGS="--path.home ${HOME_DIR} --path.config ${ETC_DIR} --path.data ${DATA_DIR} --path.logs ${LOG_DIR} -c ${CFG_FILE}"
case "\$1" in
  start)   \$DAEMON \$ARGS >/dev/null 2>&1 & echo \$! > /var/run/${SERVICE}.pid ;;
  stop)    [ -f /var/run/${SERVICE}.pid ] && kill \$(cat /var/run/${SERVICE}.pid) 2>/dev/null; rm -f /var/run/${SERVICE}.pid ;;
  restart) \$0 stop; sleep 1; \$0 start ;;
  status)  [ -f /var/run/${SERVICE}.pid ] && kill -0 \$(cat /var/run/${SERVICE}.pid) 2>/dev/null && echo running || echo stopped ;;
  *) echo "Usage: \$0 {start|stop|restart|status}"; exit 1 ;;
esac
INIT
        chmod +x "${INIT_FILE}"
    fi
}

service_action() {
    local act="$1"
    if have_systemd; then
        systemctl "$act" "${SERVICE}" >/dev/null 2>&1
    elif [ -x "${INIT_FILE}" ]; then
        "${INIT_FILE}" "$act" >/dev/null 2>&1
    fi
}

service_enable() {
    if have_systemd; then
        systemctl enable "${SERVICE}" >/dev/null 2>&1 || true
    else
        command -v update-rc.d >/dev/null 2>&1 && update-rc.d "${SERVICE}" defaults >/dev/null 2>&1
        command -v chkconfig  >/dev/null 2>&1 && chkconfig --add "${SERVICE}" >/dev/null 2>&1
    fi
}

# ---------------------------------------------------------------------------
# 安装
# ---------------------------------------------------------------------------
install_binary() {
    local existing
    existing="$(installed_version_binary)"
    if [ -n "$existing" ]; then
        log "已安装 filebeat ${existing}，跳过下载，仅校正配置目录与服务"
    else
        command -v tar >/dev/null 2>&1 || { RC=3; die "目标机缺少 tar"; }
        case "${PKG_FILE}" in
            ""|-) PKG_FILE="${PLUGIN}-${VERSION}-linux-$(pkg_arch).tar.gz" ;;
        esac
        local url="${BASE_URL%/}/uploads/agent/${PLUGIN}/${VERSION}/${PKG_FILE}"
        local tmp
        tmp="$(mktemp -d /tmp/filebeat-install.XXXXXX)" || { RC=3; die "创建临时目录失败"; }
        log "下载 ${url}"
        if ! download_pkg "$url" "${tmp}/pkg.tar.gz"; then
            rm -rf "$tmp"
            RC=4; die "下载安装包失败，请确认包中心已上传 ${PKG_FILE} 并上线"
        fi
        mkdir -p "${HOME_DIR}"
        if ! tar -xzf "${tmp}/pkg.tar.gz" -C "$tmp"; then
            rm -rf "$tmp"
            RC=4; die "解压失败，安装包可能损坏"
        fi
        local src
        src="$(find "$tmp" -maxdepth 1 -mindepth 1 -type d -name 'filebeat-*' | head -1)"
        [ -n "$src" ] || { rm -rf "$tmp"; RC=4; die "安装包结构异常：未找到 filebeat-* 目录"; }
        log "安装到 ${HOME_DIR}"
        rm -rf "${HOME_DIR}/filebeat" "${HOME_DIR}/modules.d"
        cp -a "${src}/." "${HOME_DIR}/" || { rm -rf "$tmp"; RC=5; die "复制程序文件失败"; }
        chmod 755 "${HOME_DIR}/filebeat"
        rm -rf "$tmp"
    fi

    # 控制台 probe 走 `filebeat version`，依赖它在 PATH 里
    ln -sf "${HOME_DIR}/filebeat" /usr/bin/filebeat

    mkdir -p "${ETC_DIR}" "${DATA_DIR}" "${LOG_DIR}" "${INPUTS_DIR}"
    if [ -d "${HOME_DIR}/modules.d" ]; then
        rm -rf "${MODULES_DIR}"
        cp -a "${HOME_DIR}/modules.d" "${MODULES_DIR}"
    fi
    ensure_config
    # Beats 拒绝加载「组/其他人可写」的配置文件。
    # 平台写配置若用了宽松 umask，服务会起不来且日志只有一行，安装时统一收口。
    chmod 644 "${CFG_FILE}" 2>/dev/null || true
    write_unit
    service_enable

    # 配置语法错就别启动了：这种状态必然起不来，早报错比等超时清楚
    local cfgtest="/tmp/filebeat-cfgtest.$$"
    if ! "${HOME_DIR}/filebeat" test config -c "${CFG_FILE}" >"$cfgtest" 2>&1; then
        warn "filebeat test config 未通过："
        tail -n 20 "$cfgtest" >&2
        rm -f "$cfgtest"
        RC=6; die "配置校验失败，服务无法启动（请检查 ${CFG_FILE}）"
    fi
    rm -f "$cfgtest"

    service_action restart
    sleep 2
}

# ---------------------------------------------------------------------------
# 自检
# ---------------------------------------------------------------------------
self_check() {
    CHECK="fail"
    DETAIL="mode=binary arch=${ARCH} service=${SERVICE} config=${CFG_FILE}"
    local st
    st="$(service_state)"
    [ "$st" = "active" ] || [ "$st" = "running" ] || {
        echo "[${PLUGIN}] 最近日志：" >&2
        tail -n 20 "${LOG_DIR}/filebeat" 2>/dev/null >&2 || true
        have_systemd && journalctl -u "${SERVICE}" -n 20 --no-pager >&2 2>/dev/null || true
        RC=7
        return 1
    }
    "${HOME_DIR}/filebeat" test config -c "${CFG_FILE}" >/dev/null 2>&1 || { RC=8; return 1; }
    DETAIL="${DETAIL} state=${st} home=${HOME_DIR}"
    CHECK="ok"
    return 0
}

# ---------------------------------------------------------------------------
# 动作
# ---------------------------------------------------------------------------
do_plan() {
    local _pkg="${PKG_FILE}"
    case "${_pkg}" in ""|-) _pkg="${PLUGIN}-${VERSION}-linux-$(pkg_arch).tar.gz" ;; esac
    log "arch=${ARCH} systemd=$(have_systemd && echo yes || echo no) init=$(have_systemd && echo no || echo yes)"
    log "home=${HOME_DIR} config=${CFG_FILE} data=${DATA_DIR} logs=${LOG_DIR}"
    log "cmd=${HOME_DIR}/filebeat -c ${CFG_FILE} --path.home ${HOME_DIR} --path.config ${ETC_DIR} --path.data ${DATA_DIR} --path.logs ${LOG_DIR}"
    log "pkg=${BASE_URL%/}/uploads/agent/${PLUGIN}/${VERSION}/${_pkg}"
    CHECK="skip"
    DETAIL="arch=${ARCH} mode=binary systemd=$(have_systemd && echo yes || echo no)"
    finish success
}

do_install() {
    VERSION="${VERSION:-$DEFAULT_VERSION}"
    [ "${ARCH}" != "unknown" ] || { RC=2; die "不支持的 CPU 架构：$(uname -m)"; }
    [ -n "${BASE_URL}" ] || { RC=2; die "缺少 base_url 参数"; }
    log "版本=${VERSION} 模式=binary 架构=${ARCH}"
    DETAIL="mode=binary arch=${ARCH}"

    install_binary

    if ! self_check; then
        die "安装未通过自检（${PLUGIN} 未能正常采集，见上面日志）"
    fi

    log "${LABEL} ${VERSION} 安装完成（binary，自检通过）"
    echo "Filebeat Install Succeed"
    finish success
}

do_remove() {
    service_action stop
    if have_systemd; then
        systemctl disable "${SERVICE}" >/dev/null 2>&1 || true
        rm -f "${UNIT_FILE}"
        systemctl daemon-reload >/dev/null 2>&1 || true
    else
        command -v update-rc.d >/dev/null 2>&1 && update-rc.d -f "${SERVICE}" remove >/dev/null 2>&1
        command -v chkconfig  >/dev/null 2>&1 && chkconfig --del "${SERVICE}" >/dev/null 2>&1
        rm -f "${INIT_FILE}"
    fi
    rm -rf "${HOME_DIR}" "${DATA_DIR}" "${LOG_DIR}"
    # 保留 ETC_DIR：配置是平台资产，重装直接复用
    if [ -L /usr/bin/filebeat ] && [ "$(readlink /usr/bin/filebeat)" = "${HOME_DIR}/filebeat" ]; then
        rm -f /usr/bin/filebeat
    fi
    MODE="none"
    CHECK="skip"
    DETAIL="kept_config=${ETC_DIR}"
    log "${LABEL} 已卸载（保留 ${ETC_DIR} 下的配置）"
    echo "Filebeat Uninstall Succeed"
    finish success
}

do_status() {
    local v
    v="$(installed_version_binary)"
    local mode="none" state="absent"
    if [ -n "$v" ]; then
        mode="binary"; state="$(service_state)"
    fi
    MODE="$mode"; CHECK="skip"
    DETAIL="version=${v:-none} mode=${mode} state=${state} config=${CFG_FILE}"
    echo "version=${v:-none} mode=${mode} service=${state} home=${HOME_DIR} config=${CFG_FILE}"
    finish success
}

do_probe() {
    local v
    v="$(installed_version_binary)"
    VERSION="${v:-}"
    CHECK="skip"
    if [ -n "$v" ]; then
        echo "${PLUGIN} version ${v}"
        DETAIL="version=${v} mode=binary"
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
        install)    require_root; do_install ;;
        remove)     require_root; do_remove ;;
        status)     do_status ;;
        probe)      do_probe ;;
        plan)       VERSION="${VERSION:-$DEFAULT_VERSION}"; do_plan ;;
        *)
            echo "Usage: $0 {install <base_url> <version> <pkg_file>|remove|status|probe|plan}" >&2
            RC=1; CHECK="fail"
            finish failed "未知动作：${ACTION}"
            exit 1
            ;;
    esac
}

main "$@"
