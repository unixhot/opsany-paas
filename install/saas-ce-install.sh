#!/bin/bash
#******************************************
# Author:       Jason Zhao
# Email:        zhaoshundong@opsany.com
# Organization: OpsAny https://www.opsany.com/
# Description:  OpsAny SAAS Community Edition Install Script
#******************************************

# Shell Envionment Variables
CDIR=$(pwd)
SHELL_NAME="saas-ce-install.sh"
SHELL_LOG="${CDIR}/${SHELL_NAME}.log"
SAAS_VERSION=2.4.0
# Prometheus base component image arch suffix: empty on x86_64, "-arm64" on arm64 hosts
CPU_ARCH=""

# Shell Log Record
shell_log(){
    # Show green
    LOG_INFO=$1
    echo -e "\033[32m---------------- $(date "+%Y-%m-%d-%H-%M") ${SHELL_NAME} : ${LOG_INFO} ----------------\033[0m"
    echo "$(date "+%Y-%m-%d-%H-%M") ${SHELL_NAME} : ${LOG_INFO}" >> ${SHELL_LOG}
}

shell_warning_log(){
    # Show yellow
    LOG_INFO=$1
    echo -e "\033[33m---------------- $(date "+%Y-%m-%d-%H-%M") ${SHELL_NAME} : ${LOG_INFO} ----------------\033[0m"
    echo "$(date "+%Y-%m-%d-%H-%M") ${SHELL_NAME} : ${LOG_INFO}" >> ${SHELL_LOG}
}

shell_error_log(){
    # Show red
    LOG_INFO=$1
    echo -e "\033[31m---------------- $(date "+%Y-%m-%d-%H-%M") ${SHELL_NAME} : ${LOG_INFO} ----------------\033[0m"
    echo "$(date "+%Y-%m-%d-%H-%M") ${SHELL_NAME} : ${LOG_INFO}" >> ${SHELL_LOG}
}

# Wait until a SaaS app is reachable through openresty before running the user sync.
# Readiness rule: healthz returning 503 (route is up, users not synced yet) or 200 (already initialized) both count as ready;
# only 502 (openresty cannot find the backend) or 000 (connection failed) means we keep waiting.
# Note: do NOT wait for healthz=200 before syncing -- user_info is written by that very sync, so waiting for 200 deadlocks.
# Memory-tiered worker profiles + action-level memory gates (shipped in install/).
# shellcheck source=./worker-profile.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/worker-profile.sh"
# Shared Prometheus -> OpsAny / OpsAnt registration helpers (single implementation
# used by prom-install.sh, opsany-ce-update.sh and this script).
# shellcheck source=./lib/prom-register.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/prom-register.sh"

wait_app_api_ready(){
    local app_path=$1
    local max_wait=${2:-180}
    local waited=0
    local http_code
    shell_log "Waiting for ${app_path} api ready (max ${max_wait}s)..."
    while true; do
        http_code=$(curl -sk -o /dev/null -w '%{http_code}' --connect-timeout 5 "https://${DOMAIN_NAME}${app_path}" 2>/dev/null || echo "000")
        if [ "${http_code}" = "200" ] || [ "${http_code}" = "503" ]; then
            shell_log "${app_path} api ready (http ${http_code})"
            return 0
        fi
        if [ ${waited} -ge ${max_wait} ]; then
            shell_warning_log "${app_path} api not ready after ${max_wait}s (last http ${http_code}), continue anyway"
            return 1
        fi
        sleep 5
        waited=$((waited+5))
    done
}

# Install Inspection
if [ ! -f ./install.config ];then
      shell_error_log "======Error: Please Change Directory to ${INSTALL_PATH}/install======"
      exit
else
    source ./install.config
    export MYSQL_PWD=${MYSQL_ROOT_PASSWORD}
    # MySQL 客户端封装：建库 / 建用户 / 授权全部走容器，宿主机不需要 mysql 客户端
    # shellcheck source=./mysql-client.sh
    source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/mysql-client.sh"
fi

if [ -f ${INSTALL_PATH}/conf/.passwd_env ];then
    source ${INSTALL_PATH}/conf/.passwd_env
else
    export ADMIN_PASSWORD="admin"
fi

# Install initialization
install_init(){
    # .workbench_secret_key is written by saas_workbench_deploy() on the first successful
    # install, so its presence means the SaaS layer (base / ops / all) is already deployed.
    # Re-running those branches recreates containers and resets app secrets, so refuse.
    # Exit code is 1 (used to be 0) so that automation can detect the refusal -- the old
    # `exit 0` looked like a successful install and callers silently continued.
    # Single-component branches (repo / code / monitor / ...) do not call this
    # function, so adding a component to an existing deployment still works.
    if [ -f "${INSTALL_PATH}/conf/.workbench_secret_key" ];then
        shell_error_log "OpsAny SaaS is already installed on this host: ${INSTALL_PATH}/conf/.workbench_secret_key exists."
        shell_error_log "base / ops / all must not be executed twice. Choose one of:"
        shell_error_log "  1) Upgrade the existing deployment : ./opsany-ce-update.sh"
        shell_error_log "  2) Install one more component only  : ./saas-ce-install.sh repo|code|monitor"
        exit 1
    fi
    #SaaS Log Directory
    mkdir -p ${INSTALL_PATH}/logs/{rbac,workbench,cmdb,control,job,monitor,cmp,bastion,devops,pipeline,repo,code,deploy,proxy,opsany-mcp-server}
}

# Start Proxy
#
# NOTE on secret format -- do NOT change these to `openssl rand -hex 18` or `-hex 32`.
# Every SaaS app secret below is generated as 32 hex chars (16 bytes, 128 bit entropy).
# These values are validated as UUIDs: paas/saas/views.py:_save_bk_app_token() assigns
# them to engine.BkAppToken.key, a models.UUIDField, so Django calls uuid.UUID(hex=value)
# before saving. Only two forms are accepted:
#   32 hex chars   -> UUID compact form  <-- what we generate
#   8-4-4-4-12     -> classic dashed UUID (what uuid -v4 returned)
# 36 plain hex chars (= openssl rand -hex 18) matches paas_app.auth_token varchar(36) but
# is NOT a parseable UUID -> ValueError "badly formed hexadecimal UUID string" -> the
# whole registration fails and `saas-ce-install.sh all` stops halfway.

# Fail loudly if a sed did not land before starting the container.
verify_generated_config(){
    local inv="${INSTALL_PATH}/conf/proxy/invscript_proxy.py"
    local conf_conf="${INSTALL_PATH}/conf/proxy/settings_production.py.proxy"
    local bad=""
    grep -qE '^DB_PORT = "?[0-9]+"?$' "${inv}" 2>/dev/null || bad="${bad} invscript.DB_PORT"
    grep -qE '^DB_HOST = "[^"]+"$' "${inv}" 2>/dev/null || bad="${bad} invscript.DB_HOST"
    grep -qE "^[[:space:]]+'PORT': \"[0-9]+\",?$" "${conf_conf}" 2>/dev/null || bad="${bad} settings.MYSQL_PORT"
    grep -qE '^REDIS_PORT = "[0-9]+"' "${conf_conf}" 2>/dev/null || bad="${bad} settings.REDIS_PORT"
    grep -qE "^[[:space:]]+'HOST': \"[^\"]+\",?$" "${conf_conf}" 2>/dev/null || bad="${bad} settings.MYSQL_HOST"
    grep -qE '^CONTROL_SECRET_KEY = "[^"]+"$' "${conf_conf}" 2>/dev/null || bad="${bad} settings.CONTROL_SECRET_KEY"
    if [ -n "${bad}" ]; then
        shell_error_log "Config substitution incomplete:${bad}"
        shell_error_log "  The container was NOT started. Inspect:"
        shell_error_log "    ${inv}"
        shell_error_log "    ${conf_conf}"
        return 1
    fi
    return 0
}

# Local instance key <INSTALL_PATH>/conf/.opsant_secret_key. When CONTROL_SECRET_KEY is
# set the same value is written (an OpsAny proxy only needs one key).
ensure_opsant_secret_key(){
    local mode="$1"
    local key_file="${INSTALL_PATH}/conf/.opsant_secret_key"
    if [ -z "${INSTALL_PATH}" ]; then
        shell_error_log "INSTALL_PATH is empty, cannot handle the local secret key."
        return 1
    fi
    if [ -f "${key_file}" ] && [ -s "${key_file}" ]; then
        shell_log "Local secret key: ${key_file}"
        return 0
    fi
    if [ -e "${key_file}" ]; then
        shell_error_log "${key_file} exists but holds no key."
        return 1
    fi
    mkdir -p "${INSTALL_PATH}/conf" || return 1
    if [ -n "${CONTROL_SECRET_KEY}" ]; then
        ( umask 077; printf '%s\n' "${CONTROL_SECRET_KEY}" > "${key_file}" ) || {
            rm -f "${key_file}"
            shell_error_log "Failed to write ${key_file}."
            return 1
        }
        chmod 600 "${key_file}"
        shell_log "Local secret key: ${key_file} (same value as CONTROL_SECRET_KEY)"
        return 0
    fi
    ( umask 077; openssl rand -hex 16 > "${key_file}" ) || {
        rm -f "${key_file}"
        shell_error_log "Failed to generate the local secret key with openssl."
        return 1
    }
    chmod 600 "${key_file}"
    shell_log "Local secret key generated: ${key_file} (${mode})"
    return 0
}

# Agent Mesh control plane (agentmesh-one, 8012/TLS). Idempotent: an existing CA is
# never recreated; the server certificate is re-signed only when its SAN no longer
# covers the access address.
ensure_agentmesh_config(){
    [ -z "${PROXY_LOCAL_IP}" ] && PROXY_LOCAL_IP="${LOCAL_IP}"
    local mesh_dir="${INSTALL_PATH}/conf/agentmesh"
    local vol_dir="${INSTALL_PATH}/agentmesh-volume"
    mkdir -p "${mesh_dir}" "${vol_dir}" || return 1

    local src_policy="" p
    for p in "${CDIR}/conf/agentmesh/policy.json" "${mesh_dir}/policy.json"; do
        if [ -f "${p}" ]; then src_policy="${p}"; break; fi
    done
    if [ -n "${src_policy}" ] && [ "${src_policy}" != "${mesh_dir}/policy.json" ]; then
        /bin/cp -f "${src_policy}" "${mesh_dir}/policy.json" || return 1
    fi

    local token_file="${mesh_dir}/admin-token"
    if [ ! -s "${token_file}" ]; then
        ( umask 077; printf 'mesh_adm_%s' "$(openssl rand -hex 16)" > "${token_file}" ) || {
            shell_error_log "Failed to generate the Agent Mesh admin token."
            return 1
        }
    fi
    AGENTMESH_ADMIN_TOKEN="$(tr -d '[:space:]' < "${token_file}")"

    local ext_url="${AGENTMESH_EXTERNAL_URL:-}"
    [ -z "${ext_url}" ] && ext_url="https://${PROXY_LOCAL_IP}:8012"
    ext_url="${ext_url%/}"
    local host="${ext_url#*://}"
    host="${host%%/*}"
    host="${host%%:*}"
    AGENTMESH_EXTERNAL_URL="${ext_url}"
    AGENTMESH_CONTROL_PLANE_URL="${ext_url}"
    AGENTMESH_CALLER_STATE_DIR="${vol_dir}/caller"

    local pub_url="${AGENTMESH_PUBLIC_URL:-}"
    # PROXY_PUBLIC_IP may carry a platform port (e.g. 10.0.0.1:30041); strip it before
    # appending the Agent Mesh port, otherwise the URL becomes host:30041:8012.
    local pub_ip="${PROXY_PUBLIC_IP:-}"
    pub_ip="${pub_ip%%:*}"
    local local_ip_cmp="${PROXY_LOCAL_IP:-}"
    local_ip_cmp="${local_ip_cmp%%:*}"
    if [ -z "${pub_url}" ] && [ -n "${pub_ip}" ] && [ "${pub_ip}" != "${local_ip_cmp}" ]; then
        pub_url="https://${pub_ip}:8012"
    fi
    pub_url="${pub_url%/}"
    AGENTMESH_PUBLIC_URL="${pub_url}"
    local pub_host="${pub_url#*://}"
    pub_host="${pub_host%%/*}"
    pub_host="${pub_host%%:*}"

    local node_labels="${AGENTMESH_NODE_LABELS:-role=opsmini}"
    node_labels="$(printf '%s' "${node_labels}" | tr -d ' \t\r\n')"
    case ",${node_labels}," in
        *,role=*) ;;
        *) node_labels="role=opsmini,${node_labels}" ;;
    esac
    AGENTMESH_NODE_LABELS="${node_labels}"

    local ca_key="${mesh_dir}/ca.key" ca_crt="${mesh_dir}/ca.crt"
    if [ ! -s "${ca_key}" ] || [ ! -s "${ca_crt}" ]; then
        shell_log "Generating Agent Mesh private CA: ${ca_crt}"
        if ! ( umask 077
               openssl ecparam -name prime256v1 -genkey -noout -out "${ca_key}" >/dev/null 2>&1 &&
               openssl req -x509 -new -key "${ca_key}" -sha256 -days 3650 \
                   -subj "/CN=OpsAnt Agent Mesh CA" -out "${ca_crt}" >/dev/null 2>&1 ); then
            shell_error_log "Failed to generate the Agent Mesh CA with openssl."
            return 1
        fi
    fi

    local san="IP:127.0.0.1" h
    for h in "${host}" "${pub_host}" "${PROXY_LOCAL_IP}"; do
        [ -z "${h}" ] && continue
        case ",${san}," in
            *",IP:${h},"*|*",DNS:${h},"*) continue ;;
        esac
        case "${h}" in
            *[!0-9.]*) san="${san},DNS:${h}" ;;
            *)         san="${san},IP:${h}" ;;
        esac
    done

    local leaf_key="${mesh_dir}/mesh.key" leaf_crt="${mesh_dir}/mesh.crt"
    local regen=0
    if [ ! -s "${leaf_key}" ] || [ ! -s "${leaf_crt}" ]; then
        regen=1
    else
        local cert_text marker
        cert_text="$(openssl x509 -in "${leaf_crt}" -noout -text 2>/dev/null)"
        for h in "${host}" "${pub_host}" "${PROXY_LOCAL_IP}"; do
            [ -z "${h}" ] && continue
            case "${h}" in
                *[!0-9.]*) marker="DNS:${h}" ;;
                *)         marker="IP Address:${h}" ;;
            esac
            case "${cert_text}" in
                *"${marker}"*) ;;
                *) regen=1 ;;
            esac
        done
    fi
    if [ "${regen}" = "1" ]; then
        shell_log "Generating Agent Mesh server certificate (SAN: ${san})"
        local csr="${mesh_dir}/mesh.csr" ext="${mesh_dir}/mesh.ext"
        if ! ( umask 077
               openssl ecparam -name prime256v1 -genkey -noout -out "${leaf_key}" >/dev/null 2>&1 &&
               openssl req -new -key "${leaf_key}" -subj "/CN=opsant-agentmesh" -out "${csr}" >/dev/null 2>&1 &&
               printf 'subjectAltName=%s\nextendedKeyUsage=serverAuth\n' "${san}" > "${ext}" &&
               openssl x509 -req -in "${csr}" -CA "${ca_crt}" -CAkey "${ca_key}" -CAcreateserial \
                   -out "${leaf_crt}" -days 825 -sha256 -extfile "${ext}" >/dev/null 2>&1 ); then
            rm -f "${csr}" "${ext}" "${mesh_dir}/ca.srl"
            shell_error_log "Failed to sign the Agent Mesh server certificate."
            return 1
        fi
        rm -f "${csr}" "${ext}" "${mesh_dir}/ca.srl"
    fi

    chmod 600 "${ca_key}" "${leaf_key}" "${token_file}" 2>/dev/null
    chmod 644 "${ca_crt}" "${leaf_crt}" "${mesh_dir}/policy.json" 2>/dev/null
    shell_log "Agent Mesh   : ${AGENTMESH_EXTERNAL_URL} (self-signed TLS, CA ${ca_crt})"
    if [ -n "${AGENTMESH_PUBLIC_URL}" ]; then
        shell_log "Mesh public  : ${AGENTMESH_PUBLIC_URL} (agents registering from a public IP)"
    fi
    shell_log "Mesh labels  : ${AGENTMESH_NODE_LABELS}"
    return 0
}

