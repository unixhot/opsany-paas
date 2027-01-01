#!/bin/bash
# Shared Prometheus -> OpsAny / OpsAnt registration helpers.
#
# Sourced by:
#   - install/prom-install.sh      (all / register)
#   - install/opsany-ce-update.sh  (proxy_update -> opsant_prom_integration)
#   - install/saas-ce-install.sh   (prom_opsant_init)
#
# Why a single implementation: previously the three scripts each wrote
# opsant_prom_config with different field sets (proxy_update missed the
# Alertmanager basic-auth fields) and only proxy_update imported the built-in
# alert rules. Unified here so the result no longer depends on which script
# (or which order) ran last. Every step is idempotent.
#
# No dependency on the control platform version: OpsAny registration is done by
# init-ce-prometheus.py (controller-prom-init, available since before v2.4.0,
# creates/updates the Prometheus entry and binds the default controller), while
# this library only writes OpsAnt config and imports alert rules.
#
# Caller requirements: shell_log / shell_warning_log defined, INSTALL_PATH set.
# Optional globals used when present: PROXY_LOCAL_IP, LOCAL_IP, PROM_SERVER_PASSWD,
# CONSUL_TOKEN, PAAS_DOCKER_REG.

_PROM_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROM_RULES_SRC="${_PROM_LIB_DIR}/../conf/prometheus/opsant-builtin-rules.yml"

# ---------------------------------------------------------------- docker helpers
_prom_container_running(){
    docker ps --format '{{.Names}}' 2>/dev/null | grep -qx "$1"
}

_prom_container_exists(){
    docker ps -a --format '{{.Names}}' 2>/dev/null | grep -qx "$1"
}

# Locate the OpsAnt-capable proxy container.
# Prints: running | stopped | legacy | none
#   running : opsany-proxy-opsant is up (v2.4.0+)
#   stopped : opsany-proxy-opsant exists but is not running
#   legacy  : only the pre-2.4.0 container opsany-paas-proxy exists
#   none    : no proxy container at all (pure-proxy deployment / not deployed)
prom_proxy_container_state(){
    if _prom_container_running opsany-proxy-opsant; then
        echo "running"
    elif _prom_container_exists opsany-proxy-opsant; then
        echo "stopped"
    elif _prom_container_exists opsany-paas-proxy; then
        echo "legacy"
    else
        echo "none"
    fi
}

# ---------------------------------------------------------------- value resolvers
_prom_resolve_local_ip(){
    echo "${PROXY_LOCAL_IP:-${LOCAL_IP}}"
}

# Prometheus basic-auth password: pre-resolved global -> live prometheus.yml -> .passwd_env
_prom_resolve_password(){
    local pass="${PROM_SERVER_PASSWD:-}"
    if [ -z "${pass}" ] || [ "${pass}" = "INIT_PASSWORD" ]; then
        pass=$(grep -m1 -E "^[[:space:]]*password:" \
            "${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml" 2>/dev/null \
            | sed -E 's/^[[:space:]]*password:[[:space:]]*//; s/["'"'"']//g' | tr -d '\r\n')
    fi
    if [ -z "${pass}" ] || [ "${pass}" = "INIT_PASSWORD" ]; then
        pass=$(grep -m1 '^PROM_SERVER_PASSWD=' "${INSTALL_PATH}/conf/.passwd_env" 2>/dev/null \
            | cut -d= -f2- | tr -d '\r\n')
    fi
    echo "${pass}"
}

_prom_resolve_consul_token(){
    local token="${CONSUL_TOKEN:-}"
    if [ -z "${token}" ] && [ -f "${INSTALL_PATH}/conf/.consul_token" ]; then
        token=$(cat "${INSTALL_PATH}/conf/.consul_token" 2>/dev/null | tr -d '\r\n')
    fi
    echo "${token}"
}

# ---------------------------------------------------------------- OpsAnt config
# prom_opsant_write_config [container] [local_ip] [prom_password] [consul_token]
# Returns 0 on success, 3 when the opsant app is disabled, 1 on any other failure.
# Values are passed via environment variables (not string interpolation) so
# passwords containing quotes / $ / spaces are written verbatim.
prom_opsant_write_config(){
    local container="${1:-opsany-proxy-opsant}"
    local ip="${2:-}"
    local pass="${3:-}"
    local token="${4:-}"
    [ -z "${ip}" ] && ip=$(_prom_resolve_local_ip)
    [ -z "${pass}" ] && pass=$(_prom_resolve_password)
    [ -z "${token}" ] && token=$(_prom_resolve_consul_token)

    local out rc
    out=$(docker exec -i \
        -e OPS_ANY_ENV=production \
        -e PROM_URL="http://${ip}:9090" \
        -e PROM_AM_URL="http://${ip}:9093" \
        -e PROM_USER="admin" \
        -e PROM_PASSWORD="${pass}" \
        -e PROM_CONSUL_URL="http://${ip}:8500" \
        -e PROM_CONSUL_TOKEN="${token}" \
        -w /opt/opsany-proxy \
        "${container}" /usr/local/bin/python3 - 2>&1 <<'PYEOF'
import os
os.environ.setdefault("DJANGO_SETTINGS_MODULE", "settings")
import django
try:
    django.setup()
    from opsant.models import OpsantPromConfig
except Exception as e:
    print("SKIP: opsant app not enabled (%s)" % e)
    raise SystemExit(3)
password = os.environ.get("PROM_PASSWORD", "")
username = os.environ.get("PROM_USER", "admin")
cfg = OpsantPromConfig.objects.first()
if cfg is None:
    cfg = OpsantPromConfig.objects.create()
cfg.url = os.environ.get("PROM_URL", "")
cfg.am_url = os.environ.get("PROM_AM_URL", "")
cfg.basic_auth = bool(password)
cfg.prom_username = username
cfg.prom_password = password
cfg.am_basic_auth = bool(password)
cfg.am_username = username
cfg.am_password = password
cfg.disable_ssl = True
cfg.consul_url = os.environ.get("PROM_CONSUL_URL", "")
cfg.consul_token = os.environ.get("PROM_CONSUL_TOKEN", "")
cfg.save()
print("OK: %s" % cfg.url)
PYEOF
)
    rc=$?
    echo "${out}" >> "${SHELL_LOG:-/dev/null}"
    if [ ${rc} -eq 0 ] && echo "${out}" | grep -q "^OK:"; then
        return 0
    fi
    if [ ${rc} -eq 3 ]; then
        return 3
    fi
    echo "${out}" | sed 's/^/    /' >&2
    return 1
}

