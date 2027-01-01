#!/bin/bash
#******************************************
# Author:       Jason Zhao
# Email:        zhaoshundong@opsany.com
# Organization: https://www.opsany.com/
# Description:  Node Exporter + cAdvisor Install Script
# Version:      3.0.0
#******************************************
# ---------------------------------------------------------------------------
# 统一插件规范 v4（纯二进制）—— 与 deploy/agent-plugins/PLUGIN-ABI.md 一致
#
# 平台策略：**只支持二进制部署，不做容器化**。
#   node-exporter 的价值就是能读到宿主机真实 /proc、/sys、块设备与挂载表；
#   容器化要靠 --path.rootfs + 全量挂载"伪装"成宿主机，权限与挂载语义都更难排查，
#   平台侧一律按二进制装，也不再在脚本里装 Docker。
#
# 动作：
#   install     <base_url> <version> <pkg_file>   二进制安装 node-exporter
#   install-all <base_url> <version> <pkg_file>   二进制安装 node-exporter + cAdvisor
#   remove | status | probe | plan
# ---------------------------------------------------------------------------

#----------------------------------------
# Global Variables
#----------------------------------------
CTIME="$(date "+%Y-%m-%d %H:%M:%S")"
SHELL_NAME="node-exporter.sh"
SHELL_LOG="/usr/local/node-exporter.install.log"

NODE_EXPORTER_VER="1.9.1"
CADVISOR_VERSION="v0.52.1"

WORK_DIR="/tmp/exporter-install-$$"

#----------------------------------------
# 包来源（插件中心统一布局 vs 老的 prom-exporter 布局）
#----------------------------------------
# 插件中心通用通道（proxy plugin-deploy）调用约定：
#   node-exporter.sh install <base_url> <version> <pkg_file>
# 老的监控链路调用约定：
#   node-exporter.sh install <base_url> <node_exporter_port> <cadvisor_port>
# 两者靠「第 3 个参数是不是纯数字」区分，老链路行为完全不变。
PKG_VER="${NODE_EXPORTER_VER}"
PKG_FILE=""
PKG_URL_BASE=""
MODE="binary"
CHECK="skip"
DETAIL=""

#----------------------------------------
# Utility Functions
#----------------------------------------

# Unified log function with level support
shell_log() {
    local msg="$1"
    local level="${2:-INFO}"
    echo "[${level}] ${CTIME} ${SHELL_NAME} : ${msg}"
    # 日志目录可能不存在（如未装过的干净机器、非 Linux 本机调试），失败不能影响安装
    ( echo "[${level}] ${CTIME} ${SHELL_NAME} : ${msg}" >> "${SHELL_LOG}" ) 2>/dev/null || true
}

# 统一结果行：管控平台 / opsant 只认这一段
#   OPSANY_RESULT=success|failed action=... plugin=node-exporter version=... mode=binary arch=... check=...
result_line() {
    local rc="$1" action="$2"
    local line="OPSANY_RESULT=$([ "${rc}" -eq 0 ] && echo success || echo failed) action=${action} plugin=node-exporter version=${PKG_VER} mode=${MODE} arch=${OS_ARCH:-unknown} check=${CHECK}"
    [ "${rc}" -ne 0 ] && line="${line} rc=${rc}"
    echo "$line"
}

# Check if running as root
check_root() {
    if [ "$(id -u)" -ne 0 ]; then
        shell_log "This script must be run as root" "ERROR"
        exit 1
    fi
}

