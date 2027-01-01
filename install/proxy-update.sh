#!/bin/bash
#******************************************
# Author:       Jason Zhao
# Email:        zhaoshundong@opsany.com
# Organization: OpsAny https://www.opsany.com/
# Description:  OpsAny Community Edition Proxy Update Script
#******************************************

# Data/Time Variables
CTIME=$(date "+%Y-%m-%d-%H-%M")

# Shell Envionment Variables
CDIR=$(pwd)
SHELL_NAME="proxy-update.sh"
SHELL_LOG="${CDIR}/${SHELL_NAME}.log"
ADMIN_PASSWORD=""
# Prometheus/snmp-exporter 镜像架构后缀：x86_64 为空，arm64 为 -arm64
CPU_ARCH="${CPU_ARCH:-}"
# 新版本内置 Prometheus 版本（2.x 最后一个版本，v2.55 起 TSDB 格式微调，降级受限）
PROM_VERSION_DEFAULT="v2.55.1"

# Shell Log Record
shell_log(){
    # Show green
    LOG_INFO=$1
    echo -e "\033[32m---------------- $CTIME ${SHELL_NAME} : ${LOG_INFO} ----------------\033[0m"
    echo "$CTIME ${SHELL_NAME} : ${LOG_INFO}" >> ${SHELL_LOG}
}

shell_warning_log(){
    # Show yellow
    LOG_INFO=$1
    echo -e "\033[33m---------------- $CTIME ${SHELL_NAME} : ${LOG_INFO} ----------------\033[0m"
    echo "$CTIME ${SHELL_NAME} : ${LOG_INFO}" >> ${SHELL_LOG}
}

shell_error_log(){
    # Show red
    LOG_INFO=$1
    echo -e "\033[31m---------------- $CTIME ${SHELL_NAME} : ${LOG_INFO} ----------------\033[0m"
    echo "$CTIME ${SHELL_NAME} : ${LOG_INFO}" >> ${SHELL_LOG}
}

# 内网环境无法访问公网仓库：镜像已存在于本地时跳过 docker pull；
# pull 失败时若本地已有同 tag 镜像（镜像在内部仓库、但 PAAS_DOCKER_REG 尚未改），
# 回退使用本地镜像。需要强制刷新时设置 OPSANY_FORCE_PULL=1。
docker_image_ensure(){
    local image="$1"
    local repo_tag="${image##*/}"
    if [ "${OPSANY_FORCE_PULL:-0}" != "1" ] && docker image inspect "${image}" >/dev/null 2>&1; then
        DOCKER_IMAGE_RESOLVED="${image}"
        shell_log "Image exists locally, skip pull: ${image}"
        return 0
    fi
    if docker pull "${image}"; then
        DOCKER_IMAGE_RESOLVED="${image}"
        return 0
    fi
    local local_image=""
    local_image=$(docker image ls --format '{{.Repository}}:{{.Tag}}' 2>/dev/null | grep -F "/${repo_tag}" | head -1)
    if [ -n "${local_image}" ]; then
        shell_warning_log "Pull failed, using local image: ${local_image}"
        DOCKER_IMAGE_RESOLVED="${local_image}"
        return 0
    fi
    shell_error_log "docker pull ${image} failed and no local image matches ${repo_tag}"
    shell_error_log "  Set PAAS_DOCKER_REG to the internal registry in install.config, or docker load the image first."
    return 1
}


# Memory-tiered worker profile (sourced so p8g gunicorn trim is re-applied)
# shellcheck source=./worker-profile.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/worker-profile.sh"

# Install Inspection
if [ ! -f ./install.config ];then
      shell_error_log "Please Change Directory to ${INSTALL_PATH}/install"
      exit
else
    grep '^[A-Z]' install.config > install.env
    source ./install.env && rm -f install.env
    if [ -z "$ADMIN_PASSWORD" ] && [ -f "${INSTALL_PATH}/conf/.passwd_env" ];then
        source ${INSTALL_PATH}/conf/.passwd_env
    fi
    if [ -z "$ADMIN_PASSWORD" ];then
        export ADMIN_PASSWORD="admin"
    fi
    # Connection ports must never reach the templates empty: sed then replaces the
    # placeholder with nothing, and `'PORT': ""` makes Django raise "invalid literal
    # for int()". install.config files written by older releases predate these
    # entries, so fall back and say so.
    if [ -z "${MYSQL_SERVER_PORT}" ]; then
        MYSQL_SERVER_PORT="3306"
        shell_warning_log "MYSQL_SERVER_PORT missing from install.config, using 3306"
    fi
    if [ -z "${REDIS_SERVER_PORT}" ]; then
        REDIS_SERVER_PORT="6379"
        shell_warning_log "REDIS_SERVER_PORT missing from install.config, using 6379"
    fi
fi

