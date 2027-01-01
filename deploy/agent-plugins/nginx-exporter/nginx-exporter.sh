#!/bin/bash
#******************************************
# Prometheus Exporter 插件包安装脚本（opsant 插件中心标准 ABI）
#
# Proxy 实际调用方式（见 proxy/core/celery_plugin_component.py::_install_command_by_base）：
#   /bin/bash /usr/local/<code>.sh install <base_url> <version> <pkg_file>
#   /bin/bash /usr/local/<code>.sh remove
# 成功判定：脚本输出里出现 OPSANY_RESULT=success（与 node-exporter 一致）。
#
# 设计要点：
#   1. 同一份脚本内容按包名复制（mysqld-exporter.sh / redis-exporter.sh / ...），
#      靠自身文件名推断装哪个 exporter，避免四份脚本各自漂移。
#   2. 包文件由 Proxy 按 {base}/uploads/agent/<code>/<version>/<pkg_file> 提供，
#      脚本自己下载 —— 与 node-exporter 同一条链路。
#   3. 连接信息统一放 /etc/<code>/exporter.env，systemd 用 EnvironmentFile 注入
#      （DATA_SOURCE_NAME / REDIS_ADDR / MONGODB_URI 都是 exporter 官方环境变量），
#      平台下发配置时只重写这一个文件，不用改 unit。
#******************************************

CTIME=$(date "+%Y-%m-%d-%H-%M")
SHELL_NAME=$(basename "$0")
PKG=$(basename "$0" .sh)          # mysqld-exporter / redis-exporter / ...
SHELL_LOG="/usr/local/${PKG}.install.log"

shell_log(){
  echo "<------> $CTIME ${SHELL_NAME} : $1 <------>"
  echo "$CTIME ${SHELL_NAME} : $1" >> ${SHELL_LOG} 2>/dev/null || true
}

fail(){
  shell_log "ERROR: $1"
  echo "OPSANY_RESULT=failed"
  exit 1
}

get_os_arch() {
    local raw
    raw=$(uname -m)
    case "$raw" in
        x86_64|amd64)  OS_ARCH="amd64" ;;
        aarch64|arm64) OS_ARCH="arm64" ;;
        *) fail "Unsupported architecture: $raw" ;;
    esac
}

# ---------- 每个 exporter 的元数据 ----------
case "$PKG" in
  mysqld-exporter)
    BIN_NAME="mysqld_exporter";  DEFAULT_PORT=9104;  TARBALL_PREFIX="mysqld_exporter"
    ;;
  redis-exporter)
    # 官方包名带 v 前缀：redis_exporter-v1.86.0.linux-amd64.tar.gz
    BIN_NAME="redis_exporter";   DEFAULT_PORT=9121;  TARBALL_PREFIX="redis_exporter-v"
    ;;
  mongodb-exporter)
    BIN_NAME="mongodb_exporter"; DEFAULT_PORT=9103;  TARBALL_PREFIX="mongodb_exporter"
    ;;
  consul-exporter)
    BIN_NAME="consul_exporter";  DEFAULT_PORT=9107; TARBALL_PREFIX="consul_exporter-"
    ;;
  nginx-exporter)
    BIN_NAME="nginx-prometheus-exporter"; DEFAULT_PORT=9113; TARBALL_PREFIX="nginx-prometheus-exporter_"
    ;;
  rabbitmq-exporter)
    # RabbitMQ 用官方内置的 prometheus 插件，没有独立二进制
    BIN_NAME=""; DEFAULT_PORT=15692; TARBALL_PREFIX=""
    ;;
  *)
    fail "Unknown exporter package: $PKG"
    ;;
esac

CONF_DIR="/etc/${PKG}"
SERVICE="${PKG}"
INSTALL_DIR="/usr/local/${PKG}"
UNIT_FILE="/etc/systemd/system/${PKG}.service"

