#!/usr/bin/env bash
# =============================================================================
# Docker Engine 离线二进制安装脚本（独立工具，与 OpsAny / 管控平台无关）
#
# 场景：同网络其它主机想快速装 Docker，直接复用这台机器上已经放好的 docker 离线包。
#
# 一条命令（推荐，不需要任何参数）：
#   curl -fsSL http://<本机地址>/uploads/agent/docker/install.sh | sudo bash
#
# 已安装 Docker 的主机会直接跳过，不会覆盖（确实要强制覆盖用 --force）。
# 离线包地址在部署时已写入脚本（见下方 DEFAULT_BASE），因此不用再传 --base。
#
# 常用参数：
#   -b, --base <url>      离线包目录（默认用脚本内置地址；跨网段/域名不同才需要指定）
#   -v, --version <ver>   要安装的版本（默认 28.4.0，对应 docker-<ver>-<arch>.tgz）
#   -d, --data-root <dir> Docker 数据目录（默认 /var/lib/docker）
#   -m, --mirror <url>    写入 registry-mirrors（可重复，如 https://docker.mirrors.ustc.edu.cn）
#       --force           检测到已安装时仍然覆盖安装
#       --no-start        只安装不启动服务
#       --uninstall       卸载二进制与服务（默认保留数据目录）
#   -h, --help            帮助
#
# 只做二进制部署：不解压到系统包管理器、不依赖外网、不改 /etc/apt 源。
# =============================================================================
set -euo pipefail

DEFAULT_VERSION="28.4.0"
VERSION="${DEFAULT_VERSION}"
# 部署时由 init_agent_packages.py 把占位符替换成实际可访问地址（形如 http://1.2.3.4/uploads/agent/docker）。
# 未被替换时脚本会退回「自身所在目录」推导，管道执行则提示传 --base。
DEFAULT_BASE="__OPSANY_BASE_URL__"
BASE_URL=""
FORCE=0
DATA_ROOT="/var/lib/docker"
MIRRORS=()
DO_START=1
DO_UNINSTALL=0

BIN_DIR="/usr/local/bin"
UNIT_FILE="/etc/systemd/system/dockerd.service"
DAEMON_JSON="/etc/docker/daemon.json"

C_GREEN='\033[0;32m'; C_YELLOW='\033[1;33m'; C_RED='\033[0;31m'; C_RESET='\033[0m'
info()  { printf "${C_GREEN}[INFO]${C_RESET} %s\n" "$*"; }
warn()  { printf "${C_YELLOW}[WARN]${C_RESET} %s\n" "$*"; }
error() { printf "${C_RED}[ERR ]${C_RESET} %s\n" "$*" >&2; }
die()   { error "$*"; exit 1; }

usage() {
	sed -n '2,26p' "$0" 2>/dev/null | sed 's/^# \{0,1\}//' || echo "用法见脚本头部注释"
}

while [ $# -gt 0 ]; do
	case "$1" in
		-b|--base) BASE_URL="${2:-}"; shift 2 ;;
		-v|--version) VERSION="${2:-}"; shift 2 ;;
		-d|--data-root) DATA_ROOT="${2:-}"; shift 2 ;;
		-m|--mirror) MIRRORS+=("${2:-}"); shift 2 ;;
		--force) FORCE=1; shift ;;
		--no-start) DO_START=0; shift ;;
		--uninstall) DO_UNINSTALL=1; shift ;;
		-h|--help) usage; exit 0 ;;
		*) warn "忽略未知参数：$1"; shift ;;
	esac
done

[ "$(id -u)" = "0" ] || die "需要 root 权限：请用 sudo 执行"

arch() {
	case "$(uname -m)" in
		x86_64|amd64) echo amd64 ;;
		aarch64|arm64) echo arm64 ;;
		*) die "不支持的架构：$(uname -m)（仅支持 x86_64 / aarch64）" ;;
	esac
}
ARCH="$(arch)"

