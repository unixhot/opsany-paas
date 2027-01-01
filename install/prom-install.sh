#!/bin/bash
#******************************************
# Author:       Jason Zhao
# Email:        zhaoshundong@opsany.com
# Organization: OpsAny https://www.opsany.com/
# Description:  OpsAny Proxy Install Script
#******************************************

# Get Data/Time
CTIME=$(date "+%Y-%m-%d-%H-%M")

# Shell Envionment Variables
CDIR=$(pwd)
SHELL_NAME="prom-install.sh"
SHELL_LOG="${CDIR}/${SHELL_NAME}.log"
ADMIN_PASSWORD=""
# Image arch suffix: empty on x86_64, set to "-arm64" on arm64 hosts (same convention as the enterprise prom-install.sh)
CPU_ARCH=""

# Shell Log Record
shell_log(){
    LOG_INFO=$1
    echo -e "\033[32m---------------- $CTIME ${SHELL_NAME} : ${LOG_INFO} ----------------\033[0m"
    echo "$CTIME ${SHELL_NAME} : ${LOG_INFO}" >> ${SHELL_LOG}
}

shell_warning_log(){
    LOG_INFO=$1
    echo -e "\033[33m---------------- $CTIME ${SHELL_NAME} : ${LOG_INFO} ----------------\033[0m"
    echo "$CTIME ${SHELL_NAME} : ${LOG_INFO}" >> ${SHELL_LOG}
}

shell_error_log(){
    LOG_INFO=$1
    echo -e "\031[32m---------------- $CTIME ${SHELL_NAME} : ${LOG_INFO} ----------------\033[0m"
    echo "$CTIME ${SHELL_NAME} : ${LOG_INFO}" >> ${SHELL_LOG}
}

# Shared Prometheus -> OpsAny / OpsAnt registration helpers (unified with
# opsany-ce-update.sh and saas-ce-install.sh).
# shellcheck source=./lib/prom-register.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/prom-register.sh"

# Install Inspection
if [ ! -f ./install.config ];then
      shell_error_log "Please Copy install.config and Change: cp install.config.example install.config"
      exit
else
    grep '^[A-Z]' install.config > install.env
    source ./install.env && rm -f install.env
    if [ -f /etc/redhat-release ];then
      setenforce 0
    fi
fi

# ---------------------------------------------------------------- Defaults
# 允许只做「注册」动作（./prom-install.sh register），此时也要能拿到地址与口令。
INSTALL_PATH="${INSTALL_PATH:-/data/opsany}"
PROXY_LOCAL_IP="${PROXY_LOCAL_IP:-${LOCAL_IP}}"
PROXY_PUBLIC_IP="${PROXY_PUBLIC_IP:-${DOMAIN_NAME}}"

# 口令优先取 conf/.passwd_env：password-init 之后 install.config 里可能仍写着 INIT_PASSWORD，
# 拿它去登录 OpsAny 会直接 401，注册就静默失败（用户看到的就是「Prometheus 未注册」）。
load_passwords(){
    if [ -f "${INSTALL_PATH}/conf/.passwd_env" ]; then
        local k v
        while IFS='=' read -r k v; do
            case "$k" in
                ADMIN_PASSWORD)
                    if [ -z "${ADMIN_PASSWORD}" ] || [ "${ADMIN_PASSWORD}" = "INIT_PASSWORD" ]; then
                        ADMIN_PASSWORD="$v"
                    fi
                    ;;
                PROM_SERVER_PASSWD)
                    if [ -z "${PROM_SERVER_PASSWD}" ] || [ "${PROM_SERVER_PASSWD}" = "INIT_PASSWORD" ]; then
                        PROM_SERVER_PASSWD="$v"
                    fi
                    ;;
            esac
        done < "${INSTALL_PATH}/conf/.passwd_env"
    fi
    if [ -z "${ADMIN_PASSWORD}" ] || [ "${ADMIN_PASSWORD}" = "INIT_PASSWORD" ]; then
        ADMIN_PASSWORD="admin"
    fi
    # Prometheus 口令**不能**复用 admin 密码。
    #   曾经的写法是「取不到就 PROM_SERVER_PASSWD=ADMIN_PASSWORD」，后果：
    #   用户改了 admin 密码 → 再跑一次 prom-install.sh all → install_init 用模板
    #   覆盖 web.yml 并按当时的 PASSWD 重算 bcrypt → Prometheus 密码被"跟随"改成
    #   新 admin 密码，而管控平台登记的仍是旧值，页面就报「密码不对」。
    # 回退顺序：install.config → conf/.passwd_env → 现网 prometheus.yml 里的明文
    #           → 都没有才生成一次独立口令并持久化。
    if [ -z "${PROM_SERVER_PASSWD}" ] || [ "${PROM_SERVER_PASSWD}" = "INIT_PASSWORD" ]; then
        PROM_SERVER_PASSWD=$(grep -m1 -E "^[[:space:]]*password:" \
            "${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml" 2>/dev/null \
            | sed -E 's/^[[:space:]]*password:[[:space:]]*//; s/["'"'"']//g' | tr -d '\r\n')
    fi
    if [ -z "${PROM_SERVER_PASSWD}" ] || [ "${PROM_SERVER_PASSWD}" = "INIT_PASSWORD" ]; then
        PROM_SERVER_PASSWD="Ops$(head /dev/urandom | tr -dc 'A-Za-z0-9' | head -c 5)${RANDOM}"
        mkdir -p "${INSTALL_PATH}/conf"
        echo "PROM_SERVER_PASSWD=${PROM_SERVER_PASSWD}" >> "${INSTALL_PATH}/conf/.passwd_env"
        chmod 600 "${INSTALL_PATH}/conf/.passwd_env" 2>/dev/null
        shell_warning_log "Prometheus password missing; generated a dedicated password and wrote it to conf/.passwd_env (no longer reuses the admin password)"
    fi
    if [ -f "${INSTALL_PATH}/conf/.consul_token" ]; then
        CONSUL_TOKEN="$(cat ${INSTALL_PATH}/conf/.consul_token 2>/dev/null)"
    fi
}