# Fail loudly if a sed above did not land. Both files are generated, and a miss stays
# invisible until the container starts: an unreplaced database PORT surfaces as
# "invalid literal for int() with base 10: 'MYSQL_SERVER_PORT'", an unreplaced DB_PORT
# breaks every Ansible / Salt call.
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
        shell_error_log "  The container was NOT recreated. Inspect:"
        shell_error_log "    ${inv}"
        shell_error_log "    ${conf_conf}"
        shell_error_log "  and check the MySQL / Redis entries in ${CDIR}/install.config."
        return 1
    fi
    return 0
}

# Local instance key <INSTALL_PATH>/conf/.opsant_secret_key. When CONTROL_SECRET_KEY is
# set the same value is written (an OpsAny proxy only needs one key); an existing file is
# never touched.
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
        shell_error_log "  Restore it from backup if this host already has host passwords;"
        shell_error_log "  deleting it makes every stored secret undecryptable."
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
    shell_log "Local secret key generated: ${key_file}"
    if [ "${mode}" = "update" ]; then
        shell_warning_log "A new local secret key was generated during this upgrade because"
        shell_warning_log "  ${key_file} was missing and CONTROL_SECRET_KEY is empty."
        shell_warning_log "  Check inside the container: python3 /opt/opsany-proxy/manage.py check_proxy_secrets"
    fi
    return 0
}

# Agent Mesh control plane (agentmesh-one, 8012/TLS). Idempotent: an existing CA is
# never recreated; the server certificate is re-signed only when its SAN no longer
# covers the access address. Missing dirs are created automatically.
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


