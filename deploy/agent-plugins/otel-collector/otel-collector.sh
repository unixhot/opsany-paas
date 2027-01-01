#!/bin/bash
# ---------------------------------------------------------------------------
# OpenTelemetry Collector（主机侧采集器）安装脚本（Linux）
#
# 定位：可观测平台的「主机接入」，装在被观测主机上。
#   1) 给本机应用一个本地 OTLP 端点（应用只认 localhost，不暴露公网）
#   2) 默认采集主机指标 hostmetrics（CPU/内存/磁盘/网络/负载/进程）
#   3) 可选叠加数据库/中间件采集（MySQL/Redis/MongoDB/RabbitMQ/Kafka）
#   4) 统一转发到平台网关 Collector（OTLP/HTTP），带磁盘队列与失败重试
#
# ABI（与 deploy/agent-plugins/PLUGIN-ABI.md 一致，位置参数不可改）：
#   otel-collector.sh install <base_url> <version> <pkg_file> [endpoint]
#   otel-collector.sh remove
#   otel-collector.sh status
#   otel-collector.sh probe
#   otel-collector.sh test           # 发一条自检 span，验证接入链路
#   otel-collector.sh plan           # 只打印将要执行的安装计划
#
# endpoint（平台网关地址，形如 http://1.2.3.4:4318）解析顺序：
#   位置参数 4 > 环境变量 OBSERVE_OTLP_ENDPOINT > /etc/opsany/otel-collector/agent.env
#   > 默认 http://127.0.0.1:4318（网关与采集器同机）
#
# 安装形态：**只支持二进制部署，不做容器化**（v4 起彻底移除 Docker 分支）。
#   历史行为曾是「有 docker 就装容器」，结果是同一批主机出现两种形态、
#   端口/挂载/权限各不一样，排障时无法复现，平台侧统一按二进制装。
# 端口：OTEL_AGENT_GRPC_PORT / OTEL_AGENT_HTTP_PORT / OTEL_AGENT_HEALTH_PORT
#       （默认 4317 / 4318 / 13133；与平台网关同机时务必错开）
# 主机指标：默认开启 hostmetrics（CPU/内存/磁盘/网络/负载/进程，30s 一次）；
#           OTEL_AGENT_HOST_METRICS=0 可关闭。采集器都装了不采主机指标没有意义。
# 附加配置：OTEL_AGENT_EXTRA_CONF=<宿主机 yaml 路径> 叠加数据库/中间件 receiver；
#           =off 移除；不设置则沿用 /etc/opsany/otel-collector/extra.yaml。
#           模板见 install/conf/otel-collector/extra-<类型>.yaml。
#
# 收尾统一结果行（proxy 靠它判定成败）：
#   OPSANY_RESULT=success|failed action=<install|remove|status|probe|test> plugin=otel-collector version=<ver>
# ---------------------------------------------------------------------------
set -uo pipefail

PLUGIN="otel-collector"
SERVICE="opsany-otel-agent"
HOME_DIR="/usr/local/otelcol-contrib"
ETC_DIR="/etc/opsany/otel-collector"
DATA_DIR="/var/lib/otelcol-agent"
LOG_DIR="/var/log/otelcol-agent"
CFG_FILE="${ETC_DIR}/config.yaml"
ENV_FILE="${ETC_DIR}/agent.env"
EXTRA_CONF="${ETC_DIR}/extra.yaml"
UNIT_FILE="/etc/systemd/system/${SERVICE}.service"

# 默认版本取官方最新稳定 release（0.166.0 目前只有 nightly，没有二进制发布包，
# 所以二进制部署统一用 0.165.0；平台下发时会带具体 version，这里只是兜底）。
DEFAULT_VERSION="0.165.0"

