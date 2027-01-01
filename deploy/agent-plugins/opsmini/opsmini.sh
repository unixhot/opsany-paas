#!/usr/bin/env bash
# =============================================================================
# OpsMini Agent 安装脚本（插件中心，统一 ABI v4）
#
#   opsmini.sh install <base_url> <version> <pkg_file> [--server-addr host:port] [--token xxx]
#   opsmini.sh plan    <base_url> <version> <pkg_file> [--server-addr ...] [--token ...]
#   opsmini.sh remove | status | probe
#
# 与「管控平台 → 主机管理 → 添加主机 → 自定义添加 → 纳管类型 OpsMini」等价：
# 装完之后主机以 OpsMini 方式接入 OpsAnt，区别只是插件中心可以一次选多台。
#
# 结束打印（ABI v4 契约，管控平台 / opsant 只认这两行）：
#   OPSANY_RESULT=success action=install plugin=opsmini version=1.5.0 mode=binary arch=amd64 check=ok
#   OPSANY_DETAIL=mode=binary arch=amd64 service=active config=/etc/opsmini/config.yaml server=1.2.3.4:4507
#
# 包命名：opsmini-v<version>-linux-<arch>（不带 v 的也认），裸二进制。
# 只做二进制部署，不涉及 docker。
# =============================================================================
set -uo pipefail

PLUGIN="opsmini"
INSTALL_BIN="/usr/local/bin/opsmini"
CONFIG_DIR="/etc/opsmini"
CONFIG_FILE="${CONFIG_DIR}/config.yaml"
DATA_DIR="/var/lib/opsmini"
SERVICE="opsmini"
UNIT_FILE="/etc/systemd/system/${SERVICE}.service"

ACTION="${1:-}"
BASE_URL="${2:-}"
VERSION="${3:-}"
PKG_FILE="${4:-}"
shift 4 2>/dev/null || true

SERVER_ADDR=""
SERVER_TOKEN=""
while [ $# -gt 0 ]; do
	case "$1" in
		--server-addr) SERVER_ADDR="${2:-}"; shift 2 ;;
		--token|--server-token) SERVER_TOKEN="${2:-}"; shift 2 ;;
		*) shift ;;
	esac
done

# ------------------------------------------------------------------ 工具函数
pkg_arch() {
	case "$(uname -m)" in
		x86_64|amd64) echo amd64 ;;
		aarch64|arm64) echo arm64 ;;
		armv7l|armv6l) echo unsupported ;;
		*) echo unknown ;;
	esac
}

out_fail() { # <rc> <reason>
	echo "OPSANY_RESULT=failed action=${ACTION:-install} plugin=${PLUGIN} version=${VERSION:-unknown} mode=binary arch=${ARCH:-unknown} check=fail rc=${1} reason=${2}"
	echo "OPSANY_DETAIL=mode=binary arch=${ARCH:-unknown} config=${CONFIG_FILE} server=${SERVER_ADDR:-none}"
	exit "${1}"
}

out_ok() { # <check>
	echo "OPSANY_RESULT=success action=${ACTION:-install} plugin=${PLUGIN} version=${VERSION:-unknown} mode=binary arch=${ARCH} check=${1:-ok}"
	echo "OPSANY_DETAIL=mode=binary arch=${ARCH} service=$(service_state) config=${CONFIG_FILE} server=${SERVER_ADDR:-none}"
	exit 0
}

service_state() {
	if command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet "${SERVICE}" 2>/dev/null; then
		echo active
	else
		echo inactive
	fi
}

installed_version() {
	[ -x "${INSTALL_BIN}" ] || { echo ""; return; }
	"${INSTALL_BIN}" -version 2>/dev/null | head -1 | grep -oE 'v?[0-9]+(\.[0-9]+)+' | head -1
}

ARCH="$(pkg_arch)"

# ------------------------------------------------------------------ probe
if [ "${ACTION}" = "probe" ]; then
	V="$(installed_version)"
	if [ -n "${V}" ]; then
		echo "OPSANY_RESULT=success action=probe plugin=${PLUGIN} version=${V#v} mode=binary arch=${ARCH} check=ok"
		echo "OPSANY_DETAIL=mode=binary arch=${ARCH} service=$(service_state) config=${CONFIG_FILE}"
		exit 0
	fi
	echo "OPSANY_RESULT=failed action=probe plugin=${PLUGIN} version=unknown mode=binary arch=${ARCH} check=fail rc=4 reason=not_installed"
	echo "OPSANY_DETAIL=mode=binary arch=${ARCH} service=inactive"
	exit 4
fi

# ------------------------------------------------------------------ status
if [ "${ACTION}" = "status" ]; then
	echo "plugin=${PLUGIN}"
	echo "arch=${ARCH}"
	echo "installed=$( [ -x "${INSTALL_BIN}" ] && echo yes || echo no )"
	echo "version=$(installed_version)"
	echo "service=$(service_state)"
	echo "config=${CONFIG_FILE}"
	echo "server_addr=$(grep -E '^[[:space:]]*server_addr:' "${CONFIG_FILE}" 2>/dev/null | head -1 | sed 's/.*server_addr:[[:space:]]*//; s/"//g')"
	echo "OPSANY_RESULT=success action=status plugin=${PLUGIN} version=$(installed_version) mode=binary arch=${ARCH} check=ok"
	echo "OPSANY_DETAIL=mode=binary arch=${ARCH} service=$(service_state) config=${CONFIG_FILE}"
	exit 0
fi