# ---------------------------------------------------------------- 卸载
if [ "${DO_UNINSTALL}" = "1" ]; then
	info "停止并移除 dockerd 服务"
	systemctl stop dockerd >/dev/null 2>&1 || true
	systemctl disable dockerd >/dev/null 2>&1 || true
	rm -f "${UNIT_FILE}"
	systemctl daemon-reload >/dev/null 2>&1 || true
	for bin in dockerd docker containerd containerd-shim-runc-v2 ctr docker-proxy docker-init runc; do
		rm -f "${BIN_DIR}/${bin}"
	done
	info "已卸载二进制与服务；数据目录 ${DATA_ROOT} 与 ${DAEMON_JSON} 保留"
	info "如需彻底清理：rm -rf ${DATA_ROOT} ${DAEMON_JSON}"
	exit 0
fi

# ---------------------------------------------------------------- 已安装检测
# 判定标准是「服务端二进制 dockerd 存在」，不是 docker 客户端：
# 只装了 client 的机器仍然需要补 dockerd。已安装直接跳过，避免覆盖用户现有部署。
find_dockerd() {
	for p in /usr/bin/dockerd /usr/local/bin/dockerd /usr/sbin/dockerd; do
		[ -x "${p}" ] && { echo "${p}"; return 0; }
	done
	command -v dockerd 2>/dev/null && return 0
	return 1
}

if EXISTING="$(find_dockerd)"; then
	EXIST_VER="$("${EXISTING}" --version 2>/dev/null | head -1 || true)"
	if [ "${FORCE}" = "0" ]; then
		echo
		info "检测到已安装 Docker，跳过安装"
		echo "  二进制：${EXISTING}"
		echo "  版本：${EXIST_VER:-未知}"
		if command -v systemctl >/dev/null 2>&1; then
			echo "  服务：$(systemctl is-active docker 2>/dev/null || systemctl is-active dockerd 2>/dev/null || echo unknown)"
		fi
		echo
		echo "  如需覆盖为本机的离线包版本，请加 --force："
		echo "    curl -fsSL <脚本地址> | sudo bash -s -- --force"
		exit 0
	fi
	warn "已安装 Docker（${EXIST_VER:-未知}），按 --force 继续覆盖安装"
fi

# ---------------------------------------------------------------- 包地址
TAR_NAME="docker-${VERSION}-${ARCH}.tgz"
TAR_URL="${BASE_URL%/}/${TAR_NAME}"
if [ -r /proc/self/fd/0 ] && [ -t 0 ]; then :; fi