proxy_install(){
    cd ${CDIR}
    # Proxy config
    if [ -z "${MYSQL_SERVER_PORT}" ]; then
        MYSQL_SERVER_PORT="3306"
        shell_warning_log "MYSQL_SERVER_PORT missing from install.config, using 3306"
    fi
    if [ -z "${REDIS_SERVER_PORT}" ]; then
        REDIS_SERVER_PORT="6379"
        shell_warning_log "REDIS_SERVER_PORT missing from install.config, using 6379"
    fi
    CONTROL_SECRET_KEY=$(openssl rand -hex 16)
    echo $CONTROL_SECRET_KEY > ${INSTALL_PATH}/conf/.control_secret_key
    CONTROL_SECRET_KEY_PROXY=$(cat ${INSTALL_PATH}/conf/.control_secret_key)
    sed -i "s/REDIS_SERVER_IP/${REDIS_SERVER_IP}/g" ${INSTALL_PATH}/conf/proxy/settings_production.py.proxy
    sed -i "s/REDIS_SERVER_PORT/${REDIS_SERVER_PORT}/g" ${INSTALL_PATH}/conf/proxy/settings_production.py.proxy
    sed -i "s/REDIS_SERVER_PASSWORD/${REDIS_SERVER_PASSWORD}/g" ${INSTALL_PATH}/conf/proxy/settings_production.py.proxy
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/proxy/settings_production.py.proxy
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/proxy/settings_production.py.proxy
    sed -i "s/MYSQL_OPSANY_PASSWORD/${MYSQL_OPSANY_PASSWORD}/g" ${INSTALL_PATH}/conf/proxy/settings_production.py.proxy
    sed -i "s/local-proxy.opsany.com/${PROXY_LOCAL_IP}/g" ${INSTALL_PATH}/conf/proxy/settings_production.py.proxy
    sed -i "s/public-proxy.opsany.com/${PROXY_PUBLIC_IP}/g" ${INSTALL_PATH}/conf/proxy/settings_production.py.proxy
    sed -i "s/LOCAL_IP/${PROXY_PUBLIC_IP} ${PROXY_LOCAL_IP}/g" ${INSTALL_PATH}/conf/proxy/nginx-conf.d/nginx_proxy.conf
    sed -i "s/DOMAIN_NAME/${PROXY_PUBLIC_IP} ${PROXY_LOCAL_IP}/g" ${INSTALL_PATH}/conf/proxy/nginx-conf.d/nginx_proxy.conf
    #sed -i "s/RABBIT_SERVER_IP/${RABBIT_SERVER_IP}/g" ${INSTALL_PATH}/conf/proxy/settings_production.py.proxy
    #sed -i "s/RABBITMQ_DEFAULT_USER/${RABBITMQ_DEFAULT_USER}/g" ${INSTALL_PATH}/conf/proxy/settings_production.py.proxy
    #sed -i "s/RABBITMQ_DEFAULT_PASS/${RABBITMQ_DEFAULT_PASS}/g" ${INSTALL_PATH}/conf/proxy/settings_production.py.proxy
    sed -i "s/CONTROL_SECRET_KEY_PROXY/${CONTROL_SECRET_KEY_PROXY}/g" ${INSTALL_PATH}/conf/proxy/settings_production.py.proxy

    # For Ansible
    cp ../saas/invscript_proxy.py ${INSTALL_PATH}/conf/proxy/
    sed -i "s/LOCALHOST/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/proxy/invscript_proxy.py
    sed -i "s/PROXY_PASSWORD/${MYSQL_OPSANY_PASSWORD}/g" ${INSTALL_PATH}/conf/proxy/invscript_proxy.py
    sed -i "s/CONTROL_SECRET_KEY/${CONTROL_SECRET_KEY}/g" ${INSTALL_PATH}/conf/proxy/invscript_proxy.py
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/proxy/invscript_proxy.py
    chmod +x ${INSTALL_PATH}/conf/proxy/invscript_proxy.py

    verify_generated_config || exit 1
    ensure_opsant_secret_key install || exit 1
    ensure_agentmesh_config || exit 1

    shell_log "======Proxy: Start Proxy======"
    if [ ! -f ${INSTALL_PATH}/conf/.opsmini_token ];then
        openssl rand -hex 16 > ${INSTALL_PATH}/conf/.opsmini_token
        chmod 600 ${INSTALL_PATH}/conf/.opsmini_token
    fi
    OPSMINI_TOKEN=$(cat ${INSTALL_PATH}/conf/.opsmini_token)

    # Agent Mesh 需要主机 8012 端口。docker ps 会把相邻端口合并显示为区间
    # （旧 OpenResty 映射 8011/8012 时显示 `8011-8012->8011-8012`），只匹配
    # `:8012->` 会漏检，导致旧 proxy 被删后新建失败、平台整体不可用。
    local p8012_conflict
    p8012_conflict=$(docker ps --format '{{.Names}} {{.Ports}}' 2>/dev/null | grep -E '(:|-)8012->' | grep -v '^opsany-proxy-opsant' | awk '{print $1}' | tr '\n' ' ')
    if [ -n "${p8012_conflict}" ]; then
        shell_error_log "Port 8012 is already used by container(s): ${p8012_conflict}"
        shell_error_log "  Agent Mesh needs 8012. Free the port first, then rerun this script."
        shell_error_log "  If it is old OpenResty: recreate OpenResty without 8012 (e.g. run the OpenResty update first)."
        shell_error_log "  The existing proxy container was NOT removed."
        return 1
    fi

    docker run --restart=always --name opsany-proxy-opsant -d \
        -p 4505:4505 -p 4506:4506 -p 8010:8010 -p 4507:4507 -p 8012:8012 \
        -e OPSMINI_TOKEN=${OPSMINI_TOKEN} \
        -e OPSANT_ENABLED=true \
        -e AGENTMESH_EXTERNAL_URL=${AGENTMESH_EXTERNAL_URL} \
        -e AGENTMESH_CONTROL_PLANE_URL=${AGENTMESH_CONTROL_PLANE_URL} \
        -e AGENTMESH_PUBLIC_URL=${AGENTMESH_PUBLIC_URL} \
        -e AGENTMESH_ADMIN_TOKEN=${AGENTMESH_ADMIN_TOKEN} \
        -e AGENTMESH_CA_CERT=/opt/opsany-proxy/conf/agentmesh/ca.crt \
        -e AGENTMESH_CALLER_STATE_DIR=/opt/opsany-proxy/agentmesh-volume/caller \
        -e AGENTMESH_NODE_LABELS="${AGENTMESH_NODE_LABELS}" \
        -v ${INSTALL_PATH}/logs/proxy:/opt/opsany/logs/proxy \
        -v ${INSTALL_PATH}/proxy-volume/certs/:/etc/pki/tls/certs/ \
        -v ${INSTALL_PATH}/proxy-volume/etc/salt/:/etc/salt/ \
        -v ${INSTALL_PATH}/proxy-volume/cache/:/var/cache/salt/ \
        -v ${INSTALL_PATH}/proxy-volume/srv/salt:/srv/salt/ \
        -v ${INSTALL_PATH}/proxy-volume/srv/pillar:/srv/pillar/ \
        -v ${INSTALL_PATH}/proxy-volume/srv/playbook:/srv/playbook/ \
        -v ${INSTALL_PATH}/proxy-volume/pki:/opt/opsany/pki \
        -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
        -v ${INSTALL_PATH}/conf/proxy/settings_production.py.proxy:/opt/opsany-proxy/config/prod.py \
        -v ${INSTALL_PATH}/conf/proxy/invscript_proxy.py:/opt/opsany-proxy/invscript_proxy.py \
        -v ${INSTALL_PATH}/conf/.opsant_secret_key:/opt/opsany-proxy/conf/.opsant_secret_key:ro \
        -v ${INSTALL_PATH}/conf/agentmesh:/opt/opsany-proxy/conf/agentmesh:ro \
        -v ${INSTALL_PATH}/agentmesh-volume:/opt/opsany-proxy/agentmesh-volume \
        -v ${INSTALL_PATH}/conf/proxy/proxy.ini:/etc/supervisord.d/proxy.ini \
        -v ${INSTALL_PATH}/conf/proxy/saltmaster.ini:/etc/supervisord.d/saltmaster.ini \
        -v ${INSTALL_PATH}/prometheus-volume/conf/alertmanager.yml:/opt/opsany/alertmanager.yml \
        -v /etc/localtime:/etc/localtime:ro \
        ${PAAS_DOCKER_REG}/opsany-proxy-opsant:${SAAS_VERSION}

    # OpsAny Database Init
    shell_log "------Database Migration (output: ${SHELL_LOG})------"
    if docker exec -e OPS_ANY_ENV=production \
        opsany-proxy-opsant /bin/sh -c "/usr/local/bin/python3 /opt/opsany-proxy/manage.py migrate --noinput" >> ${SHELL_LOG} 2>&1; then
        shell_log "  migrate: OK"
    else
        shell_error_log "  migrate: FAILED, see ${SHELL_LOG}"
    fi
    if docker exec -e OPS_ANY_ENV=production \
        opsany-proxy-opsant /bin/sh -c "/usr/local/bin/python3 /opt/opsany-proxy/manage.py migrate opsant --noinput" >> ${SHELL_LOG} 2>&1; then
        shell_log "  migrate opsant: OK"
    else
        shell_error_log "  migrate opsant: FAILED, see ${SHELL_LOG}"
    fi
    # OpsAnt 控制台登录名：新装默认 opsant（2.4.0 之前用的是 opsany）。
    # 已记录过账号的环境沿用原值，避免改名后旧密码哈希与审计记录失效。
    OPSANT_WEB_USER="opsant"
    if grep -q "^OPSANT_WEB_USER=" ${INSTALL_PATH}/conf/.passwd_env 2>/dev/null; then
        OPSANT_WEB_USER=$(grep "^OPSANT_WEB_USER=" ${INSTALL_PATH}/conf/.passwd_env | head -1 | cut -d= -f2-)
    fi
    docker exec -e OPS_ANY_ENV=production \
        opsany-proxy-opsant /bin/sh -c "/usr/local/bin/python3 /opt/opsany-proxy/manage.py init_opsant_admin --username=${OPSANT_WEB_USER} --email=proxy@example.com --password=$MYSQL_OPSANY_PASSWORD" >> ${SHELL_LOG} 2>&1
    if ! grep -q "^OPSANT_WEB_USER=" ${INSTALL_PATH}/conf/.passwd_env 2>/dev/null;then
        echo "OPSANT_WEB_USER=${OPSANT_WEB_USER}" >> ${INSTALL_PATH}/conf/.passwd_env
    fi
    if ! grep -q "^OPSANT_WEB_PASSWORD=" ${INSTALL_PATH}/conf/.passwd_env 2>/dev/null;then
        echo "OPSANT_WEB_PASSWORD=${MYSQL_OPSANY_PASSWORD}" >> ${INSTALL_PATH}/conf/.passwd_env
    fi
    chmod 600 ${INSTALL_PATH}/conf/.passwd_env 2>/dev/null
    shell_log "OpsAnt Web ：  ${INSTALL_PATH}/conf/.passwd_env（OPSANT_WEB_USER / OPSANT_WEB_PASSWORD）"
}

# MonogDB Initialize
mongodb_init(){
    shell_log "======MongoDB: MongoDB Initialize======"
    cd ${CDIR}
    sed -i "s/MONGO_WORKBENCH_PASSWORD/${MONGO_WORKBENCH_PASSWORD}/g" ${INSTALL_PATH}/init/mongodb-init/mongodb_init.js
    sed -i "s/MONGO_CMDB_PASSWORD/${MONGO_CMDB_PASSWORD}/g" ${INSTALL_PATH}/init/mongodb-init/mongodb_init.js
    sed -i "s/MONGO_JOB_PASSWORD/${MONGO_JOB_PASSWORD}/g" ${INSTALL_PATH}/init/mongodb-init/mongodb_init.js
    sed -i "s/MONGO_DEVOPS_PASSWORD/${MONGO_DEVOPS_PASSWORD}/g" ${INSTALL_PATH}/init/mongodb-init/mongodb_init.js
    sed -i "s/MONGO_CMP_PASSWORD/${MONGO_CMP_PASSWORD}/g" ${INSTALL_PATH}/init/mongodb-init/mongodb_init.js
    sed -i "s/MONGO_MONITOR_PASSWORD/${MONGO_MONITOR_PASSWORD}/g" ${INSTALL_PATH}/init/mongodb-init/mongodb_init.js
    sed -i "s/MONGO_AUTO_PASSWORD/${MONGO_AUTO_PASSWORD}/g" ${INSTALL_PATH}/init/mongodb-init/mongodb_init.js
    sed -i "s/MONGO_EVENT_PASSWORD/${MONGO_EVENT_PASSWORD}/g" ${INSTALL_PATH}/init/mongodb-init/mongodb_init.js
    sed -i "s/MONGO_PROM_PASSWORD/${MONGO_PROM_PASSWORD}/g" ${INSTALL_PATH}/init/mongodb-init/mongodb_init.js
    sed -i "s/MONGO_KBASE_PASSWORD/${MONGO_KBASE_PASSWORD}/g" ${INSTALL_PATH}/init/mongodb-init/mongodb_init.js
    sed -i "s/MONGO_LLMOPS_PASSWORD/${MONGO_LLMOPS_PASSWORD}/g" ${INSTALL_PATH}/init/mongodb-init/mongodb_init.js

    docker cp ${INSTALL_PATH}/init/mongodb-init/mongodb_init.js opsany-base-mongodb:/opt/
    docker exec -e MONGO_INITDB_ROOT_USERNAME=$MONGO_INITDB_ROOT_USERNAME \
                -e MONGO_INITDB_ROOT_PASSWORD=$MONGO_INITDB_ROOT_PASSWORD \
                opsany-base-mongodb /bin/bash -c "/usr/bin/mongo -u $MONGO_INITDB_ROOT_USERNAME -p $MONGO_INITDB_ROOT_PASSWORD /opt/mongodb_init.js" >> ${SHELL_LOG} 2>&1
    shell_log "======MongoDB: MongoDB Initialize End======"
}

# SaaS Deploy

saas_rbac_deploy(){
    shell_log "======RBAC: Start RBAC======"
    cd ${CDIR}
    # Database 
    export MYSQL_PWD=${MYSQL_ROOT_PASSWORD}
    mysql_saas_init rbac "${MYSQL_OPSANY_RBAC_PASSWORD}"

    # Register rbac
    RBAC_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.rbac_secret_key)
    docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/register_online_saas.py --paas_domain https://${DOMAIN_NAME} --username admin --password ${ADMIN_PASSWORD} --saas_app_code rbac --saas_app_name 统一权限 --saas_app_version ${SAAS_VERSION} --saas_app_secret_key ${RBAC_SECRET_KEY}"

    #python3 ../saas/register_online_saas.py --paas_domain https://${DOMAIN_NAME} --username admin --password ${ADMIN_PASSWORD} --saas_app_code rbac --saas_app_name 统一权限 --saas_app_version ${SAAS_VERSION} --saas_app_secret_key ${RBAC_SECRET_KEY}

    # Modify configuration
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-init.py
    sed -i "s/LOCAL_IP/${LOCAL_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-init.py
    sed -i "s/PAAS_LOGIN_IP/${PAAS_LOGIN_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-init.py
    sed -i "s/PAAS_ESB_IP/${PAAS_ESB_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-init.py
    sed -i "s/RBAC_SECRET_KEY/${RBAC_SECRET_KEY}/g" ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-init.py
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-prod.py
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-prod.py
    sed -i "s/MYSQL_OPSANY_RBAC_PASSWORD/${MYSQL_OPSANY_RBAC_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-prod.py
    sed -i "s/REDIS_SERVER_IP/${REDIS_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-prod.py
    sed -i "s/REDIS_SERVER_PORT/${REDIS_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-prod.py
    sed -i "s/REDIS_SERVER_USER/${REDIS_SERVER_USER}/g" ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-prod.py
    sed -i "s/REDIS_SERVER_PASSWORD/${REDIS_SERVER_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-prod.py

    docker pull ${PAAS_DOCKER_REG}/opsany-saas-ce-rbac:${SAAS_VERSION}
    # Starter container
    docker run -d --restart=always --name opsany-saas-ce-rbac \
       -p 7001:80 \
       -v ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-supervisor.ini:/etc/supervisord.d/rbac.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-uwsgi.ini:/opt/opsany/uwsgi/rbac.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-init.py:/opt/opsany/rbac/config/__init__.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-prod.py:/opt/opsany/rbac/config/prod.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-nginx.conf:/etc/nginx/http.d/default.conf \
       -v ${INSTALL_PATH}/logs/rbac:/opt/opsany/logs/rbac \
       -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
       -v /etc/localtime:/etc/localtime:ro \
       ${PAAS_DOCKER_REG}/opsany-saas-ce-rbac:${SAAS_VERSION}

    # Django migrate
    docker exec -e BK_ENV="production" opsany-saas-ce-rbac /bin/sh -c \
    "python /opt/opsany/rbac/manage.py migrate --noinput && python /opt/opsany/rbac/manage.py createcachetable django_cache > /dev/null" >> ${SHELL_LOG} 2>&1
}