# Check required commands
check_required_commands() {
    local missing_cmds=()
    # 必须声明 local cmd：main() 里有 local cmd="$1"，bash 是动态作用域，
    # 循环变量若不 local 会直接改写调用者的 cmd，导致 case "${cmd}" 落 *) 打印 Usage 退出。
    local cmd

    for cmd in tar; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            missing_cmds+=("$cmd")
        fi
    done

    if [ ${#missing_cmds[@]} -ne 0 ]; then
        shell_log "Error：Required commands not found：${missing_cmds[*]}" >&2
        exit 1
    fi
}

# Detect OS type and version
detect_os() {
    if [ -f /etc/os-release ]; then
        # shellcheck source=/dev/null
        . /etc/os-release
        OS_VERSION="${VERSION_ID}"
        OS_ID="${ID}"
        OS="${OS_ID}_${OS_VERSION}"
    else
        OS_VERSION="$(uname -r)"
        OS_ID="Unknown"
        OS="Unknown"
        shell_log "Cannot detect OS version from /etc/os-release" "WARN"
    fi
    shell_log "Detected OS: ${OS_ID} ${OS_VERSION}"
}

# Supported OS versions list
SUPPORT_OS_VER=(
    "ubuntu_18.04"
    "ubuntu_20.04"
    "ubuntu_22.04"
    "ubuntu_24.04"
    "debian_12"
    "centos_7"
    "centos_8"
    "centos_9"
    "rocky_8.4"
    "rocky_8.5"
    "rocky_9.0"
    "almalinux_8.3"
    "almalinux_8.4"
    "almalinux_9.0"
    "openEuler_20.03"
    "openEuler_22.03"
    "euleros_2.0"
)

# Check if OS is in supported list (warn only, do not block)
check_os_support() {
    local supported=false
    local ver
    for ver in "${SUPPORT_OS_VER[@]}"; do
        if [ "${ver}" = "${OS}" ]; then
            supported=true
            break
        fi
    done
    if [ "${supported}" = false ]; then
        shell_log "OS '${OS}' is not in the officially supported list, proceeding anyway..." "WARN"
    fi
}

# Get system architecture and convert to standard format (amd64/arm64)
get_os_arch() {
    local arch
    arch="$(uname -m)"
    case "${arch}" in
        x86_64)
            OS_ARCH="amd64"
            ;;
        aarch64)
            OS_ARCH="arm64"
            ;;
        *)
            shell_log "Unsupported architecture: ${arch}" "ERROR"
            return 1
            ;;
    esac
    shell_log "Architecture: ${OS_ARCH}"
    return 0
}

