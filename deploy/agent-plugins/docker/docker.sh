#!/bin/bash
# =============================================================================
# Docker Engine 安装脚本（插件中心，统一 ABI v4）
#
#   docker.sh install <base_url> <version> <pkg_file>
#   docker.sh remove | status | probe | plan
#
# 结束打印：
#   OPSANY_RESULT=success|failed action=install plugin=docker version=<ver> mode=binary arch=<arch> check=ok
#   OPSANY_DETAIL=mode=binary service=active version=Docker version 28.4.0, build ...
#
# ⚠️ 与 PLUGIN-ABI.md §7「放弃容器化」不矛盾：
#   §7 讲的是**采集插件不要跑在容器里**（zabbix-agent 磁盘指标会读错、Beats 挂载语义坑多）；
#   这个插件是「在主机上装 Docker 引擎」本身，属于可选能力（用户要跑自己的容器业务）。
#   两者互不影响：装了 Docker 也不会把 filebeat/zabbix-agent 容器化。
#
# 二进制包：官方静态归档 docker-<version>-<arch>.tgz，内含
#   docker/{dockerd,containerd,containerd-shim-runc-v2,ctr,runc,docker,docker-init,docker-proxy}
# 安装到 /usr/local/bin，注册 systemd 的 docker.service（与旧版 node-exporter.sh 的二进制装法一致）。
# =============================================================================
set -uo pipefail

PLUGIN="docker"
DEFAULT_VERSION="28.4.0"
BIN_DIR="/usr/local/bin"
UNIT="/etc/systemd/system/docker.service"
SERVICE="docker"
DATA_DIR="/var/lib/docker"
WORK_DIR="/usr/local/src"
SHELL_LOG="/var/log/opsany-docker.install.log"
BASE_PATH="uploads/agent/docker"

ACTION="${1:-status}"
BASE_URL="${2:-}"
VERSION="${3:-}"
PKG_FILE="${4:-}"
ARCH="unknown"
CHECK="skip"
DETAIL=""
RC=0

log()  { local line="[$(date '+%Y-%m-%d %H:%M:%S')] ${PLUGIN} : $1"; echo "$line"; { echo "$line" >> "${SHELL_LOG}"; } 2>/dev/null || true; }
warn() { echo "[${PLUGIN}] WARN: $*" >&2; }

finish() {
    local status="$1"
    if [ "$status" = "success" ]; then
        echo "OPSANY_RESULT=success action=${ACTION} plugin=${PLUGIN} version=${VERSION} mode=binary arch=${ARCH} check=${CHECK}"
        [ -n "${DETAIL}" ] && echo "OPSANY_DETAIL=${DETAIL}"
    else
        echo "OPSANY_RESULT=failed action=${ACTION} plugin=${PLUGIN} version=${VERSION} mode=binary arch=${ARCH} check=${CHECK}"
        [ -n "${DETAIL}" ] && echo "OPSANY_DETAIL=${DETAIL}"
    fi
}

die() { warn "$*"; CHECK="fail"; DETAIL="error=$*"; finish failed; exit 1; }
check_root() { [ "$(id -u)" -eq 0 ] || { RC=2; die "must run as root"; }; }

detect_arch() {
    case "$(uname -m)" in
        x86_64|amd64)  ARCH="amd64" ;;
        aarch64|arm64) ARCH="arm64" ;;
        armv7l|armv6l) ARCH="armv7" ;;
        *)             ARCH="unknown" ;;
    esac
}

pkg_name() {
    if [ -n "${PKG_FILE}" ] && [ "${PKG_FILE}" != "-" ]; then
        echo "${PKG_FILE}"
    else
        echo "docker-${VERSION}-${ARCH}.tgz"
    fi
}

# 下载：优先标准布局 uploads/agent/docker/<version>/<pkg>，
# 取不到再回退旧扁平布局 uploads/agent/docker/<pkg>（存量环境可能还没搬目录）
fetch_package() {
    local name out
    name="$(pkg_name)"
    out="${WORK_DIR}/${name}"
    mkdir -p "${WORK_DIR}"
    local urls=()
    [ -n "${BASE_URL}" ] || die "base_url is required"
    if [ -n "${VERSION}" ]; then
        urls+=("${BASE_URL%/}/${BASE_PATH}/${VERSION}/${name}")
    fi
    urls+=("${BASE_URL%/}/${BASE_PATH}/${name}")

    local url
    for url in "${urls[@]}"; do
        log "download ${url}"
        if curl -fsS --insecure --connect-timeout 10 --retry 2 -o "${out}" "${url}"; then
            if gzip -t "${out}" 2>/dev/null; then
                echo "${out}"
                return 0
            fi
            log "downloaded file is not a valid gzip archive: ${url}"
        fi
    done
    die "download failed（已尝试: ${urls[*]}）"
}

write_unit() {
    cat > "${UNIT}" <<EOF
[Unit]
Description=Docker Application Container Engine (OpsAny)
Documentation=https://docs.docker.com
After=network-online.target firewalld.service
Wants=network-online.target

[Service]
Type=notify
ExecStart=${BIN_DIR}/dockerd
ExecReload=/bin/kill -s HUP \$MAINPID
TimeoutSec=0
RestartSec=2
Restart=always
StartLimitBurst=3
StartLimitInterval=60s
LimitNOFILE=infinity
LimitNPROC=infinity
LimitCORE=infinity
TasksMax=infinity
Delegate=yes
KillMode=process
OOMScoreAdjust=-500

[Install]
WantedBy=multi-user.target
EOF
    chmod 644 "${UNIT}"
}