# Update Proxy
proxy_update(){
    shell_log "======Update Proxy======"
    UPDATE_VERSION=$1
    # Proxy config
    CONTROL_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.control_secret_key 2>/dev/null)
    if [ -z "${CONTROL_SECRET_KEY}" ]; then
        shell_error_log "CONTROL_SECRET_KEY is empty: check ${INSTALL_PATH}/conf/.control_secret_key"
        shell_error_log "  The container was NOT recreated."
        return 1
    fi
    /bin/cp conf/proxy/proxy.ini ${INSTALL_PATH}/conf/proxy/proxy.ini
    # Re-apply p8g proxy worker trim AFTER proxy.ini was copied back and
    # BEFORE docker run below; non-p8g tiers keep gunicorn workers at 3.
    opsany_worker_profile_apply_proxy "${INSTALL_PATH}/conf"
    /bin/cp conf/proxy/saltmaster.ini ${INSTALL_PATH}/conf/proxy/saltmaster.ini
    # SaltStack 兼容：新版全新安装默认不启动 salt-master，老环境升级继续保留。
    # 标记文件缺失视为 2.4.0 之前安装的老环境，默认开启；新装由 paas-install.sh 写入 0。
    if [ -f ${INSTALL_PATH}/conf/.salt_enabled ];then
        SALT_ENABLED=$(cat ${INSTALL_PATH}/conf/.salt_enabled)
    else
        SALT_ENABLED=1
    fi
    if [ "${SALT_ENABLED}" = "1" ];then
        sed -i "s/^autostart=false/autostart=true/" ${INSTALL_PATH}/conf/proxy/saltmaster.ini
        shell_log "SaltStack legacy mode: salt-master keeps enabled"
    fi
    /bin/cp conf/proxy/settings_production.py.proxy ${INSTALL_PATH}/conf/proxy/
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
    sed -i "s/RABBIT_SERVER_IP/${RABBIT_SERVER_IP}/g" ${INSTALL_PATH}/conf/proxy/settings_production.py.proxy
    sed -i "s/RABBITMQ_DEFAULT_USER/${RABBITMQ_DEFAULT_USER}/g" ${INSTALL_PATH}/conf/proxy/settings_production.py.proxy
    sed -i "s/RABBITMQ_DEFAULT_PASS/${RABBITMQ_DEFAULT_PASS}/g" ${INSTALL_PATH}/conf/proxy/settings_production.py.proxy
    sed -i "s/CONTROL_SECRET_KEY_PROXY/${CONTROL_SECRET_KEY}/g" ${INSTALL_PATH}/conf/proxy/settings_production.py.proxy
    cp ../saas/invscript_proxy.py ${INSTALL_PATH}/conf/proxy/
    sed -i "s/LOCALHOST/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/proxy/invscript_proxy.py
    sed -i "s/PROXY_PASSWORD/${MYSQL_OPSANY_PASSWORD}/g" ${INSTALL_PATH}/conf/proxy/invscript_proxy.py
    sed -i "s/CONTROL_SECRET_KEY/${CONTROL_SECRET_KEY}/g" ${INSTALL_PATH}/conf/proxy/invscript_proxy.py
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/proxy/invscript_proxy.py
    chmod +x ${INSTALL_PATH}/conf/proxy/invscript_proxy.py

    # 配置替换校验放在重建容器之前：漏替换时直接中止，不破坏现有容器
    verify_generated_config || return 1
    ensure_opsant_secret_key update || return 1
    ensure_agentmesh_config || return 1

    # OpsMini 对接 Token：首次生成后保持不变，OpsMini Agent 使用同一 Token 接入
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
    # 旧版本 opsany-proxy-openresty 仍映射 8012：先升级 OpenResty 到 1.31.1.1-alpine
    # 释放 8012，再升级 OpsAnt（Agent Mesh 需要 8012）
    if [ "${p8012_conflict}" = "opsany-proxy-openresty " ]; then
        shell_warning_log "Old OpenResty container opsany-proxy-openresty maps 8012; upgrading OpenResty to 1.31.1.1-alpine first to free 8012"
        openresty_update "1.31.1.1-alpine" || return 1
        p8012_conflict=$(docker ps --format '{{.Names}} {{.Ports}}' 2>/dev/null | grep -E '(:|-)8012->' | grep -v '^opsany-proxy-opsant' | awk '{print $1}' | tr '\n' ' ')
    fi
    if [ -n "${p8012_conflict}" ]; then
        shell_error_log "Port 8012 is already used by container(s): ${p8012_conflict}"
        shell_error_log "  Agent Mesh needs 8012. Free the port first, then rerun this script."
        shell_error_log "  If it is old OpenResty run: ./proxy-update.sh openresty <openresty-tag> first."
        shell_error_log "  The existing proxy container was NOT removed."
        return 1
    fi

    # Starter container
    # 清理旧容器（含历史容器名），避免端口与容器名冲突
    docker stop opsany-paas-proxy >/dev/null 2>&1
    docker rm -f opsany-paas-proxy >/dev/null 2>&1
    docker stop opsany-proxy-proxy >/dev/null 2>&1
    docker rm -f opsany-proxy-proxy >/dev/null 2>&1
    docker stop opsany-proxy-opsant >/dev/null 2>&1
    docker rm -f opsany-proxy-opsant >/dev/null 2>&1
    PROXY_IMAGE="${PAAS_DOCKER_REG}/opsany-proxy-opsant:${UPDATE_VERSION}"
    docker_image_ensure "${PROXY_IMAGE}" || return 1
    PROXY_IMAGE="${DOCKER_IMAGE_RESOLVED}"
    mkdir -p ${INSTALL_PATH}/logs/proxy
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
        ${PROXY_IMAGE}

    # OpsAny Database Init
    shell_log "------Database Migration (output: ${SHELL_LOG})------"
    if docker exec -e OPS_ANY_ENV=production \
        opsany-proxy-opsant /bin/sh -c "/usr/local/bin/python3 /opt/opsany-proxy/manage.py migrate" >> ${SHELL_LOG} 2>&1; then
        shell_log "  migrate: OK"
    else
        shell_error_log "  migrate: FAILED, see ${SHELL_LOG}"
    fi
    if docker exec -e OPS_ANY_ENV=production \
        opsany-proxy-opsant /bin/sh -c "/usr/local/bin/python3 /opt/opsany-proxy/manage.py migrate opsant" >> ${SHELL_LOG} 2>&1; then
        shell_log "  migrate opsant: OK"
    else
        shell_error_log "  migrate opsant: FAILED, see ${SHELL_LOG}"
    fi
    # Host secret audit (read-only, never blocks the upgrade)
    docker exec -e OPS_ANY_ENV=production opsany-proxy-opsant \
        /bin/sh -c "/usr/local/bin/python3 /opt/opsany-proxy/manage.py check_proxy_secrets" >> ${SHELL_LOG} 2>&1 || \
        shell_warning_log "check_proxy_secrets reported plaintext/undecryptable rows, see ${SHELL_LOG}; fix plaintext rows with manage.py check_proxy_secrets --seal-plaintext"
    # OpsAnt 控制台（/console/）登录账号保底：不存在则创建；已存在则跳过，不重置密码
    # 登录名：新装默认 opsant（2.4.0 之前用的是 opsany）；已记录过账号的环境沿用原值。
    OPSANT_WEB_USER="opsant"
    if grep -q "^OPSANT_WEB_USER=" ${INSTALL_PATH}/conf/.passwd_env 2>/dev/null; then
        OPSANT_WEB_USER=$(grep "^OPSANT_WEB_USER=" ${INSTALL_PATH}/conf/.passwd_env | head -1 | cut -d= -f2-)
    fi
    docker exec -e OPS_ANY_ENV=production \
        opsany-proxy-opsant /bin/sh -c "/usr/local/bin/python3 /opt/opsany-proxy/manage.py init_opsant_admin --username=${OPSANT_WEB_USER} --email=proxy@example.com --password=${MYSQL_OPSANY_PASSWORD}" >> ${SHELL_LOG} 2>&1
    # 登录账号落盘到 .passwd_env（键已存在则不覆盖）
    if ! grep -q "^OPSANT_WEB_USER=" ${INSTALL_PATH}/conf/.passwd_env 2>/dev/null;then
        echo "OPSANT_WEB_USER=${OPSANT_WEB_USER}" >> ${INSTALL_PATH}/conf/.passwd_env
    fi
    if ! grep -q "^OPSANT_WEB_PASSWORD=" ${INSTALL_PATH}/conf/.passwd_env 2>/dev/null;then
        echo "OPSANT_WEB_PASSWORD=${MYSQL_OPSANY_PASSWORD}" >> ${INSTALL_PATH}/conf/.passwd_env
    fi
    chmod 600 ${INSTALL_PATH}/conf/.passwd_env 2>/dev/null
    shell_log "OpsAnt 控制台（/console/）登录账号见 ${INSTALL_PATH}/conf/.passwd_env（OPSANT_WEB_USER / OPSANT_WEB_PASSWORD）"
    shell_log "OpsMini 对接 Token（部署 Agent 时 --server-token 使用）：${OPSMINI_TOKEN}"
}