#----------------------------------------
# Node Exporter Binary Installation
#----------------------------------------
node_exporter_install() {
    shell_log "Begin installing Node Exporter (binary)"

    get_os_arch || return 1

    local pkg_name="${PKG_FILE:-node_exporter-${PKG_VER}.linux-${OS_ARCH}.tar.gz}"
    local tarball="${pkg_name}"
    local install_dir="/usr/local/node_exporter-${PKG_VER}.linux-${OS_ARCH}"
    local legacy_base="${PROXY_URL}/uploads/agent/prom-exporter/linux"

    mkdir -p "${WORK_DIR}"
    cd "${WORK_DIR}" || return 1

    # Download node_exporter binary：优先插件中心目录，失败回退老目录
    if [ -n "${PKG_URL_BASE}" ]; then
        shell_log "Download package from ${PKG_URL_BASE}/${pkg_name}"
        curl -fsS --insecure -o "${tarball}" "${PKG_URL_BASE}/${pkg_name}" || {
            shell_log "Plugin-center path failed, fallback to ${legacy_base}" "WARN"
            curl -fsS --insecure -o "${tarball}" "${legacy_base}/${pkg_name}"
        }
    else
        curl -fsS --insecure -o "${tarball}" "${legacy_base}/${pkg_name}"
    fi
    if [ $? -ne 0 ] || [ ! -s "${tarball}" ]; then
        shell_log "Failed to download node_exporter binary" "ERROR"
        return 1
    fi

    # Extract
    tar -zxf "${tarball}" -C /usr/local/
    if [ $? -ne 0 ]; then
        shell_log "Failed to extract node_exporter" "ERROR"
        return 1
    fi

    ln -s "${install_dir}/" /usr/local/node_exporter -f

    # Create prometheus user if not exists
    if id -u "prometheus" >/dev/null 2>&1; then
        shell_log "User 'prometheus' already exists"
    else
        shell_log "Creating user 'prometheus'"
        useradd prometheus
    fi

    # Configure service based on init system
    if [ "${OS}" = "centos_6" ] || [ "${OS}" = "ubuntu_14.04" ]; then
        # Legacy init.d systems
        curl -fsS --insecure -o /etc/init.d/node_exporter "${PKG_URL_BASE:-${PROXY_URL}/uploads/agent/prom-exporter/linux}/node_exporter.init.d.script" \
            || curl -fsS --insecure -o /etc/init.d/node_exporter "${PROXY_URL}/uploads/agent/prom-exporter/linux/node_exporter.init.d.script"
        chmod +x /etc/init.d/node_exporter
        sed -i "s/--web.listen-address=:[0-9]*/--web.listen-address=:${NODE_EXPORTER_PORT}/g" /etc/init.d/node_exporter
        sed -i "s/DAEMON_ARGS=\"/DAEMON_ARGS=\"--web.listen-address=:${NODE_EXPORTER_PORT} /g" /etc/init.d/node_exporter
        /etc/init.d/node_exporter start
        if [ $? -eq 0 ]; then
            shell_log "Node Exporter binary install succeeded (init.d)"
            if [ "${OS}" = "centos_6" ]; then
                chkconfig --add node_exporter
            fi
            return 0
        else
            shell_log "Node Exporter binary install failed (init.d)" "ERROR"
            return 1
        fi
    else
        # Modern systemd systems
        cat > /lib/systemd/system/node_exporter.service <<EOF
[Unit]
Description=node_exporter
After=network.target

[Service]
Type=simple
User=prometheus
ExecStart=/usr/local/node_exporter/node_exporter --web.listen-address=:${NODE_EXPORTER_PORT}
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF

        systemctl daemon-reload
        systemctl enable node_exporter
        systemctl restart node_exporter
        if [ $? -eq 0 ]; then
            shell_log "Node Exporter binary install succeeded (systemd)"
            return 0
        else
            shell_log "Node Exporter binary install failed (systemd)" "ERROR"
            return 1
        fi
    fi
}

#----------------------------------------
# cAdvisor Binary Installation
#----------------------------------------
cadvisor_install() {
    shell_log "Begin installing cAdvisor (binary)"

    get_os_arch || return 1

    local cadvisor_binary
    if [ "${OS_ARCH}" = "amd64" ]; then
        cadvisor_binary="cadvisor-${CADVISOR_VERSION}-linux-amd64"
    elif [ "${OS_ARCH}" = "arm64" ]; then
        cadvisor_binary="cadvisor-${CADVISOR_VERSION}-linux-arm64"
    else
        shell_log "Unsupported architecture for cAdvisor: ${OS_ARCH}" "ERROR"
        return 1
    fi

    shell_log "Installing cAdvisor for ${OS_ARCH}"

    mkdir -p "${WORK_DIR}"
    cd "${WORK_DIR}" || return 1

    # Download cAdvisor binary
    curl --insecure -o "${cadvisor_binary}" "${PROXY_URL}/uploads/agent/cadvisor/${cadvisor_binary}"
    if [ $? -ne 0 ]; then
        shell_log "Failed to download cAdvisor binary" "ERROR"
        return 1
    fi

    # Install binary
    cp "${cadvisor_binary}" /usr/local/bin/cadvisor
    chmod +x /usr/local/bin/cadvisor

    # Create cadvisor user if not exists
    if ! id -u "cadvisor" >/dev/null 2>&1; then
        useradd -r -s /bin/false cadvisor
    fi

    # Create systemd service file
    cat > /etc/systemd/system/cadvisor.service <<EOF
[Unit]
Description=cAdvisor
After=network.target

[Service]
Type=simple
User=root
ExecStart=/usr/local/bin/cadvisor --port=${CADVISOR_PORT} --logtostderr
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    systemctl enable cadvisor
    systemctl start cadvisor

    if systemctl is-active --quiet cadvisor; then
        shell_log "cAdvisor binary install succeeded, running on port ${CADVISOR_PORT}"
        return 0
    else
        shell_log "cAdvisor binary install failed" "ERROR"
        return 1
    fi
}