install_exporter(){
  local base_url="$1"
  local version="$2"
  local pkg_file="$3"

  if [ "$PKG" = "rabbitmq-exporter" ]; then
    if ! command -v rabbitmq-plugins >/dev/null 2>&1; then
      fail "rabbitmq-plugins not found, is RabbitMQ installed on this host?"
    fi
    shell_log "enabling rabbitmq_prometheus plugin"
    rabbitmq-plugins enable rabbitmq_prometheus || fail "enable rabbitmq_prometheus failed"
    sleep 2
    if curl -s -m 5 "http://127.0.0.1:${DEFAULT_PORT}/metrics" >/dev/null 2>&1; then
      shell_log "endpoint up on :${DEFAULT_PORT}"
    else
      shell_log "WARN: :${DEFAULT_PORT}/metrics not reachable yet"
    fi
    echo "OPSANY_RESULT=success"
    return 0
  fi

  get_os_arch
  mkdir -p "${INSTALL_DIR}" "${CONF_DIR}"

  # 包文件名没给（"-" 或空）时按各项目官方命名规则拼一个
  if [ -z "$pkg_file" ] || [ "$pkg_file" = "-" ]; then
    if [ "$PKG" = "nginx-exporter" ]; then
      pkg_file="nginx-prometheus-exporter_${version}_linux_${OS_ARCH}.tar.gz"
    else
      pkg_file="${TARBALL_PREFIX}${version}.linux-${OS_ARCH}.tar.gz"
    fi
  fi

  # 同版本通常同时上传 amd64 / arm64 两个包，Proxy 只传一个 pkg_file 过来；
  # 目标机架构与文件名不符时自动换另一个（否则 arm64 机器会装上 amd64 二进制）
  if ! echo "$pkg_file" | grep -q "$OS_ARCH"; then
    if [ "$OS_ARCH" = "arm64" ]; then
      pkg_file=$(echo "$pkg_file" | sed 's/amd64/arm64/')
    else
      pkg_file=$(echo "$pkg_file" | sed 's/arm64/amd64/')
    fi
    shell_log "package arch mismatch, switch to ${pkg_file}"
  fi

  local url="${base_url}/uploads/agent/${PKG}/${version}/${pkg_file}"
  shell_log "downloading ${url}"
  rm -f "/tmp/${pkg_file}"
  curl -s --insecure -o "/tmp/${pkg_file}" "$url" || fail "download failed: ${url}"
  [ -s "/tmp/${pkg_file}" ] || fail "downloaded package is empty: ${url}"

  shell_log "extracting ${pkg_file}"
  # 官方 release 有两种布局：带顶层版本目录（mysqld/redis/mongodb/consul）与
  # 根目录直出（nginx-prometheus-exporter）。先解到临时目录，按带目录布局
  # （--strip-components=1）尝试，没解出目标二进制再按平铺布局重解，最后用
  # install 覆盖到安装目录。
  # ⚠️ 不能直接解到 ${INSTALL_DIR} 再判断「二进制是否存在」：升级场景旧版本
  #    二进制还在，根目录直出的包用 --strip-components=1 会丢掉顶层二进制，
  #    存在性判断却当成功，导致升级后实际仍运行旧二进制（nginx-exporter 1.4→1.5）。
  local tmpdir="${INSTALL_DIR}/.extract.tmp"
  rm -rf "${tmpdir}" && mkdir -p "${tmpdir}"
  if ! tar -zxf "/tmp/${pkg_file}" -C "${tmpdir}" --strip-components=1 2>/dev/null \
      || [ ! -f "${tmpdir}/${BIN_NAME}" ]; then
    rm -rf "${tmpdir}" && mkdir -p "${tmpdir}"
    tar -zxf "/tmp/${pkg_file}" -C "${tmpdir}" || { rm -rf "${tmpdir}"; fail "extract package failed"; }
  fi
  [ -f "${tmpdir}/${BIN_NAME}" ] || { rm -rf "${tmpdir}"; fail "binary not found in package: ${pkg_file}"; }
  install -m 755 "${tmpdir}/${BIN_NAME}" "${INSTALL_DIR}/${BIN_NAME}" || { rm -rf "${tmpdir}"; fail "install binary failed"; }
  rm -rf "${tmpdir}"
  chmod +x "${INSTALL_DIR}/${BIN_NAME}" 2>/dev/null
  [ -x "${INSTALL_DIR}/${BIN_NAME}" ] || fail "binary not found: ${INSTALL_DIR}/${BIN_NAME}"

  # 连接配置文件：已存在就不覆盖（平台下发过的账号密码比空文件重要）
  if [ ! -f "${CONF_DIR}/exporter.env" ]; then
    : > "${CONF_DIR}/exporter.env"
    chmod 600 "${CONF_DIR}/exporter.env"
    shell_log "created ${CONF_DIR}/exporter.env (waiting for platform config)"
  fi

  # 启动包装脚本：从 exporter.env 读取端口与（MySQL 0.19+ 的）连接参数。
  # 1) 端口由平台下发的 EXPORTER_PORT 决定，避免固定 DEFAULT_PORT 与管控侧 bind_port 不一致；
  # 2) mysqld_exporter 0.19 起不再读取 DATA_SOURCE_NAME，改用
  #    --mysqld.address/--mysqld.username + MYSQLD_EXPORTER_PASSWORD 环境变量。
  cat > "${INSTALL_DIR}/run.sh" <<EOF
#!/bin/sh
# 环境变量由 systemd EnvironmentFile 注入（值里可能含括号，不能直接用 sh source）
PORT="\${EXPORTER_PORT:-${DEFAULT_PORT}}"
case "${PKG}" in
  mysqld-exporter)
    exec "${INSTALL_DIR}/${BIN_NAME}" --web.listen-address=":\${PORT}" \
      --mysqld.address="\${MYSQLD_ADDRESS:-127.0.0.1:3306}" \
      --mysqld.username="\${MYSQLD_USERNAME:-root}"
    ;;
  consul-exporter)
    exec "${INSTALL_DIR}/${BIN_NAME}" --web.listen-address=":\${PORT}" \
      --consul.server="\${CONSUL_HTTP_ADDR:-http://127.0.0.1:8500}"
    ;;
  nginx-exporter)
    exec "${INSTALL_DIR}/${BIN_NAME}" --web.listen-address=":\${PORT}" \
      --nginx.scrape-uri="\${NGINX_SCRAPE_URI:-http://127.0.0.1/stub_status}"
    ;;
  *)
    exec "${INSTALL_DIR}/${BIN_NAME}" --web.listen-address=":\${PORT}"
    ;;