redis_update(){
    # Redis
    shell_log "======Start Redis======"
    docker pull ${PAAS_DOCKER_REG}/redis:${UPDATE_VERSION}
    docker stop opsany-proxy-redis && docker rm opsany-proxy-redis
    docker run -d --restart=always --name opsany-proxy-redis \
    -p 6379:6379 -v ${INSTALL_PATH}/redis-volume:/data \
    -v ${INSTALL_PATH}/redis-volume/redis.conf:/data/redis.conf \
    -v /etc/localtime:/etc/localtime:ro \
    ${PAAS_DOCKER_REG}/redis:${UPDATE_VERSION} redis-server /data/redis.conf
}

mysql_update(){
    # MySQL
    shell_log "======Start MySQL======"
    docker stop opsany-proxy-mysql && docker rm opsany-proxy-mysql
    docker run -d --restart=always --name opsany-proxy-mysql \
    docker run -d --restart=always --name opsany-proxy-mysql \
    -e MYSQL_ROOT_PASSWORD="$MYSQL_ROOT_PASSWORD" \
    -p 3306:3306 -v ${INSTALL_PATH}/mysql-volume:/var/lib/mysql \
    -v ${INSTALL_PATH}/conf/mysql/mysqld.cnf:/etc/mysql/mysql.conf.d/mysqld.cnf \
    -v ${INSTALL_PATH}/logs:/var/log/mysql \
    -v /etc/localtime:/etc/localtime:ro \
    ${PAAS_DOCKER_REG}/mysql:${UPDATE_VERSION} --character-set-server=utf8mb4 --collation-server=utf8mb4_unicode_ci
}  
    
# 确保 prometheus.yml 里有 job_name: 'snmp'（老环境只补 snmp-exporter 时幂等注入）
prom_tsdb_break_version(){
    case "$1" in
        v2.55*|v3.*|v[4-9].*) return 0 ;;
        *) return 1 ;;
    esac
}

# 从 prometheus.yml 取回 basic auth 明文（自抓取那段 password）。
# web.yml 里存的是 bcrypt，不可反推，所以只能从这里读。
prom_password_read(){
    local conf="${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml"
    [ -f "${conf}" ] || return 0
    grep -m1 -E "^[[:space:]]*password:" "${conf}" 2>/dev/null \
        | sed -E "s/^[[:space:]]*password:[[:space:]]*//; s/[\"']//g" | tr -d '\r'
}

# 确保 prometheus.yml 里有 job_name: 'snmp'（老环境只补 snmp-exporter 时幂等注入）
prom_snmp_job_ensure(){
    local prom_conf="${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml"
    if [ ! -f "${prom_conf}" ]; then
        shell_warning_log "${prom_conf} not found, skipping job=snmp injection (Prometheus not installed?)"
        return 0
    fi
    if grep -q "job_name: 'snmp'" "${prom_conf}"; then
        shell_log "prometheus.yml already contains job=snmp, skipping injection"
        return 0
    fi
    if ! grep -q "^scrape_configs:" "${prom_conf}"; then
        shell_warning_log "prometheus.yml has no scrape_configs section, please add job_name: 'snmp' manually"
        return 0
    fi
    if [ ! -f ./conf/prometheus/prometheus.yml ]; then
        shell_warning_log "Missing template ./conf/prometheus/prometheus.yml, cannot inject job=snmp"
        return 0
    fi
    /bin/cp "${prom_conf}" "${prom_conf}.bak.${CTIME}" 2>/dev/null
    local block_file="${prom_conf}.snmpjob.$$"
    awk '
        /^[A-Za-z]/ { if (inside) exit }
        /^  - job_name:/ { if (inside) exit; if ($0 ~ /snmp/) inside = 1 }
        inside { print }
    ' ./conf/prometheus/prometheus.yml | sed "s#LOCAL_IP#${PROXY_LOCAL_IP}#g" > "${block_file}"
    if [ ! -s "${block_file}" ]; then
        rm -f "${block_file}"
        shell_warning_log "Failed to extract snmp job from template, please add job_name: 'snmp' to prometheus.yml manually"
        return 0
    fi
    # 单文件 bind mount 必须原地写回，不能 mv 换 inode
    local tmp_conf="${prom_conf}.tmp.$$"
    awk -v bf="${block_file}" '
        { print }
        /^scrape_configs:/ && !done {
            while ((getline line < bf) > 0) print line
            close(bf)
            done = 1
        }
    ' "${prom_conf}" > "${tmp_conf}" && cat "${tmp_conf}" > "${prom_conf}"
    rm -f "${tmp_conf}" "${block_file}"
    shell_log "Inserted job=snmp into prometheus.yml"
    if curl -s -m 5 -o /dev/null -X POST http://127.0.0.1:9090/-/reload; then
        shell_log "Prometheus reloaded the new config"
    else
        shell_warning_log "Prometheus reload failed, run docker restart opsany-base-prometheus-server to apply"
    fi
}