do_plan() {
    detect_arch
    [ -n "${VERSION}" ] || VERSION="${DEFAULT_VERSION}"
    echo "plugin=${PLUGIN} version=${VERSION} arch=${ARCH} pkg=$(pkg_name)"
    echo "install_dir=${BIN_DIR} unit=${UNIT} data_dir=${DATA_DIR}"
    echo "url=${BASE_URL%/}/${BASE_PATH}/${VERSION}/$(pkg_name)"
    exit 0
}

do_install() {
    check_root
    detect_arch
    [ "${ARCH}" != "unknown" ] || die "unsupported architecture: $(uname -m)"
    [ -n "${VERSION}" ] || VERSION="${DEFAULT_VERSION}"
    command -v systemctl >/dev/null 2>&1 || die "systemctl not found（二进制安装需要 systemd）"

    local pkg
    pkg="$(fetch_package)"
    log "extract ${pkg}"
    tar xzf "${pkg}" -C "${WORK_DIR}" || die "extract failed: ${pkg}"

    local src="${WORK_DIR}/docker"
    [ -d "${src}" ] || { rm -f "${pkg}"; die "unexpected package layout: 缺少 docker/ 目录"; }

    install -d -m 0755 "${BIN_DIR}"
    # 逐个装：静态包里的文件名是固定的，用通配避免新版本多出/少掉某个二进制时整段失败
    local f
    for f in dockerd containerd containerd-shim-runc-v2 ctr runc docker docker-init docker-proxy; do
        if [ -f "${src}/${f}" ]; then
            install -m 0755 "${src}/${f}" "${BIN_DIR}/${f}" || die "install binary failed: ${f}"
        fi
    done
    rm -f "${pkg}"

    getent group docker >/dev/null 2>&1 || groupadd docker
    mkdir -p "${DATA_DIR}"

    write_unit
    systemctl daemon-reload
    systemctl enable "${SERVICE}" >/dev/null 2>&1 || true
    systemctl restart "${SERVICE}" || die "systemctl restart docker failed（journalctl -u docker -n 50）"

    # 等 dockerd 起来：Type=notify 的服务，restart 返回不代表真的可用
    local i ver state
    for i in $(seq 1 15); do
        if "${BIN_DIR}/docker" info >/dev/null 2>&1; then
            break
        fi
        sleep 1
    done
    ver="$("${BIN_DIR}/docker" --version 2>/dev/null | head -1)"
    state="$(systemctl is-active "${SERVICE}" 2>/dev/null)"
    if [ "${state}" != "active" ] || ! "${BIN_DIR}/docker" info >/dev/null 2>&1; then
        die "docker 未就绪（service=${state}）。常见原因：内核不支持 overlay2（看 journalctl -u docker）"
    fi
    CHECK="ok"
    DETAIL="mode=binary service=${state} version=${ver}"
    log "installed: ${ver}"
    finish success
}

do_remove() {
    check_root
    if systemctl list-unit-files 2>/dev/null | grep -q "^${SERVICE}.service"; then
        systemctl stop "${SERVICE}" 2>/dev/null || true
        systemctl disable "${SERVICE}" 2>/dev/null || true
    fi
    rm -f "${UNIT}" "${BIN_DIR}/dockerd" "${BIN_DIR}/containerd" "${BIN_DIR}/ctr" \
          "${BIN_DIR}/runc" "${BIN_DIR}/docker" "${BIN_DIR}/docker-init" \
          "${BIN_DIR}/docker-proxy" "${BIN_DIR}/containerd-shim-runc-v2"
    systemctl daemon-reload 2>/dev/null || true
    # /var/lib/docker 保留：里面是用户的镜像/容器/卷，卸载引擎不能连带删数据
    log "docker removed（${DATA_DIR} 保留）"
    CHECK="ok"
    finish success
}

do_status() {
    detect_arch
    if [ -x "${BIN_DIR}/docker" ]; then
        VERSION="$("${BIN_DIR}/docker" --version 2>/dev/null | sed -n 's/.*version \([0-9][0-9.]*\).*/\1/p' | head -1)"
        echo "installed=${BIN_DIR}/docker version=${VERSION:-unknown} service=$(systemctl is-active "${SERVICE}" 2>/dev/null)"
    else
        echo "installed=none"
    fi
    CHECK="ok"
    finish success
}

do_probe() {
    if [ -x "${BIN_DIR}/docker" ]; then
        VERSION="$("${BIN_DIR}/docker" --version 2>/dev/null | sed -n 's/.*version \([0-9][0-9.]*\).*/\1/p' | head -1)"
        echo "${VERSION}"
    fi
    exit 0
}

case "${ACTION}" in
    install) do_install ;;
    remove)  do_remove ;;
    status)  do_status ;;
    probe)   do_probe ;;
    plan)    do_plan ;;
    *) echo "Usage: docker.sh install|remove|status|probe|plan <base_url> <version> <pkg_file>"; exit 2 ;;
esac