esac
EOF
  chmod +x "${INSTALL_DIR}/run.sh"

  cat > "${UNIT_FILE}" <<EOF
[Unit]
Description=Prometheus ${PKG}
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
EnvironmentFile=-${CONF_DIR}/exporter.env
ExecStart=${INSTALL_DIR}/run.sh
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

  systemctl daemon-reload
  systemctl enable "${SERVICE}" >/dev/null 2>&1
  systemctl restart "${SERVICE}"
  sleep 2
  if systemctl is-active --quiet "${SERVICE}"; then
    shell_log "${PKG} v${version} started on :${DEFAULT_PORT}"
  else
    # 起不来也要给可诊断信息；但仍按脚本约定返回 success 由平台侧判运行态
    shell_log "WARN: ${SERVICE} not active, see: journalctl -u ${SERVICE} -n 30"
  fi
  echo "OPSANY_RESULT=success"
}

uninstall_exporter(){
  if [ "$PKG" = "rabbitmq-exporter" ]; then
    shell_log "disabling rabbitmq_prometheus plugin"
    rabbitmq-plugins disable rabbitmq_prometheus || shell_log "WARN: disable plugin failed"
    echo "OPSANY_RESULT=success"
    return 0
  fi
  systemctl stop "${SERVICE}" >/dev/null 2>&1
  systemctl disable "${SERVICE}" >/dev/null 2>&1
  rm -f "${UNIT_FILE}"
  systemctl daemon-reload
  rm -rf "${INSTALL_DIR}"
  # 保留 CONF_DIR：重装后连接配置还在，不用重新下发
  shell_log "${PKG} uninstalled (kept ${CONF_DIR})"
  echo "OPSANY_RESULT=success"
}

status_exporter(){
  if [ "$PKG" = "rabbitmq-exporter" ]; then
    rabbitmq-plugins list 2>/dev/null | grep -q "rabbitmq_prometheus" \
      && shell_log "rabbitmq_prometheus enabled" || shell_log "rabbitmq_prometheus disabled"
    return 0
  fi
  if systemctl is-active --quiet "${SERVICE}"; then
    shell_log "${PKG} is running"
    "${INSTALL_DIR}/${BIN_NAME}" --version 2>/dev/null | head -1
  else
    shell_log "${PKG} is not running"
  fi
}

case "$1" in
  install)          install_exporter "$2" "$3" "$4" ;;
  remove|uninstall) uninstall_exporter ;;
  status)           status_exporter ;;
  *)                echo "usage: $0 <install|remove|status> [base_url] [version] [pkg_file]"; exit 1 ;;
esac

exit 0