saas_workbench_deploy(){
    shell_log "======Workbench: Start workbench======"
    cd ${CDIR}
    #workbench
    export MYSQL_PWD=${MYSQL_ROOT_PASSWORD}
    mysql_saas_init workbench "${MYSQL_OPSANY_WORKBENCH_PASSWORD}"

    # Register workbench
    if [ -f ${INSTALL_PATH}/conf/.workbench_secret_key ];then
        WORKBENCH_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.workbench_secret_key)
    else
        WORKBENCH_SECRET_KEY=$(openssl rand -hex 16)
        echo $WORKBENCH_SECRET_KEY > ${INSTALL_PATH}/conf/.workbench_secret_key
    fi
    docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/register_online_saas.py --paas_domain https://${DOMAIN_NAME} --username admin --password ${ADMIN_PASSWORD} --saas_app_code workbench --saas_app_name 工作台 --saas_app_version ${SAAS_VERSION} --saas_app_secret_key ${WORKBENCH_SECRET_KEY}"

    # Modify configuration
    WORKBENCH_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.workbench_secret_key)
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-init.py
    sed -i "s/LOCAL_IP/${LOCAL_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-init.py
    sed -i "s/PAAS_LOGIN_IP/${PAAS_LOGIN_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-init.py
    sed -i "s/PAAS_ESB_IP/${PAAS_ESB_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-init.py
    sed -i "s/WORKBENCH_SECRET_KEY/${WORKBENCH_SECRET_KEY}/g" ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-init.py
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-prod.py
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-prod.py
    sed -i "s/MYSQL_OPSANY_WORKBENCH_PASSWORD/${MYSQL_OPSANY_WORKBENCH_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-prod.py
    sed -i "s/MONGO_SERVER_IP/${MONGO_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-prod.py
    sed -i "s/MONGO_SERVER_PORT/${MONGO_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-prod.py
    sed -i "s/MONGO_WORKBENCH_PASSWORD/${MONGO_WORKBENCH_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-prod.py
    sed -i "s/REDIS_SERVER_IP/${REDIS_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-prod.py
    sed -i "s/REDIS_SERVER_PORT/${REDIS_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-prod.py
    sed -i "s/REDIS_SERVER_USER/${REDIS_SERVER_USER}/g" ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-prod.py
    sed -i "s/REDIS_SERVER_PASSWORD/${REDIS_SERVER_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-prod.py

    docker pull ${PAAS_DOCKER_REG}/opsany-saas-ce-workbench:${SAAS_VERSION}
    # Starter container
    docker run -d --restart=always --name opsany-saas-ce-workbench \
       -p 7002:80 \
       -v ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-supervisor.ini:/etc/supervisord.d/workbench.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-uwsgi.ini:/opt/opsany/uwsgi/workbench.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-init.py:/opt/opsany/workbench/config/__init__.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-prod.py:/opt/opsany/workbench/config/prod.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-nginx.conf:/etc/nginx/http.d/default.conf \
       -v ${INSTALL_PATH}/logs/workbench:/opt/opsany/logs/workbench \
       -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
       -v /etc/localtime:/etc/localtime:ro \
       ${PAAS_DOCKER_REG}/opsany-saas-ce-workbench:${SAAS_VERSION}
    # Django migrate
    # 🔴 迁移失败必须显式报错。以前这行只重定向 stdout，Django 的 CommandError
    #   （如「Conflicting migrations detected」迁移图分叉）走 stderr 直接打到终端，
    #   SHELL_LOG 里只剩一行空记录 —— 看起来像"没执行 migrate"，实际是执行了但失败，
    #   结果所有表一张没建，工作台上线即 500/401。故补 2>&1 + 失败告警。
    docker exec -e BK_ENV="production" opsany-saas-ce-workbench /bin/sh -c \
    "python /opt/opsany/workbench/manage.py migrate --noinput && python /opt/opsany/workbench/manage.py createcachetable django_cache > /dev/null" >> ${SHELL_LOG} 2>&1 \
        || shell_error_log "workbench database migration failed, see ${SHELL_LOG}"
}

saas_cmdb_deploy(){
    shell_log "======CMDB: Start cmdb======"
    cd ${CDIR}
    #cmdb
    export MYSQL_PWD=${MYSQL_ROOT_PASSWORD}
    mysql_saas_init cmdb "${MYSQL_OPSANY_CMDB_PASSWORD}"

    # Register cmdb
    if [ -f ${INSTALL_PATH}/conf/.cmdb_secret_key ];then
        CMDB_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.cmdb_secret_key)
    else
        CMDB_SECRET_KEY=$(openssl rand -hex 16)
        echo $CMDB_SECRET_KEY > ${INSTALL_PATH}/conf/.cmdb_secret_key
    fi
    docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/register_online_saas.py --paas_domain https://${DOMAIN_NAME} --username admin --password ${ADMIN_PASSWORD} --saas_app_code cmdb --saas_app_name 资源平台 --saas_app_version ${SAAS_VERSION} --saas_app_secret_key ${CMDB_SECRET_KEY}"

    # Modify configuration
    CMDB_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.cmdb_secret_key)
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-init.py
    sed -i "s/LOCAL_IP/${LOCAL_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-init.py
    sed -i "s/PAAS_LOGIN_IP/${PAAS_LOGIN_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-init.py
    sed -i "s/PAAS_ESB_IP/${PAAS_ESB_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-init.py
    sed -i "s/CMDB_SECRET_KEY/${CMDB_SECRET_KEY}/g" ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-init.py
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-prod.py
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-prod.py
    sed -i "s/MYSQL_OPSANY_CMDB_PASSWORD/${MYSQL_OPSANY_CMDB_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-prod.py
    sed -i "s/MONGO_SERVER_IP/${MONGO_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-prod.py
    sed -i "s/MONGO_SERVER_PORT/${MONGO_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-prod.py
    sed -i "s/MONGO_CMDB_PASSWORD/${MONGO_CMDB_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-prod.py
    sed -i "s/REDIS_SERVER_IP/${REDIS_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-prod.py
    sed -i "s/REDIS_SERVER_PORT/${REDIS_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-prod.py
    sed -i "s/REDIS_SERVER_USER/${REDIS_SERVER_USER}/g" ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-prod.py
    sed -i "s/REDIS_SERVER_PASSWORD/${REDIS_SERVER_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-prod.py

    docker pull ${PAAS_DOCKER_REG}/opsany-saas-ce-cmdb:${SAAS_VERSION}
    # Starter container
    # 🔴 DATA_AUTH_LEGACY_READONLY=1：资源授权页（旧数据权限入口）在新装环境一律只读，
    #    按钮置灰 + 顶部提示「已迁移到统一权限管理」。功能归属已迁至统一权限的「权限策略」。
    #    ⚠️ 只在「新装」脚本里加。升级脚本 opsany-ce-update.sh 的那条 docker run 不要加：
    #       存量环境若尚未迁移数据权限，仍需允许使用旧入口，加了会把人锁死。
    docker run -d --restart=always --name opsany-saas-ce-cmdb \
       -p 7003:80 \
       -v ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-supervisor.ini:/etc/supervisord.d/cmdb.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-uwsgi.ini:/opt/opsany/uwsgi/cmdb.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-init.py:/opt/opsany/cmdb/config/__init__.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-prod.py:/opt/opsany/cmdb/config/prod.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-nginx.conf:/etc/nginx/http.d/default.conf \
       -v ${INSTALL_PATH}/logs/cmdb:/opt/opsany/logs/cmdb \
       -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
       -v /etc/localtime:/etc/localtime:ro \
       -e DATA_AUTH_LEGACY_READONLY=1 \
       ${PAAS_DOCKER_REG}/opsany-saas-ce-cmdb:${SAAS_VERSION}
    
    # Django migrate
    docker exec -e BK_ENV="production" opsany-saas-ce-cmdb /bin/sh -c \
    "python /opt/opsany/cmdb/manage.py migrate --noinput && python /opt/opsany/cmdb/manage.py createcachetable django_cache > /dev/null" >> ${SHELL_LOG} 2>&1

    # djcelery -> django_celery_beat periodic task migration (celery 3 -> 5; on a fresh DB there are no legacy tables, the command skips itself)
    docker exec -e BK_ENV="production" opsany-saas-ce-cmdb /bin/sh -c \
    "python /opt/opsany/cmdb/manage.py migrate_djcelery_tasks 2>&1 || echo '[WARN] cmdb migrate_djcelery_tasks failed, see ${SHELL_LOG}'" >> ${SHELL_LOG} 2>&1
}

saas_control_deploy(){
    shell_log "======Control: Start control======"
    cd ${CDIR}
    #control
    export MYSQL_PWD=${MYSQL_ROOT_PASSWORD}
    mysql_saas_init control "${MYSQL_OPSANY_CONTROL_PASSWORD}"
    
    # Register control
    if [ -f ${INSTALL_PATH}/conf/.control_secret_key ];then
        CONTROL_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.control_secret_key)
    else
        CONTROL_SECRET_KEY=$(openssl rand -hex 16)
        echo $CONTROL_SECRET_KEY > ${INSTALL_PATH}/conf/.control_secret_key
    fi 
    docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/register_online_saas.py --paas_domain https://${DOMAIN_NAME} --username admin --password ${ADMIN_PASSWORD} --saas_app_code control --saas_app_name 管控平台 --saas_app_version ${SAAS_VERSION} --saas_app_secret_key ${CONTROL_SECRET_KEY}"

    # Modify configuration
    CONTROL_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.control_secret_key)
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/control/control-init.py
    sed -i "s/LOCAL_IP/${LOCAL_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/control/control-init.py
    sed -i "s/PAAS_LOGIN_IP/${PAAS_LOGIN_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/control/control-init.py
    sed -i "s/PAAS_ESB_IP/${PAAS_ESB_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/control/control-init.py
    sed -i "s/CONTROL_SECRET_KEY/${CONTROL_SECRET_KEY}/g" ${INSTALL_PATH}/conf/opsany-saas/control/control-init.py
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/control/control-prod.py
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/control/control-prod.py
    sed -i "s/MYSQL_OPSANY_CONTROL_PASSWORD/${MYSQL_OPSANY_CONTROL_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/control/control-prod.py
    sed -i "s/REDIS_SERVER_IP/${REDIS_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/control/control-prod.py
    sed -i "s/REDIS_SERVER_PORT/${REDIS_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/control/control-prod.py
    sed -i "s/REDIS_SERVER_USER/${REDIS_SERVER_USER}/g" ${INSTALL_PATH}/conf/opsany-saas/control/control-prod.py
    sed -i "s/REDIS_SERVER_PASSWORD/${REDIS_SERVER_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/control/control-prod.py

    docker pull ${PAAS_DOCKER_REG}/opsany-saas-ce-control:${SAAS_VERSION}
    # Starter container
    docker run -d --restart=always --name opsany-saas-ce-control \
       -p 7004:80 \
       -v ${INSTALL_PATH}/conf/opsany-saas/control/control-supervisor.ini:/etc/supervisord.d/control.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/control/control-uwsgi.ini:/opt/opsany/uwsgi/control.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/control/control-init.py:/opt/opsany/control/config/__init__.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/control/control-prod.py:/opt/opsany/control/config/prod.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/control/control-nginx.conf:/etc/nginx/http.d/default.conf \
       -v ${INSTALL_PATH}/logs:/opt/opsany/logs \
       -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
       -v /etc/localtime:/etc/localtime:ro \
       ${PAAS_DOCKER_REG}/opsany-saas-ce-control:${SAAS_VERSION}
    
    # Django migrate
    docker exec -e BK_ENV="production" opsany-saas-ce-control /bin/sh -c \
    "python /opt/opsany/control/manage.py migrate --noinput && python /opt/opsany/control/manage.py createcachetable django_cache > /dev/null" >> ${SHELL_LOG} 2>&1
}

saas_job_deploy(){
    shell_log "======Job: Start job======"
    cd ${CDIR}
    #job
    export MYSQL_PWD=${MYSQL_ROOT_PASSWORD}
    mysql_saas_init job "${MYSQL_OPSANY_JOB_PASSWORD}"

    # Register job
    if [ -f ${INSTALL_PATH}/conf/.job_secret_key ];then
        JOB_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.job_secret_key)
    else
        JOB_SECRET_KEY=$(openssl rand -hex 16)
        echo $JOB_SECRET_KEY > ${INSTALL_PATH}/conf/.job_secret_key
    fi 
    docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/register_online_saas.py --paas_domain https://${DOMAIN_NAME} --username admin --password ${ADMIN_PASSWORD} --saas_app_code job --saas_app_name 作业平台 --saas_app_version ${SAAS_VERSION} --saas_app_secret_key ${JOB_SECRET_KEY}"

    # Modify configuration
    JOB_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.job_secret_key)
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/job/job-init.py
    sed -i "s/LOCAL_IP/${LOCAL_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/job/job-init.py
    sed -i "s/PAAS_LOGIN_IP/${PAAS_LOGIN_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/job/job-init.py
    sed -i "s/PAAS_ESB_IP/${PAAS_ESB_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/job/job-init.py
    sed -i "s/JOB_SECRET_KEY/${JOB_SECRET_KEY}/g" ${INSTALL_PATH}/conf/opsany-saas/job/job-init.py
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/job/job-prod.py
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/job/job-prod.py
    sed -i "s/MYSQL_OPSANY_JOB_PASSWORD/${MYSQL_OPSANY_JOB_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/job/job-prod.py
    sed -i "s/MONGO_SERVER_IP/${MONGO_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/job/job-prod.py
    sed -i "s/MONGO_SERVER_PORT/${MONGO_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/job/job-prod.py
    sed -i "s/MONGO_JOB_PASSWORD/${MONGO_JOB_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/job/job-prod.py
    sed -i "s/REDIS_SERVER_IP/${REDIS_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/job/job-prod.py
    sed -i "s/REDIS_SERVER_PORT/${REDIS_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/job/job-prod.py
    sed -i "s/REDIS_SERVER_USER/${REDIS_SERVER_USER}/g" ${INSTALL_PATH}/conf/opsany-saas/job/job-prod.py
    sed -i "s/REDIS_SERVER_PASSWORD/${REDIS_SERVER_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/job/job-prod.py

    docker pull ${PAAS_DOCKER_REG}/opsany-saas-ce-job:${SAAS_VERSION}
    # Starter container
    docker run -d --restart=always --name opsany-saas-ce-job \
       -p 7005:80 \
       -v ${INSTALL_PATH}/conf/opsany-saas/job/job-supervisor.ini:/etc/supervisord.d/job.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/job/job-uwsgi.ini:/opt/opsany/uwsgi/job.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/job/job-init.py:/opt/opsany/job/config/__init__.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/job/job-prod.py:/opt/opsany/job/config/prod.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/job/job-nginx.conf:/etc/nginx/http.d/default.conf \
       -v ${INSTALL_PATH}/logs/job:/opt/opsany/logs/job \
       -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
       -v /etc/localtime:/etc/localtime:ro \
       ${PAAS_DOCKER_REG}/opsany-saas-ce-job:${SAAS_VERSION}
    
    # Django migrate
    docker exec -e BK_ENV="production" opsany-saas-ce-job /bin/sh -c \
    "python /opt/opsany/job/manage.py migrate --noinput && python /opt/opsany/job/manage.py createcachetable django_cache > /dev/null" >> ${SHELL_LOG} 2>&1
    # Register the temp data cleanup schedule (fast-exec temp jobs kept 1 day, execution history kept 30 days)
    # If the image is older and lacks the command, only warn -- do not abort the install
    docker exec -e BK_ENV="production" opsany-saas-ce-job /bin/sh -c \
    "python /opt/opsany/job/manage.py clean_temp_data --ensure-schedule" >> ${SHELL_LOG} 2>&1 || \
    echo "[WARN] failed to register job clean_temp_data (image may be old), skipped" >> ${SHELL_LOG}

    # 修正存量定时作业的 crontab 时区
    # ---------------------------------------------------------------
    # django-celery-beat 的 CrontabSchedule.timezone 默认值取自
    #   getattr(settings, "%s_TIMEZONE" % current_app.namespace)
    # blueapps 建 celery app 时没设 namespace（None），拼出 "None_TIMEZONE"，
    # 取不到就兜底 'UTC'。界面新建的定时作业因此落成 UTC 行，cron 按 UTC 解释
    # （实测 `* * * * *` 要等 7 小时 36 分才到期，等同于「不执行」）。
    # 新版 job-init.py 已在 save() 上兜底，这里只把**存量** UTC 行改回来。
    # 幂等：没有 UTC 行时影响 0 行；失败只告警，不中断安装/升级。
    # 代码用 base64 传：多层 sh -c 嵌套时引号几乎不可控（实测直接内联 Syntax error）。
    docker exec -e BK_ENV="production" opsany-saas-ce-job python -c \
    "import base64; exec(base64.b64decode('aW1wb3J0IG9zLCBzeXMsIGRqYW5nbwpzeXMucGF0aC5pbnNlcnQoMCwgIi9vcHQvb3BzYW55L2pvYiIpCm9zLmVudmlyb24uc2V0ZGVmYXVsdCgiREpBTkdPX1NFVFRJTkdTX01PRFVMRSIsICJzZXR0aW5ncyIpCmRqYW5nby5zZXR1cCgpCmZyb20gZGphbmdvX2NlbGVyeV9iZWF0Lm1vZGVscyBpbXBvcnQgQ3JvbnRhYlNjaGVkdWxlCm4gPSBDcm9udGFiU2NoZWR1bGUub2JqZWN0cy5maWx0ZXIodGltZXpvbmVfX2luPVsiVVRDIiwgIiJdKS51cGRhdGUodGltZXpvbmU9IkFzaWEvU2hhbmdoYWkiKQpwcmludCgiam9iIGNyb250YWIgdGltZXpvbmUgZml4ZWQ6IiwgbikK').decode())" >> ${SHELL_LOG} 2>&1 || \
    echo "[WARN] job crontab timezone fix skipped (dcb not ready)" >> ${SHELL_LOG}
}