# 老部署的 blackbox job 把 exporter 地址写死成 <宿主IP>:9115，无法按拨测点选择
# blackbox_exporter；这里幂等改成优先读 file_sd 的 blackbox_addr 标签，缺失时兜底原地址。
prom_blackbox_relabel_ensure(){
    local conf="${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml"
    [ -f "${conf}" ] || return 0
    if grep -q "source_labels: \[blackbox_addr\]" "${conf}" 2>/dev/null; then
        shell_log "prometheus.yml already supports blackbox_addr, skipping"
        return 0
    fi
    if ! grep -qE "replacement: [^ ]+:9115[[:space:]]*$" "${conf}" 2>/dev/null; then
        return 0
    fi
    /bin/cp "${conf}" "${conf}.bak.${CTIME}" 2>/dev/null
    awk '
      function flush_pending() { if (pending != "") { print pending; pending = "" } }
      {
        if (pending != "" && $0 ~ /^[[:space:]]*replacement:[[:space:]]*[^[:space:]]+:9115[[:space:]]*$/) {
          repl = $0
          sub(/^[[:space:]]*replacement:[[:space:]]*/, "", repl)
          sub(/[[:space:]]*$/, "", repl)
          print "      # Probe (blackbox_exporter) address comes from the file_sd blackbox_addr label; falls back to the built-in address when missing"
          print "      - source_labels: [blackbox_addr]"
          print "        regex: (.+)"
          print "        target_label: __address__"
          print "      - source_labels: [blackbox_addr]"
          print "        regex: \"\""
          print "        target_label: __address__"
          print "        replacement: " repl
          pending = ""
          next
        }
        flush_pending()
        if ($0 ~ /-[[:space:]]+target_label:[[:space:]]+__address__[[:space:]]*$/) {
          pending = $0
        } else {
          print
        }
      }
      END { flush_pending() }
    ' "${conf}" > "${conf}.new" && cat "${conf}.new" > "${conf}" && rm -f "${conf}.new"
    shell_log "prometheus.yml now supports per-probe blackbox_addr (original backed up as .bak.${CTIME})"
}

# 需要重建容器吗：镜像 tag 变了，或没挂 snmp_targets / targets / scrape_jobs 目录。
prom_container_recreate_needed(){
    local image="$1" cur_image cur_dest
    cur_image=$(docker inspect -f '{{.Config.Image}}' opsany-base-prometheus-server 2>/dev/null)
    [ -z "${cur_image}" ] && return 0
    [ "${cur_image}" != "${image}" ] && return 0
    cur_dest=$(docker inspect -f '{{range .Mounts}}{{.Destination}} {{end}}' opsany-base-prometheus-server 2>/dev/null)
    case "${cur_dest}" in *"/etc/prometheus/snmp_targets"*) ;; *) return 0 ;; esac
    case "${cur_dest}" in *"/etc/prometheus/targets"*) ;; *) return 0 ;; esac
    case "${cur_dest}" in *"/etc/prometheus/scrape_jobs"*) ;; *) return 0 ;; esac
    return 1
}