#----------------------------------------
# Composite Install Functions
#----------------------------------------

# Binary install: node-exporter only
install_binary() {
    shell_log "Installing node-exporter using binary method"
    node_exporter_install
    return $?
}

# Binary install: node-exporter + cAdvisor
install_all_binary() {
    shell_log "Installing node-exporter and cAdvisor using binary method"

    local rc=0

    node_exporter_install
    if [ $? -ne 0 ]; then
        shell_log "node-exporter binary install failed" "ERROR"
        rc=1
    fi

    cadvisor_install
    if [ $? -ne 0 ]; then
        shell_log "cAdvisor binary install failed" "ERROR"
        rc=1
    fi

    return ${rc}
}

#----------------------------------------
# 安装后自检（统一规范 v4）
#----------------------------------------
# 只判断「服务 active」不够：进程可能活着但端口没监听、指标没暴露。
# 这里直接打指标端点，要求出现 node_cpu_seconds_total 才算真采到。
node_exporter_health_check() {
    local port="${NODE_EXPORTER_PORT:-9101}"
    local i
    command -v curl >/dev/null 2>&1 || {
        shell_log "缺少 curl，跳过指标端点自检" "WARN"
        CHECK="skip"
        return 0
    }
    for i in $(seq 1 15); do
        if curl -fsS "http://127.0.0.1:${port}/metrics" 2>/dev/null | grep -q '^node_cpu_seconds_total'; then
            shell_log "自检通过：http://127.0.0.1:${port}/metrics"
            CHECK="ok"
            return 0
        fi
        sleep 1
    done
    shell_log "自检失败：http://127.0.0.1:${port}/metrics 未取到 node_cpu_seconds_total" "ERROR"
    CHECK="fail"
    return 1
}

# 已安装版本（probe / status 用）
installed_version() {
    local bin
    for bin in /usr/local/node_exporter/node_exporter /usr/local/bin/node_exporter; do
        if [ -x "${bin}" ]; then
            "${bin}" --version 2>/dev/null | head -1 | sed -n 's/.*version[ =]*\([0-9][^ ,]*\).*/\1/p'
            return 0
        fi
    done
    echo ""
}