# ==============================================================================
# Prometheus base components (consul / prometheus / alertmanager / blackbox-exporter)
#
# Why here: the application monitoring app (prom) has been merged into monitor. Its data access,
#       app analytics, uptime probes and alert rules all talk to these four containers, so they must be
#       running before monitor is installed. The logic equals install/prom-install.sh (CE flavour: init-ce-prometheus.py);
#       it is inlined so that a fresh install completes with one command. For upgrades you can still run
#       install/prom-install.sh all -- both are idempotent and will not collide on container names.
# ==============================================================================
prom_container_exists(){
    docker ps -a --format '{{.Names}}' | grep -qx "$1"
}

prom_install_init(){
    shell_log "======Prometheus: Install Init======"
    # conf is normally created by paas-install; created here as a fallback so that running the monitor
    # branch alone does not fail writing .consul_token / .passwd_env (No such file or directory)
    mkdir -p ${INSTALL_PATH}/{conf,uploads/prometheus-config/rules,prometheus-volume/conf,prometheus-volume/data,prometheus-volume/template,prometheus-volume/alertmanager,consul-volume/data,consul-volume/config}
    # 网络设备 SNMP：file_sd 目标目录（管控平台纳管设备时写入）
    mkdir -p ${INSTALL_PATH}/uploads/prometheus-config/snmp_targets
    # file_sd 目标目录与「带认证独立 job」目录（prometheus.yml 分别用
    # file_sd_configs / scrape_config_files 加载），由管控平台经控制器写入
    mkdir -p ${INSTALL_PATH}/uploads/prometheus-config/targets
    mkdir -p ${INSTALL_PATH}/uploads/prometheus-config/scrape_jobs
    # node_exporter basic auth：管控平台按主机生成独立 job 文件（scrape_config_files 加载）
    mkdir -p ${INSTALL_PATH}/uploads/prometheus-config/scrape_jobs
    # scrape_config_files 要求文件顶层为 mapping（scrape_configs: [...]），写裸数组会被 v2.55 严格解析拒绝导致启动失败
    echo "scrape_configs: []" > ${INSTALL_PATH}/uploads/prometheus-config/scrape_jobs/_keep.yml
    cd ${CDIR}
    # snmp.yml 的 auths 段由管控平台按设备凭据维护，不能被模板覆盖 → 先备份再还原
    snmp_yml="${INSTALL_PATH}/uploads/prometheus-config/snmp.yml"
    snmp_keep=""
    if [ -f "${snmp_yml}" ]; then
        snmp_keep="${snmp_yml}.keep"
        /bin/cp "${snmp_yml}" "${snmp_keep}"
    fi
    /bin/cp -r ./conf/prometheus/* ${INSTALL_PATH}/prometheus-volume/conf/
    if [ -n "${snmp_keep}" ]; then
        mv -f "${snmp_keep}" "${snmp_yml}"
    fi
    /bin/cp conf/consul.hcl ${INSTALL_PATH}/consul-volume/config/
    chmod -R 777 ${INSTALL_PATH}/prometheus-volume/
}

prom_consul_install(){
    shell_log "======Prometheus: Start Consul======"
    # Reuse the existing token: when the container already exists consul is not restarted, and a new token would
    # no longer match the token inside prometheus.yml (symptom: no targets scraped)
    if [ -f "${INSTALL_PATH}/conf/.consul_token" ]; then
        CONSUL_TOKEN=$(cat ${INSTALL_PATH}/conf/.consul_token)
    else
        CONSUL_TOKEN=$(openssl rand -hex 16 | sed -E 's/(.{8})(.{4})(.{4})(.{4})(.{12})/\1-\2-\3-\4-\5/')
        echo ${CONSUL_TOKEN} > ${INSTALL_PATH}/conf/.consul_token
    fi
    sed -i "s#PROM_CONSUL_SERVER#${PROXY_LOCAL_IP}#g" ${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml
    sed -i "s#CONSUL_TOKEN#${CONSUL_TOKEN}#g" ${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml
    sed -i "s#CONSUL_TOKEN#${CONSUL_TOKEN}#g" ${INSTALL_PATH}/consul-volume/config/consul.hcl
    if prom_container_exists opsany-base-consul; then
        shell_warning_log "opsany-base-consul already exists, skip create"
        docker start opsany-base-consul >/dev/null 2>&1
    else
        docker run --name opsany-base-consul -d --restart=always --privileged \
               -p 8500:8500 \
               -v ${INSTALL_PATH}/consul-volume/config:/consul/config \
               -v ${INSTALL_PATH}/consul-volume/data:/consul/data \
               ${PAAS_DOCKER_REG}/consul:1.12.3${CPU_ARCH}
    fi
}

prom_prometheus_install(){
    shell_log "======Prometheus: Start Prometheus Server======"
    if [ -z "${PROM_SERVER_PASSWD}" ]; then
        export PROM_SERVER_PASSWD="${ADMIN_PASSWORD:-admin}"
    fi
    # Basic Auth config (bcrypt). web.yml is reset from the template on every run of prom_install_init,
    # so the hash must be regenerated here; if generation fails, do NOT start the container -- otherwise web.yml
    # keeps the literal PROM_SERVER_HASH and every request returns 401 once prometheus is up.
    PROM_SERVER_HASH=$(docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/prom-pass.py ${PROM_SERVER_PASSWD}" 2>/dev/null)
    if [ -z "${PROM_SERVER_HASH}" ]; then
        shell_error_log "Prometheus basic auth hash generate failed (opsany-paas-websocket not ready?), skip prometheus"
        return 1
    fi
    sed -i "s#PROM_SERVER_HASH#${PROM_SERVER_HASH}#g" ${INSTALL_PATH}/prometheus-volume/conf/web.yml
    sed -i "s#LOCAL_IP#${PROXY_LOCAL_IP}#g" ${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml
    sed -i "s#PROM_SERVER_PASSWD#${PROM_SERVER_PASSWD}#g" ${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml

    # 升级场景：老版本 Prometheus 容器没有挂载 snmp_targets / scrape_jobs 目录。
    # 指标数据在 prometheus-volume/data 卷里，重建容器不会丢数据。
    if prom_container_exists opsany-base-prometheus-server && \
       { ! docker inspect opsany-base-prometheus-server --format '{{range .Mounts}}{{.Destination}} {{end}}' | grep -q 'prometheus-config/snmp_targets' || \
         ! docker inspect opsany-base-prometheus-server --format '{{range .Mounts}}{{.Destination}} {{end}}' | grep -q 'prometheus-config/scrape_jobs'; }; then
        shell_warning_log "Prometheus container is missing snmp_targets / scrape_jobs mounts (upgraded from an older version), recreating container"
        docker rm -f opsany-base-prometheus-server >/dev/null 2>&1
    fi

    if prom_container_exists opsany-base-prometheus-server; then
        shell_warning_log "opsany-base-prometheus-server already exists, restart to reload config"
        docker restart opsany-base-prometheus-server >/dev/null 2>&1
    else
    docker run -d --restart=always --name opsany-base-prometheus-server \
    -p 9090:9090 \
    -v ${INSTALL_PATH}/prometheus-volume/data/:/prometheus \
    -v ${INSTALL_PATH}/uploads/prometheus-config/rules/:/var/lib/prometheus-config/rules \
    -v ${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml:/etc/prometheus/prometheus.yml \
    -v ${INSTALL_PATH}/prometheus-volume/conf/web.yml:/etc/prometheus/web.yml \
    -v ${INSTALL_PATH}/uploads/prometheus-config/snmp_targets/:/etc/prometheus/snmp_targets/ \
    -v ${INSTALL_PATH}/uploads/prometheus-config/targets/:/etc/prometheus/targets/ \
    -v ${INSTALL_PATH}/uploads/prometheus-config/scrape_jobs/:/etc/prometheus/scrape_jobs/ \
    -v ${INSTALL_PATH}/uploads/prometheus-config/scrape_jobs/:/etc/prometheus/scrape_jobs/ \
    -v /etc/localtime:/etc/localtime:ro \
    ${PAAS_DOCKER_REG}/prometheus:v2.55.1${CPU_ARCH} --config.file=/etc/prometheus/prometheus.yml --storage.tsdb.path=/prometheus --web.console.libraries=/usr/share/prometheus/console_libraries --web.console.templates=/usr/share/prometheus/consoles --web.config.file=/etc/prometheus/web.yml --web.enable-lifecycle --web.enable-remote-write-receiver --storage.tsdb.retention.time=3y
    fi
}

prom_alertmanager_install(){
    shell_log "======Prometheus: Start Alertmanager======"
    mkdir -p "${INSTALL_PATH}/prometheus-volume/alertmanager/" "${INSTALL_PATH}/prometheus-volume/template/"

    # web.yml 的 basic auth hash 必须是真实 bcrypt。prom_install_init 每次都会用模板
    # 覆盖 conf，如果生成 hash 的步骤没跑到（websocket 未就绪 / 单独执行 monitor 分支），
    # 这里会残留字面量 PROM_SERVER_HASH：Alertmanager 会启动，但所有请求 401，
    # 表现为保存通知策略报「token 认证失败」。启动前再兜一次。
    PROM_WEB_CONF="${INSTALL_PATH}/prometheus-volume/conf/web.yml"
    if [ -f "${PROM_WEB_CONF}" ] && grep -q "PROM_SERVER_HASH" "${PROM_WEB_CONF}"; then
        shell_warning_log "web.yml still has PROM_SERVER_HASH placeholder, regenerating"
        PROM_SERVER_HASH=$(docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/prom-pass.py ${PROM_SERVER_PASSWD}" 2>/dev/null)
        if [ -z "${PROM_SERVER_HASH}" ]; then
            shell_error_log "Alertmanager basic auth hash generate failed, skip starting alertmanager"
            return 1
        fi
        sed -i "s#PROM_SERVER_HASH#${PROM_SERVER_HASH}#g" "${PROM_WEB_CONF}"
    fi
    if [ ! -f "${INSTALL_PATH}/prometheus-volume/conf/alertmanager.yml" ]; then
        /bin/cp ./conf/prometheus/alertmanager.yml "${INSTALL_PATH}/prometheus-volume/conf/alertmanager.yml"
    fi
    # prometheus.yml is rebuilt from the template each time, then filled with the current token/password (idempotent)
    /bin/cp ./conf/prometheus/prometheus.yml "${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml"
    CONSUL_TOKEN=$(cat ${INSTALL_PATH}/conf/.consul_token 2>/dev/null)
    sed -i "s#PROM_CONSUL_SERVER#${PROXY_LOCAL_IP}#g" ${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml
    sed -i "s#CONSUL_TOKEN#${CONSUL_TOKEN}#g" ${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml
    sed -i "s#LOCAL_IP#${PROXY_LOCAL_IP}#g" ${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml
    sed -i "s#PROM_SERVER_PASSWD#${PROM_SERVER_PASSWD}#g" ${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml
    docker restart opsany-base-prometheus-server >/dev/null 2>&1

    if prom_container_exists opsany-base-alertmanager-server; then
        shell_warning_log "opsany-base-alertmanager-server already exists, restart to reload config"
        docker restart opsany-base-alertmanager-server >/dev/null 2>&1
    else
    docker run -d --restart=always --name opsany-base-alertmanager-server \
    -p 9093:9093 \
    -v ${INSTALL_PATH}/prometheus-volume/template/:/etc/alertmanager/template \
    -v ${INSTALL_PATH}/prometheus-volume/conf/alertmanager.yml:/etc/alertmanager/alertmanager.yml \
    -v ${INSTALL_PATH}/prometheus-volume/conf/web.yml:/etc/alertmanager/web.yml \
    -v ${INSTALL_PATH}/prometheus-volume/alertmanager/:/alertmanager \
    -v /etc/localtime:/etc/localtime:ro \
    -d ${PAAS_DOCKER_REG}/alertmanager:v0.27.0${CPU_ARCH} --config.file=/etc/alertmanager/alertmanager.yml --storage.path=/alertmanager --web.config.file=/etc/alertmanager/web.yml
    fi
}

prom_blackbox_install(){
    shell_log "======Prometheus: Start Blackbox Exporter======"
    if [ ! -f "${INSTALL_PATH}/prometheus-volume/conf/blackbox.yml" ]; then
        /bin/cp ./conf/prometheus/blackbox.yml "${INSTALL_PATH}/prometheus-volume/conf/blackbox.yml"
    fi
    /bin/cp ./conf/prometheus/prometheus.yml "${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml"
    CONSUL_TOKEN=$(cat ${INSTALL_PATH}/conf/.consul_token 2>/dev/null)
    sed -i "s#PROM_CONSUL_SERVER#${PROXY_LOCAL_IP}#g" ${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml
    sed -i "s#CONSUL_TOKEN#${CONSUL_TOKEN}#g" ${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml
    sed -i "s#LOCAL_IP#${PROXY_LOCAL_IP}#g" ${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml
    sed -i "s#PROM_SERVER_PASSWD#${PROM_SERVER_PASSWD}#g" ${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml
    docker restart opsany-base-prometheus-server >/dev/null 2>&1

    if prom_container_exists opsany-base-blackbox-exporter; then
        shell_warning_log "opsany-base-blackbox-exporter already exists, restart to reload config"
        docker restart opsany-base-blackbox-exporter >/dev/null 2>&1
    else
    docker run -itd \
    -p 9115:9115 \
    --name opsany-base-blackbox-exporter \
    -v ${INSTALL_PATH}/prometheus-volume/conf/blackbox.yml:/config/blackbox.yml \
    ${PAAS_DOCKER_REG}/blackbox-exporter:v0.25.0${CPU_ARCH} --config.file=/config/blackbox.yml
    fi
}

# Register consul/prometheus/alertmanager/blackbox into "Data Access" (the former prom initialization)

# 网络设备 SNMP 采集（snmp_exporter）
#
# SNMP 是「一个 exporter 采多台设备」的模型：/snmp?target=<设备IP>&module=<厂商模块>&auth=<凭据档案>。
# 设备清单由管控平台写入 file_sd（prometheus-volume/conf/snmp_targets/*.json），
# 因此纳管新设备不需要重启 Prometheus；但新增设备凭据需要重载 snmp.yml（管控平台负责 SIGHUP）。
prom_snmp_exporter_install(){
    shell_log "======Prometheus: Start snmp-exporter======"
    if [ ! -f "${INSTALL_PATH}/uploads/prometheus-config/snmp.yml" ]; then
        /bin/cp ./conf/prometheus/snmp.yml "${INSTALL_PATH}/uploads/prometheus-config/snmp.yml"
    fi
    mkdir -p ${INSTALL_PATH}/uploads/prometheus-config/snmp_targets
    # 镜像缺失时只告警：网络设备监控不可用，但不应阻断主机/数据库等其它监控的安装
    if ! docker image inspect ${PAAS_DOCKER_REG}/snmp-exporter:v0.31.0${CPU_ARCH} >/dev/null 2>&1; then
        if ! docker pull ${PAAS_DOCKER_REG}/snmp-exporter:v0.31.0${CPU_ARCH} >/dev/null 2>&1; then
            shell_warning_log "snmp-exporter image unavailable (prom/snmp-exporter:v0.31.0 required), skipping network device SNMP collection"
            return 0
        fi
    fi
    # 配置文件位置变更（prometheus-volume/conf → uploads/prometheus-config）时，
    # 老容器的挂载还指向旧文件：重建容器，否则 exporter 读到的是不存在的路径。
    if prom_container_exists opsany-base-snmp-exporter && \
       ! docker inspect opsany-base-snmp-exporter --format '{{range .Mounts}}{{.Source}} {{end}}' | grep -q 'prometheus-config/snmp.yml'; then
        shell_warning_log "snmp-exporter container uses the legacy mount path, recreating container"
        docker rm -f opsany-base-snmp-exporter >/dev/null 2>&1
    fi
    if prom_container_exists opsany-base-snmp-exporter; then
        shell_warning_log "opsany-base-snmp-exporter already exists, restart to reload config"
        docker restart opsany-base-snmp-exporter >/dev/null 2>&1
    else
    docker run -d --restart=always --name opsany-base-snmp-exporter \
    -p 9116:9116 \
    -v ${INSTALL_PATH}/uploads/prometheus-config/snmp.yml:/etc/snmp_exporter/snmp.yml \
    -v /etc/localtime:/etc/localtime:ro \
    ${PAAS_DOCKER_REG}/snmp-exporter:v0.31.0${CPU_ARCH}
    fi
    shell_log "snmp-exporter: http://${PROXY_LOCAL_IP}:9116"
}

prom_init_config(){
    shell_log "======Prometheus: Register to Data Access======"
    if [ -z "$(docker ps --format '{{.Names}}' | grep -x 'opsany-paas-websocket')" ]; then
        shell_warning_log "opsany-paas-websocket not running, skip prometheus init (run prom-install.sh register later to complete it)"
        return 0
    fi
    if [ -z "$ADMIN_PASSWORD" ];then
        source ${INSTALL_PATH}/conf/.passwd_env 2>/dev/null
    fi
    if [ -z "$ADMIN_PASSWORD" ];then
        export ADMIN_PASSWORD="admin"
    fi
    CONSUL_TOKEN=$(cat ${INSTALL_PATH}/conf/.consul_token 2>/dev/null)
    if docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/init-ce-prometheus.py --domain '${DOMAIN_NAME}' --local_ip '${LOCAL_IP}' --username 'admin' --password '${ADMIN_PASSWORD}' --prom_username 'admin' --prom_password '${PROM_SERVER_PASSWD}' --consul_token '${CONSUL_TOKEN}' --alertmanager_username 'admin' --alertmanager_password '${PROM_SERVER_PASSWD}'" >> ${SHELL_LOG} 2>&1; then
        shell_log "Prometheus registered to OpsAny(control): http://${LOCAL_IP}:9090"
    else
        shell_warning_log "Prometheus register to OpsAny FAILED (see ${SHELL_LOG}); retry with ./prom-install.sh register"
    fi
    prom_opsant_init
}

# Register the same Prometheus into OpsAnt itself (系统设置 - Prometheus 接入 / opsant_prom_config).
# 🔴 以前只有 OpsAnt 的 opsant-install.sh 写这张表，社区版全新安装从不写 ——
#    控制台「从控制器同步」必然回「OpsAnt 尚未配置 Prometheus 接入」，
#    OpsAnt 自己的监控图表 / 告警规则也全空。
prom_opsant_init(){
    # 统一走 lib/prom-register.sh：写入完整字段（含 Alertmanager 认证）、导入内置告警规则，
    # 与 prom-install.sh / opsany-ce-update.sh 共用同一实现。
    shell_log "======Prometheus: Register to OpsAnt======"
    prom_opsant_register
    local rc=$?
    [ ${rc} -eq 0 ] && return 0
    shell_warning_log "Prometheus register to OpsAnt not completed (rc=${rc}); retry with ./prom-install.sh register"
    return 0
}

# Called right before installing monitor: four base containers
# 🔴 这里不要调 prom_init_config（注册到「数据接入」）。
#    注册动作要通过 control 接口建 Prometheus Server 并绑定控制器，而「默认控制器」
#    是 saas_base_init 里的 init-ce-base.py 才创建的 —— 它在 saas_monitor_deploy 之后，
#    早注册必然报「默认控制器不存在」，Prometheus 数据源也就绑不上控制器。
#    注册已挪到 saas_base_init 中 init-ce-base 之后执行。
prometheus_components_install(){
    prom_install_init
    prom_consul_install
    # prom_prometheus_install 在 basic auth hash 生成失败时返回非 0。
    # 这时 web.yml 还留着字面量 PROM_SERVER_HASH，若继续启动 Alertmanager，
    # 它会带着无效的 bcrypt 跑起来，之后每次保存通知策略都报
    # 「更新Alertmanager配置失败：token 认证失败」—— 所以直接停在这里。
    if ! prom_prometheus_install; then
        shell_error_log "prometheus basic auth init failed, skip alertmanager/blackbox"
        return 1
    fi
    prom_alertmanager_install
    prom_blackbox_install
    prom_snmp_exporter_install
}

# 平台间告警导出鉴权 token：监控平台校验 X-OpsAny-Token，稳定性平台带同一个值来拉。
# 首次安装/升级生成一次并持久化到 .passwd_env，之后复用（每次重装都换会让对端失效）。
ensure_alert_sync_token(){
    if [ -z "${OPSANY_ALERT_SYNC_TOKEN}" ] && [ -f "${INSTALL_PATH}/conf/.passwd_env" ]; then
        OPSANY_ALERT_SYNC_TOKEN=$(grep '^OPSANY_ALERT_SYNC_TOKEN=' ${INSTALL_PATH}/conf/.passwd_env 2>/dev/null | head -1 | cut -d= -f2-)
    fi
    if [ -z "${OPSANY_ALERT_SYNC_TOKEN}" ]; then
        OPSANY_ALERT_SYNC_TOKEN=$(openssl rand -hex 32)
        mkdir -p ${INSTALL_PATH}/conf
        echo "OPSANY_ALERT_SYNC_TOKEN=${OPSANY_ALERT_SYNC_TOKEN}" >> ${INSTALL_PATH}/conf/.passwd_env
        chmod 600 ${INSTALL_PATH}/conf/.passwd_env 2>/dev/null
        shell_log "Alert sync token generated (saved in conf/.passwd_env)"
    fi
    export OPSANY_ALERT_SYNC_TOKEN
}

saas_monitor_deploy(){
    cd ${CDIR}
    # Since the application monitoring app (prom) was merged into monitor, monitor depends on these base components:
    # consul (service discovery) / prometheus (metrics and alert rules) / alertmanager (alert delivery) / blackbox (uptime probe)
    # If they already exist only the config is backfilled and the container restarted; data volumes are preserved.
    shell_log "======Monitor: Install Prometheus Components First======"
    if ! prometheus_components_install; then
        # 不中断：监控面板/指标查询不依赖 Alertmanager，只是通知策略不可用。
        # 但必须让安装人员看到，否则会像以前一样到「初始化通知策略」才暴露。
        shell_error_log "Prometheus/Alertmanager base components are not ready: notification policy features will be unavailable, fix and rerun this step"
    fi

    shell_log "======Monitor: Start monitor======"
    #monitor
    export MYSQL_PWD=${MYSQL_ROOT_PASSWORD}
    mysql_saas_init monitor "${MYSQL_OPSANY_MONITOR_PASSWORD}"

    # Register monitor
    if [ -f ${INSTALL_PATH}/conf/.passwd_env ];then
        source ${INSTALL_PATH}/conf/.passwd_env
    fi
    
    if [ -f ${INSTALL_PATH}/conf/.monitor_secret_key ];then
        MONITOR_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.monitor_secret_key)
    else
        MONITOR_SECRET_KEY=$(openssl rand -hex 16)
        echo $MONITOR_SECRET_KEY > ${INSTALL_PATH}/conf/.monitor_secret_key
    fi 

    # Modify configuration
    MONITOR_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.monitor_secret_key)
    if [ -d ${INSTALL_PATH}/conf/opsany-saas/monitor ];then
        /bin/cp -r ./conf/opsany-saas/monitor/* ${INSTALL_PATH}/conf/opsany-saas/monitor/
    else
        /bin/cp -r ./conf/opsany-saas/monitor ${INSTALL_PATH}/conf/opsany-saas/
    fi
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-init.py
    sed -i "s/LOCAL_IP/${LOCAL_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-init.py
    sed -i "s/PAAS_LOGIN_IP/${PAAS_LOGIN_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-init.py
    sed -i "s/PAAS_ESB_IP/${PAAS_ESB_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-init.py
    sed -i "s/MONITOR_SECRET_KEY/${MONITOR_SECRET_KEY}/g" ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-init.py
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-prod.py
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-prod.py
    sed -i "s/MYSQL_OPSANY_MONITOR_PASSWORD/${MYSQL_OPSANY_MONITOR_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-prod.py
    sed -i "s/MONGO_SERVER_IP/${MONGO_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-prod.py
    sed -i "s/MONGO_SERVER_PORT/${MONGO_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-prod.py
    sed -i "s/MONGO_MONITOR_PASSWORD/${MONGO_MONITOR_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-prod.py
    sed -i "s/REDIS_SERVER_IP/${REDIS_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-prod.py
    sed -i "s/REDIS_SERVER_PORT/${REDIS_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-prod.py
    sed -i "s/REDIS_SERVER_USER/${REDIS_SERVER_USER}/g" ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-prod.py
    sed -i "s/REDIS_SERVER_PASSWORD/${REDIS_SERVER_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-prod.py

    docker pull ${PAAS_DOCKER_REG}/opsany-saas-ce-monitor:${SAAS_VERSION}
    # Starter container
    ensure_alert_sync_token
    sed -i "s|ALERT_SYNC_TOKEN_PLACEHOLDER|${OPSANY_ALERT_SYNC_TOKEN}|g" ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-prod.py
    # 失败重试/重复安装时清理同名旧容器（含上次启动失败残留的 Created 状态容器）
    docker rm -f opsany-saas-ce-monitor >/dev/null 2>&1
    docker run -d --restart=always --name opsany-saas-ce-monitor \
       -p 7006:80 \
       -e OPSANY_ALERT_SYNC_TOKEN=${OPSANY_ALERT_SYNC_TOKEN} \
       -v ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-supervisor.ini:/etc/supervisord.d/monitor.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-uwsgi.ini:/opt/opsany/uwsgi/monitor.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-init.py:/opt/opsany/monitor/config/__init__.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-prod.py:/opt/opsany/monitor/config/prod.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-nginx.conf:/etc/nginx/http.d/default.conf \
       -v ${INSTALL_PATH}/logs/monitor:/opt/opsany/logs/monitor \
       -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
       -v /etc/localtime:/etc/localtime:ro \
       ${PAAS_DOCKER_REG}/opsany-saas-ce-monitor:${SAAS_VERSION}
    
    # Django migrate
    docker exec -e BK_ENV="production" opsany-saas-ce-monitor /bin/sh -c \
    "python /opt/opsany/monitor/manage.py migrate --noinput && python /opt/opsany/monitor/manage.py createcachetable django_cache > /dev/null && python /opt/opsany/monitor/manage.py import_panels --keep-user-edit > /dev/null" >> ${SHELL_LOG} 2>&1

    # 初始化监控面板的数据源
    # 面板卡片要按数据源取数，这张表安装流程原本不写 → 装完面板全是
    # 「未配置数据源，请先在「数据源」中配置 Prometheus 或 Zabbix」，
    # 用户还得手工填一次，而 Prometheus 地址和口令这里本来就是已知的。
    # 命令幂等：已有同类型数据源就跳过，不覆盖用户后续手工改过的值。
    docker exec -e BK_ENV="production" opsany-saas-ce-monitor /bin/sh -c \
    "python /opt/opsany/monitor/manage.py init_datasource --url 'http://${LOCAL_IP}:9090' --username 'admin' --password '${PROM_SERVER_PASSWD}'" >> ${SHELL_LOG} 2>&1 || \
    shell_warning_log "Failed to initialize the monitor panel datasource; add Prometheus manually under Monitor > Datasource (http://${LOCAL_IP}:9090)"
    # 初始化内置拨测点：默认安装已部署 Blackbox Exporter（宿主机 9115），开箱可用
    docker exec -e BK_ENV="production" opsany-saas-ce-monitor /bin/sh -c \
    "python /opt/opsany/monitor/manage.py init_probe_node --host '${LOCAL_IP}' --port 9115" >> ${SHELL_LOG} 2>&1 || \
    shell_warning_log "Failed to initialize the built-in probe node; add it manually under Monitor > Service Probe > Probe Node (${LOCAL_IP}:9115)"
    sleep 5
    docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/register_online_saas.py --paas_domain https://${DOMAIN_NAME} --username admin --password ${ADMIN_PASSWORD} --saas_app_code monitor --saas_app_name 基础监控 --saas_app_version ${SAAS_VERSION} --saas_app_secret_key ${MONITOR_SECRET_KEY}"
    docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/sync-user-script.py --domain https://${DOMAIN_NAME} --paas_username admin --paas_password ${ADMIN_PASSWORD} --app_code monitor"
    # 初始化工作台导航目录（该步骤与监控组件无关，必须照常执行）
    docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/init-ce-monitor.py --domain $DOMAIN_NAME --private_ip $LOCAL_IP --paas_username admin --paas_password ${ADMIN_PASSWORD}"

}

saas_cmp_deploy(){
    shell_log "======CMP: Start cmp======"
    cd ${CDIR}
    #cmp
    export MYSQL_PWD=${MYSQL_ROOT_PASSWORD}
    mysql_saas_init cmp "${MYSQL_OPSANY_CMP_PASSWORD}"

    # Register cmp
    if [ -f ${INSTALL_PATH}/conf/.cmp_secret_key ];then
        CMP_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.cmp_secret_key)
    else
        CMP_SECRET_KEY=$(openssl rand -hex 16)
        echo $CMP_SECRET_KEY > ${INSTALL_PATH}/conf/.cmp_secret_key
    fi 
    docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/register_online_saas.py --paas_domain https://${DOMAIN_NAME} --username admin --password ${ADMIN_PASSWORD} --saas_app_code cmp --saas_app_name 云管平台 --saas_app_version ${SAAS_VERSION} --saas_app_secret_key ${CMP_SECRET_KEY}"

    #CMP Configure
    CMP_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.cmp_secret_key)
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-init.py
    sed -i "s/LOCAL_IP/${LOCAL_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-init.py
    sed -i "s/PAAS_LOGIN_IP/${PAAS_LOGIN_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-init.py
    sed -i "s/PAAS_ESB_IP/${PAAS_ESB_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-init.py
    sed -i "s/CMP_SECRET_KEY/${CMP_SECRET_KEY}/g" ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-init.py
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-prod.py
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-prod.py
    sed -i "s/MYSQL_OPSANY_CMP_PASSWORD/${MYSQL_OPSANY_CMP_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-prod.py
    sed -i "s/MONGO_SERVER_IP/${MONGO_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-prod.py
    sed -i "s/MONGO_SERVER_PORT/${MONGO_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-prod.py
    sed -i "s/MONGO_CMP_PASSWORD/${MONGO_CMP_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-prod.py
    sed -i "s/REDIS_SERVER_IP/${REDIS_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-prod.py
    sed -i "s/REDIS_SERVER_PORT/${REDIS_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-prod.py
    sed -i "s/REDIS_SERVER_USER/${REDIS_SERVER_USER}/g" ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-prod.py
    sed -i "s/REDIS_SERVER_PASSWORD/${REDIS_SERVER_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-prod.py

    docker pull ${PAAS_DOCKER_REG}/opsany-saas-ce-cmp:${SAAS_VERSION}
    # Starter container
    docker run -d --restart=always --name opsany-saas-ce-cmp \
       -p 7007:80 \
       -v ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-supervisor.ini:/etc/supervisord.d/cmp.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-uwsgi.ini:/opt/opsany/uwsgi/cmp.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-init.py:/opt/opsany/cmp/config/__init__.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-prod.py:/opt/opsany/cmp/config/prod.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-nginx.conf:/etc/nginx/http.d/default.conf \
       -v ${INSTALL_PATH}/logs/cmp:/opt/opsany/logs/cmp \
       -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
       -v /etc/localtime:/etc/localtime:ro \
       ${PAAS_DOCKER_REG}/opsany-saas-ce-cmp:${SAAS_VERSION}
    
    # Django migrate
    docker exec -e BK_ENV="production" opsany-saas-ce-cmp /bin/sh -c \
    "python /opt/opsany/cmp/manage.py migrate --noinput && python /opt/opsany/cmp/manage.py createcachetable django_cache > /dev/null" >> ${SHELL_LOG} 2>&1
}

saas_bastion_deploy(){
    shell_log "======Bastion: Start bastion======"
    cd ${CDIR}
    #bastion
    export MYSQL_PWD=${MYSQL_ROOT_PASSWORD}
    mysql_saas_init bastion "${MYSQL_OPSANY_BASTION_PASSWORD}"

    # Register bastion
    if [ -f ${INSTALL_PATH}/conf/.bastion_secret_key ];then
        BASTION_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.bastion_secret_key)
    else
        BASTION_SECRET_KEY=$(openssl rand -hex 16)
        echo $BASTION_SECRET_KEY > ${INSTALL_PATH}/conf/.bastion_secret_key
    fi 
    docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/register_online_saas.py --paas_domain https://${DOMAIN_NAME} --username admin --password ${ADMIN_PASSWORD} --saas_app_code bastion --saas_app_name 堡垒机 --saas_app_version ${SAAS_VERSION} --saas_app_secret_key ${BASTION_SECRET_KEY}"

    # Bastion Configure
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-init.py
    sed -i "s/LOCAL_IP/${LOCAL_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-init.py
    sed -i "s/PAAS_LOGIN_IP/${PAAS_LOGIN_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-init.py
    sed -i "s/PAAS_ESB_IP/${PAAS_ESB_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-init.py
    sed -i "s/BASTION_SECRET_KEY/${BASTION_SECRET_KEY}/g" ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-init.py
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-prod.py
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-prod.py
    sed -i "s/MYSQL_OPSANY_BASTION_PASSWORD/${MYSQL_OPSANY_BASTION_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-prod.py
    sed -i "s/REDIS_SERVER_IP/${REDIS_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-prod.py
    sed -i "s/REDIS_SERVER_PORT/${REDIS_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-prod.py
    sed -i "s/REDIS_SERVER_USER/${REDIS_SERVER_USER}/g" ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-prod.py
    sed -i "s/REDIS_SERVER_PASSWORD/${REDIS_SERVER_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-prod.py
    sed -i "s|BASTION_GUACD_HOST|${WEBSOCKET_GUACD_HOST:-${LOCAL_IP}}|g" ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-prod.py
    sed -i "s/BASTION_FOOT_CLIENT_IP/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-prod.py
    sed -i "s/BASTION_FOOT_CLIENT_PORT/8013/g" ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-prod.py

    docker pull ${PAAS_DOCKER_REG}/opsany-saas-ce-bastion:${SAAS_VERSION}
    # Starter container
    docker run -d --restart=always --name opsany-saas-ce-bastion \
       -p 7008:80 \
       -v ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-supervisor.ini:/etc/supervisord.d/bastion.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-uwsgi.ini:/opt/opsany/uwsgi/bastion.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-init.py:/opt/opsany/bastion/config/__init__.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-prod.py:/opt/opsany/bastion/config/prod.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-nginx.conf:/etc/nginx/http.d/default.conf \
       -v ${INSTALL_PATH}/logs:/opt/opsany/logs \
       -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
       -v /etc/localtime:/etc/localtime:ro \
       ${PAAS_DOCKER_REG}/opsany-saas-ce-bastion:${SAAS_VERSION}
    
    # Django migrate
    docker exec -e BK_ENV="production" opsany-saas-ce-bastion /bin/sh -c \
    "python /opt/opsany/bastion/manage.py migrate --noinput && python /opt/opsany/bastion/manage.py createcachetable django_cache > /dev/null" >> ${SHELL_LOG} 2>&1
}

saas_devops_deploy(){
    shell_log "======DevOps: Start devops======"
    cd ${CDIR}
    #DevOps MySQL
    export MYSQL_PWD=${MYSQL_ROOT_PASSWORD}
    mysql_saas_init devops "${MYSQL_OPSANY_DEVOPS_PASSWORD}"

    # Register devops
    if [ -f ${INSTALL_PATH}/conf/.passwd_env ];then
        source ${INSTALL_PATH}/conf/.passwd_env
    fi
    if [ -f ${INSTALL_PATH}/conf/.devops_secret_key ];then
        DEVOPS_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.devops_secret_key)
    else
        DEVOPS_SECRET_KEY=$(openssl rand -hex 16)
        echo $DEVOPS_SECRET_KEY > ${INSTALL_PATH}/conf/.devops_secret_key
    fi
    docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/register_online_saas.py --paas_domain https://${DOMAIN_NAME} --username admin --password ${ADMIN_PASSWORD} --saas_app_code devops --saas_app_name 应用平台 --saas_app_version ${SAAS_VERSION} --saas_app_secret_key ${DEVOPS_SECRET_KEY}"

    # DevOps Configure
    DEVOPS_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.devops_secret_key)
    if [ -d ${INSTALL_PATH}/conf/opsany-saas/devops ];then
        /bin/cp -r ./conf/opsany-saas/devops/* ${INSTALL_PATH}/conf/opsany-saas/devops/
    else
        /bin/cp -r ./conf/opsany-saas/devops ${INSTALL_PATH}/conf/opsany-saas/
    fi
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/devops/devops-init.py
    sed -i "s/LOCAL_IP/${LOCAL_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/devops/devops-init.py
    sed -i "s/PAAS_LOGIN_IP/${PAAS_LOGIN_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/devops/devops-init.py
    sed -i "s/PAAS_ESB_IP/${PAAS_ESB_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/devops/devops-init.py
    sed -i "s/DEVOPS_SECRET_KEY/${DEVOPS_SECRET_KEY}/g" ${INSTALL_PATH}/conf/opsany-saas/devops/devops-init.py
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/devops/devops-prod.py
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/devops/devops-prod.py
    sed -i "s/MYSQL_OPSANY_DEVOPS_PASSWORD/${MYSQL_OPSANY_DEVOPS_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/devops/devops-prod.py
    sed -i "s/MONGO_SERVER_IP/${MONGO_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/devops/devops-prod.py
    sed -i "s/MONGO_SERVER_PORT/${MONGO_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/devops/devops-prod.py
    sed -i "s/MONGO_DEVOPS_PASSWORD/${MONGO_DEVOPS_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/devops/devops-prod.py
    sed -i "s/REDIS_SERVER_IP/${REDIS_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/devops/devops-prod.py
    sed -i "s/REDIS_SERVER_PORT/${REDIS_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/devops/devops-prod.py
    sed -i "s/REDIS_SERVER_USER/${REDIS_SERVER_USER}/g" ${INSTALL_PATH}/conf/opsany-saas/devops/devops-prod.py
    sed -i "s/REDIS_SERVER_PASSWORD/${REDIS_SERVER_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/devops/devops-prod.py

    docker pull ${PAAS_DOCKER_REG}/opsany-saas-ce-devops:${SAAS_VERSION}
    # Starter container   
    # 失败重试/重复安装时清理同名旧容器（含上次启动失败残留的 Created 状态容器）
    docker rm -f opsany-saas-ce-devops >/dev/null 2>&1
    docker run -d --restart=always --name opsany-saas-ce-devops \
       -p 7009:80 \
       -v ${INSTALL_PATH}/conf/opsany-saas/devops/devops-supervisor.ini:/etc/supervisord.d/devops.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/devops/devops-uwsgi.ini:/opt/opsany/uwsgi/devops.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/devops/devops-init.py:/opt/opsany/devops/config/__init__.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/devops/devops-prod.py:/opt/opsany/devops/config/prod.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/devops/devops-nginx.conf:/etc/nginx/http.d/default.conf \
       -v ${INSTALL_PATH}/logs:/opt/opsany/logs \
       -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
       -v /etc/localtime:/etc/localtime:ro \
       ${PAAS_DOCKER_REG}/opsany-saas-ce-devops:${SAAS_VERSION}
    
    docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/sync-user-script.py --domain https://${DOMAIN_NAME} --paas_username admin --paas_password ${ADMIN_PASSWORD} --app_code cmdb"
        # Django migrate
    docker exec -e BK_ENV="production" opsany-saas-ce-devops /bin/sh -c \
    "python /opt/opsany/devops/manage.py migrate --noinput && python /opt/opsany/devops/manage.py createcachetable django_cache > /dev/null" >> ${SHELL_LOG} 2>&1
    sleep 5
    docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/sync-user-script.py --domain https://${DOMAIN_NAME} --paas_username admin --paas_password ${ADMIN_PASSWORD} --app_code devops"
    docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/init-ce-devops.py --domain https://${DOMAIN_NAME} --username admin  --password $ADMIN_PASSWORD"
    docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/init_cmdb_app_to_devops.py --domain https://${DOMAIN_NAME} --paas_username admin --paas_password ${ADMIN_PASSWORD}"
}

saas_repo_deploy(){
    shell_log "======REPO: Start repo======"
    cd ${CDIR}
    #repo mysql
    export MYSQL_PWD=${MYSQL_ROOT_PASSWORD}
    mysql_saas_init repo "${MYSQL_OPSANY_REPO_PASSWORD}"

    # Register repo
    if [ -f ${INSTALL_PATH}/conf/.repo_secret_key ];then
        REPO_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.repo_secret_key)
    else
        REPO_SECRET_KEY=$(openssl rand -hex 16)
        echo $REPO_SECRET_KEY > ${INSTALL_PATH}/conf/.repo_secret_key
    fi

    if [ -f  ${INSTALL_PATH}/conf/.passwd_env ];then
        source ${INSTALL_PATH}/conf/.passwd_env
    fi
    docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/register_online_saas.py --paas_domain https://${DOMAIN_NAME} --username admin --password ${ADMIN_PASSWORD} --saas_app_code repo --saas_app_name 制品仓库 --saas_app_version ${SAAS_VERSION} --saas_app_secret_key ${REPO_SECRET_KEY}"

    # repo Configure
    if [ -d ${INSTALL_PATH}/conf/opsany-saas/repo ];then
        /bin/cp -r ./conf/opsany-saas/repo/* ${INSTALL_PATH}/conf/opsany-saas/repo/
    else
        /bin/cp -r ./conf/opsany-saas/repo ${INSTALL_PATH}/conf/opsany-saas/
    fi
    # This component re-drops ONLY conf/opsany-saas/repo/; restore that one ini.
    # MySQL config and PaaS inis were rendered during ops, before mysql started.
    opsany_worker_profile_apply_app "${INSTALL_PATH}/conf" repo
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/repo/repo-init.py
    sed -i "s/LOCAL_IP/${LOCAL_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/repo/repo-init.py
    sed -i "s/PAAS_LOGIN_IP/${PAAS_LOGIN_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/repo/repo-init.py
    sed -i "s/PAAS_ESB_IP/${PAAS_ESB_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/repo/repo-init.py
    sed -i "s/REPO_SECRET_KEY/${REPO_SECRET_KEY}/g" ${INSTALL_PATH}/conf/opsany-saas/repo/repo-init.py
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/repo/repo-prod.py
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/repo/repo-prod.py
    sed -i "s/MYSQL_OPSANY_REPO_PASSWORD/${MYSQL_OPSANY_REPO_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/repo/repo-prod.py
    sed -i "s/MONGO_SERVER_IP/${MONGO_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/repo/repo-prod.py
    sed -i "s/MONGO_SERVER_PORT/${MONGO_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/repo/repo-prod.py
    sed -i "s/MONGO_DEVOPS_PASSWORD/${MONGO_DEVOPS_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/repo/repo-prod.py
    sed -i "s/REDIS_SERVER_IP/${REDIS_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/repo/repo-prod.py
    sed -i "s/REDIS_SERVER_PORT/${REDIS_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/repo/repo-prod.py
    sed -i "s/REDIS_SERVER_USER/${REDIS_SERVER_USER}/g" ${INSTALL_PATH}/conf/opsany-saas/repo/repo-prod.py
    sed -i "s/REDIS_SERVER_PASSWORD/${REDIS_SERVER_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/repo/repo-prod.py
    sed -i "s#REPO_HARBOR_URL#${REPO_HARBOR_URL}#g" ${INSTALL_PATH}/conf/opsany-saas/repo/repo-prod.py
    sed -i "s/REPO_HARBOR_USERNAME/${REPO_HARBOR_USERNAME}/g" ${INSTALL_PATH}/conf/opsany-saas/repo/repo-prod.py
    sed -i "s/REPO_HARBOR_PASSWORD/${REPO_HARBOR_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/repo/repo-prod.py

    docker pull ${PAAS_DOCKER_REG}/opsany-saas-ce-repo:${SAAS_VERSION}
    # Starter container
    docker run -d --restart=always --name opsany-saas-ce-repo \
       -p 7020:80 \
       -v ${INSTALL_PATH}/conf/opsany-saas/repo/repo-supervisor.ini:/etc/supervisord.d/repo.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/repo/repo-uwsgi.ini:/opt/opsany/uwsgi/repo.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/repo/repo-init.py:/opt/opsany/repo/config/__init__.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/repo/repo-prod.py:/opt/opsany/repo/config/prod.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/repo/repo-nginx.conf:/etc/nginx/http.d/default.conf \
       -v ${INSTALL_PATH}/logs:/opt/opsany/logs \
       -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
       -v /etc/localtime:/etc/localtime:ro \
       ${PAAS_DOCKER_REG}/opsany-saas-ce-repo:${SAAS_VERSION}
    
    # Django migrate
    docker exec -e BK_ENV="production" opsany-saas-ce-repo /bin/sh -c \
    "python /opt/opsany/repo/manage.py migrate --noinput && python /opt/opsany/repo/manage.py createcachetable django_cache > /dev/null" >> ${SHELL_LOG} 2>&1
}

saas_pipeline_deploy(){
    shell_log "======Pipeline: Start pipeline======"
    cd ${CDIR}
    #pipeline mysql
    export MYSQL_PWD=${MYSQL_ROOT_PASSWORD}
    mysql_saas_init pipeline "${MYSQL_OPSANY_PIPELINE_PASSWORD}"

    # Register pipeline
    if [ -f ${INSTALL_PATH}/conf/.pipeline_secret_key ];then
        PIPELINE_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.pipeline_secret_key)
    else
        PIPELINE_SECRET_KEY=$(openssl rand -hex 16)
        echo $PIPELINE_SECRET_KEY > ${INSTALL_PATH}/conf/.pipeline_secret_key
    fi

    if [ -f  ${INSTALL_PATH}/conf/.passwd_env ];then
        source ${INSTALL_PATH}/conf/.passwd_env
    fi
    docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/register_online_saas.py --paas_domain https://${DOMAIN_NAME} --username admin --password ${ADMIN_PASSWORD} --saas_app_code pipeline --saas_app_name 流水线 --saas_app_version ${SAAS_VERSION} --saas_app_secret_key ${PIPELINE_SECRET_KEY}"

    # Modify configuration
    if [ -d ${INSTALL_PATH}/conf/opsany-saas/pipeline ];then
        /bin/cp -r ./conf/opsany-saas/pipeline/* ${INSTALL_PATH}/conf/opsany-saas/pipeline/
    else
        /bin/cp -r ./conf/opsany-saas/pipeline ${INSTALL_PATH}/conf/opsany-saas/
    fi
    opsany_worker_profile_apply_app "${INSTALL_PATH}/conf" pipeline
    PIPELINE_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.pipeline_secret_key)
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-init.py
    sed -i "s/LOCAL_IP/${LOCAL_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-init.py
    sed -i "s/PAAS_LOGIN_IP/${PAAS_LOGIN_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-init.py
    sed -i "s/PAAS_ESB_IP/${PAAS_ESB_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-init.py
    sed -i "s/PIPELINE_SECRET_KEY/${PIPELINE_SECRET_KEY}/g" ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-init.py
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-prod.py
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-prod.py
    sed -i "s/MYSQL_OPSANY_PIPELINE_PASSWORD/${MYSQL_OPSANY_PIPELINE_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-prod.py
    sed -i "s/MONGO_SERVER_IP/${MONGO_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-prod.py
    sed -i "s/MONGO_SERVER_PORT/${MONGO_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-prod.py
    sed -i "s/MONGO_DEVOPS_PASSWORD/${MONGO_DEVOPS_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-prod.py
    sed -i "s/REDIS_SERVER_IP/${REDIS_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-prod.py
    sed -i "s/REDIS_SERVER_PORT/${REDIS_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-prod.py
    sed -i "s/REDIS_SERVER_USER/${REDIS_SERVER_USER}/g" ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-prod.py
    sed -i "s/REDIS_SERVER_PASSWORD/${REDIS_SERVER_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-prod.py

    docker pull ${PAAS_DOCKER_REG}/opsany-saas-ce-pipeline:${SAAS_VERSION}
    # Starter container
    docker run -d --restart=always --name opsany-saas-ce-pipeline \
       -p 7017:80 \
       -v ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-supervisor.ini:/etc/supervisord.d/pipeline.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-uwsgi.ini:/opt/opsany/uwsgi/pipeline.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-init.py:/opt/opsany/pipeline/config/__init__.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-prod.py:/opt/opsany/pipeline/config/prod.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-nginx.conf:/etc/nginx/http.d/default.conf \
       -v ${INSTALL_PATH}/logs/pipeline:/opt/opsany/logs/pipeline \
       -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
       -v /etc/localtime:/etc/localtime:ro \
       ${PAAS_DOCKER_REG}/opsany-saas-ce-pipeline:${SAAS_VERSION}
    
    # Django migrate
    docker exec -e BK_ENV="production" opsany-saas-ce-pipeline /bin/sh -c \
    "python /opt/opsany/pipeline/manage.py migrate --noinput && python /opt/opsany/pipeline/manage.py createcachetable django_cache > /dev/null" >> ${SHELL_LOG} 2>&1
}

saas_deploy_deploy(){
    shell_log "======Deploy: Start deploy======"
    cd ${CDIR}
    #deploy
    export MYSQL_PWD=${MYSQL_ROOT_PASSWORD}
    mysql_saas_init deploy "${MYSQL_OPSANY_DEPLOY_PASSWORD}"

    # Register deploy
    if [ -f ${INSTALL_PATH}/conf/.deploy_secret_key ];then
        DEPLOY_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.deploy_secret_key)
    else
        DEPLOY_SECRET_KEY=$(openssl rand -hex 16)
        echo $DEPLOY_SECRET_KEY > ${INSTALL_PATH}/conf/.deploy_secret_key
    fi

    if [ -f  ${INSTALL_PATH}/conf/.passwd_env ];then
        source ${INSTALL_PATH}/conf/.passwd_env
    fi
    docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/register_online_saas.py --paas_domain https://${DOMAIN_NAME} --username admin --password ${ADMIN_PASSWORD} --saas_app_code deploy --saas_app_name 持续部署 --saas_app_version ${SAAS_VERSION} --saas_app_secret_key ${DEPLOY_SECRET_KEY}"

    # Modify configuration
    if [ -d ${INSTALL_PATH}/conf/opsany-saas/deploy ];then
        /bin/cp -r ./conf/opsany-saas/deploy/* ${INSTALL_PATH}/conf/opsany-saas/deploy/
    else
        /bin/cp -r ./conf/opsany-saas/deploy ${INSTALL_PATH}/conf/opsany-saas/
    fi
    opsany_worker_profile_apply_app "${INSTALL_PATH}/conf" deploy
    DEPLOY_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.deploy_secret_key)
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-init.py
    sed -i "s/LOCAL_IP/${LOCAL_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-init.py
    sed -i "s/PAAS_LOGIN_IP/${PAAS_LOGIN_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-init.py
    sed -i "s/PAAS_ESB_IP/${PAAS_ESB_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-init.py
    sed -i "s/DEPLOY_SECRET_KEY/${DEPLOY_SECRET_KEY}/g" ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-init.py
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-prod.py
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-prod.py
    sed -i "s/MYSQL_OPSANY_DEPLOY_PASSWORD/${MYSQL_OPSANY_DEPLOY_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-prod.py
    sed -i "s/MONGO_SERVER_IP/${MONGO_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-prod.py
    sed -i "s/MONGO_SERVER_PORT/${MONGO_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-prod.py
    sed -i "s/MONGO_DEVOPS_PASSWORD/${MONGO_DEVOPS_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-prod.py
    sed -i "s/REDIS_SERVER_IP/${REDIS_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-prod.py
    sed -i "s/REDIS_SERVER_PORT/${REDIS_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-prod.py
    sed -i "s/REDIS_SERVER_USER/${REDIS_SERVER_USER}/g" ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-prod.py
    sed -i "s/REDIS_SERVER_PASSWORD/${REDIS_SERVER_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-prod.py

    docker pull ${PAAS_DOCKER_REG}/opsany-saas-ce-deploy:${SAAS_VERSION}
    # Starter container
    docker run -d --restart=always --name opsany-saas-ce-deploy \
       -p 7018:80 \
       -v ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-supervisor.ini:/etc/supervisord.d/deploy.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-uwsgi.ini:/opt/opsany/uwsgi/deploy.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-init.py:/opt/opsany/deploy/config/__init__.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-prod.py:/opt/opsany/deploy/config/prod.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-nginx.conf:/etc/nginx/http.d/default.conf \
       -v ${INSTALL_PATH}/logs/deploy:/opt/opsany/logs/deploy \
       -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
       -v /etc/localtime:/etc/localtime:ro \
       ${PAAS_DOCKER_REG}/opsany-saas-ce-deploy:${SAAS_VERSION}
    
    # Django migrate
    docker exec -e BK_ENV="production" opsany-saas-ce-deploy /bin/sh -c \
    "python /opt/opsany/deploy/manage.py migrate --noinput && python /opt/opsany/deploy/manage.py createcachetable django_cache > /dev/null" >> ${SHELL_LOG} 2>&1
}

saas_code_deploy(){
    shell_log "======Code: Start Code======"
    cd ${CDIR}
    #Code
    export MYSQL_PWD=${MYSQL_ROOT_PASSWORD}
    mysql_saas_init code "${MYSQL_OPSANY_CODE_PASSWORD}"

    # Register Code
    if [ -f ${INSTALL_PATH}/conf/.passwd_env ];then
        source ${INSTALL_PATH}/conf/.passwd_env
    fi

    if [ -f ${INSTALL_PATH}/conf/.code_secret_key ];then
        CODE_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.code_secret_key)
    else
        CODE_SECRET_KEY=$(openssl rand -hex 16)
        echo $CODE_SECRET_KEY > ${INSTALL_PATH}/conf/.code_secret_key
    fi
    docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/register_online_saas.py --paas_domain https://${DOMAIN_NAME} --username admin --password ${ADMIN_PASSWORD} --saas_app_code code --saas_app_name 代码仓库 --saas_app_version ${SAAS_VERSION} --saas_app_secret_key ${CODE_SECRET_KEY}"

    # Code Configure
    # code 可以后增（./saas-ce-install.sh code），此时安装目录里还没有它的配置模板：
    # 像 repo / pipeline / deploy 一样先从仓库模板复制（目录已存在则覆盖模板再渲染）。
    if [ -d ${INSTALL_PATH}/conf/opsany-saas/code ];then
        /bin/cp -r ./conf/opsany-saas/code/* ${INSTALL_PATH}/conf/opsany-saas/code/
    else
        /bin/cp -r ./conf/opsany-saas/code ${INSTALL_PATH}/conf/opsany-saas/
    fi
    CODE_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.code_secret_key)
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/code/code-config.json
    sed -i "s/PAAS_ESB_IP/${PAAS_ESB_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/code/code-config.json
    sed -i "s/PAAS_LOGIN_IP/${PAAS_LOGIN_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/code/code-config.json
    sed -i "s/CODE_SECRET_KEY/${CODE_SECRET_KEY}/g" ${INSTALL_PATH}/conf/opsany-saas/code/code-config.json
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/code/code-config.json
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/code/code-config.json
    sed -i "s/MYSQL_OPSANY_CODE_PASSWORD/${MYSQL_OPSANY_CODE_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/code/code-config.json

    mkdir -p ${INSTALL_PATH}/code-volume/git

    docker pull ${PAAS_DOCKER_REG}/opsany-saas-ce-code:${SAAS_VERSION}
    # Starter container
    # 失败重试/重复安装时清理同名旧容器（含上次启动失败残留的 Created 状态容器）
    docker rm -f opsany-saas-ce-code >/dev/null 2>&1
    docker run -d --restart=always --name opsany-saas-ce-code \
       -p 7010:80 \
       -p 7021:22 \
       -v ${INSTALL_PATH}/conf/opsany-saas/code/code-go-supervisor.ini:/etc/supervisord.d/code-go.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/code/code-go-nginx.conf:/etc/nginx/http.d/default.conf \
       -v ${INSTALL_PATH}/conf/opsany-saas/code/code-nginx-main.conf:/etc/nginx/nginx.conf \
       -v ${INSTALL_PATH}/conf/opsany-saas/code/code-config.json:/opt/opsany/code/config.json \
       -v ${INSTALL_PATH}/code-volume/git:/opt/opsany/data/git \
       -v ${INSTALL_PATH}/logs:/opt/opsany/logs \
       -v /etc/localtime:/etc/localtime:ro \
       ${PAAS_DOCKER_REG}/opsany-saas-ce-code:${SAAS_VERSION}
    # code-go's healthz requires a non-empty user_info, and user_info is written by the sync in the next step:
    # so we wait for "route reachable" (503 or 200) rather than "fully initialized" (200)
    wait_app_api_ready "/o/code/healthz/" 180 || true
    docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/sync-user-script.py --domain https://${DOMAIN_NAME} --paas_username admin --paas_password ${ADMIN_PASSWORD} --app_code code"
    
}

# v2.4.0 新增 code 平台：v2.3.4 存量环境升级后首次执行 ./saas-ce-install.sh code 时，
# 工作台平台导航还缺少「代码仓库」。只调用 workbench_add_nav() 补录导航（--nav-only），
# 不重建默认业务树；update-nav-v2 按 nav_code 幂等，重复执行不会产生重复项，也不会覆盖自定义导航。
saas_code_nav_init(){
    if [ -f ${INSTALL_PATH}/conf/.passwd_env ];then
        source ${INSTALL_PATH}/conf/.passwd_env
    fi
    # 确保 websocket 容器内为最新初始化脚本（升级 paas 时已 docker cp，此处兜底）
    if [ -f ${CDIR}/../saas/init-ce-devops.py ];then
        docker cp ${CDIR}/../saas/init-ce-devops.py opsany-paas-websocket:/opt/opsany/saas/init-ce-devops.py >/dev/null 2>&1
    fi
    docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/init-ce-devops.py --domain https://${DOMAIN_NAME} --username admin --password ${ADMIN_PASSWORD} --nav-only"
}

saas_mcp_deploy(){
    shell_log "======Code: Start OpsAny MCP Server======"
    cd ${CDIR}
    # MCP Configure
    CMDB_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.cmdb_secret_key)
    if [ -f ${INSTALL_PATH}/conf/.mcp_auth_token ];then
        MCP_AUTH_TOKEN=$(cat ${INSTALL_PATH}/conf/.mcp_auth_token)
    else
        MCP_AUTH_TOKEN=$(openssl rand -hex 16)
        echo $MCP_AUTH_TOKEN > ${INSTALL_PATH}/conf/.mcp_auth_token
    fi
    # 历史默认 UUID / 占位符必须重新生成（首次安装 PAAS_CONF 可能尚未就绪，
    # 故在此就地判断，不依赖 security-rotate 脚本）。
    case "${MCP_AUTH_TOKEN}" in
        ''|'3b28271d-b61e-41ea-accc-ae9d31f29e9a'|'CHANGEME_MCP_AUTH_TOKEN'|'MCP_AUTH_TOKEN')
            MCP_AUTH_TOKEN=$(openssl rand -hex 16)
            echo $MCP_AUTH_TOKEN > ${INSTALL_PATH}/conf/.mcp_auth_token ;;
    esac
    sed -i "s/MCP_AUTH_TOKEN/${MCP_AUTH_TOKEN}/g" ${INSTALL_PATH}/conf/opsany-paas/mcp-server/config.yaml
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-paas/mcp-server/config.yaml
    sed -i "s/CMDB_SECRET_KEY/${CMDB_SECRET_KEY}/g" ${INSTALL_PATH}/conf/opsany-paas/mcp-server/config.yaml
    
    # Starter container
    docker run -d --restart=always --name opsany-paas-mcp-server \
       -p 8020:8020 \
       -v ${INSTALL_PATH}/conf/opsany-paas/mcp-server/config.yaml:/opt/opsany/opsany-mcp-server/config/config.yaml \
       -v ${INSTALL_PATH}/conf/opsany-paas/mcp-server/mcp-supervisor.ini:/etc/supervisord.d/mcp.ini \
       -v ${INSTALL_PATH}/logs:/opt/opsany/logs \
       -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
       -v /etc/localtime:/etc/localtime:ro \
       ${PAAS_DOCKER_REG}/opsany-paas-mcp-server:${SAAS_VERSION}
}

zabbix_install(){
   shell_log "=====Start Zabbix Server 8.0 LTS======"
   mkdir -p ${INSTALL_PATH}/{zabbix-volume/alertscripts,zabbix-volume/externalscripts,zabbix-volume/snmptraps}
   docker run --restart=always --name opsany-zabbix-server-8.0.0 -t \
     -e DB_SERVER_HOST="${MYSQL_SERVER_IP}" \
     -e DB_SERVER_PORT="3306" \
     -e MYSQL_DATABASE="${ZABBIX_DB_NAME}" \
     -e MYSQL_USER="${ZABBIX_DB_USER}" \
     -e MYSQL_PASSWORD="${ZABBIX_DB_PASSWORD}" \
     -e MYSQL_ROOT_PASSWORD="${MYSQL_ROOT_PASSWORD}" \
     -e ZBX_CACHESIZE="256M" \
     -e ZBX_HISTORYCACHESIZE="128M" \
     -e ZBX_TRENDCACHESIZE="128M" \
     -p 10051:10051 \
     -v ${INSTALL_PATH}/zabbix-volume/alertscripts:/usr/lib/zabbix/alertscripts \
     -v ${INSTALL_PATH}/zabbix-volume/externalscripts:/usr/lib/zabbix/externalscripts \
     -v ${INSTALL_PATH}/zabbix-volume/snmptraps:/var/lib/zabbix/snmptraps \
     -v /etc/localtime:/etc/localtime:ro \
     -d ${PAAS_DOCKER_REG}/zabbix-server-mysql:8.0.0-ubuntu

   sleep 15
   shell_log "=====Start Zabbix Web 8.0 LTS======"
   docker run --restart=always --name opsany-zabbix-web-8.0.0 -t \
     -e ZBX_SERVER_HOST="${MYSQL_SERVER_IP}" \
     -e DB_SERVER_HOST="${MYSQL_SERVER_IP}" \
     -e DB_SERVER_PORT="3306" \
     -e MYSQL_DATABASE="${ZABBIX_DB_NAME}" \
     -e MYSQL_USER="${ZABBIX_DB_USER}" \
     -e MYSQL_PASSWORD="${ZABBIX_DB_PASSWORD}" \
     -e MYSQL_ROOT_PASSWORD="${MYSQL_ROOT_PASSWORD}" \
     -e PHP_TZ="Asia/Shanghai" \
     -e ZBX_SERVER_NAME="opsany-server" \
     -v /etc/localtime:/etc/localtime:ro \
     -p 8006:8080 \
     -d ${PAAS_DOCKER_REG}/zabbix-web-nginx-mysql:8.0.0-ubuntu

    shell_log "=====Start Zabbix Agent2 8.0 LTS======"
    docker run --restart=always --name opsany-zabbix-agent2-8.0.0 -t \
     -e ZBX_HOSTNAME="opsany-server" \
     -e ZBX_SERVER_HOST="${LOCAL_IP}" \
     -e ZBX_ACTIVE_ALLOW=true \
     -e ZBX_PASSIVE_ALLOW=false \
     -v /etc/localtime:/etc/localtime:ro \
     -d ${PAAS_DOCKER_REG}/zabbix-agent2:8.0.0-ubuntu
}

zabbix_auto(){
    shell_log "=====Zabbix Automatic Integration======"
    cd ${CDIR}
    if [ -f ${INSTALL_PATH}/conf/.passwd_env ];then
        source ${INSTALL_PATH}/conf/.passwd_env
    fi
    docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/init-ce-monitor-zabbix.py --domain $DOMAIN_NAME --private_ip $LOCAL_IP --paas_username admin --paas_password $ADMIN_PASSWORD --zabbix_ip $LOCAL_IP --zabbix_password zabbix --zabbix_api_password ${ZABBIX_API_PASSWORD}  --modify_zabbix_password ${ZABBIX_ADMIN_PASSWORD} --zabbix_version 8.0"
}
    
saas_base_init(){
    shell_log "======Init: OpsAny User Initialize======"
    cd ${CDIR}
    # Sync User
    # 只同步 base / ops 分支实际部署的 6 个应用；dev 组件（deploy/pipeline/repo）
    # 的用户初始化由 saas_dev_user_init() 在 all / dev 分支单独执行，见下方说明。
    docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/sync-user-script.py --domain https://${DOMAIN_NAME} --paas_username admin --paas_password ${ADMIN_PASSWORD} --app_code workbench cmdb control job cmp bastion"

    shell_log "======Init: OpsAny Workbench Initialize======"
    # Create Service
    docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/init_work_order.py --domain https://$DOMAIN_NAME --paas_username admin --paas_password ${ADMIN_PASSWORD}"

    shell_log "======Init: OpsAny Proxy Initialize======"
    # Create Proxy Token
    PROXY_TOKEN=$(docker exec -e OPS_ANY_ENV=production \
            opsany-proxy-opsant /bin/sh -c " /usr/local/bin/python3 /opt/opsany-proxy/manage.py create_access" | grep 'Access' | awk -F ': ' '{print $2}' | awk -F '.' '{print $1}')  >> ${SHELL_LOG} 2>&1
    docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/init-ce-base.py --domain $DOMAIN_NAME --private_ip $LOCAL_IP --paas_username admin --paas_password ${ADMIN_PASSWORD} --proxy_url https://${PROXY_LOCAL_IP}:8011 --proxy_public_url https://${PROXY_PUBLIC_IP}:8011 --proxy_token $PROXY_TOKEN" >> ${SHELL_LOG} 2>&1

    # 控制器（init-ce-base.py 里的「默认控制器」）此时才存在，可以安全把
    # consul / prometheus / alertmanager / blackbox 注册进「数据接入」了。
    # 原来放在 prometheus_components_install 里、早于本步骤 → 「默认控制器不存在」。
    prom_init_config

    shell_log "======Init: OpsAny Job Initialize======"
    # Init Script Job
    cd $CDIR/init/
    docker exec opsany-paas-websocket /bin/sh -c "cd /opt/opsany/init/ && python3 import_script.py --domain https://${DOMAIN_NAME} --paas_username admin --paas_password ${ADMIN_PASSWORD} --target_type script --target_path ./job-script" >> ${SHELL_LOG} 2>&1
    docker exec opsany-paas-websocket /bin/sh -c "cd /opt/opsany/init/ && python3 import_script.py --domain https://$DOMAIN_NAME --paas_username admin --paas_password ${ADMIN_PASSWORD} --target_type task --target_path ./job-task" >> ${SHELL_LOG} 2>&1

    # Init Prometheus Alert Rule
    # 注意 cwd：init_alert_rule.py 的规则目录默认是 init/alert-rules（相对 /opt/opsany），
    # 之前用 `cd /opt/opsany/init/` 起会让它去找 /opt/opsany/init/init/alert-rules，直接报
    # "No such file or directory: 'init/alert-rules'"，一个规则都导不进去。
    cd $CDIR/
    docker cp ./init/alert-rules opsany-paas-websocket:/opt/opsany/init/
    # Keep the detailed output in the install log; the console only shows the imported count.
    ALERT_RULE_OUTPUT=$(docker exec opsany-paas-websocket /bin/sh -c "cd /opt/opsany && python3 init/init_alert_rule.py --domain https://${DOMAIN_NAME} --paas_username admin --paas_password ${ADMIN_PASSWORD}" 2>&1)
    echo "${ALERT_RULE_OUTPUT}" >> ${SHELL_LOG}
    ALERT_RULE_COUNT=$(echo "${ALERT_RULE_OUTPUT}" | sed -n 's/.*成功: \([0-9][0-9]*\) 个规则组.*/\1/p' | tail -1)
    if [ -n "${ALERT_RULE_COUNT}" ]; then
        shell_log "Imported ${ALERT_RULE_COUNT} alert rules"
    else
        shell_warning_log "Alert rule import did not report a count, see ${SHELL_LOG}"
    fi

    # Init: Download Agent Package
    # 顺序要求：必须先下载整包，再执行 agent_package_init。
    # 后者按 uploads/agent/<code>/<version>/ 的真实文件补齐 control 台账，
    # 包还没下载下来就跑只会空转（这正是 2026-12-02 把它移出安装流程的原因）。
    # 离线安装或已手工放包时，检测到 opsany-agent-*.tar.gz 即跳过下载。
    shell_log "======Init: Download Agent Package======"
    mkdir -p ${INSTALL_PATH}/uploads/
    cd ${INSTALL_PATH}/uploads/
    if ls opsany-agent-*.tar.gz >/dev/null 2>&1;then
        shell_log "Local agent package found, skip download"
    else
        wget -q https://opsany.oss-cn-beijing.aliyuncs.com/opsany-agent-v2.4.0.tar.gz 2>&1 | tee -a ${SHELL_LOG}
        if ls opsany-agent-*.tar.gz >/dev/null 2>&1;then
            shell_log "Agent package downloaded: $(ls opsany-agent-*.tar.gz | tail -1)"
        else
            shell_warning_log "Agent package download failed, skip agent package init"
        fi
    fi
    cd ${CDIR}
    agent_package_init
}