prom_container_run(){
    local image="$1"
    docker rm -f opsany-base-prometheus-server >/dev/null 2>&1
    docker run -d --restart=always --name opsany-base-prometheus-server \
    -p 9090:9090 \
    -v ${INSTALL_PATH}/prometheus-volume/data/:/prometheus \
    -v ${INSTALL_PATH}/uploads/prometheus-config/rules/:/var/lib/prometheus-config/rules \
    -v ${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml:/etc/prometheus/prometheus.yml \
    -v ${INSTALL_PATH}/prometheus-volume/conf/web.yml:/etc/prometheus/web.yml \
    -v ${INSTALL_PATH}/uploads/prometheus-config/snmp_targets/:/etc/prometheus/snmp_targets/ \
    -v ${INSTALL_PATH}/uploads/prometheus-config/targets/:/etc/prometheus/targets/ \
    -v ${INSTALL_PATH}/uploads/prometheus-config/scrape_jobs/:/etc/prometheus/scrape_jobs/ \
    -v /etc/localtime:/etc/localtime:ro \
    ${image} --config.file=/etc/prometheus/prometheus.yml --storage.tsdb.path=/prometheus --web.console.libraries=/usr/share/prometheus/console_libraries --web.console.templates=/usr/share/prometheus/consoles --web.config.file=/etc/prometheus/web.yml --web.enable-lifecycle --web.enable-remote-write-receiver --storage.tsdb.retention.time=3y
}

prom_reload(){
    local prom_pass
    prom_pass=$(prom_password_read)
    local auth=()
    [ -n "${prom_pass}" ] && auth=(-u "admin:${prom_pass}")
    local i
    for i in 1 2 3 4 5; do
        if curl -sS -f -o /dev/null -X POST "${auth[@]}" http://127.0.0.1:9090/-/reload 2>/dev/null; then
            shell_log "Prometheus configuration reloaded"
            return 0
        fi
        sleep 2
    done
    shell_warning_log "Prometheus reload failed (wrong password or service not ready); the configuration will take effect on next restart"
    return 0
}

prom_wait_healthy(){
    local prom_pass
    prom_pass=$(prom_password_read)
    local auth=()
    [ -n "${prom_pass}" ] && auth=(-u "admin:${prom_pass}")
    local i
    for i in $(seq 1 20); do
        if curl -sS -f -o /dev/null "${auth[@]}" http://127.0.0.1:9090/-/healthy 2>/dev/null; then
            shell_log "Prometheus is ready: http://${PROXY_LOCAL_IP}:9090"
            return 0
        fi
        sleep 3
    done
    shell_error_log "Prometheus did not become ready within 60 seconds; check: docker logs --tail 80 opsany-base-prometheus-server"
    return 1
}

snmp_exporter_update(){
    local ver="${1:-}"
    case "${ver}" in
        ""|2.4.0|2.4.*) ver="v0.31.0" ;;
    esac
    case "${ver}" in v*) ;; *) ver="v${ver}" ;; esac
    local image="${PAAS_DOCKER_REG}/snmp-exporter:${ver}${CPU_ARCH}"
    local conf_root="${INSTALL_PATH}/uploads/prometheus-config"
    shell_log "======Install/Update snmp-exporter (${ver})======"
    mkdir -p "${conf_root}/snmp_targets" "${conf_root}/targets" "${conf_root}/scrape_jobs"
    # snmp.yml 已存在就不覆盖：管控平台会把设备凭据写进 auths 段
    if [ ! -f "${conf_root}/snmp.yml" ]; then
        if [ -f ./conf/prometheus/snmp.yml ]; then
            /bin/cp ./conf/prometheus/snmp.yml "${conf_root}/snmp.yml"
            shell_log "snmp.yml initialized: ${conf_root}/snmp.yml"
        else
            shell_warning_log "Missing template conf/prometheus/snmp.yml; snmp-exporter cannot start"
            return 0
        fi
    fi
    if ! docker image inspect "${image}" >/dev/null 2>&1; then
        if ! docker pull "${image}" >/dev/null 2>&1; then
            shell_warning_log "snmp-exporter image unavailable: sync snmp-exporter:${ver} to ${PAAS_DOCKER_REG}, otherwise network device monitoring has no data"
            return 0
        fi
    fi
    docker stop opsany-base-snmp-exporter >/dev/null 2>&1
    docker rm -f opsany-base-snmp-exporter >/dev/null 2>&1
    docker run -d --restart=always --name opsany-base-snmp-exporter \
    -p 9116:9116 \
    -v ${conf_root}/snmp.yml:/etc/snmp_exporter/snmp.yml \
    -v /etc/localtime:/etc/localtime:ro \
    "${image}" >/dev/null 2>&1
    if docker ps --format '{{.Names}}' | grep -qx 'opsany-base-snmp-exporter'; then
        shell_log "snmp-exporter restarted: http://${PROXY_LOCAL_IP}:9116 (Prometheus job=snmp)"
    else
        shell_error_log "snmp-exporter container failed to start, check: docker logs opsany-base-snmp-exporter"
        return 1
    fi
    prom_snmp_job_ensure
}

# 校验渲染后的 prometheus.yml；失败时回滚到备份并返回 1
prom_config_validate(){
    local prom_image="$1" prom_conf="$2" backup="$3"
    if ! docker run --rm --entrypoint /bin/promtool \
        -v "${prom_conf}:/tmp/prom.yml:ro" "${prom_image}" \
        check config --syntax-only /tmp/prom.yml >> "${SHELL_LOG}" 2>&1; then
        shell_error_log "Prometheus config validation failed, rolled back prometheus.yml"
        if [ -n "${backup}" ] && [ -f "${backup}" ]; then
            /bin/cp -a "${backup}" "${prom_conf}"
        fi
        return 1
    fi
    return 0
}