VERSION=""
MODE=""
RC=0
ARCH="unknown"
CHECK="skip"
DETAIL=""
ENDPOINT=""
GRPC_PORT="${OTEL_AGENT_GRPC_PORT:-4317}"
HTTP_PORT="${OTEL_AGENT_HTTP_PORT:-4318}"
HEALTH_PORT="${OTEL_AGENT_HEALTH_PORT:-13133}"
HOST_METRICS="${OTEL_AGENT_HOST_METRICS:-1}"
EXTRA_CONF_SRC="${OTEL_AGENT_EXTRA_CONF:-}"
EXTRA_ARG=""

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
die()  {
    echo "[${PLUGIN}] ERROR: $*" >&2
    CHECK="fail"
    [ "${RC:-0}" -ne 0 ] || RC=1
    finish failed "$*"
    exit "${RC}"
}
ok()   { finish success; }

require_root() {
    [ "$(id -u)" = "0" ] || die "需要 root 权限执行"
}

detect_arch() {
    case "$(uname -m)" in
        x86_64|amd64)  echo "amd64" ;;
        aarch64|arm64) echo "arm64" ;;
        *) die "不支持的 CPU 架构：$(uname -m)" ;;
    esac
}

have_systemd() {
    command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]
}

# 平台网关地址：位置参数 > 环境变量 > 已存配置 > 本机默认
resolve_endpoint() {
    local arg="${1:-}"
    if [ -n "$arg" ]; then
        ENDPOINT="$arg"
    elif [ -n "${OBSERVE_OTLP_ENDPOINT:-}" ]; then
        ENDPOINT="$OBSERVE_OTLP_ENDPOINT"
    elif [ -f "$ENV_FILE" ]; then
        ENDPOINT="$(sed -n 's/^OBSERVE_OTLP_ENDPOINT=//p' "$ENV_FILE" | tail -1)"
    fi
    [ -n "$ENDPOINT" ] || ENDPOINT="http://127.0.0.1:4318"
    # 允许用户只给 host:port
    case "$ENDPOINT" in
        http://*|https://*) ;;
        *) ENDPOINT="http://${ENDPOINT}" ;;
    esac
    ENDPOINT="${ENDPOINT%/}"
    # 容错：用户可能贴了 /v1/traces 后缀
    ENDPOINT="${ENDPOINT%/v1/traces}"
    ENDPOINT="${ENDPOINT%/v1/logs}"
    ENDPOINT="${ENDPOINT%/v1/metrics}"
}

# 写入配置，供 status/test 复用
save_env() {
    mkdir -p "$ETC_DIR"
    cat > "$ENV_FILE" <<ENV
# managed-by: OpsAny ${PLUGIN} ${VERSION}
OBSERVE_OTLP_ENDPOINT=${ENDPOINT}
OTEL_AGENT_MODE=${MODE}
OTEL_AGENT_GRPC_PORT=${GRPC_PORT}
OTEL_AGENT_HTTP_PORT=${HTTP_PORT}
OTEL_AGENT_HEALTH_PORT=${HEALTH_PORT}
OTEL_AGENT_HOST_METRICS=${HOST_METRICS}
ENV
    chmod 644 "$ENV_FILE"
}

# ---------------------------------------------------------------------------
# 附加配置：数据库/中间件采集（MySQL / Redis / MongoDB / RabbitMQ / Kafka）
# ---------------------------------------------------------------------------
# collector 原生支持多 --config 叠加（后者覆盖前者的同名标量、整体替换数组），
# 所以接入中间件不用改本脚本，只要给一份 extra.yaml：
#     OTEL_AGENT_EXTRA_CONF=/root/extra.yaml bash otel-collector.sh install ...
#     OTEL_AGENT_EXTRA_CONF=off  ...  # 移除附加配置
#     不设置                       ...  # 沿用上一次的 extra.yaml
# 注意：extra.yaml 只要声明了 service.pipelines，数组就是整体替换 ——
#       必须把 otlp、hostmetrics 一起列进 metrics 管道，否则主机会指标会断。
sync_extra_conf() {
    mkdir -p "$ETC_DIR"
    case "$EXTRA_CONF_SRC" in
        "")
            if [ -f "$EXTRA_CONF" ]; then
                log "沿用已有附加配置 ${EXTRA_CONF}"
            fi
            ;;
        off|none|no|0)
            if [ -f "$EXTRA_CONF" ]; then
                rm -f "$EXTRA_CONF"
                log "已移除附加配置（数据库/中间件采集停止）"
            fi
            ;;
        *)
            [ -f "$EXTRA_CONF_SRC" ] || die "附加配置不存在：${EXTRA_CONF_SRC}"
            cp -f "$EXTRA_CONF_SRC" "$EXTRA_CONF" || die "复制附加配置失败：${EXTRA_CONF_SRC}"
            chmod 644 "$EXTRA_CONF"
            if grep -qE "^\s*pipelines:" "$EXTRA_CONF" && ! grep -q "hostmetrics" "$EXTRA_CONF"; then
                warn "附加配置声明了 pipelines 但没列 hostmetrics，主机指标会被顶掉（详见文件头说明）"
            fi
            log "已加载附加配置 ${EXTRA_CONF}"
            ;;
    esac
    if [ -f "$EXTRA_CONF" ]; then
        EXTRA_ARG="--config ${EXTRA_CONF}"
    else
        EXTRA_ARG=""
    fi
}