# Dev 组件用户初始化：只在 all / dev 分支执行。
# base / ops 分支只部署 6 个基础 SaaS，没有 deploy / pipeline / repo 容器，
# 若在 saas_base_init 里一起同步，openresty 返回 502，sync-user-script.py 会打印
# "Update user failed, app_code: deploy" 与 "Api error ... Expecting value" 之类的噪声。
# 各应用 healthz 由 index/urls.py 统一提供：路由通了返回 503（未同步用户）或 200，
# 未部署时返回 502，正好可用 wait_app_api_ready 判就绪。
saas_dev_user_init(){
    shell_log "======Init: Dev Apps User Initialize======"
    cd ${CDIR}
    for app in deploy pipeline repo; do
        wait_app_api_ready "/o/${app}/healthz/" 180 || true
    done
    docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/sync-user-script.py --domain https://${DOMAIN_NAME} --paas_username admin --paas_password ${ADMIN_PASSWORD} --app_code deploy pipeline repo"
}

# 插件中心 Agent 插件包初始化（幂等：新装、升级、重复执行都安全）
# 做五件事：解压离线包 → 历史布局补位到标准布局 → 对齐安装脚本 →
#           按 uploads/agent 真实文件补齐 control 库台账 → 按上线门槛体检
# 全部逻辑在 ../saas/init_agent_packages.py 里，这里只负责选执行通道：
#   宿主机有 python3 就直接跑；没有就 docker cp 进 control 容器用 --in-container 跑
# 调用点必须排在「Init: Download Agent Package」之后，否则包还没落地只是空转。
#
# 🔴 必须带 --unpack-archive：自 ee7e7249 起解压阶段默认关闭（改为按目录增量分发），
#    不加这个参数时脚本只打印「1/5 解压阶段未启用」然后全 [SKIP]，
#    结果是包下载了、却一个插件都没解出来，插件中心仍是空（实测 0 条版本记录）。
#    加上之后实测：解压写入 68 个文件，登记 9 条版本记录，9 个插件全部可安装。
agent_package_init(){
    shell_log "======Init: Agent Package======"
    cd ${CDIR}
    local agent_py="../saas/init_agent_packages.py"
    if [ ! -f "${agent_py}" ];then
        shell_warning_log "${agent_py} not found, skip agent package init"
        return 0
    fi
    local agent_output agent_total agent_ready agent_versions
    if command -v python3 >/dev/null 2>&1;then
        agent_output=$(python3 ${agent_py} --edition ce --upload-dir ${INSTALL_PATH}/uploads --unpack-archive 2>&1)
    else
        docker cp ${agent_py} opsany-saas-ce-control:/tmp/init_agent_packages.py
        # 权威脚本目录一起送进去，否则容器内找不到 deploy/agent-plugins，脚本对齐会被跳过
        local script_arg=""
        if [ -d ../deploy/agent-plugins ];then
            docker exec opsany-saas-ce-control rm -rf /tmp/agent-plugins
            docker cp ../deploy/agent-plugins opsany-saas-ce-control:/tmp/agent-plugins
            script_arg="--script-source /tmp/agent-plugins"
        fi
        agent_output=$(docker exec -e BK_ENV=production opsany-saas-ce-control \
            python /tmp/init_agent_packages.py --in-container --edition ce \
            --upload-dir /opt/opsany/uploads --unpack-archive ${script_arg} 2>&1)
    fi
    # 详细过程（5 个阶段 + 汇总）全量进安装日志，控制台只展示一行英文汇总，
    # 与「Init: OpsAny Job Initialize」告警规则导入的输出口径一致。
    echo "${agent_output}" >> ${SHELL_LOG}
    agent_total=$(echo "${agent_output}" | sed -n 's/.*体检：\([0-9][0-9]*\) 条版本记录.*/\1/p' | tail -1)
    agent_ready=$(echo "${agent_output}" | sed -n 's/.*体检：[0-9][0-9]* 条版本记录，可安装 \([0-9][0-9]*\) 条.*/\1/p' | tail -1)
    agent_versions=$(echo "${agent_output}" | sed -n 's/.*台账：新增版本 \([0-9][0-9]*\) 条.*/\1/p' | tail -1)
    if [ -n "${agent_total}" ]; then
        shell_log "Agent package init: ${agent_versions:-0} versions added, ${agent_ready:-0}/${agent_total} installable"
    else
        shell_warning_log "Agent package init did not report a summary, see ${SHELL_LOG}"
    fi
}