prometheus_update(){
    # 只升级 Prometheus 容器本身（v2.55.1）：不动 Alertmanager / blackbox-exporter /
    # Consul，也不改它们的配置；snmp-exporter 由单独的 snmp-exporter 分支安装。
    local version="${1:-${PROM_VERSION_DEFAULT}}"
    case "${version}" in
        ""|2.4.0|2.4.*) version="${PROM_VERSION_DEFAULT}" ;;
    esac
    case "${version}" in v*) ;; *) version="v${version}" ;; esac
    local image="${PAAS_DOCKER_REG}/prometheus:${version}${CPU_ARCH}"
    local conf="${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml"

    shell_log "======Update Prometheus (${version})======"
    if [ ! -f "${conf}" ]; then
        shell_error_log "Not found: ${conf}. Prometheus is not installed on this machine"
        return 1
    fi
    if [ ! -f "${INSTALL_PATH}/prometheus-volume/conf/web.yml" ]; then
        shell_error_log "web.yml not found; Prometheus cannot start with authentication, aborting (to avoid an empty password)"
        return 1
    fi

    local old_image old_tag
    old_image=$(docker inspect -f '{{.Config.Image}}' opsany-base-prometheus-server 2>/dev/null)
    old_tag="${old_image##*prometheus:}"
    if [ -n "${old_image}" ] && [ "${old_image}" != "${image}" ]; then
        shell_log "Current image: ${old_image}; target: ${image}"
        if prom_tsdb_break_version "${version}" && ! prom_tsdb_break_version "${old_tag}"; then
            shell_warning_log "Note: starting from ${version} the TSDB format changed slightly; you cannot downgrade directly back to ${old_tag}"
            shell_warning_log "  To keep a fallback, back up first: cp -a ${INSTALL_PATH}/prometheus-volume/data ${INSTALL_PATH}/prometheus-volume/data.bak.$(date +%Y%m%d)"
        else
            shell_log "To roll back: ./${SHELL_NAME} prometheus ${old_tag}"
        fi
    fi

    if ! docker image inspect "${image}" >/dev/null 2>&1; then
        if ! docker pull "${image}"; then
            shell_error_log "Failed to pull image ${image}; verify that ${PAAS_DOCKER_REG} has this tag synced; no changes were made"
            return 1
        fi
    fi

    mkdir -p ${INSTALL_PATH}/uploads/prometheus-config/snmp_targets
    mkdir -p ${INSTALL_PATH}/uploads/prometheus-config/rules
    mkdir -p ${INSTALL_PATH}/uploads/prometheus-config/targets
    mkdir -p ${INSTALL_PATH}/uploads/prometheus-config/scrape_jobs
    if [ ! -f "${INSTALL_PATH}/uploads/prometheus-config/scrape_jobs/_keep.yml" ]; then
        echo "scrape_configs: []" > "${INSTALL_PATH}/uploads/prometheus-config/scrape_jobs/_keep.yml"
        chmod 644 "${INSTALL_PATH}/uploads/prometheus-config/scrape_jobs/_keep.yml"
    fi

    # v2.4.0 监控目标下发从 Consul 改为 Prometheus file_sd 配置文件（targets/、scrape_jobs/）。
    # 旧 prometheus.yml 里是 consul_sd_configs，若不迁移，新管控写入的 targets 不会被加载。
    # 这里从随包新模板重新渲染，保留原 web.yml/snmp.yml 不动，失败自动回滚。
    local prom_backup=""
    if [ -f ./conf/prometheus/prometheus.yml ]; then
        local prom_pass="${PROM_SERVER_PASSWD}"
        if [ -z "${prom_pass}" ] || [ "${prom_pass}" = "INIT_PASSWORD" ]; then
            prom_pass=$(awk -F= '/^PROM_SERVER_PASSWD=/{sub(/^PROM_SERVER_PASSWD=/,""); print; exit}' "${INSTALL_PATH}/conf/.passwd_env" 2>/dev/null)
        fi
        if [ -z "${prom_pass}" ] || [ "${prom_pass}" = "INIT_PASSWORD" ]; then
            prom_pass=$(prom_password_read)
        fi
        if [ -z "${prom_pass}" ]; then
            shell_error_log "Cannot determine Prometheus basic auth password (PROM_SERVER_PASSWD missing); prometheus.yml NOT migrated"
            return 1
        fi
        prom_backup="${conf}.bak.${CTIME}"
        /bin/cp -a "${conf}" "${prom_backup}"
        /bin/cp ./conf/prometheus/prometheus.yml "${conf}"
        sed -i "s#PROM_CONSUL_SERVER#${PROXY_LOCAL_IP}#g" "${conf}"
        sed -i "s#LOCAL_IP#${PROXY_LOCAL_IP}#g" "${conf}"
        sed -i "s#PROM_SERVER_PASSWD#${prom_pass}#g" "${conf}"
        if ! prom_config_validate "${image}" "${conf}" "${prom_backup}"; then
            shell_error_log "  See ${SHELL_LOG}; nothing was restarted"
            return 1
        fi
        shell_log "prometheus.yml migrated to file_sd template (backup: ${prom_backup})"
    else
        shell_warning_log "Missing template ./conf/prometheus/prometheus.yml, keeping existing prometheus.yml"
    fi

    prom_snmp_job_ensure
    prom_blackbox_relabel_ensure

    if prom_container_recreate_needed "${image}"; then
        shell_log "Recreating Prometheus container (image or snmp_targets mount changed)"
        prom_container_run "${image}"
        prom_wait_healthy || return 1
    else
        shell_log "Image and mounts unchanged; reloading configuration only"
        prom_reload
    fi
    shell_log "======End Prometheus======"
}