#----------------------------------------
# Smart Remove Function
#----------------------------------------
smart_remove() {
    shell_log "Smart remove: detecting installed services"

    local node_running=false
    local cadvisor_running=false

    # Check node-exporter service
    if [ "${OS}" = "centos_6" ] || [ "${OS}" = "ubuntu_14.04" ]; then
        if service node_exporter status >/dev/null 2>&1; then
            node_running=true
            shell_log "Detected node-exporter service running (init.d)"
        fi
    else
        if systemctl is-active --quiet node_exporter 2>/dev/null; then
            node_running=true
            shell_log "Detected node-exporter service running (systemd)"
        fi
    fi

    # Check cAdvisor service
    if [ "${OS}" = "centos_6" ] || [ "${OS}" = "ubuntu_14.04" ]; then
        if service cadvisor status >/dev/null 2>&1; then
            cadvisor_running=true
            shell_log "Detected cAdvisor service running (init.d)"
        fi
    else
        if systemctl is-active --quiet cadvisor 2>/dev/null; then
            cadvisor_running=true
            shell_log "Detected cAdvisor service running (systemd)"
        fi
    fi

    # Stop node-exporter
    if [ "${node_running}" = true ]; then
        shell_log "Stopping node-exporter service"
        if [ "${OS}" = "centos_6" ] || [ "${OS}" = "ubuntu_14.04" ]; then
            service node_exporter stop 2>/dev/null || true
            chkconfig node_exporter off 2>/dev/null || true
            update-rc.d node_exporter disable 2>/dev/null || true
        else
            systemctl stop node_exporter 2>/dev/null || true
            systemctl disable node_exporter 2>/dev/null || true
        fi
        shell_log "node-exporter service stopped"
    fi
    rm -f /lib/systemd/system/node_exporter.service /etc/systemd/system/node_exporter.service
    systemctl daemon-reload 2>/dev/null || true
    # 保留 /usr/local/node_exporter* 程序目录：重装直接复用，不影响新装
    rm -f /usr/local/bin/node_exporter 2>/dev/null || true

    # Stop cAdvisor
    if [ "${cadvisor_running}" = true ]; then
        shell_log "Stopping cAdvisor service"
        if [ "${OS}" = "centos_6" ] || [ "${OS}" = "ubuntu_14.04" ]; then
            service cadvisor stop 2>/dev/null || true
            chkconfig cadvisor off 2>/dev/null || true
            update-rc.d cadvisor disable 2>/dev/null || true
        else
            systemctl stop cadvisor 2>/dev/null || true
            systemctl disable cadvisor 2>/dev/null || true
        fi
        shell_log "cAdvisor service stopped"
    fi
    rm -f /etc/systemd/system/cadvisor.service
    systemctl daemon-reload 2>/dev/null || true
    rm -f /usr/local/bin/cadvisor 2>/dev/null || true

    # Report result
    if [ "${node_running}" = false ] && [ "${cadvisor_running}" = false ]; then
        shell_log "No running node-exporter or cAdvisor services detected" "WARN"
        return 1
    else
        shell_log "Smart remove completed successfully"
        return 0
    fi
}

#----------------------------------------
# Actions
#----------------------------------------
do_status() {
    local v state
    v="$(installed_version)"
    PKG_VER="${v}"
    if [ "${OS}" = "centos_6" ] || [ "${OS}" = "ubuntu_14.04" ]; then
        state="$(service node_exporter status >/dev/null 2>&1 && echo running || echo inactive)"
    else
        state="$(systemctl is-active node_exporter 2>/dev/null || echo inactive)"
    fi
    MODE="$([ -n "${v}" ] && echo binary || echo none)"
    CHECK="skip"
    shell_log "version=${v:-none} mode=${MODE} service=${state} port=${NODE_EXPORTER_PORT:-9101}"
    DETAIL="version=${v:-none} mode=${MODE} state=${state} port=${NODE_EXPORTER_PORT:-9101}"
}

do_probe() {
    local v
    v="$(installed_version)"
    CHECK="skip"
    if [ -n "${v}" ]; then
        PKG_VER="${v}"
        echo "node-exporter version ${v}"
        DETAIL="version=${v} mode=binary"
        return 0
    fi
    echo "node-exporter not installed"
    PKG_VER=""
    DETAIL="version=none"
    return 1
}

#----------------------------------------
# Usage
#----------------------------------------
usage() {
    cat <<EOF
Usage: ${SHELL_NAME} <command> <base_url> [version] [pkg_file]

Commands:
  install          - Install node-exporter using binary method
  install-all      - Install node-exporter + cAdvisor using binary method
  remove           - Stop and uninstall node-exporter / cAdvisor services
  status           - Print installed version / service state
  probe            - Print installed version only
  plan             - Print resolved arch / paths / command without changing anything

Arguments:
  base_url             - Proxy server URL (required for install commands)
  version              - Package version (default: ${NODE_EXPORTER_VER})
  pkg_file             - Package file name (default: node_exporter-<version>.linux-<arch>.tar.gz)

Examples:
  ${SHELL_NAME} install http://proxy.example.com 1.9.1
  ${SHELL_NAME} install-all http://proxy.example.com 1.9.1
  ${SHELL_NAME} status
EOF
}