admin_password_init(){
    shell_warning_log "======OpsAny: Make Ops Perfect======" 
    PRESTR='Ops'
    STR=`head /dev/urandom | tr -dc A-Za-z0-9 | head -c 5`
    NUM=`echo $RANDOM`
    ADMIN_NEW_PASSWORD=$PRESTR$STR$NUM
    if grep -q "^ADMIN_PASSWORD=" ${INSTALL_PATH}/conf/.passwd_env 2>/dev/null;then
        sed -i "s/^ADMIN_PASSWORD=.*/ADMIN_PASSWORD=${ADMIN_NEW_PASSWORD}/" ${INSTALL_PATH}/conf/.passwd_env
    else
        echo "ADMIN_PASSWORD=${ADMIN_NEW_PASSWORD}" >> ${INSTALL_PATH}/conf/.passwd_env
    fi
    docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/password-init.py --paas_domain https://$DOMAIN_NAME --username admin --password ${ADMIN_PASSWORD} --new_password $ADMIN_NEW_PASSWORD"
    shell_error_log "Web: https://$DOMAIN_NAME Username: admin Password: $ADMIN_NEW_PASSWORD"
}

mcp_json(){
    cd ${CDIR}
    MCP_AUTH_TOKEN=$(cat ${INSTALL_PATH}/conf/.mcp_auth_token)
    /bin/cp conf/opsany-paas/mcp-server/mcp.json ${INSTALL_PATH}/conf/opsany-paas/mcp-server/mcp.json
    sed -i "s/MCP_AUTH_TOKEN/${MCP_AUTH_TOKEN}/g" ${INSTALL_PATH}/conf/opsany-paas/mcp-server/mcp.json
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-paas/mcp-server/mcp.json
    shell_warning_log "======OpsAny: MCP Server Config JSON======"
    cat ${INSTALL_PATH}/conf/opsany-paas/mcp-server/mcp.json
}