# Check Install requirement
install_check(){
  DOCKER_PID=$(ps aux | grep '/usr/bin/containerd' | grep -v 'grep' | wc -l)
  if [ ${DOCKER_PID} -lt 1 ];then
      shell_error_log "Please install and start docker first!!!"
      exit
  fi
}

# Container state handling: this script must be re-runnable (on upgrade, run prom-install.sh all before upgrading monitor,
# or it is called again from saas-ce-install.sh); a plain "docker run" with an existing name aborts with a Conflict error.
container_exists(){
    docker ps -a --format '{{.Names}}' | grep -qx "$1"
}

# Backup of prometheus.yml taken before this run renders any template, used to roll
# back when promtool rejects the rendered config (upgrade safety).
PROM_CONF_BACKUP=""
prom_config_backup(){
    local prom_conf="${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml"
    if [ -f "${prom_conf}" ]; then
        PROM_CONF_BACKUP="${prom_conf}.bak.$(date +%Y%m%d%H%M%S)"
        /bin/cp -a "${prom_conf}" "${PROM_CONF_BACKUP}"
    fi
}

# Validate the rendered prometheus.yml with promtool from the target image.
# Returns 1 and restores the backup when validation fails.
prom_config_validate(){
    local prom_conf="${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml"
    local prom_image="${PAAS_DOCKER_REG}/prometheus:v2.55.1${CPU_ARCH}"
    if ! docker image inspect "${prom_image}" >/dev/null 2>&1; then
        # 全新安装/离线环境可能尚未拉取镜像：静默尝试一次，仍取不到就跳过预校验
        docker pull "${prom_image}" >> "${SHELL_LOG}" 2>&1 || true
    fi
    if ! docker image inspect "${prom_image}" >/dev/null 2>&1; then
        shell_warning_log "Image ${prom_image} is not pulled yet, skipping promtool config pre-validation (docker run will pull and start Prometheus later)"
        return 0
    fi
    if docker run --rm --entrypoint /bin/promtool \
        -v "${prom_conf}:/tmp/prom.yml:ro" "${prom_image}" \
        check config --syntax-only /tmp/prom.yml >> "${SHELL_LOG}" 2>&1; then
        return 0
    fi
    shell_error_log "Prometheus config validation failed, rolled back to the prometheus.yml from before this render (see ${SHELL_LOG})"
    if [ -n "${PROM_CONF_BACKUP}" ] && [ -f "${PROM_CONF_BACKUP}" ]; then
        /bin/cp -a "${PROM_CONF_BACKUP}" "${prom_conf}"
    fi
    return 1
}