#----------------------------------------
# Main
#----------------------------------------
main() {
    local cmd="$1"
    PROXY_URL="$2"

    # 两种调用约定共存（见文件头注释）：
    #   老监控链路 : install <base> <node_exporter_port> <cadvisor_port>
    #   插件中心   : install <base> <version> <pkg_file>
    if [ -n "${3:-}" ] && printf '%s' "$3" | grep -qE '^[0-9]+$'; then
        NODE_EXPORTER_PORT="${3:-9101}"
        CADVISOR_PORT="${4:-9102}"
    else
        PKG_VER="${3:-${NODE_EXPORTER_VER}}"
        PKG_FILE="${4:-}"
        [ "${PKG_FILE}" = "-" ] && PKG_FILE=""
        NODE_EXPORTER_PORT="${NODE_EXPORTER_PORT:-9101}"
        CADVISOR_PORT="${CADVISOR_PORT:-9102}"
        PKG_URL_BASE="${PROXY_URL}/uploads/agent/node-exporter/${PKG_VER}"
        shell_log "Plugin-center ABI: version=${PKG_VER} pkg_file=${PKG_FILE:-auto}"
    fi

    check_required_commands
    get_os_arch || true

    # status / probe / plan 只读，不需要 root 也不需要建临时目录
    local rc=0
    case "${cmd}" in
        status)
            detect_os; do_status; rc=$? ;;
        probe)
            detect_os; do_probe; rc=$? ;;
        plan)
            detect_os
            shell_log "arch=${OS_ARCH:-unknown} mode=binary port=${NODE_EXPORTER_PORT:-9101} cadvisor_port=${CADVISOR_PORT:-9102}"
            shell_log "pkg=${PKG_URL_BASE:-${PROXY_URL}/uploads/agent/prom-exporter/linux}/${PKG_FILE:-node_exporter-${PKG_VER}.linux-${OS_ARCH:-amd64}.tar.gz}"
            shell_log "cmd=/usr/local/node_exporter/node_exporter --web.listen-address=:${NODE_EXPORTER_PORT:-9101}"
            CHECK="skip"
            DETAIL="arch=${OS_ARCH:-unknown} mode=binary port=${NODE_EXPORTER_PORT:-9101}"
            ;;
        *)
            # 以下动作需要 root
            check_root
            detect_os
            check_os_support
            mkdir -p "${WORK_DIR}"
            trap 'rm -rf "${WORK_DIR}"' EXIT
            case "${cmd}" in
                install)
                    [ -n "${PROXY_URL:-}" ] || { shell_log "缺少 base_url 参数" "ERROR"; rc=2; }
                    if [ ${rc} -eq 0 ]; then
                        install_binary; rc=$?
                        if [ ${rc} -eq 0 ]; then
                            node_exporter_health_check || rc=1
                        else
                            CHECK="fail"
                        fi
                    fi
                    ;;
                install-all)
                    [ -n "${PROXY_URL:-}" ] || { shell_log "缺少 base_url 参数" "ERROR"; rc=2; }
                    if [ ${rc} -eq 0 ]; then
                        install_all_binary; rc=$?
                        if [ ${rc} -eq 0 ]; then
                            node_exporter_health_check || rc=1
                        else
                            CHECK="fail"
                        fi
                    fi
                    ;;
                remove)
                    smart_remove; rc=$?
                    [ ${rc} -eq 0 ] || rc=0   # 没装任何东西不算失败，幂等
                    MODE="none"
                    CHECK="skip"
                    ;;
                *)
                    usage
                    rc=1
                    CHECK="fail"
                    ;;
            esac
            ;;
    esac

    [ "${CHECK}" != "skip" ] || [ "${cmd}" = "remove" ] || true
    result_line ${rc} "${cmd}"
    [ -n "${DETAIL}" ] && echo "OPSANY_DETAIL=${DETAIL}"
    exit ${rc}
}

# Main execution
main "$1" "$2" "$3" "$4"