# Agent 插件包初始化见 install/agent-plugins-init.sh（手工执行）
# Main
main(){
    # ops/base needs >= 7 GiB reported (8G cloud host); dev adds the dev group to
    # an existing ops deployment and ops+dev=all, both need >= 11 GiB reported,
    # which covers a 12G cloud host (~11.1 GiB reported). Recalibrated from the
    # 8G/16G dual-host 301-case regression: `all` peaks at 10.10 GiB on p16g.
    check_memory_action "$1"
    case "$1" in
      base)
        install_init
        mongodb_init
        proxy_install
        # Zabbix 不再随 OpsAny 安装：容器常驻内存占用大，且数据库/告警需要人工初始化。
        # 需要时单独执行：./zabbix-install.sh 8.0，再执行 ./saas-ce-install.sh zabbix_add
        saas_rbac_deploy
        saas_workbench_deploy
        saas_cmdb_deploy
        saas_control_deploy
        saas_job_deploy
        saas_cmp_deploy
        saas_bastion_deploy
        saas_monitor_deploy
        saas_mcp_deploy
        saas_base_init
        mcp_json
        admin_password_init
        ;;
      ops)
        install_init
        mongodb_init
        proxy_install
        # 不再默认安装 Zabbix（原因见 base 分支），需要时单独执行 zabbix-install.sh
        saas_rbac_deploy
        saas_workbench_deploy
        saas_cmdb_deploy
        saas_control_deploy
        saas_job_deploy
	    saas_cmp_deploy
        saas_monitor_deploy
	    saas_bastion_deploy
        saas_mcp_deploy
        saas_base_init
        #zabbix_auto   # 随 zabbix_install 一并取消，需要时用 zabbix_add 单独初始化
        mcp_json
        admin_password_init
        ;;
      zabbix_install)
        zabbix_install
        ;;
      zabbix_add)
        zabbix_auto
        ;;
      monitor)
        # 只装 Prometheus 监控栈；Zabbix 不再随监控一起安装（需要时 ./zabbix-install.sh 8.0）
        saas_monitor_deploy
        # 单装/升级监控场景：控制器一般已存在，补一次「数据接入」注册
        prom_init_config
        ;;
      repo)
        saas_repo_deploy
        ;;
      llmops)
        # llmops 是企业版模块，社区版不提供安装（EE 实现在 opsany-ee/saas-ee-install.sh）
        #saas_llmops_deploy
        shell_error_log "llmops is an Enterprise Edition module and is not provided by the CE installer; use the EE installation package"
        exit 1
        ;;
      code)
        saas_code_deploy
        saas_code_nav_init
        ;;
      pipeline)
        saas_pipeline_deploy
        ;;
      deploy)
        saas_deploy_deploy
        ;;
      devops)
        saas_devops_deploy
        saas_pipeline_deploy
        saas_deploy_deploy
        saas_repo_deploy
        saas_code_deploy
        saas_dev_user_init
	    ;;
      dev)
        saas_devops_deploy
        saas_pipeline_deploy
        saas_deploy_deploy
        saas_repo_deploy
        saas_code_deploy
        saas_dev_user_init
        ;;
      all)
        install_init
        mongodb_init
        proxy_install
        saas_rbac_deploy
        saas_workbench_deploy
        saas_cmdb_deploy
        saas_control_deploy
        # 不再默认安装 Zabbix（原因见 base 分支）
        saas_job_deploy
        saas_monitor_deploy
        saas_cmp_deploy
        saas_bastion_deploy
        saas_mcp_deploy
        saas_base_init
        #zabbix_auto   # 随 zabbix_install 一并取消，需要时用 zabbix_add 单独初始化
        saas_code_deploy
        saas_devops_deploy
        saas_pipeline_deploy
        saas_deploy_deploy
        saas_repo_deploy
        saas_dev_user_init
        mcp_json
        admin_password_init
        ;;
      mcp)
        mcp_json
        ;;
      help|*)
	    echo $"Usage: $0 {base|ops|dev|all|help|zabbix_install|zabbix_add|mcp}"
	    ;;
    esac
}

main $1 