# ------------------------------------------------------------------ remove
if [ "${ACTION}" = "remove" ]; then
	if command -v systemctl >/dev/null 2>&1; then
		systemctl stop "${SERVICE}" >/dev/null 2>&1
		systemctl disable "${SERVICE}" >/dev/null 2>&1
	fi
	rm -f "${UNIT_FILE}"
	command -v systemctl >/dev/null 2>&1 && systemctl daemon-reload >/dev/null 2>&1
	rm -f "${INSTALL_BIN}"
	# 保留 ${CONFIG_DIR} 与 ${DATA_DIR}：配置与纳管记录属于平台资产，重装复用
	echo "OPSANY_RESULT=success action=remove plugin=${PLUGIN} version=$(installed_version) mode=binary arch=${ARCH} check=ok"
	echo "OPSANY_DETAIL=mode=binary arch=${ARCH} service=inactive config=${CONFIG_FILE} kept_data=${DATA_DIR}"
	exit 0
fi

# ------------------------------------------------------------------ plan / install
if [ "${ACTION}" != "install" ] && [ "${ACTION}" != "plan" ]; then
	out_fail 2 "unknown_action"
fi

[ -n "${BASE_URL}" ] || out_fail 3 "missing_base_url"
[ "${ARCH}" = "unsupported" ] && out_fail 5 "arch_not_supported"
[ "${ARCH}" = "unknown" ] && out_fail 5 "arch_unknown"

# 包名推导：优先用调用方给的，其次按 opsmini 发布命名（opsmini-v<ver>-linux-<arch>）
if [ -z "${PKG_FILE}" ] || [ "${PKG_FILE}" = "-" ]; then
	for name in "opsmini-${VERSION}-linux-${ARCH}" "opsmini-v${VERSION}-linux-${ARCH}"; do
		PKG_FILE="${name}"
		break
	done
fi
PKG_URL="${BASE_URL%/}/uploads/agent/${PLUGIN}/${VERSION}/${PKG_FILE}"

if [ "${ACTION}" = "plan" ]; then
	echo "plugin=${PLUGIN} version=${VERSION} arch=${ARCH}"
	echo "pkg_url=${PKG_URL}"
	echo "install_bin=${INSTALL_BIN} config=${CONFIG_FILE} data=${DATA_DIR} service=${SERVICE}"
	[ -n "${SERVER_ADDR}" ] && echo "server_addr=${SERVER_ADDR}" || echo "server_addr=(未指定，安装后不接入 OpsAnt)"
	echo "OPSANY_RESULT=success action=plan plugin=${PLUGIN} version=${VERSION} mode=binary arch=${ARCH} check=ok"
	echo "OPSANY_DETAIL=mode=binary arch=${ARCH} service=inactive config=${CONFIG_FILE}"
	exit 0
fi

# --- 1) 下载
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT
if ! curl -fsSL --insecure -o "${TMP}/opsmini" "${PKG_URL}"; then
	out_fail 6 "download_failed"
fi
chmod +x "${TMP}/opsmini"
if ! "${TMP}/opsmini" -version >/dev/null 2>&1; then
	out_fail 7 "binary_unusable"
fi

# --- 2) 落盘
mkdir -p "${CONFIG_DIR}" "${DATA_DIR}"
# 升级场景：服务在跑先停，避免替换中的二进制被占用
if command -v systemctl >/dev/null 2>&1; then
	systemctl stop "${SERVICE}" >/dev/null 2>&1
fi
install -m 0755 "${TMP}/opsmini" "${INSTALL_BIN}"

# --- 3) 配置（保留已有的人工配置，只补/改 agent 段）
if [ ! -f "${CONFIG_FILE}" ]; then
	cat >"${CONFIG_FILE}" <<EOF
server:
  host: "0.0.0.0"
  port: 8888
database:
  path: "${DATA_DIR}/opsmini.db"
log:
  level: error
  path: ""
agent:
  server_addr: ""
  server_token: ""
  heartbeat_seconds: 30
EOF
fi

set_agent_kv() { # <key> <value>
	local key=$1 value=$2
	if grep -qE "^[[:space:]]*${key}:" "${CONFIG_FILE}"; then
		# 用 | 作分隔，避免 server_addr 里的 / 干扰
		sed -i -E "s|^([[:space:]]*${key}:[[:space:]]*).*|\1\"${value}\"|" "${CONFIG_FILE}"
	else
		sed -i -E "s|^agent:[[:space:]]*$|agent:\n  ${key}: \"${value}\"|" "${CONFIG_FILE}"
	fi
}

if [ -n "${SERVER_ADDR}" ]; then
	set_agent_kv "server_addr" "${SERVER_ADDR}"
fi
if [ -n "${SERVER_TOKEN}" ]; then
	set_agent_kv "server_token" "${SERVER_TOKEN}"
fi

# --- 4) systemd
cat >"${UNIT_FILE}" <<EOF
[Unit]
Description=OpsMini Agent
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=${INSTALL_BIN} -config ${CONFIG_FILE}
WorkingDirectory=${DATA_DIR}
Restart=always
RestartSec=5
LimitNOFILE=65535

[Install]
WantedBy=multi-user.target
EOF

if ! command -v systemctl >/dev/null 2>&1; then
	out_fail 8 "systemd_missing"
fi
systemctl daemon-reload >/dev/null 2>&1
systemctl enable "${SERVICE}" >/dev/null 2>&1
systemctl restart "${SERVICE}" >/dev/null 2>&1
sleep 3

# --- 5) 自检：进程活着 + 配置写对（只看 systemctl 退出码不算成功）
STATE="$(service_state)"
if [ "${STATE}" != "active" ]; then
	out_fail 9 "service_not_active"
fi
if [ -n "${SERVER_ADDR}" ] && ! grep -q "${SERVER_ADDR}" "${CONFIG_FILE}"; then
	out_fail 10 "config_not_applied"
fi
V="$(installed_version)"
[ -n "${V}" ] || out_fail 11 "version_probe_failed"

VERSION="${V#v}"
out_ok ok