guacd_update(){
    # Guacd（镜像版本独立于产品版本：传 2.4.0 / 留空时使用 1.6.0）
    local ver="${1:-}"
    case "${ver}" in
        ""|2.4.0|2.4.*) ver="1.6.0" ;;
    esac
    local image="${PAAS_DOCKER_REG}/guacd:${ver}"
    shell_log "======Update Guacd (${ver})======"
    docker_image_ensure "${image}" || return 1
    image="${DOCKER_IMAGE_RESOLVED}"
    docker stop opsany-proxy-guacd >/dev/null 2>&1
    docker rm -f opsany-proxy-guacd >/dev/null 2>&1
    docker run -d --restart=always --name opsany-proxy-guacd \
    -p 4822:4822 \
    -v ${INSTALL_PATH}/uploads/guacamole:/srv/guacamole \
    -v /etc/localtime:/etc/localtime:ro \
    "${image}"
    sleep 1
    if docker ps --format '{{.Names}}' | grep -qx 'opsany-proxy-guacd'; then
        shell_log "Guacd (${ver}) restarted on port 4822"
    else
        shell_error_log "Guacd container failed to start, check: docker logs opsany-proxy-guacd"
        return 1
    fi
}

openresty_update(){
    shell_log "======Update openresty======"
    # OpsAny Proxy 主机上的 OpenResty 只做 8011 HTTPS 入口（代理配置在
    # conf/proxy/nginx-conf.d/nginx_proxy.conf，容器内 443 → 主机 8011）。
    # 8012 留给 OpsAnt Agent Mesh，不能再映射到 OpenResty。
    # 版本参数可传 openresty 镜像 tag；传产品版本（如 2.4.0）或留空时使用默认 1.31.1.1-alpine。
    local ver="${1:-}"
    case "${ver}" in
        ""|2.4.0|2.4.*)
            ver="1.31.1.1-alpine"
            ;;
    esac
    local image="${PAAS_DOCKER_REG}/openresty:${ver}"
    if [ ! -f ${INSTALL_PATH}/conf/proxy/nginx.conf ] || [ ! -d ${INSTALL_PATH}/conf/proxy/nginx-conf.d ]; then
        shell_error_log "OpenResty config missing: ${INSTALL_PATH}/conf/proxy/nginx.conf or nginx-conf.d"
        shell_error_log "  Restore them from backup/install package before upgrading OpenResty."
        return 1
    fi
    docker_image_ensure "${image}" || return 1
    image="${DOCKER_IMAGE_RESOLVED}"
    # 先做语法检查，配置有问题不重建容器，避免 8011 入口中断
    if ! docker run --rm \
        -v ${INSTALL_PATH}/conf/proxy/nginx-conf.d:/etc/nginx/conf.d:ro \
        -v ${INSTALL_PATH}/conf/proxy/nginx.conf:/etc/nginx/nginx.conf:ro \
        -v ${INSTALL_PATH}/logs:/opt/opsany/logs \
        -v /etc/localtime:/etc/localtime:ro \
        "${image}" nginx -t >/dev/null 2>&1; then
        shell_error_log "OpenResty config test failed, existing container kept. Detail:"
        docker run --rm \
            -v ${INSTALL_PATH}/conf/proxy/nginx-conf.d:/etc/nginx/conf.d:ro \
            -v ${INSTALL_PATH}/conf/proxy/nginx.conf:/etc/nginx/nginx.conf:ro \
            -v ${INSTALL_PATH}/logs:/opt/opsany/logs \
            -v /etc/localtime:/etc/localtime:ro \
            "${image}" nginx -t 2>&1 | tee -a ${SHELL_LOG}
        return 1
    fi
    docker stop opsany-proxy-openresty >/dev/null 2>&1
    docker rm -f opsany-proxy-openresty >/dev/null 2>&1
    docker run -d --restart=always --name opsany-proxy-openresty \
    -p 8011:443 \
    -v ${INSTALL_PATH}/logs:/opt/opsany/logs \
    -v ${INSTALL_PATH}/conf/proxy/nginx-conf.d:/etc/nginx/conf.d \
    -v ${INSTALL_PATH}/conf/proxy/nginx.conf:/etc/nginx/nginx.conf \
    -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
    -v /etc/localtime:/etc/localtime:ro \
    "${image}"
    sleep 2
    if docker ps --format '{{.Names}}' | grep -qx 'opsany-proxy-openresty'; then
        shell_log "OpenResty (${ver}) restarted: https://<主机IP>:8011"
    else
        shell_error_log "OpenResty container failed to stay running, check: docker logs opsany-proxy-openresty"
        return 1
    fi
}

# Main
main(){
    UPDATE_VERSION=$2
    case "$1" in
        proxy)
            proxy_update $2
            ;;
        mysql)
            mysql_update $2
            ;;
        redis)
            redis_update $2
            ;;
        guacd)
            guacd_update $2
            ;;
        prometheus)
            prometheus_update $2
            ;;
        snmp-exporter)
            snmp_exporter_update $2
            ;;
        openresty)
            openresty_update $2
            ;;
	help|*)
	    echo $"Usage: $0 {(proxy|mysql|redis|guacd|prometheus|snmp-exporter|openresty|help) version}"
	    ;;
    esac
}

main $1 $2
