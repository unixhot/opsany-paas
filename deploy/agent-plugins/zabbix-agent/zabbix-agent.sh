#!/bin/bash
#******************************************
# Author:       Jason Zhao
# Email:        zhaoshundong@opsany.com
# Organization: https://www.opsany.com/
# Description:  Zabbix Agent 安装脚本（老链路：配置监控 → Zabbix）
#******************************************
# 这条链路由 control 的「配置监控 → Zabbix」调用，ABI 与插件中心 v4 **不同**：
#   zabbix-agent.sh install <zabbix_server_ip> <hostname> <proxy_url> [version]
#   zabbix-agent.sh remove
#   zabbix-agent.sh plan   <zabbix_server_ip> <hostname> <proxy_url> [version]   # 只解析，不安装
#
# 2026-11-24 起改为安装 **agent2 静态包**（与插件中心同一份产物）：
#   <proxy_url>/uploads/agent/zabbix-agent/<version>/zabbix-agent2-<version>-linux-<arch>.tar.gz
# 不再按发行版下发 .deb/.rpm（经典 agent1 的 per-distro 矩阵，包体积大且已停止分发）。
#
# 版本解析顺序：
#   1) 环境变量 ZABBIX_AGENT2_VERSION（运维临时指定）
#   2) <proxy_url>/uploads/agent/zabbix-agent/agent2-VERSIONS.txt（发布时由
#      init_agent_packages.py 生成，每行 `版本 架构列表`）
#   3) 兜底 DEFAULT_VERSION
# 调用方给的 version（control 传 5.0/6.0/6.4/7.0）按主版本匹配；没有同主版本就用最高版本。
#==========================================

CTIME=$(date "+%Y-%m-%d-%H-%M")
SHELL_NAME="zabbix-agent.sh"
SHELL_LOG="/var/log/zabbix-agent.log"
DEFAULT_VERSION="7.0.32"
PKG_BASE="zabbix-agent"
BASE="/etc/zabbix"
CONF="${BASE}/zabbix_agent2.conf"
CONF_D="${BASE}/zabbix_agent2.conf.d"
BIN="/usr/sbin/zabbix_agent2"
UNIT="/etc/systemd/system/zabbix-agent2.service"
SERVICE="zabbix-agent2"
AGENT_PORT=10050
WORK_DIR="/usr/local/src/opsany-zabbix"

shell_log(){
  LOG_INFO=$1
  echo "----------------${CTIME} ${SHELL_NAME} : ${LOG_INFO}----------------"
  { echo "$CTIME ${SHELL_NAME} : ${LOG_INFO}" >> "${SHELL_LOG}"; } 2>/dev/null || true
}

fail(){
  shell_log "$1"
  shell_log "Zabbix Agent Install Failure"
  exit 1
}

detect_arch(){
  case "$(uname -m)" in
    x86_64|amd64)  ARCH="amd64" ;;
    aarch64|arm64) ARCH="arm64" ;;
    *)             ARCH="" ;;
  esac
}

# 从发布清单里挑版本：优先同主版本（7.0.x 对 7.0），否则取最高版本
pick_version(){
  local want="$1" manifest="$2" line ver archs best=""
  if [ ! -s "${manifest}" ]; then
    echo "${want:-${DEFAULT_VERSION}}"
    return 0
  fi
  while IFS=' ' read -r ver archs _rest; do
    case "${ver}" in ""|\#*) continue ;; esac
    # 架构不匹配的行跳过（清单每行形如：7.0.25 amd64,arm64）
    if [ -n "${archs}" ] && ! echo ",${archs}," | grep -q ",${ARCH},"; then
      continue
    fi
    if [ -n "${want}" ] && [ "${ver}" != "${want}" ]; then
      case "${ver}" in "${want}".*) ;; *) continue ;; esac
    fi
    if [ -z "${best}" ]; then
      best="${ver}"
    else
      best=$(printf '%s\n%s\n' "${best}" "${ver}" | sort -V | tail -1)
    fi
  done < "${manifest}"
  if [ -n "${best}" ]; then
    echo "${best}"
  elif [ -n "${want}" ]; then
    echo "${want}"
  else
    echo "${DEFAULT_VERSION}"
  fi
}