# Install Initialize
install_init(){
    shell_log "Start: Install Init"
    # 先定口令：web.yml 的 bcrypt 与后面注册写进 OpsAny/OpsAnt 的密码必须是同一个值，
    # 否则 Prometheus 能起来但所有查询 401（install.config 里可能还留着 INIT_PASSWORD）。
    load_passwords
    mkdir -p ${INSTALL_PATH}/{uploads,conf,logs,prometheus-volume/conf,prometheus-volume/data,consul-volume/data,consul-volume/config,uploads/prometheus-config/rules,prometheus-volume/template,prometheus-volume/alertmanager}
    # SNMP 采集：配置放在 uploads/prometheus-config（control 容器挂载了 uploads，
    # 纳管设备时由管控平台写入 snmp_targets 与 snmp.yml 的凭据档案）
    mkdir -p ${INSTALL_PATH}/uploads/prometheus-config/snmp_targets
    # file_sd 目标目录与「带认证独立 job」目录（prometheus.yml 分别用
    # file_sd_configs / scrape_config_files 加载），由管控平台经控制器写入
    mkdir -p ${INSTALL_PATH}/uploads/prometheus-config/targets
    mkdir -p ${INSTALL_PATH}/uploads/prometheus-config/scrape_jobs
    # node_exporter basic auth 的独立 job 目录（prometheus.yml 用 scrape_config_files 加载）。
    # 放一个 [] 占位文件：目录为空时 glob 没有匹配，部分版本加载时会告警。
    mkdir -p ${INSTALL_PATH}/uploads/prometheus-config/scrape_jobs
    # scrape_config_files 要求文件顶层为 mapping（scrape_configs: [...]），写裸数组会被 v2.55 严格解析拒绝导致启动失败
    echo "scrape_configs: []" > ${INSTALL_PATH}/uploads/prometheus-config/scrape_jobs/_keep.yml
    cd $CDIR
    # snmp.yml 的 auths 段由管控平台按设备凭据维护（community / v3 各不相同），
    # 模板整体覆盖会把这些档案冲掉 → 先备份，复制后再还原；文件不存在时才用模板。
    snmp_yml="${INSTALL_PATH}/uploads/prometheus-config/snmp.yml"
    snmp_keep=""
    if [ -f "${snmp_yml}" ]; then
        snmp_keep="${snmp_yml}.keep"
        /bin/cp "${snmp_yml}" "${snmp_keep}"
    fi
    # web.yml 里的 bcrypt 同理，而且更严重：模板是 `admin: PROM_SERVER_HASH` 占位符，
    # 整体覆盖会冲掉已生效的口令，紧接着 prometheus_install 又按当时的
    # PROM_SERVER_PASSWD 重算一个新 hash —— 于是「重跑一次安装脚本，Prometheus 密码就变了」，
    # 而管控平台登记的仍是旧值，页面报「密码不对」。已有真实 hash 时原样保留。
    # 确实要换口令：先删掉 web.yml 再重跑，或改 install.config 后 ./prom-install.sh register。
    web_yml="${INSTALL_PATH}/prometheus-volume/conf/web.yml"
    web_keep=""
    if [ -f "${web_yml}" ] && ! grep -q "PROM_SERVER_HASH" "${web_yml}"; then
        web_keep="${web_yml}.keep"
        /bin/cp "${web_yml}" "${web_keep}"
    fi
    # 渲染覆盖前备份 prometheus.yml：配置校验失败时回滚到升级前版本
    prom_config_backup
    /bin/cp -r ./conf/prometheus/* ${INSTALL_PATH}/prometheus-volume/conf/
    if [ -n "${snmp_keep}" ]; then
        mv -f "${snmp_keep}" "${snmp_yml}"
    fi
    if [ -n "${web_keep}" ]; then
        mv -f "${web_keep}" "${web_yml}"
        shell_warning_log "Keeping existing Prometheus basic auth: web.yml already has an active bcrypt hash, password is not reset by this install"
    fi
    /bin/cp conf/consul.hcl ${INSTALL_PATH}/consul-volume/config/
    chmod -R 777 ${INSTALL_PATH}/prometheus-volume/
    #pip3 install requests==2.25.1 grafana-api==1.0.3 mysql-connector==2.2.9 SQLAlchemy==1.4.22 bcrypt==3.2.2 -i http://mirrors.aliyun.com/pypi/simple/ --trusted-host mirrors.aliyun.com
    shell_log "End: Install Init"
}

consul_install(){
    shell_log "Start: Consul Install..."
    # Reuse the existing token: when the container already exists consul is not restarted, and a new token would
    # no longer match the token inside prometheus.yml (symptom: no targets scraped)
    if [ -f "${INSTALL_PATH}/conf/.consul_token" ]; then
        CONSUL_TOKEN=$(cat ${INSTALL_PATH}/conf/.consul_token)
        shell_log "Reuse existing consul token"
    else
        CONSUL_TOKEN=$(openssl rand -hex 16 | sed -E 's/(.{8})(.{4})(.{4})(.{4})(.{12})/\1-\2-\3-\4-\5/')
        echo $CONSUL_TOKEN > ${INSTALL_PATH}/conf/.consul_token
    fi
    sed -i "s#PROM_CONSUL_SERVER#$PROXY_LOCAL_IP#g" ${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml
    sed -i "s#CONSUL_TOKEN#$CONSUL_TOKEN#g" ${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml
    sed -i "s#CONSUL_TOKEN#$CONSUL_TOKEN#g" ${INSTALL_PATH}/consul-volume/config/consul.hcl
    if container_exists opsany-base-consul; then
        shell_warning_log "opsany-base-consul already exists, skip create"
        docker start opsany-base-consul >/dev/null 2>&1
    else
        docker run --name opsany-base-consul -d --restart=always --privileged \
               -p 8500:8500 \
               -v ${INSTALL_PATH}/consul-volume/config:/consul/config \
               -v ${INSTALL_PATH}/consul-volume/data:/consul/data \
               ${PAAS_DOCKER_REG}/consul:1.12.3${CPU_ARCH}
    fi
    shell_log "======Consul Token: ${CONSUL_TOKEN}======"
}

prometheus_install(){
    # Prometheus Server Basic Auth
    # 口令哈希在 websocket 容器里算（宿主机不一定装了 bcrypt）。这里必须校验结果：
    # 容器没起 / 镜像里没 prom-pass.py 时命令会失败，hash 为空，
    # sed 就把 web.yml 写成 `admin:`（空口令），之后所有查询 401 —— 比不改还糟。
    PROM_SERVER_HASH=$(docker exec opsany-paas-websocket /bin/sh -c \
        "python3 /opt/opsany/saas/prom-pass.py '${PROM_SERVER_PASSWD}'" 2>&1)
    if [ -z "${PROM_SERVER_HASH}" ] || echo "${PROM_SERVER_HASH}" | grep -qiE "traceback|error|no such file"; then
        shell_error_log "Failed to generate Prometheus password hash: ${PROM_SERVER_HASH:-<empty>}"
        shell_error_log "Existing web.yml left untouched. Make sure opsany-paas-websocket is running and /opt/opsany/saas/prom-pass.py exists in the container"
        PROM_SERVER_HASH=""
    fi

    # Prometheus Config
    if [ -n "${PROM_SERVER_HASH}" ]; then
        sed -i "s#PROM_SERVER_HASH#${PROM_SERVER_HASH}#g" ${INSTALL_PATH}/prometheus-volume/conf/web.yml
    fi
    sed -i "s#LOCAL_IP#$PROXY_LOCAL_IP#g" ${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml
    if [ -n "${PROM_SERVER_PASSWD}" ]; then
        sed -i "s#PROM_SERVER_PASSWD#${PROM_SERVER_PASSWD}#g" ${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml
    fi

    if ! prom_config_validate; then
        shell_error_log "Prometheus config validation failed; existing config kept, skipping Prometheus container restart/recreate"
        return 1
    fi

    # Prometheus Release Date: 2022-04-21 https://hub.docker.com/u/prom
    shell_log "======Start Prometheus Server======"
    # 升级前先确保目标镜像就绪：拉取失败时保留现有容器不动，避免 rm 后起不来
    local prom_image="${PAAS_DOCKER_REG}/prometheus:v2.55.1${CPU_ARCH}"
    if ! docker image inspect "${prom_image}" >/dev/null 2>&1; then
        shell_log "Pulling Prometheus image: ${prom_image}"
        if ! docker pull "${prom_image}" >> "${SHELL_LOG}" 2>&1; then
            shell_error_log "Failed to pull Prometheus image: ${prom_image} (existing container and config left untouched)"
            if [ -n "${PROM_CONF_BACKUP}" ] && [ -f "${PROM_CONF_BACKUP}" ]; then
                /bin/cp -a "${PROM_CONF_BACKUP}" "${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml"
            fi
            return 1
        fi
    fi

    # 升级场景：老版本 Prometheus 容器没有挂载 snmp_targets / scrape_jobs 目录，
    # 或仍在使用旧版本镜像（老环境可能为 v2.35.0），都需要重建容器。
    # 指标数据在 prometheus-volume/data 卷里，重建容器不会丢数据。
    if container_exists opsany-base-prometheus-server; then
        local cur_prom_image
        cur_prom_image=$(docker inspect -f '{{.Config.Image}}' opsany-base-prometheus-server 2>/dev/null)
        if [ -n "${cur_prom_image}" ] && [ "${cur_prom_image}" != "${prom_image}" ]; then
            shell_warning_log "Prometheus container is using image ${cur_prom_image}, upgrading to ${prom_image} and recreating container"
            docker rm -f opsany-base-prometheus-server >/dev/null 2>&1
        fi
    fi
    if container_exists opsany-base-prometheus-server && \
       { ! docker inspect opsany-base-prometheus-server --format '{{range .Mounts}}{{.Destination}} {{end}}' | grep -q 'prometheus-config/snmp_targets' || \
         ! docker inspect opsany-base-prometheus-server --format '{{range .Mounts}}{{.Destination}} {{end}}' | grep -q 'prometheus-config/scrape_jobs'; }; then
        shell_warning_log "Prometheus container is missing snmp_targets / scrape_jobs mounts (upgraded from an old version), recreating container"
        docker rm -f opsany-base-prometheus-server >/dev/null 2>&1
    fi

    if container_exists opsany-base-prometheus-server; then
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

    # Prometheus Node Exporter Release Date: 2021-12-01 https://hub.docker.com/u/prom
    #shell_log "======Start Prometheus Node_Exporter======"
    #docker run -d --restart=always --name opsany-prometheus-node_exporter \
    #-p 9100:9100 \
    #-v /etc/localtime:/etc/localtime:ro \
    #${PAAS_DOCKER_REG}/node-exporter:v1.3.1
}

alertmanager_install(){
    # Determine if there is a configuration file
    if [ ! -d "${INSTALL_PATH}/prometheus-volume/alertmanager/" ]; then
    mkdir -p "${INSTALL_PATH}/prometheus-volume/alertmanager/"
        echo "Directory created: ${INSTALL_PATH}/prometheus-volume/alertmanager/"
    else
        echo "Directory already exists: ${INSTALL_PATH}/prometheus-volume/alertmanager/"
    fi
    if [ ! -d "${INSTALL_PATH}/prometheus-volume/template/" ]; then
    mkdir -p "${INSTALL_PATH}/prometheus-volume/template/"
        echo "Directory created: ${INSTALL_PATH}/prometheus-volume/template/"
    else
        echo "Directory already exists: ${INSTALL_PATH}/prometheus-volume/template/"
    fi
    if [ ! -f "${INSTALL_PATH}/prometheus-volume/conf/alertmanager.yml" ]; then
    /bin/cp  ./conf/prometheus/alertmanager.yml "${INSTALL_PATH}/prometheus-volume/conf/alertmanager.yml"
        echo "Configuration file created: ${INSTALL_PATH}/prometheus-volume/conf/alertmanager.yml"
    else
        echo "The configuration file already exists: ${INSTALL_PATH}/prometheus-volume/conf/alertmanager.yml"
    fi
    /bin/cp  ./conf/prometheus/prometheus.yml "${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml"    
    # Alertmanager Server Basic Auth
    CONSUL_TOKEN=`cat ${INSTALL_PATH}/conf/.consul_token`
    sed -i "s#PROM_CONSUL_SERVER#$PROXY_LOCAL_IP#g" ${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml
    sed -i "s#CONSUL_TOKEN#$CONSUL_TOKEN#g" ${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml
    sed -i "s#LOCAL_IP#$PROXY_LOCAL_IP#g" ${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml
    sed -i "s#PROM_SERVER_PASSWD#$PROM_SERVER_PASSWD#g" ${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml

    if ! prom_config_validate; then
        shell_error_log "Prometheus config validation failed; existing config kept, skipping Prometheus container restart"
        return 1
    fi

    # restart opsany-base-prometheus-server
    # The container may not exist yet (install order differs on first run); a failed restart must not abort the flow
    docker restart opsany-base-prometheus-server >/dev/null 2>&1

    # Alertmanager Release Date: 2024-03-21 https://hub.docker.com/r/prom/alertmanager
    shell_log "======Start Alertmanager Server======"
    if container_exists opsany-base-alertmanager-server; then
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

blackbox-exporter_install(){
    # Determine if there is a configuration file
    if [ ! -f "${INSTALL_PATH}/prometheus-volume/conf/blackbox.yml" ]; then
    /bin/cp  ./conf/prometheus/blackbox.yml "${INSTALL_PATH}/prometheus-volume/conf/blackbox.yml"
        echo "Configuration file created: ${INSTALL_PATH}/prometheus-volume/conf/blackbox.yml"
    else
        echo "The configuration file already exists: ${INSTALL_PATH}/prometheus-volume/conf/blackbox.yml"
    fi
    /bin/cp  ./conf/prometheus/prometheus.yml "${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml"     
    # Alertmanager Server Basic Auth
    CONSUL_TOKEN=`cat ${INSTALL_PATH}/conf/.consul_token`
    sed -i "s#PROM_CONSUL_SERVER#$PROXY_LOCAL_IP#g" ${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml
    sed -i "s#CONSUL_TOKEN#$CONSUL_TOKEN#g" ${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml
    sed -i "s#LOCAL_IP#$PROXY_LOCAL_IP#g" ${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml
    sed -i "s#PROM_SERVER_PASSWD#$PROM_SERVER_PASSWD#g" ${INSTALL_PATH}/prometheus-volume/conf/prometheus.yml

    if ! prom_config_validate; then
        shell_error_log "Prometheus config validation failed; existing config kept, skipping Prometheus container restart"
        return 1
    fi

    # restart opsany-base-prometheus-server
    docker restart opsany-base-prometheus-server >/dev/null 2>&1

    shell_log "======Start blackbox-exporter======"
    if container_exists opsany-base-blackbox-exporter; then
        shell_warning_log "opsany-base-blackbox-exporter already exists, restart to reload config"
        # Existing hosts upgraded from older installs may lack a restart policy.
        docker update --restart=always opsany-base-blackbox-exporter >/dev/null 2>&1
        docker restart opsany-base-blackbox-exporter >/dev/null 2>&1
    else
    docker run -itd \
    -p 9115:9115 \
    --restart=always \
    --name opsany-base-blackbox-exporter \
    -v ${INSTALL_PATH}/prometheus-volume/conf/blackbox.yml:/config/blackbox.yml \
    ${PAAS_DOCKER_REG}/blackbox-exporter:v0.25.0${CPU_ARCH} --config.file=/config/blackbox.yml
    fi
}

# SNMP Exporter：网络设备（交换机 / 路由器 / 防火墙）指标采集。
#
# 为什么单独一个 exporter：SNMP 是「一个 exporter 采多个设备」的模型
# （/snmp?target=<设备IP>&module=<厂商模块>&auth=<凭据档案>），与 node_exporter 的
# 一机一实例不同。设备清单走 Prometheus 的 file_sd（conf/snmp_targets/*.json），
# 由管控平台纳管网络设备时写入，因此新增设备不需要重启 Prometheus。
# 老环境只补 snmp_exporter 时，prometheus.yml 里通常还没有 job=snmp ——
# 光装 exporter 没人抓，等于白装。这里幂等注入并热加载。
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

    # 从随包模板里原样抠出 snmp job 块（到下一个 job 或顶层键为止），保证两边配置一致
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

    local tmp_conf="${prom_conf}.tmp.$$"
    awk -v bf="${block_file}" '
        { print }
        /^scrape_configs:/ && !done {
            while ((getline line < bf) > 0) print line
            close(bf)
            done = 1
        }
    ' "${prom_conf}" > "${tmp_conf}" && mv "${tmp_conf}" "${prom_conf}"
    rm -f "${block_file}"
    shell_log "Inserted job=snmp into prometheus.yml"

    if curl -s -m 5 -o /dev/null -X POST http://127.0.0.1:9090/-/reload; then
        shell_log "Prometheus reloaded the new config"
    else
        shell_warning_log "Reload failed (container started without --web.enable-lifecycle?), run docker restart opsany-base-prometheus-server to apply"
    fi
}

snmp_exporter_install(){
    shell_log "======Start snmp-exporter======"
    if [ ! -f "${INSTALL_PATH}/uploads/prometheus-config/snmp.yml" ]; then
        /bin/cp ./conf/prometheus/snmp.yml "${INSTALL_PATH}/uploads/prometheus-config/snmp.yml"
        echo "Configuration file created: ${INSTALL_PATH}/uploads/prometheus-config/snmp.yml"
    else
        echo "The configuration file already exists: ${INSTALL_PATH}/uploads/prometheus-config/snmp.yml"
    fi
    mkdir -p ${INSTALL_PATH}/uploads/prometheus-config/snmp_targets
    # 老版本升级包里可能还没有这个镜像：拉不到只告警，不中断整体安装
    if ! docker image inspect ${PAAS_DOCKER_REG}/snmp-exporter:v0.31.0${CPU_ARCH} >/dev/null 2>&1; then
        if ! docker pull ${PAAS_DOCKER_REG}/snmp-exporter:v0.31.0${CPU_ARCH} >/dev/null 2>&1; then
            shell_warning_log "snmp-exporter image unavailable: sync prom/snmp-exporter:v0.31.0 to ${PAAS_DOCKER_REG}/snmp-exporter:v0.31.0, otherwise network device monitoring has no data"
            return 0
        fi
    fi
    # 配置文件位置变更（prometheus-volume/conf → uploads/prometheus-config）时，
    # 老容器的挂载还指向旧文件：重建容器，否则 exporter 读到的是不存在的路径。
    if container_exists opsany-base-snmp-exporter && \
       ! docker inspect opsany-base-snmp-exporter --format '{{range .Mounts}}{{.Source}} {{end}}' | grep -q 'prometheus-config/snmp.yml'; then
        shell_warning_log "snmp-exporter container mounts the legacy path, recreating container"
        docker rm -f opsany-base-snmp-exporter >/dev/null 2>&1
    fi
    if container_exists opsany-base-snmp-exporter; then
        shell_warning_log "opsany-base-snmp-exporter already exists, restart to reload config"
        docker restart opsany-base-snmp-exporter >/dev/null 2>&1
    else
    docker run -d --restart=always --name opsany-base-snmp-exporter \
    -p 9116:9116 \
    -v ${INSTALL_PATH}/uploads/prometheus-config/snmp.yml:/etc/snmp_exporter/snmp.yml \
    -v /etc/localtime:/etc/localtime:ro \
    ${PAAS_DOCKER_REG}/snmp-exporter:v0.31.0${CPU_ARCH}
    fi
    shell_log "snmp-exporter: http://${PROXY_LOCAL_IP}:9116  (scraped by Prometheus as job=snmp)"
    prom_snmp_job_ensure
}

prometheus_uninstall(){
    docker stop opsany-base-prometheus-server
    docker rm opsany-base-prometheus-server
    docker stop opsany-base-consul
    docker rm opsany-base-consul
    docker stop opsany-base-alertmanager-server
    docker rm opsany-base-alertmanager-server
    docker stop opsany-base-blackbox-exporter
    docker rm opsany-base-blackbox-exporter
    docker stop opsany-base-snmp-exporter
    docker rm opsany-base-snmp-exporter
    rm -rf ${INSTALL_PATH}/prometheus-volume/*
    rm -rf ${INSTALL_PATH}/consul-volume/*
}

prom_register_opsany(){
    shell_log "Start: Register Prometheus to OpsAny(control)"
    if [ -z "${DOMAIN_NAME}" ] || [ -z "${LOCAL_IP}" ]; then
        shell_warning_log "DOMAIN_NAME / LOCAL_IP not configured, skipping OpsAny registration"
        return 1
    fi
    if ! container_exists opsany-paas-websocket; then
        shell_warning_log "opsany-paas-websocket is not running, skipping OpsAny registration (run ./${SHELL_NAME} register after it starts)"
        return 1
    fi
    # CE 镜像里是 init-ce-prometheus.py，EE 镜像里是 init-ee-prometheus.py，按实际存在取
    local script="/opt/opsany/saas/init-ce-prometheus.py"
    if ! docker exec opsany-paas-websocket test -f "${script}" >/dev/null 2>&1; then
        script="/opt/opsany/saas/init-ee-prometheus.py"
    fi
    local out rc attempt
    # 口令里可能带 $ / 空格 / !：值统一用单引号包住，避免被内层 sh 再解析一次
    # 全新安装时 control 可能刚起来还没就绪，失败重试一次再放弃
    for attempt in 1 2; do
        out=$(docker exec opsany-paas-websocket /bin/sh -c "python3 ${script} --domain '${DOMAIN_NAME}' --local_ip '${LOCAL_IP}' --username 'admin' --password '${ADMIN_PASSWORD}' --prom_username 'admin' --prom_password '${PROM_SERVER_PASSWD}' --consul_token '${CONSUL_TOKEN}' --alertmanager_username 'admin' --alertmanager_password '${PROM_SERVER_PASSWD}'" 2>&1)
        rc=$?
        echo "${out}" >> ${SHELL_LOG}
        if [ ${rc} -eq 0 ] && echo "${out}" | grep -q "\[SUCCESS\]"; then
            shell_log "OpsAny registration succeeded: http://${LOCAL_IP}:9090 (name \"Built-in Prometheus\", bound to default controller)"
            return 0
        fi
        [ ${attempt} -eq 1 ] && shell_warning_log "OpsAny registration attempt 1 failed, retrying in 10 seconds (control may not be ready yet)" && sleep 10
    done
    shell_warning_log "OpsAny registration failed (Prometheus itself is unaffected; rerun ./${SHELL_NAME} register after fixing)"
    echo "${out}" | sed 's/^/    /'
    return 1
}

# 注册到 OpsAnt 自身（系统设置 - Prometheus 接入 / opsant_prom_config）。
# 统一走 lib/prom-register.sh：写入字段（含 Alertmanager 认证）、导入内置告警规则，
# 与 opsany-ce-update.sh / saas-ce-install.sh 共用同一实现（幂等）。
# 返回码：0 成功；10 旧版本 Proxy（需先升级 proxy）；11 Proxy 未运行/未部署；
#         12 OpsAnt 未启用；13 写入失败；14 Prometheus 尚未运行。
prom_register_opsant(){
    shell_log "Start: Register Prometheus to OpsAnt"
    prom_opsant_register
    local rc=$?
    [ ${rc} -eq 0 ] && return 0
    return 1
}

prom_register(){
    load_passwords
    shell_log "======Register Prometheus (OpsAny + OpsAnt)======"
    shell_log "  Prometheus : http://${LOCAL_IP}:9090  (user: admin)"
    shell_log "  Alertmanager: http://${LOCAL_IP}:9093  Consul: http://${LOCAL_IP}:8500"
    local rc_opsany=0 rc_opsant=0
    prom_register_opsany || rc_opsany=$?
    prom_opsant_register || rc_opsant=$?
    if [ ${rc_opsany} -eq 0 ] && [ ${rc_opsant} -eq 0 ]; then
        shell_log "======Register Result: OpsAny + OpsAnt both registered======"
        return 0
    fi
    local opsany_msg="OK" opsant_msg="OK"
    [ ${rc_opsany} -ne 0 ] && opsany_msg="NOT COMPLETED (rerun ./${SHELL_NAME} register later)"
    case "${rc_opsant}" in
        0) opsant_msg="OK" ;;
        10) opsant_msg="NOT COMPLETED (legacy Proxy opsany-paas-proxy detected: run ./opsany-ce-update.sh proxy <version> first, then ./${SHELL_NAME} register)" ;;
        11) opsant_msg="SKIPPED (opsany-proxy-opsant not running or not deployed)" ;;
        12) opsant_msg="SKIPPED (OpsAnt not enabled)" ;;
        14) opsant_msg="NOT COMPLETED (Prometheus not running yet; run ./${SHELL_NAME} register after it starts)" ;;
        *) opsant_msg="FAILED (rerun ./${SHELL_NAME} register later)" ;;
    esac
    shell_warning_log "======Register Result: OpsAny=${opsany_msg} OpsAnt=${opsant_msg}======"
    return 0
}


# Main
main(){
    case "$1" in
	all)
            #install_check
            install_init
            consul_install
            prometheus_install || return 1
            alertmanager_install
            blackbox-exporter_install
            snmp_exporter_install
            prom_register
		;;
    register)
            # 只做注册：容器已就绪（手工安装 / 升级后补登记 / 之前注册失败）时用这个
            prom_register
        ;;
    alertmanager)
            alertmanager_install
        ;;
    blackbox-exporter)
            blackbox-exporter_install
        ;;
    snmp-exporter)
            load_passwords
            snmp_exporter_install
        ;;
    uninstall)
            prometheus_uninstall
        ;;
	help|*)
		echo $"Usage: $0 {all|register|alertmanager|blackbox-exporter|snmp-exporter|uninstall|help}"
		echo $"  all      : install Prometheus/Alertmanager/Consul/Blackbox/Snmp and register to OpsAny + OpsAnt"
		echo $"  snmp-exporter : install only network device SNMP collection (snmp_exporter + snmp.yml + file_sd dirs)"
		echo $"  register : do not touch containers, only register the existing Prometheus to OpsAny and OpsAnt"
	    ;;
    esac
}

main $1