# 管道执行时无法从 $0 推导目录，必须显式给 --base
if [ -z "${BASE_URL}" ]; then
	# 1) 部署时写入的内置地址（正常情况走这里，一行命令不用带参数）
	if [ -n "${DEFAULT_BASE}" ] && [ "${DEFAULT_BASE%%__*}" != "" ]; then
		BASE_URL="${DEFAULT_BASE}"
		TAR_URL="${BASE_URL%/}/${TAR_NAME}"
		info "使用脚本内置离线包地址：${BASE_URL}"
	# 2) 退路：脚本以文件方式执行时，用其所在目录
	elif [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
		BASE_URL="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
		TAR_URL="${BASE_URL}/${TAR_NAME}"
		info "未指定 --base，使用脚本所在目录：${BASE_URL}"
	else
		die "无法定位离线包目录：请用 --base 指定，例如：
  curl -fsSL http://<host>/uploads/agent/docker/install.sh | sudo bash -s -- --base http://<host>/uploads/agent/docker"
	fi
fi

info "版本 ${VERSION} / 架构 ${ARCH}"
info "离线包：${TAR_URL}"

TMP="$(mktemp -d)"
trap 'rm -rf "${TMP}"' EXIT

# ---------------------------------------------------------------- 下载
if [ -f "${TAR_URL}" ]; then
	cp -f "${TAR_URL}" "${TMP}/${TAR_NAME}"
else
	command -v curl >/dev/null 2>&1 || die "缺少 curl，无法下载离线包"
	curl -fsSL --insecure -o "${TMP}/${TAR_NAME}" "${TAR_URL}" \
		|| die "下载失败：${TAR_URL}（确认同一网络可访问、文件名与版本一致）"
fi
SIZE="$(du -h "${TMP}/${TAR_NAME}" | awk '{print $1}')"
info "下载完成：${SIZE}"

# ---------------------------------------------------------------- 解压与安装
tar -xzf "${TMP}/${TAR_NAME}" -C "${TMP}" || die "解压失败：包可能不完整"
SRC_DIR="$(find "${TMP}" -maxdepth 2 -type d -name docker | head -1)"
[ -n "${SRC_DIR}" ] || die "包结构异常：未找到 docker/ 目录"

info "安装二进制到 ${BIN_DIR}（覆盖同名的旧二进制）"
install -d "${BIN_DIR}"
for bin in "${SRC_DIR}"/*; do
	[ -f "${bin}" ] || continue
	install -m 0755 "${bin}" "${BIN_DIR}/$(basename "${bin}")"
done
"${BIN_DIR}/dockerd" --version | head -1

# ---------------------------------------------------------------- 配置
install -d "$(dirname "${DAEMON_JSON}")"
if [ -s "${DAEMON_JSON}" ]; then
	warn "已存在 ${DAEMON_JSON}，保留原配置不覆盖"
else
	{
		printf '{\n'
		printf '  "data-root": "%s",\n' "${DATA_ROOT}"
		printf '  "log-driver": "json-file",\n'
		printf '  "log-opts": { "max-size": "100m", "max-file": "3" },\n'
		if [ "${#MIRRORS[@]}" -gt 0 ]; then
			printf '  "registry-mirrors": ['
			first=1
			for m in "${MIRRORS[@]}"; do
				[ $first -eq 1 ] || printf ', '
				printf '"%s"' "$m"
				first=0
			done
			printf '],\n'
		fi
		printf '  "live-restore": true\n'
		printf '}\n'
	} >"${DAEMON_JSON}"
	info "写入 ${DAEMON_JSON}"
fi
install -d "${DATA_ROOT}"

# ---------------------------------------------------------------- systemd
if ! command -v systemctl >/dev/null 2>&1; then
	warn "未检测到 systemd：二进制已安装，请自行以 ${BIN_DIR}/dockerd 启动"
	exit 0
fi

cat >"${UNIT_FILE}" <<EOF
[Unit]
Description=Docker Application Container Engine
Documentation=https://docs.docker.com
After=network-online.target docker.socket firewalld.service containerd.service time-set.target
Wants=network-online.target
Requires=containerd.service

[Service]
Type=notify
ExecStart=${BIN_DIR}/dockerd --config-file ${DAEMON_JSON}
ExecReload=/bin/kill -s HUP \$MAINPID
TimeoutStartSec=0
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

# 静态包里自带 containerd，单独给一个 unit（dockerd 默认通过 socket 连它）
cat >"/etc/systemd/system/containerd.service" <<EOF
[Unit]
Description=containerd container runtime
After=network-online.target

[Service]
ExecStartPre=-/sbin/modprobe overlay
ExecStart=${BIN_DIR}/containerd
Delegate=yes
KillMode=process
Restart=always
LimitNOFILE=infinity
LimitNPROC=infinity
LimitCORE=infinity
TasksMax=infinity

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable containerd dockerd >/dev/null 2>&1 || true

if [ "${DO_START}" = "0" ]; then
	info "已安装并设为开机自启，但按 --no-start 未启动服务"
	exit 0
fi

info "启动 containerd / dockerd"
systemctl restart containerd
systemctl restart dockerd

for i in $(seq 1 15); do
	if systemctl is-active --quiet dockerd; then break; fi
	sleep 1
done

if systemctl is-active --quiet dockerd && "${BIN_DIR}/docker" version >/dev/null 2>&1; then
	echo
	info "安装成功"
	"${BIN_DIR}/docker" version --format '  Client {{.Client.Version}} / Server {{.Server.Version}}'
	echo "  数据目录：${DATA_ROOT}"
	echo "  配置：${DAEMON_JSON}"
	echo "  提示：当前用户可能还不在 docker 组，非 root 使用需执行"
	echo "        groupadd -f docker && usermod -aG docker \$USER && newgrp docker"
else
	error "dockerd 未正常启动，排查："
	echo "  systemctl status dockerd --no-pager -l"
	echo "  journalctl -u dockerd -n 50 --no-pager"
	exit 1
fi