# ---------------------------------------------------------------- built-in alert rules
# Import the built-in alert rule file once and hot-reload Prometheus.
prom_builtin_rules_ensure(){
    local pass="${1:-}"
    [ -z "${pass}" ] && pass=$(_prom_resolve_password)
    local rules_dir="${INSTALL_PATH}/uploads/prometheus-config/rules"
    local rules_dst="${rules_dir}/opsant-builtin-rules.yml"
    mkdir -p "${rules_dir}"
    [ -f "${rules_dst}" ] && return 0
    if [ ! -f "${PROM_RULES_SRC}" ]; then
        shell_warning_log "Built-in alert rules template not found: ${PROM_RULES_SRC}, skipping import"
        return 0
    fi
    /bin/cp "${PROM_RULES_SRC}" "${rules_dst}"
    shell_log "Imported built-in alert rules: opsant-builtin-rules.yml"
    local reload_rc=0
    if [ -n "${pass}" ]; then
        curl -s -m 5 -X POST -u "admin:${pass}" http://127.0.0.1:9090/-/reload >/dev/null 2>&1 || reload_rc=$?
    else
        curl -s -m 5 -X POST http://127.0.0.1:9090/-/reload >/dev/null 2>&1 || reload_rc=$?
    fi
    if [ ${reload_rc} -ne 0 ]; then
        shell_warning_log "Prometheus reload failed, rules will take effect after the next restart"
    fi
    return 0
}

# ---------------------------------------------------------------- unified entry
# prom_opsant_register
# Writes OpsAnt Prometheus/Alertmanager/Consul config and imports built-in alert
# rules. Safe to call repeatedly. The control platform's Prometheus entry is
# handled separately by init-ce-prometheus.py (controller-prom-init), so this
# never touches control and works with both v2.3.4 and v2.4.0 control.
#
# Return codes:
#   0  success
#   10 legacy proxy container found (opsany-paas-proxy, pre-2.4.0)
#   11 proxy container missing or not running
#   12 opsant app disabled
#   13 failed to write OpsAnt config
#   14 Prometheus not installed / not running yet
prom_opsant_register(){
    local state
    state=$(prom_proxy_container_state)
    case "${state}" in
        running) ;;
        stopped)
            shell_warning_log "opsany-proxy-opsant exists but is not running, skipping OpsAnt registration; start it and run ./prom-install.sh register"
            return 11
            ;;
        legacy)
            shell_warning_log "Detected legacy Proxy container opsany-paas-proxy (pre-v2.4.0): OpsAnt integration requires upgrading Proxy first (./opsany-ce-update.sh proxy <version>), then run ./prom-install.sh register"
            return 10
            ;;
        none)
            shell_warning_log "No opsany-proxy-opsant / opsany-paas-proxy container found (pure-Proxy deployment has no built-in monitoring, or Proxy is not deployed), skipping OpsAnt registration"
            return 11
            ;;
    esac

    if ! _prom_container_running opsany-base-prometheus-server; then
        if _prom_container_exists opsany-base-prometheus-server; then
            shell_warning_log "opsany-base-prometheus-server exists but is not running, skipping OpsAnt integration; start it and run ./prom-install.sh register"
        else
            shell_warning_log "opsany-base-prometheus-server not found (Prometheus not installed yet), skipping OpsAnt integration; after ./prom-install.sh all or ./prom-install.sh register the integration will be completed"
        fi
        return 14
    fi

    local ip pass token
    ip=$(_prom_resolve_local_ip)
    pass=$(_prom_resolve_password)
    token=$(_prom_resolve_consul_token)
    if prom_opsant_write_config opsany-proxy-opsant "${ip}" "${pass}" "${token}"; then
        shell_log "OpsAnt registration succeeded: http://${ip}:9090 (System Settings -> Prometheus)"
    else
        local rc=$?
        if [ ${rc} -eq 3 ]; then
            shell_warning_log "OpsAnt is not enabled (OPSANT_ENABLED=false), skipping"
            return 12
        fi
        shell_warning_log "OpsAnt registration failed (Prometheus itself is unaffected)"
        return 13
    fi
    prom_builtin_rules_ensure "${pass}"
    return 0
}