# 统一改写 agent2 配置：只替换行首未注释的选项，避免 ServerActive/Server 子串互伤
apply_agent_config(){
  local conf="${CONF}"
  mkdir -p "${BASE}" "${CONF_D}" || return 1
  if [ ! -f "${conf}" ]; then
    cat > "${conf}" <<EOF
Server=127.0.0.1
ServerActive=127.0.0.1
Hostname=$(hostname 2>/dev/null || echo localhost)
Include=${CONF_D}/*.conf
EOF
  else
    cp -a "${conf}" "${conf}.bak.$(date +%Y%m%d%H%M%S)" 2>/dev/null || true
  fi
  sed -i -E "s|^[[:space:]]*Server=.*|Server=${ZABBIX_SERVER},172.17.0.0/16|" "${conf}"
  sed -i -E "s|^[[:space:]]*ServerActive=.*|ServerActive=${ZABBIX_SERVER}|" "${conf}"
  sed -i -E "s|^[[:space:]]*Hostname=.*|Hostname=${AGENT_HOSTNAME}|" "${conf}"
  grep -qE "^[[:space:]]*Hostname=" "${conf}" || echo "Hostname=${AGENT_HOSTNAME}" >> "${conf}"
  grep -qE "^[[:space:]]*Include=" "${conf}" || echo "Include=${CONF_D}/*.conf" >> "${conf}"
  chmod 644 "${conf}"
  shell_log "apply_agent_config ${conf} -> $(grep -E '^Server=' "${conf}" | head -1) | $(grep -E '^ServerActive=' "${conf}" | head -1)"
}

resolve_package(){
  local manifest="${WORK_DIR}/agent2-VERSIONS.txt"
  mkdir -p "${WORK_DIR}"
  if [ -n "${PROXY_URL}" ]; then
    curl -fsS --insecure --connect-timeout 10 -o "${manifest}" \
      "${PROXY_URL%/}/uploads/agent/${PKG_BASE}/agent2-VERSIONS.txt" 2>/dev/null || rm -f "${manifest}"
  fi
  if [ -n "${ZABBIX_AGENT2_VERSION}" ]; then
    PKG_VERSION="${ZABBIX_AGENT2_VERSION}"
  else
    PKG_VERSION="$(pick_version "${ZABBIX_WANT_VERSION}" "${manifest}")"
  fi
  [ -n "${PKG_VERSION}" ] || fail "无法确定 agent2 版本（清单缺失且未指定）"
  # 清单里没有这个版本时，直接把现有版本打出来：最常见的原因是「Zabbix Server 是 6.0，
  # 但发布包里只有 7.0 的 agent2 静态包」——agent 版本不能高于 server 主版本。
  if [ -s "${manifest}" ] && ! grep -qE "^${PKG_VERSION}[[:space:]]" "${manifest}"; then
    shell_log "清单里没有 ${PKG_VERSION} 的 agent2 包（host arch=${ARCH}），现有版本：$(grep -vE '^#|^$' "${manifest}" | tr '
' ' ')"
  fi
  PKG_FILE="zabbix-agent2-${PKG_VERSION}-linux-${ARCH}.tar.gz"
  PKG_URL="${PROXY_URL%/}/uploads/agent/${PKG_BASE}/${PKG_VERSION}/${PKG_FILE}"
}

install_agent2(){
  if [ "$(id -u)" -ne 0 ]; then
    shell_log "must run as root"
    exit 2
  fi
  detect_arch
  [ -n "${ARCH}" ] || fail "不支持的架构：$(uname -m)（agent2 静态包只提供 amd64/arm64）"
  resolve_package
  shell_log "Begin Install Zabbix Agent2: version=${PKG_VERSION} arch=${ARCH}"
  shell_log "Download: ${PKG_URL}"

  local pkg="${WORK_DIR}/${PKG_FILE}" root src state listen ver
  mkdir -p "${WORK_DIR}"
  if ! curl -fsS --insecure --connect-timeout 10 --retry 2 -o "${pkg}" "${PKG_URL}"; then
    fail "下载失败：${PKG_URL}（确认该版本目录下已有 ${PKG_FILE}）"
  fi
  gzip -t "${pkg}" 2>/dev/null || fail "下载到的不是合法的 gzip 包：${pkg}"

  root="$(mktemp -d)"
  tar xzf "${pkg}" -C "${root}" || { rm -rf "${root}"; fail "解压失败：${pkg}"; }
  src="$(find "${root}" -maxdepth 2 -type d -name 'zabbix-agent2-*' | head -1)"
  [ -n "${src}" ] || { rm -rf "${root}"; fail "包内缺少 zabbix-agent2-* 目录"; }

  # 先停经典 agent：两代都监听 10050，不停会起来但端口不监听
  systemctl stop zabbix-agent 2>/dev/null || true
  service zabbix-agent stop >/dev/null 2>&1 || true
  systemctl stop "${SERVICE}" 2>/dev/null || true

  install -d -m 0755 "$(dirname "${BIN}")" "${BASE}" "${CONF_D}"
  install -m 0755 "${src}/sbin/zabbix_agent2" "${BIN}" || { rm -rf "${root}"; fail "安装二进制失败"; }
  apply_agent_config
  if [ -f "${src}/systemd/zabbix-agent2.service" ]; then
    install -m 0644 "${src}/systemd/zabbix-agent2.service" "${UNIT}"
  else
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
  fi
  rm -rf "${root}"

  systemctl daemon-reload
  systemctl enable "${SERVICE}" >/dev/null 2>&1 || true
  systemctl restart "${SERVICE}" || fail "systemctl restart ${SERVICE} 失败（看 journalctl -u ${SERVICE} -n 50）"
  sleep 2

  state="$(systemctl is-active "${SERVICE}" 2>/dev/null)"
  listen="$(ss -lnt 2>/dev/null | awk -v p=":${AGENT_PORT}" '$4 ~ p {print $4; exit}')"
  ver="$("${BIN}" -V 2>&1 | head -1)"
  shell_log "status: service=${state} listen=${listen:-none} version=${ver:-unknown}"
  if [ "${state}" != "active" ] || [ -z "${listen}" ]; then
    fail "agent2 启动异常（service=${state} listen=${listen:-none}），检查 ${CONF} 与 journalctl -u ${SERVICE}"
  fi
  shell_log "Zabbix Agent Install Succeed"
  return 0
}

remove_agent2(){
  systemctl stop "${SERVICE}" 2>/dev/null || true
  systemctl disable "${SERVICE}" 2>/dev/null || true
  rm -f "${UNIT}" "${BIN}"
  systemctl daemon-reload 2>/dev/null || true
  # 配置与日志保留：重装后 Server/Hostname 不用重新下发
  shell_log "Zabbix Agent2 removed（配置保留在 ${BASE}）"
  return 0
}

usage(){
  echo "Usage: $0 install|remove|plan <zabbix_server_ip> <hostname> <proxy_url> [version]"
}

main(){
  local action="$1"
  ZABBIX_SERVER="$2"
  AGENT_HOSTNAME="$3"
  PROXY_URL="$4"
  ZABBIX_WANT_VERSION="$5"

  case "${action}" in
    install)
      [ -n "${ZABBIX_SERVER}" ] || { usage; exit 2; }
      [ -n "${AGENT_HOSTNAME}" ] || { usage; exit 2; }
      [ -n "${PROXY_URL}" ] || { usage; exit 2; }
      install_agent2
      ;;
    plan)
      detect_arch
      [ -n "${ARCH}" ] || fail "不支持的架构：$(uname -m)"
      resolve_package
      echo "arch=${ARCH} version=${PKG_VERSION} package=${PKG_FILE}"
      echo "url=${PKG_URL}"
      echo "conf=${CONF} unit=${UNIT} bin=${BIN} port=${AGENT_PORT}"
      ;;
    remove)
      remove_agent2
      ;;
    *)
      usage
      exit 2
      ;;
  esac
}

main "$1" "$2" "$3" "$4" "$5"