load_env() {
    if [ -f "$ENV_FILE" ]; then
        # shellcheck disable=SC1090
        . "$ENV_FILE"
        ENDPOINT="${OBSERVE_OTLP_ENDPOINT:-$ENDPOINT}"
        MODE="${OTEL_AGENT_MODE:-$MODE}"
        GRPC_PORT="${OTEL_AGENT_GRPC_PORT:-$GRPC_PORT}"
        HTTP_PORT="${OTEL_AGENT_HTTP_PORT:-$HTTP_PORT}"
        HEALTH_PORT="${OTEL_AGENT_HEALTH_PORT:-$HEALTH_PORT}"
        HOST_METRICS="${OTEL_AGENT_HOST_METRICS:-$HOST_METRICS}"
    fi
}

# ---------------------------------------------------------------------------
# 配置渲染
# ---------------------------------------------------------------------------
write_config() {
    local cfg_grpc="$1" cfg_http="$2" cfg_health="$3" root_path="$4" hostname="$5"
    mkdir -p "$ETC_DIR" "$DATA_DIR" "$LOG_DIR"

    # https 网关不能开 insecure（开了会握手失败）；http 网关必须开
    local tls_block=""
    case "$ENDPOINT" in
        https://*) tls_block="" ;;
        *)         tls_block=$'    tls:\n      insecure: true\n' ;;
    esac

    local root_line=""
    if [ -n "$root_path" ]; then
        root_line="    root_path: ${root_path}"$'\n'
    fi

    # hostmetrics 只在开启时进配置：未使用的 receiver 会让 collector 启动时报警
    local hostmetrics_receiver="" metrics_pipeline="" metrics_exporter=""
    if [ "$HOST_METRICS" = "1" ]; then
        hostmetrics_receiver=$(cat <<HM
  hostmetrics:
    collection_interval: 30s
${root_line}    scrapers:
      cpu: {}
      memory: {}
      load: {}
      disk: {}
      filesystem:
        exclude_fs_types:
          fs_types: [autofs, binfmt_misc, bpf, cgroup2, configfs, debugfs, devpts, devtmpfs, fusectl, hugetlbfs, iso9660, mqueue, nsfs, overlay, proc, procfs, pstore, rpc_pipefs, securityfs, selinuxfs, squashfs, sysfs, tracefs]
          match_type: strict
        exclude_mount_points:
          mount_points: [/dev/*, /proc/*, /sys/*, /run/*, /var/lib/docker/*, /snap/*]
          match_type: regexp
      network: {}
      paging: {}
      processes: {}
      system: {}
HM
)
        metrics_pipeline=$(cat <<MP
    metrics:
      receivers: [otlp, hostmetrics]
      processors: [memory_limiter, resource/agent, batch]
      exporters: [otlphttp/gateway]
MP
)
    fi

    cat > "$CFG_FILE" <<YAML
# managed-by: OpsAny ${PLUGIN} ${VERSION}
# 由 otel-collector.sh 自动生成，手工修改会在下次安装时被覆盖。
# 平台网关：${ENDPOINT}
extensions:
  health_check:
    endpoint: 0.0.0.0:${cfg_health}
  file_storage:
    directory: /var/lib/otelcol/storage
    create_directory: true

receivers:
  otlp:
    protocols:
      grpc:
        endpoint: 0.0.0.0:${cfg_grpc}
      http:
        endpoint: 0.0.0.0:${cfg_http}
        cors:
          allowed_origins:
            - "*"
          allowed_headers:
            - "*"
${hostmetrics_receiver}
processors:
  memory_limiter:
    check_interval: 1s
    limit_percentage: 75
    spike_limit_percentage: 20
  resource/agent:
    attributes:
      - key: host.name
        value: "${hostname}"
        action: upsert
      - key: observe.agent
        value: otel-collector
        action: upsert
  batch:
    timeout: 5s
    send_batch_size: 8192

exporters:
  otlphttp/gateway:
    endpoint: ${ENDPOINT}
${tls_block}    timeout: 10s
    retry_on_failure:
      enabled: true
      initial_interval: 5s
      max_interval: 30s
    sending_queue:
      enabled: true
      num_consumers: 4
      queue_size: 5000
      storage: file_storage

service:
  telemetry:
    logs:
      level: info
    metrics:
      level: none
  extensions:
    - file_storage
    - health_check
  pipelines:
    traces:
      receivers: [otlp]
      processors: [memory_limiter, resource/agent, batch]
      exporters: [otlphttp/gateway]
    logs:
      receivers: [otlp]
      processors: [memory_limiter, resource/agent, batch]
      exporters: [otlphttp/gateway]
${metrics_pipeline}
YAML
    chmod 644 "$CFG_FILE"
}

# ---------------------------------------------------------------------------
# 端口检查
# ---------------------------------------------------------------------------
# 端口占用检查：二进制形态监听失败只会表现为健康检查不通过，提前给明确提示
check_port_free() {
    local port="$1"
    command -v ss >/dev/null 2>&1 || return 0
    if ss -ltnH "sport = :${port}" 2>/dev/null | grep -q .; then
        die "端口 ${port} 已被占用，请用 OTEL_AGENT_*_PORT 指定其它端口（如 OTEL_AGENT_HTTP_PORT=4328）"
    fi
}

# ---------------------------------------------------------------------------
# 二进制模式
# ---------------------------------------------------------------------------
installed_version() {
    if [ -x "${HOME_DIR}/otelcol-contrib" ]; then
        "${HOME_DIR}/otelcol-contrib" --version 2>/dev/null | awk '{print $NF}' | head -1
    fi
}

download_pkg() {
    local url="$1" dest="$2"
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --insecure --connect-timeout 15 --max-time 900 -o "$dest" "$url" || return 1
    elif command -v wget >/dev/null 2>&1; then
        wget -q --no-check-certificate --timeout=900 -O "$dest" "$url" || return 1
    else
        die "目标机没有 curl 也没有 wget，无法下载安装包"
    fi
    [ -s "$dest" ] || return 1
    return 0
}

write_unit() {
    cat > "$UNIT_FILE" <<UNIT
[Unit]
Description=OpsAny Observe OpenTelemetry Collector Agent
Documentation=https://opentelemetry.io/docs/collector/
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
User=root
Environment="OTEL_CONFIG=${CFG_FILE}"
ExecStart=${HOME_DIR}/otelcol-contrib --config ${CFG_FILE} ${EXTRA_ARG}
Restart=always
RestartSec=5
LimitNOFILE=65536

[Install]
WantedBy=multi-user.target
UNIT
    systemctl daemon-reload >/dev/null 2>&1 || true
}

binary_install() {
    local base_url="$1" pkg_file="$2"
    log "使用二进制模式安装（${HOME_DIR}）"

    command -v tar >/dev/null 2>&1 || die "目标机缺少 tar"
    local arch
    arch="$(detect_arch)"

    local src_pkg=""
    if [ -n "$pkg_file" ] && [ -f "$pkg_file" ]; then
        src_pkg="$pkg_file"
        log "使用本地安装包 ${src_pkg}"
    else
        [ -n "$base_url" ] || die "缺少 base_url，无法下载安装包"
        src_pkg="$(mktemp -d /tmp/otel-agent.XXXXXX)/${pkg_file}"
        local url="${base_url%/}/uploads/agent/${PLUGIN}/${VERSION}/${pkg_file}"
        log "下载 ${url}"
        download_pkg "$url" "$src_pkg" || die "下载安装包失败，请确认包中心已上传 ${pkg_file} 并上线"
    fi

    local tmp
    tmp="$(mktemp -d /tmp/otel-agent-x.XXXXXX)" || die "创建临时目录失败"
    tar -xzf "$src_pkg" -C "$tmp" || { rm -rf "$tmp"; die "解压失败，安装包可能损坏"; }

    local bin
    bin="$(find "$tmp" -maxdepth 2 -type f -name 'otelcol-contrib' | head -1)"
    [ -n "$bin" ] || { rm -rf "$tmp"; die "安装包结构异常：未找到 otelcol-contrib"; }

    # HOME_DIR 必须是「目录」：unit 的 ExecStart 和 installed_version 都按
    # ${HOME_DIR}/otelcol-contrib 取。曾经这里把二进制直接 mv 成 HOME_DIR（文件），
    # systemd 报 "Failed to locate executable ...: Not a directory" / status=203/EXEC，
    # 表现为「装完起不来、健康检查不通过」（2026-11-11 dev-node3 实测）。
    mkdir -p "$(dirname "$HOME_DIR")"
    # 先停服务再换二进制，避免旧进程占着文件（ETXTBSY）或双实例抢端口
    if have_systemd; then
        systemctl stop "$SERVICE" >/dev/null 2>&1 || true
    fi
    rm -rf "${HOME_DIR}.new" "${HOME_DIR}.old"
    mkdir -p "${HOME_DIR}.new"
    install -m 0755 "$bin" "${HOME_DIR}.new/otelcol-contrib"
    if [ -e "$HOME_DIR" ] || [ -L "$HOME_DIR" ]; then
        mv -f "$HOME_DIR" "${HOME_DIR}.old" 2>/dev/null || rm -rf "$HOME_DIR"
    fi
    mv -f "${HOME_DIR}.new" "$HOME_DIR"
    rm -rf "${HOME_DIR}.old" "$tmp"
    ln -sfn "${HOME_DIR}/otelcol-contrib" /usr/local/bin/otelcol-contrib

    write_config "$GRPC_PORT" "$HTTP_PORT" "$HEALTH_PORT" "" "$(hostname)"
    save_env
    # 端口被占时重装会表现为"健康检查不通过"，先明确报出来
    check_port_free "$GRPC_PORT"
    check_port_free "$HTTP_PORT"
    check_port_free "$HEALTH_PORT"
    write_unit
    systemctl enable "$SERVICE" >/dev/null 2>&1 || true
    systemctl restart "$SERVICE" >/dev/null 2>&1 || true

    log "二进制安装完成（${arch}），服务 ${SERVICE}"
}

# ---------------------------------------------------------------------------
# 健康检查
# ---------------------------------------------------------------------------
wait_healthy() {
    local i
    for i in $(seq 1 20); do
        if curl -fsS "http://127.0.0.1:${HEALTH_PORT}/" >/dev/null 2>&1; then
            return 0
        fi
        sleep 1
    done
    return 1
}

service_state() {
    if have_systemd; then
        systemctl is-active "$SERVICE" 2>/dev/null || echo "inactive"
    else
        echo "unknown"
    fi
}

dump_logs() {
    if have_systemd; then
        journalctl -u "$SERVICE" -n 30 --no-pager 2>&1 || true
    fi
}

# ---------------------------------------------------------------------------
# 安装形态（v4 起只有二进制）
# ---------------------------------------------------------------------------
resolve_mode() {
    MODE="binary"
}

# ---------------------------------------------------------------------------
# 动作
# ---------------------------------------------------------------------------
do_install() {
    local base_url="$1" version="$2" pkg_file="$3" endpoint_arg="$4"
    VERSION="${version:-$DEFAULT_VERSION}"
    HOST_METRICS="${OTEL_AGENT_HOST_METRICS:-1}"
    resolve_endpoint "$endpoint_arg"

    resolve_mode
    ARCH="$(detect_arch)"
    case "$pkg_file" in
        ""|"-") pkg_file="otelcol-contrib_${VERSION}_linux_${ARCH}.tar.gz" ;;
    esac

    sync_extra_conf

    log "版本=${VERSION} 模式=${MODE} 网关=${ENDPOINT} 端口=${GRPC_PORT}/${HTTP_PORT}/${HEALTH_PORT} 主机指标=${HOST_METRICS} 附加配置=$([ -f "$EXTRA_CONF" ] && echo "$EXTRA_CONF" || echo "无")"

    # v4 起只有二进制形态；历史 agent.env 里残留 mode=docker 也一律按二进制装
    MODE="binary"
    binary_install "$base_url" "$pkg_file"

    if ! wait_healthy; then
        warn "健康检查未通过，最近日志："
        dump_logs
        RC=7
        die "采集器启动失败（健康检查 http://127.0.0.1:${HEALTH_PORT}/ 不通过）"
    fi

    CHECK="ok"
    DETAIL="mode=${MODE} arch=${ARCH} endpoint=${ENDPOINT} ports=${GRPC_PORT}/${HTTP_PORT}/${HEALTH_PORT} health=up"
    log "OpenTelemetry Collector ${VERSION} 安装完成（${MODE}，健康检查通过）"
    echo "OTel Collector Install Succeed"
    ok
}

do_remove() {
    load_env
    MODE="binary"
    systemctl stop "$SERVICE" >/dev/null 2>&1 || true
    systemctl disable "$SERVICE" >/dev/null 2>&1 || true
    rm -f "$UNIT_FILE"
    systemctl daemon-reload >/dev/null 2>&1 || true
    rm -rf "${HOME_DIR}" /usr/local/bin/otelcol-contrib
    # 保留 ETC_DIR（配置是平台资产）与 DATA_DIR（磁盘队列）
    MODE="none"; CHECK="skip"
    DETAIL="kept_config=${ETC_DIR} kept_queue=${DATA_DIR}"
    log "采集器已卸载（保留 ${ETC_DIR} 配置与 ${DATA_DIR} 队列）"
    echo "OTel Collector Uninstall Succeed"
    ok
}

do_status() {
    load_env
    MODE="binary"
    VERSION="$(installed_version)"
    local state
    state="$(service_state)"
    local health="down"
    curl -fsS "http://127.0.0.1:${HEALTH_PORT}/" >/dev/null 2>&1 && health="up"
    CHECK="skip"
    ARCH="$(detect_arch)"
    DETAIL="version=${VERSION:-none} mode=${MODE} state=${state} health=${health} endpoint=${ENDPOINT} ports=${GRPC_PORT}/${HTTP_PORT}/${HEALTH_PORT}"
    echo "version=${VERSION:-none} mode=${MODE} service=${state} health=${health} endpoint=${ENDPOINT} ports=${GRPC_PORT}/${HTTP_PORT}/${HEALTH_PORT}"
    ok
}

do_probe() {
    load_env
    MODE="binary"
    VERSION="$(installed_version)"
    CHECK="skip"
    ARCH="$(detect_arch)"
    if [ -n "$VERSION" ]; then
        echo "${PLUGIN} version ${VERSION}"
        DETAIL="version=${VERSION} mode=${MODE}"
        ok
    else
        echo "${PLUGIN} not installed"
        DETAIL="version=none"
        RC=1
        finish failed "未检测到已安装的 ${PLUGIN}"
        exit 1
    fi
}

# 自检：往本地采集器投一条 OTLP/JSON span，走完整链路到平台网关
#   otel-collector.sh test [service_name]
do_test() {
    load_env
    MODE="binary"
    [ -n "$VERSION" ] || VERSION="$(installed_version)"
    local svc="${1:-opsany-otel-agent-selftest}"

    command -v curl >/dev/null 2>&1 || die "缺少 curl，无法自检"

    local trace_id span_id now start end payload
    trace_id="$(od -An -tx1 -N16 /dev/urandom | tr -d ' \n')"
    span_id="$(od -An -tx1 -N8 /dev/urandom | tr -d ' \n')"
    now="$(date +%s)"
    # UnixNano 必须是 19 位（秒 + 9 位纳秒小数），位数不对会被当成离谱的时间，
    # Duration 会算出小时级垃圾值污染面板延迟轴
    start="${now}000000000"
    end="${now}005000000"

    payload=$(cat <<JSON
{"resourceSpans":[{"resource":{"attributes":[
  {"key":"service.name","value":{"stringValue":"${svc}"}},
  {"key":"service.version","value":{"stringValue":"${VERSION}"}},
  {"key":"host.name","value":{"stringValue":"$(hostname)"}},
  {"key":"deployment.environment.name","value":{"stringValue":"demo"}}
]},"scopeSpans":[{"scope":{"name":"opsany.otel-agent.selftest","version":"${VERSION}"},"spans":[{
  "traceId":"${trace_id}","spanId":"${span_id}","name":"agent-selftest","kind":2,
  "startTimeUnixNano":"${start}","endTimeUnixNano":"${end}",
  "status":{"code":1}
}]}]}]}
JSON
)

    local code
    code="$(curl -s -o /tmp/otel-selftest.out -w '%{http_code}' \
        -H 'Content-Type: application/json' \
        -X POST "http://127.0.0.1:${HTTP_PORT}/v1/traces" \
        --data-binary "$payload" 2>/dev/null)"

    if [ "$code" != "200" ]; then
        warn "自检上报失败，HTTP ${code}：$(head -c 300 /tmp/otel-selftest.out 2>/dev/null)"
        die "采集器接收失败（检查 http://127.0.0.1:${HTTP_PORT}/v1/traces 与容器状态）"
    fi

    log "自检 span 已投递：service=${svc} traceId=${trace_id}"
    log "平台侧约 10 秒后可在「应用监控 / 监控面板」看到该服务；网关不可达时数据会留在磁盘队列重试"
    ok
}

# 只解析不执行：上线前预检、排障时先看计划对不对
do_plan() {
    local base_url="$1" version="$2" pkg_file="$3" endpoint_arg="$4"
    VERSION="${version:-$DEFAULT_VERSION}"
    resolve_mode
    ARCH="$(detect_arch)"
    resolve_endpoint "$endpoint_arg"
    case "$pkg_file" in
        ""|"-") pkg_file="otelcol-contrib_${VERSION}_linux_${ARCH}.tar.gz" ;;
    esac
    log "arch=${ARCH} mode=binary systemd=$(have_systemd && echo yes || echo no)"
    log "endpoint=${ENDPOINT} ports=${GRPC_PORT}/${HTTP_PORT}/${HEALTH_PORT} pkg=${pkg_file}"
    log "config=${CFG_FILE} data=${DATA_DIR} service=${SERVICE}"
    CHECK="skip"
    DETAIL="arch=${ARCH} mode=${MODE} endpoint=${ENDPOINT} ports=${GRPC_PORT}/${HTTP_PORT}/${HEALTH_PORT}"
    ok
}

main() {
    ACTION="${1:-}"
    case "$ACTION" in
        install) require_root; do_install "${2:-}" "${3:-}" "${4:-}" "${5:-}" ;;
        plan) do_plan "${2:-}" "${3:-}" "${4:-}" "${5:-}" ;;
        remove)  require_root; do_remove ;;
        status)  do_status ;;
        probe)   do_probe ;;
        test)    do_test "${2:-}" ;;
        *)
            echo "Usage: $0 {install <base_url> <version> <pkg_file> [endpoint]|remove|status|probe|test [service_name]|plan}" >&2
            RC=2; CHECK="fail"
            finish failed "未知动作：${ACTION}"
            exit 2
            ;;
    esac
}

main "$@"
