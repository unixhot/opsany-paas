#!/bin/bash
#******************************************
# Author:       Jason Zhao
# Email:        zhaoshundong@opsany.com
# Organization: OpsAny https://www.opsany.com/
# Description:  OpsAny Community Edition Update Script For kubernetes
#******************************************

# Data/Time Variables
CTIME=$(date "+%Y-%m-%d-%H-%M")

# Shell Envionment Variables
CDIR=$(pwd)
SHELL_NAME="opsany-ce-k8s-update.sh"
SHELL_LOG="${CDIR}/${SHELL_NAME}.log"
ADMIN_PASSWORD=""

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

# Install Inspection
if [ ! -f ./install-k8s.config ];then
      shell_error_log "Please Change Directory to ${INSTALL_PATH}/install"
      exit
else
    grep '^[A-Z]' install-k8s.config > install.env
    source ./install.env && rm -f install.env
    if [ -z "$ADMIN_PASSWORD" ];then
        source ${INSTALL_PATH}/conf/.passwd_env
    fi
    if [ -z "$ADMIN_PASSWORD" ];then
        export ADMIN_PASSWORD="admin"
    fi
fi

# Qdrant / ClickHouse / OTel Collector / blackbox-exporter 独立 chart 公共函数
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "${SCRIPT_DIR}/k8s-chart-lib.sh"

# update saas version $1 rbac $2 统一权限 $3 ${RBAC_SECRET_KEY}
update_saas_version(){
      python3 ../saas/register_online_saas.py --paas_domain https://${DOMAIN_NAME} --username admin --password ${ADMIN_PASSWORD} --saas_app_code $1 --saas_app_name $2 --saas_app_version ${UPDATE_VERSION} --saas_app_secret_key $3 --is_update true
}

# PaaS Service Update
paas_update(){
    #paas
    shell_log "======Update paas Service======"
    # PaaS Config
    UPDATE_VERSION=$1
    /bin/cp conf/opsany-paas/paas/paas.ini ${INSTALL_PATH}/conf/opsany-paas/paas/paas.ini
    /bin/cp conf/opsany-paas/paas/settings_production.py.paas ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas
    sed -i "s/PAAS_LOGIN_IP/${PAAS_LOGIN_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas
    sed -i "s/PAAS_APPENGINE_IP/${PAAS_APPENGINE_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas
    sed -i "s/LOCAL_IP/${LOCAL_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas
    sed -i "s/MYSQL_OPSANY_PASSWORD/${MYSQL_OPSANY_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas
    # 模板覆盖后幂等恢复/轮换默认密钥，须在 cp 到 helm 目录之前
    bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/security-rotate-default-secrets.sh" --quiet
    /bin/cp ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas ${INSTALL_PATH}/kubernetes/helm/opsany-paas/opsany-paas-paas/
    /bin/cp ${INSTALL_PATH}/conf/opsany-paas/paas/paas.ini ${INSTALL_PATH}/kubernetes/helm/opsany-paas/opsany-paas-paas/
    /bin/cp -r ../kubernetes/helm/opsany-paas/opsany-paas-paas/* ${INSTALL_PATH}/kubernetes/helm/opsany-paas/opsany-paas-paas/
    helm upgrade opsany-paas-paas ${INSTALL_PATH}/kubernetes/helm/opsany-paas/opsany-paas-paas/ -n opsany
}

# 登录页 logo：页面只引用 uploads 里的这一张，重建镜像不会动它，必须在升级时同步。
# 种子已换成不带文字的 OpsAny 字标，这里只在「目标缺失」或「仍是历史默认图」时覆盖；
# 管理员在「统一权限 → 登录设置」上传过的自定义 logo 保持不动。
# 历史默认图 = 350x50、图里带 Make Ops Perfect 标语，md5 见下。
sync_login_logo(){
    local target="$1"
    local seed="./uploads/login/img/bk_login.png"
    local md5_legacy="32ab93bbc1bf885f80f9d53de7a149e8"
    [ -f "${seed}" ] || return 0
    local md5_seed md5_cur
    md5_seed=$(md5sum "${seed}" | awk '{print $1}')
    if [ -f "${target}" ]; then
        md5_cur=$(md5sum "${target}" | awk '{print $1}')
        [ "${md5_cur}" = "${md5_seed}" ] && return 0
        if [ "${md5_cur}" != "${md5_legacy}" ]; then
            shell_log "Login logo is customized by admin, skip syncing seed"
            return 0
        fi
    fi
    /bin/mkdir -p "${target%/*}"
    /bin/cp -f "${seed}" "${target}"
    shell_log "Login logo updated to the text-free OpsAny wordmark"
}

login_update(){
 #login
    shell_log "Start login Service"
    sync_login_logo "/data/k8s-nfs/opsany-uploads/login/img/bk_login.png"
    #Login Config
    UPDATE_VERSION=$1
    RBAC_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.rbac_secret_key)
    /bin/cp conf/opsany-paas/login/login.ini ${INSTALL_PATH}/conf/opsany-paas/login/login.ini
    /bin/cp conf/opsany-paas/login/settings_production.py.login ${INSTALL_PATH}/conf/opsany-paas/login/settings_production.py.login
    sed -i "s/RBAC_SECRET_KEY/${RBAC_SECRET_KEY}/g" ${INSTALL_PATH}/conf/opsany-paas/login/settings_production.py.login
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-paas/login/settings_production.py.login
    sed -i "s/LOCAL_IP/${LOCAL_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/login/settings_production.py.login
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/login/settings_production.py.login
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-paas/login/settings_production.py.login
    sed -i "s/MYSQL_OPSANY_PASSWORD/${MYSQL_OPSANY_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-paas/login/settings_production.py.login
    # 模板覆盖后幂等恢复/轮换默认密钥，须在 cp 到 helm 目录之前
    bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/security-rotate-default-secrets.sh" --quiet
    /bin/cp ${INSTALL_PATH}/conf/opsany-paas/login/settings_production.py.login ${INSTALL_PATH}/kubernetes/helm/opsany-paas/opsany-paas-login/
    /bin/cp ${INSTALL_PATH}/conf/opsany-paas/login/login.ini ${INSTALL_PATH}/kubernetes/helm/opsany-paas/opsany-paas-login/
    /bin/cp -r ../kubernetes/helm/opsany-paas/opsany-paas-login/* ${INSTALL_PATH}/kubernetes/helm/opsany-paas/opsany-paas-login/
    helm upgrade opsany-paas-login ${INSTALL_PATH}/kubernetes/helm/opsany-paas/opsany-paas-login/ -n opsany
}

esb_update(){
#esb
    shell_log "Start esb Service"

# ESB Components Update
    shell_log "======ESB Update======"
    /bin/cp -r ../paas-ce/paas/esb/components/generic/apis/* ${INSTALL_PATH}/esb/apis/
    # 标准 K8s 安装：组件目录 PVC 由该 NFS 目录提供；现场若 PVC 为独立存储，下面会再同步进 Pod 挂载目录
    if [ -d /data/k8s-nfs/opsany-esb-code ]; then
        /bin/cp -rf ${INSTALL_PATH}/esb/apis/* /data/k8s-nfs/opsany-esb-code/
    fi

    # 组件 / 通道 / API 文档落库（仅升级路径）：
    #   存量环境用管理命令增量同步——按 path 幂等 upsert，不 DROP 表，
    #   保留运行期新增或调整过的通道（界面新增、手工改 timeout 等）。
    #   全新安装不走这里：paas-install.sh 仍一次性灌 esb_channel.sql（459 条，秒级），
    #   换成命令要逐个 import 445 个组件模块再逐条写库，首装会明显变慢。
    # 回滚：换回 install/init/esb-init/ 下的 4 条 mysql 导入（文件保留一个版本）。
    ESB_POD=$(kubectl get pod -n opsany 2>/dev/null | grep opsany-paas-esb | grep Running | awk '{print $1}' | head -1)
    if [ -n "${ESB_POD}" ]; then
        # 组件目录是 PVC 挂载时（现场常见），宿主机 /data/k8s-nfs/opsany-esb-code 不一定是该 PVC 的后端，
        # 因此直接同步到 Pod 内挂载目录；tar 管道失败再退回 kubectl cp
        if tar cf - -C ${INSTALL_PATH}/esb/apis . 2>/dev/null | kubectl -n opsany exec -i ${ESB_POD} -- tar xf - -C /opt/opsany/paas/esb/components/generic/apis/ >/dev/null 2>&1; then
            shell_log "ESB 组件已同步到 Pod 组件目录（PVC 挂载）"
        elif kubectl -n opsany cp ${INSTALL_PATH}/esb/apis/. ${ESB_POD}:/opt/opsany/paas/esb/components/generic/apis/ >/dev/null 2>&1; then
            shell_log "ESB 组件已通过 kubectl cp 同步到 Pod 组件目录"
        else
            shell_warning_log "同步 ESB 组件到 Pod 组件目录失败，请检查 Pod 挂载卷权限或容器内 tar"
        fi
        if kubectl -n opsany exec ${ESB_POD} -- /bin/sh -c \
            "cd /opt/opsany/paas/esb && BK_ENV=production python manage.py sync_system_and_channel_data && BK_ENV=production python manage.py sync_api_docs && BK_ENV=production python manage.py prune_esb_systems" >> ${SHELL_LOG} 2>&1; then
            shell_log "ESB 组件/通道/API 文档同步完成"
        else
            shell_warning_log "ESB 组件/通道/API 文档同步失败（不影响升级），可手工在 esb Pod 内重试 sync_system_and_channel_data / sync_api_docs"
            tail -20 ${SHELL_LOG}
        fi
    else
        shell_warning_log "未找到 esb Pod，跳过组件/通道/文档同步"
    fi

    # ESB Config
    UPDATE_VERSION=$1
    /bin/cp conf/opsany-paas/esb/esb.ini ${INSTALL_PATH}/conf/opsany-paas/esb/esb.ini
    /bin/cp conf/opsany-paas/esb/settings_production.py.esb ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb
    sed -i "s/LOCAL_IP/opsany-paas-openresty/g" ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb
    sed -i "s/PAAS_LOGIN_IP/${PAAS_LOGIN_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb
    sed -i "s/PAAS_PAAS_IP/${PAAS_PAAS_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb
    sed -i "s/REDIS_SERVER_IP/${REDIS_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb
    sed -i "s/REDIS_SERVER_PASSWORD/${REDIS_SERVER_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb
    sed -i "s/MYSQL_OPSANY_PASSWORD/${MYSQL_OPSANY_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb
    # 模板覆盖后幂等恢复/轮换默认密钥，须在 cp 到 helm 目录之前
    bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/security-rotate-default-secrets.sh" --quiet
    /bin/cp ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb ${INSTALL_PATH}/kubernetes/helm/opsany-paas/opsany-paas-esb/
    /bin/cp ${INSTALL_PATH}/conf/opsany-paas/esb/esb.ini ${INSTALL_PATH}/kubernetes/helm/opsany-paas/opsany-paas-esb/
    /bin/cp -r ../kubernetes/helm/opsany-paas/opsany-paas-esb/* ${INSTALL_PATH}/kubernetes/helm/opsany-paas/opsany-paas-esb/
    sed -i "s/^.*appVersion:.*$/appVersion: \"${UPDATE_VERSION}\"/g" ${INSTALL_PATH}/kubernetes/helm/opsany-paas/opsany-paas-esb/Chart.yaml
    helm upgrade opsany-paas-esb ${INSTALL_PATH}/kubernetes/helm/opsany-paas/opsany-paas-esb/ -n opsany
    if [ -n "${ESB_POD}" ]; then
        kubectl delete pod ${ESB_POD} -n opsany
    fi
    sleep 10
}  

appengine_update(){
 #appengine
    shell_log "Start appengine Service"
    # App Engine Config
    UPDATE_VERSION=$1
    /bin/cp conf/opsany-paas/appengine/appengine.ini ${INSTALL_PATH}/conf/opsany-paas/appengine/appengine.ini
    /bin/cp conf/opsany-paas/appengine/settings_production.py.appengine ${INSTALL_PATH}/conf/opsany-paas/appengine/settings_production.py.appengine
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/appengine/settings_production.py.appengine
    sed -i "s/MYSQL_OPSANY_PASSWORD/${MYSQL_OPSANY_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-paas/appengine/settings_production.py.appengine
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-paas/appengine/settings_production.py.appengine
    # 模板覆盖后幂等恢复 ENGINE_API_TOKEN，须在 cp 到 helm 目录之前
    bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/security-rotate-default-secrets.sh" --quiet
    /bin/cp ${INSTALL_PATH}/conf/opsany-paas/appengine/settings_production.py.appengine ${INSTALL_PATH}/kubernetes/helm/opsany-paas/opsany-paas-appengine/
    /bin/cp ${INSTALL_PATH}/conf/opsany-paas/appengine/appengine.ini ${INSTALL_PATH}/kubernetes/helm/opsany-paas/opsany-paas-appengine/
    /bin/cp -r ../kubernetes/helm/opsany-paas/opsany-paas-appengine/* ${INSTALL_PATH}/kubernetes/helm/opsany-paas/opsany-paas-appengine/
    helm upgrade opsany-paas-appengine ${INSTALL_PATH}/kubernetes/helm/opsany-paas/opsany-paas-appengine/ -n opsany
}  

# Update Proxy
proxy_update(){
    shell_log "======Update Proxy======"
    UPDATE_VERSION=$1
    # Proxy config
    MYSQL_SERVER_IP=$(kubectl get svc | grep opsany-base-mysql | awk -F ' ' '{print $3}' | grep '^[1-10]')
    CONTROL_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.control_secret_key)
    /bin/cp conf/proxy/proxy.ini ${INSTALL_PATH}/conf/proxy/proxy.ini
    /bin/cp conf/proxy/saltapi.ini ${INSTALL_PATH}/conf/proxy/saltapi.ini
    /bin/cp conf/proxy/saltmaster.ini ${INSTALL_PATH}/conf/proxy/saltmaster.ini
    /bin/cp conf/proxy/settings_production.py.proxy ${INSTALL_PATH}/conf/proxy/
    sed -i "s/REDIS_SERVER_IP/${REDIS_SERVER_IP}/g" ${INSTALL_PATH}/conf/proxy/settings_production.py.proxy
    sed -i "s/REDIS_SERVER_PASSWORD/${REDIS_SERVER_PASSWORD}/g" ${INSTALL_PATH}/conf/proxy/settings_production.py.proxy
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/proxy/settings_production.py.proxy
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
    chmod +x ${INSTALL_PATH}/conf/proxy/invscript_proxy.py

    # Starter container
    docker stop opsany-paas-proxy && docker rm opsany-paas-proxy 
    docker pull ${PAAS_DOCKER_REG}/opsany-paas-proxy:${UPDATE_VERSION}
    mkdir -p ${INSTALL_PATH}/logs/proxy
    docker run --restart=always --name opsany-paas-proxy -d \
        -p 4505:4505 -p 4506:4506 -p 8010:8010 \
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
        -v ${INSTALL_PATH}/conf/proxy/proxy.ini:/etc/supervisord.d/proxy.ini \
        -v ${INSTALL_PATH}/conf/proxy/saltapi.ini:/etc/supervisord.d/saltapi.ini \
        -v ${INSTALL_PATH}/conf/proxy/saltmaster.ini:/etc/supervisord.d/saltmaster.ini \
        -v ${INSTALL_PATH}/prometheus-volume/conf/alertmanager.yml:/opt/opsany/alertmanager.yml \
        -v /etc/localtime:/etc/localtime:ro \
        ${PAAS_DOCKER_REG}/opsany-paas-proxy:${UPDATE_VERSION}

    # OpsAny Database Init
    docker exec -e OPS_ANY_ENV=production \
        opsany-paas-proxy /bin/sh -c "/usr/local/bin/python3 /opt/opsany-proxy/manage.py migrate" >> ${SHELL_LOG} 2>&1
}

websocket_update(){
# Websocket
    UPDATE_VERSION=$1
    BASTION_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.bastion_secret_key)
    /bin/cp conf/opsany-paas/websocket/websocket.ini ${INSTALL_PATH}/conf/opsany-paas/websocket/websocket.ini
    /bin/cp conf/opsany-paas/websocket/settings_production.py.websocket ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket
    /bin/cp conf/opsany-paas/websocket/settings_production.py.websocket.init ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket.init
    sed -i "s/BASTION_SECRET_KEY/${BASTION_SECRET_KEY}/g" ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket.init
    sed -i "s/WEBSOCKET_GUACD_HOST/${WEBSOCKET_GUACD_HOST:-opsany-paas-guacd}/g" ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket
    sed -i "s/REDIS_SERVER_IP/${REDIS_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket
    sed -i "s/REDIS_SERVER_USER/${REDIS_SERVER_USER}/g" ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket
    sed -i "s/REDIS_SERVER_PORT/${REDIS_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket
    sed -i "s/REDIS_SERVER_PASSWORD/${REDIS_SERVER_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket
    sed -i "s/MYSQL_OPSANY_PASSWORD/${MYSQL_OPSANY_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket
    sed -i "s/PAAS_PAAS_IP/opsany-paas-openresty/g" ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket.init
    /bin/cp ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket ${INSTALL_PATH}/kubernetes/helm/opsany-paas/opsany-paas-websocket/
    /bin/cp ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket.init ${INSTALL_PATH}/kubernetes/helm/opsany-paas/opsany-paas-websocket/
    /bin/cp ${INSTALL_PATH}/conf/opsany-paas/websocket/websocket.ini ${INSTALL_PATH}/kubernetes/helm/opsany-paas/opsany-paas-websocket/
    /bin/cp -r ../kubernetes/helm/opsany-paas/opsany-paas-websocket/* ${INSTALL_PATH}/kubernetes/helm/opsany-paas/opsany-paas-websocket/
    helm upgrade opsany-paas-websocket ${INSTALL_PATH}/kubernetes/helm/opsany-paas/opsany-paas-websocket/ -n opsany
}

# 平台间告警导出鉴权 token：监控/APM 校验 X-OpsAny-Token，稳定性平台带同一个值来拉。
# k8s 路径没有 docker -e，只能把值落到配置模板里（模板里是 ALERT_SYNC_TOKEN_PLACEHOLDER）。
# 首次生成后持久化到 conf/.passwd_env，之后复用（不要每次重装都换，否则对端失效）。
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

saas_rbac_update(){
    shell_log "======Update RBAC Begin======"
    # Modify configuration
    RBAC_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.rbac_secret_key)
    /bin/cp conf/opsany-saas/rbac/* ${INSTALL_PATH}/conf/opsany-saas/rbac/
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-init.py
    sed -i "s|http://LOCAL_IP:8002|http://${PAAS_ESB_IP:-opsany-paas-esb}:8002|g" ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-init.py
    sed -i "s|http://LOCAL_IP:8003|http://${PAAS_LOGIN_IP:-opsany-paas-login}:8003|g" ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-init.py
    sed -i "s/RBAC_SECRET_KEY/${RBAC_SECRET_KEY}/g" ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-init.py
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-prod.py
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-prod.py
    sed -i "s/MYSQL_OPSANY_RBAC_PASSWORD/${MYSQL_OPSANY_RBAC_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-prod.py
    sed -i "s/REDIS_SERVER_IP/${REDIS_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-prod.py
    sed -i "s/REDIS_SERVER_PORT/${REDIS_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-prod.py
    sed -i "s/REDIS_SERVER_USER/${REDIS_SERVER_USER}/g" ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-prod.py
    sed -i "s/REDIS_SERVER_PASSWORD/${REDIS_SERVER_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-prod.py
    /bin/cp ${INSTALL_PATH}/conf/opsany-saas/rbac/*  ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-rbac/
    /bin/cp -r ../kubernetes/helm/opsany-saas/opsany-saas-rbac/* ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-rbac/
    helm upgrade opsany-saas-rbac ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-rbac/ -n opsany 
    #helm upgrade opsany-saas-rbac ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-rbac/ -n opsany --set annotations."opsany.com/change-cause"="$(date +%Y-%m-%dT%H:%M:%S)"
    
    # Django migrate
    sleep 10
    update_saas_version rbac 统一权限 ${RBAC_SECRET_KEY}
    helm list -n opsany | grep opsany-saas-rbac
    kubectl get pod -n opsany | grep opsany-saas-rbac
    shell_log "======RBAC Update END======"

}

saas_workbench_update(){
    shell_log "======Update workbench Begin======"
    # Modify configuration
    UPDATE_VERSION=$1
    WORKBENCH_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.workbench_secret_key)
    /bin/cp conf/opsany-saas/workbench/* ${INSTALL_PATH}/conf/opsany-saas/workbench/
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-init.py
    sed -i "s|http://LOCAL_IP:8002|http://${PAAS_ESB_IP:-opsany-paas-esb}:8002|g" ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-init.py
    sed -i "s|http://LOCAL_IP:8003|http://${PAAS_LOGIN_IP:-opsany-paas-login}:8003|g" ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-init.py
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
    /bin/cp ${INSTALL_PATH}/conf/opsany-saas/workbench/*  ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-workbench/
    /bin/cp -r ../kubernetes/helm/opsany-saas/opsany-saas-workbench/* ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-workbench/
    helm upgrade opsany-saas-workbench ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-workbench/ -n opsany 
    #--set annotations."opsany.com/change-cause"="$(date +%Y-%m-%dT%H:%M:%S)"
    
    # Django migrate
    sleep 10
    helm list -n opsany | grep opsany-saas-workbench
    kubectl get pod -n opsany | grep opsany-saas-workbench
    update_saas_version workbench 工作台 ${WORKBENCH_SECRET_KEY}
    shell_log "======Workbench Update END======"
}

saas_cmdb_update(){
    shell_log "======Update cmdb Begin======"
    # Modify configuration
    UPDATE_VERSION=$1
    CMDB_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.cmdb_secret_key)
    /bin/cp conf/opsany-saas/cmdb/* ${INSTALL_PATH}/conf/opsany-saas/cmdb/
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-init.py
    sed -i "s|http://LOCAL_IP:8002|http://${PAAS_ESB_IP:-opsany-paas-esb}:8002|g" ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-init.py
    sed -i "s|http://LOCAL_IP:8003|http://${PAAS_LOGIN_IP:-opsany-paas-login}:8003|g" ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-init.py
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
    /bin/cp ${INSTALL_PATH}/conf/opsany-saas/cmdb/*  ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-cmdb/
    /bin/cp -r ../kubernetes/helm/opsany-saas/opsany-saas-cmdb/* ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-cmdb/
    helm upgrade opsany-saas-cmdb ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-cmdb/ -n opsany 
    #--set annotations."opsany.com/change-cause"="$(date +%Y-%m-%dT%H:%M:%S)"
    
    # Django migrate
    sleep 10
    helm list -n opsany | grep opsany-saas-cmdb
    kubectl get pod -n opsany | grep opsany-saas-cmdb
    update_saas_version cmdb 资源平台 ${CMDB_SECRET_KEY}
    shell_log "======CMDB Update END======"    
}

saas_control_update(){
    shell_log "======Update control======"
    # Modify configuration
    UPDATE_VERSION=$1
    CONTROL_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.control_secret_key)
    /bin/cp conf/opsany-saas/control/* ${INSTALL_PATH}/conf/opsany-saas/control/
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/control/control-init.py
    sed -i "s|http://LOCAL_IP:8002|http://${PAAS_ESB_IP:-opsany-paas-esb}:8002|g" ${INSTALL_PATH}/conf/opsany-saas/control/control-init.py
    sed -i "s|http://LOCAL_IP:8003|http://${PAAS_LOGIN_IP:-opsany-paas-login}:8003|g" ${INSTALL_PATH}/conf/opsany-saas/control/control-init.py
    sed -i "s/CONTROL_SECRET_KEY/${CONTROL_SECRET_KEY}/g" ${INSTALL_PATH}/conf/opsany-saas/control/control-init.py
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/control/control-prod.py
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/control/control-prod.py
    sed -i "s/MYSQL_OPSANY_CONTROL_PASSWORD/${MYSQL_OPSANY_CONTROL_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/control/control-prod.py
    sed -i "s/REDIS_SERVER_IP/${REDIS_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/control/control-prod.py
    sed -i "s/REDIS_SERVER_PORT/${REDIS_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/control/control-prod.py
    sed -i "s/REDIS_SERVER_USER/${REDIS_SERVER_USER}/g" ${INSTALL_PATH}/conf/opsany-saas/control/control-prod.py
    sed -i "s/REDIS_SERVER_PASSWORD/${REDIS_SERVER_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/control/control-prod.py
    /bin/cp ${INSTALL_PATH}/conf/opsany-saas/control/*  ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-control/
    /bin/cp -r ../kubernetes/helm/opsany-saas/opsany-saas-control/* ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-control/
    helm upgrade opsany-saas-control ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-control/ -n opsany
    
    # Django migrate
    sleep 10
    helm list -n opsany | grep opsany-saas-control
    kubectl get pod -n opsany | grep opsany-saas-control
    update_saas_version control 管控平台 ${CONTROL_SECRET_KEY}
    shell_log "======Control Update END======"       
}

saas_job_update(){
    shell_log "======Update job======"
    # Modify configuration
    UPDATE_VERSION=$1
    JOB_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.job_secret_key)
    /bin/cp conf/opsany-saas/job/* ${INSTALL_PATH}/conf/opsany-saas/job/
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/job/job-init.py
    sed -i "s|http://LOCAL_IP:8002|http://${PAAS_ESB_IP:-opsany-paas-esb}:8002|g" ${INSTALL_PATH}/conf/opsany-saas/job/job-init.py
    sed -i "s|http://LOCAL_IP:8003|http://${PAAS_LOGIN_IP:-opsany-paas-login}:8003|g" ${INSTALL_PATH}/conf/opsany-saas/job/job-init.py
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
    /bin/cp ${INSTALL_PATH}/conf/opsany-saas/job/*  ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-job/
    /bin/cp -r ../kubernetes/helm/opsany-saas/opsany-saas-job/* ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-job/
    helm upgrade opsany-saas-job ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-job/ -n opsany
    
    # Django migrate
    sleep 10
    helm list -n opsany | grep opsany-saas-job
    kubectl get pod -n opsany | grep opsany-saas-job
    update_saas_version job 作业平台 ${JOB_SECRET_KEY}
    shell_log "======Job Update END======"       
}

saas_monitor_update(){
    shell_log "======Update monitor======"

    # Modify configuration
    UPDATE_VERSION=$1
    MONITOR_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.monitor_secret_key)
    /bin/cp conf/opsany-saas/monitor/* ${INSTALL_PATH}/conf/opsany-saas/monitor/
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-init.py
    sed -i "s|http://LOCAL_IP:8002|http://${PAAS_ESB_IP:-opsany-paas-esb}:8002|g" ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-init.py
    sed -i "s|http://LOCAL_IP:8003|http://${PAAS_LOGIN_IP:-opsany-paas-login}:8003|g" ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-init.py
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
    ensure_alert_sync_token
    sed -i "s|ALERT_SYNC_TOKEN_PLACEHOLDER|${OPSANY_ALERT_SYNC_TOKEN}|g" ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-prod.py
    /bin/cp ${INSTALL_PATH}/conf/opsany-saas/monitor/*  ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-monitor/
    /bin/cp -r ../kubernetes/helm/opsany-saas/opsany-saas-monitor/* ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-monitor/
    helm upgrade opsany-saas-monitor ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-monitor/ -n opsany
    
   # Django migrate
    sleep 10
    helm list -n opsany | grep opsany-saas-monitor
    kubectl get pod -n opsany | grep opsany-saas-monitor
    update_saas_version monitor 基础监控 ${MONITOR_SECRET_KEY}
    shell_log "======Monitor Update END======"       
}

saas_cmp_update(){
    shell_log "======Update cmp======"
    #CMP Configure
    UPDATE_VERSION=$1
    CMP_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.cmp_secret_key)
    /bin/cp conf/opsany-saas/cmp/* ${INSTALL_PATH}/conf/opsany-saas/cmp/
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-init.py
    sed -i "s|http://LOCAL_IP:8002|http://${PAAS_ESB_IP:-opsany-paas-esb}:8002|g" ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-init.py
    sed -i "s|http://LOCAL_IP:8003|http://${PAAS_LOGIN_IP:-opsany-paas-login}:8003|g" ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-init.py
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
    /bin/cp ${INSTALL_PATH}/conf/opsany-saas/cmp/*  ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-cmp/
    /bin/cp -r ../kubernetes/helm/opsany-saas/opsany-saas-cmp/* ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-cmp/
    helm upgrade opsany-saas-cmp ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-cmp/ -n opsany
    
    # Django migrate
    sleep 10
    helm list -n opsany | grep opsany-saas-cmp
    kubectl get pod -n opsany | grep opsany-saas-cmp
    update_saas_version cmp 云管平台 ${CMP_SECRET_KEY}
    shell_log "======CMP Update END======"       
}

saas_bastion_update(){
    shell_log "======Update bastion======"
    # Bastion Configure
    UPDATE_VERSION=$1
    BASTION_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.bastion_secret_key)
    /bin/cp conf/opsany-saas/bastion/* ${INSTALL_PATH}/conf/opsany-saas/bastion/
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-init.py
    sed -i "s|http://LOCAL_IP:8002|http://${PAAS_ESB_IP:-opsany-paas-esb}:8002|g" ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-init.py
    sed -i "s|http://LOCAL_IP:8003|http://${PAAS_LOGIN_IP:-opsany-paas-login}:8003|g" ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-init.py
    sed -i "s/BASTION_SECRET_KEY/${BASTION_SECRET_KEY}/g" ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-init.py
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-prod.py
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-prod.py
    sed -i "s/MYSQL_OPSANY_BASTION_PASSWORD/${MYSQL_OPSANY_BASTION_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-prod.py
    sed -i "s/REDIS_SERVER_IP/${REDIS_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-prod.py
    sed -i "s/REDIS_SERVER_PORT/${REDIS_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-prod.py
    sed -i "s/REDIS_SERVER_USER/${REDIS_SERVER_USER}/g" ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-prod.py
    sed -i "s/REDIS_SERVER_PASSWORD/${REDIS_SERVER_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-prod.py
    sed -i "s|BASTION_GUACD_HOST|${WEBSOCKET_GUACD_HOST:-opsany-paas-guacd}|g" ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-prod.py
    /bin/cp ${INSTALL_PATH}/conf/opsany-saas/bastion/*  ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-bastion/
    /bin/cp -r ../kubernetes/helm/opsany-saas/opsany-saas-bastion/* ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-bastion/
    helm upgrade opsany-saas-bastion ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-bastion/ -n opsany

    # Django migrate
    sleep 10
    helm list -n opsany | grep opsany-saas-bastion
    kubectl get pod -n opsany | grep opsany-saas-bastion
    update_saas_version bastion 堡垒机 ${BASTION_SECRET_KEY}
    shell_log "======Bastion Update END======"       
}

saas_devops_update(){
    shell_log "======Update devops======"
    # DevOps Configure
    UPDATE_VERSION=$1
    DEVOPS_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.devops_secret_key)
    /bin/cp conf/opsany-saas/devops/* ${INSTALL_PATH}/conf/opsany-saas/devops/
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/devops/devops-init.py
    sed -i "s|http://LOCAL_IP:8002|http://${PAAS_ESB_IP:-opsany-paas-esb}:8002|g" ${INSTALL_PATH}/conf/opsany-saas/devops/devops-init.py
    sed -i "s|http://LOCAL_IP:8003|http://${PAAS_LOGIN_IP:-opsany-paas-login}:8003|g" ${INSTALL_PATH}/conf/opsany-saas/devops/devops-init.py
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
    /bin/cp ${INSTALL_PATH}/conf/opsany-saas/devops/*  ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-devops/
    /bin/cp -r ../kubernetes/helm/opsany-saas/opsany-saas-devops/* ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-devops/
    helm upgrade opsany-saas-devops ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-devops/ -n opsany

    # Django migrate
    sleep 10
    helm list -n opsany | grep opsany-saas-devops
    kubectl get pod -n opsany | grep opsany-saas-devops
    update_saas_version devops 应用平台 ${DEVOPS_SECRET_KEY}
    shell_log "======Bastion Update END======"           
}

saas_pipeline_update(){
    shell_log "======Update pipeline======"
    # Modify configuration
    /bin/cp -r ./conf/opsany-saas/pipeline/* ${INSTALL_PATH}/conf/opsany-saas/pipeline/
    PIPELINE_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.pipeline_secret_key)
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-init.py
    sed -i "s|http://LOCAL_IP:8002|http://${PAAS_ESB_IP:-opsany-paas-esb}:8002|g" ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-init.py
    sed -i "s|http://LOCAL_IP:8003|http://${PAAS_LOGIN_IP:-opsany-paas-login}:8003|g" ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-init.py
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
    /bin/cp ${INSTALL_PATH}/conf/opsany-saas/pipeline/*  ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-pipeline/
    /bin/cp -r ../kubernetes/helm/opsany-saas/opsany-saas-pipeline/* ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-pipeline/
    helm upgrade opsany-saas-pipeline ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-pipeline/ -n opsany

    # Django migrate
    sleep 10
    helm list -n opsany | grep opsany-saas-pipeline
    kubectl get pod -n opsany | grep opsany-saas-pipeline
    update_saas_version pipeline 流水线 ${PIPELINE_SECRET_KEY}
    shell_log "======Bastion Update END======"           
}

saas_deploy_update(){
    shell_log "======Update deploy======"
    # Modify configuration
    /bin/cp -r ./conf/opsany-saas/deploy/* ${INSTALL_PATH}/conf/opsany-saas/deploy/
    DEPLOY_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.deploy_secret_key)
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-init.py
    sed -i "s|http://LOCAL_IP:8002|http://${PAAS_ESB_IP:-opsany-paas-esb}:8002|g" ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-init.py
    sed -i "s|http://LOCAL_IP:8003|http://${PAAS_LOGIN_IP:-opsany-paas-login}:8003|g" ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-init.py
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
    /bin/cp ${INSTALL_PATH}/conf/opsany-saas/deploy/*  ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-deploy/
    /bin/cp -r ../kubernetes/helm/opsany-saas/opsany-saas-deploy/* ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-deploy/
    helm upgrade opsany-saas-deploy ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-deploy/ -n opsany

    # Django migrate
    sleep 10
    helm list -n opsany | grep opsany-saas-deploy
    kubectl get pod -n opsany | grep opsany-saas-deploy
    update_saas_version deploy 持续部署 ${DEPLOY_SECRET_KEY}
    shell_log "======Bastion Update END======"               
}

saas_repo_update(){
    shell_log "======Update repo======"
    # Modify configuration
    /bin/cp -r ./conf/opsany-saas/repo/* ${INSTALL_PATH}/conf/opsany-saas/repo/
    REPO_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.repo_secret_key)
    # repo Configure
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/repo/repo-init.py
    sed -i "s|http://LOCAL_IP:8002|http://${PAAS_ESB_IP:-opsany-paas-esb}:8002|g" ${INSTALL_PATH}/conf/opsany-saas/repo/repo-init.py
    sed -i "s|http://LOCAL_IP:8003|http://${PAAS_LOGIN_IP:-opsany-paas-login}:8003|g" ${INSTALL_PATH}/conf/opsany-saas/repo/repo-init.py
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
    /bin/cp ${INSTALL_PATH}/conf/opsany-saas/repo/*  ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-repo/
    /bin/cp -r ../kubernetes/helm/opsany-saas/opsany-saas-repo/* ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-repo/
    helm upgrade opsany-saas-repo ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-repo/ -n opsany

    # Django migrate
    sleep 10
    helm list -n opsany | grep opsany-saas-repo
    kubectl get pod -n opsany | grep opsany-saas-repo
    update_saas_version repo 制品仓库 ${REPO_SECRET_KEY}
    shell_log "======Repo Update END======"               
}

saas_code_update(){
    shell_log "======Update code======"
    # Dashboard Configure
    UPDATE_VERSION=$1
    CODE_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.code_secret_key)
    mkdir -p ${INSTALL_PATH}/conf/opsany-saas/code
    /bin/cp conf/opsany-saas/code/* ${INSTALL_PATH}/conf/opsany-saas/code/
    # Go 版：sed 生成 code-config.json（模板由 .py 换成 JSON，做法不变）
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/code/code-config.json
    sed -i "s/PAAS_ESB_IP/${PAAS_ESB_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/code/code-config.json
    sed -i "s/PAAS_LOGIN_IP/${PAAS_LOGIN_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/code/code-config.json
    sed -i "s/CODE_SECRET_KEY/${CODE_SECRET_KEY}/g" ${INSTALL_PATH}/conf/opsany-saas/code/code-config.json
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/code/code-config.json
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/code/code-config.json
    sed -i "s/MYSQL_OPSANY_CODE_PASSWORD/${MYSQL_OPSANY_CODE_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/code/code-config.json
    /bin/cp ${INSTALL_PATH}/conf/opsany-saas/code/*  ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-code/
    /bin/cp -r ../kubernetes/helm/opsany-saas/opsany-saas-code/* ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-code/
    helm upgrade opsany-saas-code ${INSTALL_PATH}/kubernetes/helm/opsany-saas/opsany-saas-code/ -n opsany

    # Go 版无需 migrate（启动时 AutoMigrate），这里只等 Pod 起来
    sleep 10
    helm list -n opsany | grep opsany-saas-code
    kubectl get pod -n opsany | grep opsany-saas-code
    update_saas_version code 代码仓库 ${CODE_SECRET_KEY}
    shell_log "======Repo Update END======"             
}

# Main
# 数据权限迁移（rbac 数据权限 V2）：在 Pod 内执行，一次性闸门由命令自身保证
data_auth_migrate(){
    RBAC_POD=$(kubectl get pod -n opsany 2>/dev/null | grep opsany-saas-rbac | awk '{print $1}' | head -1)
    if [ -z "${RBAC_POD}" ]; then
        shell_warning_log "未找到 rbac Pod，跳过数据权限迁移"
        return 0
    fi
    if ! kubectl -n opsany exec ${RBAC_POD} -- /bin/sh -c \
        "test -f /opt/opsany/rbac/rbac/management/commands/import_data_auth_from_cmdb.pyc -o -f /opt/opsany/rbac/rbac/management/commands/import_data_auth_from_cmdb.py"; then
        shell_warning_log "rbac 镜像不含数据权限迁移命令，跳过（老版本升级属正常）"
        return 0
    fi
    shell_log "======Data Auth Migration======"
    kubectl -n opsany exec ${RBAC_POD} -- /bin/sh -c \
        "cd /opt/opsany/rbac && BK_ENV=production python manage.py import_data_auth_from_cmdb --apply --source-version ${UPDATE_VERSION:-unknown}" 2>&1 | tee -a ${SHELL_LOG}
    MIGRATE_RC=${PIPESTATUS[0]}
    if [ "${MIGRATE_RC}" -eq 0 ]; then
        CMDB_POD=$(kubectl get pod -n opsany 2>/dev/null | grep opsany-saas-cmdb | awk '{print $1}' | head -1)
        if [ -n "${CMDB_POD}" ] && kubectl -n opsany exec ${CMDB_POD} -- /bin/sh -c \
            "cd /opt/opsany/cmdb && BK_ENV=production python manage.py sync_data_auth_status" >> ${SHELL_LOG} 2>&1; then
            shell_log "数据权限迁移完成，判定来源已切换为 rbac"
        else
            shell_warning_log "同步判定来源失败，可手工在 cmdb Pod 内执行 manage.py sync_data_auth_status"
        fi
    else
        shell_warning_log "数据权限迁移失败（不影响升级），可手工重试：./opsany-ce-k8s-update.sh data-auth"
    fi
}

main(){
    UPDATE_VERSION=$2
    case "$1" in
	base)
	    saas_rbac_update $2
	    saas_workbench_update $2
	    saas_cmdb_update $2
	    saas_control_update $2
	    saas_job_update $2
	    saas_cmp_update $2
	    saas_bastion_update $2
		;;
    ops)
	    saas_rbac_update $2
	    saas_workbench_update $2
	    saas_cmdb_update $2
	    saas_control_update $2
	    saas_job_update $2
	    saas_cmp_update $2
	    saas_bastion_update $2
        data_auth_migrate
		;;
    paas)
        paas_update $2
        ;;
    login)
        login_update $2
        ;;
    esb)
        esb_update $2
        ;;
    websocket)
        websocket_update $2
        ;;
    appengine)
        appengine_update $2
        ;;
    proxy)
        proxy_update $2
        ;;
    rbac)
        saas_rbac_update $2
        data_auth_migrate
	    ;;
    workbench)
        saas_workbench_update $2
	    ;;
    cmdb)
        saas_cmdb_update $2
        data_auth_migrate
	    ;;
    data-auth)
        data_auth_migrate
        ;;
    control)
        saas_control_update $2
	    ;;
    job)
        saas_job_update $2
	    ;;
	monitor)
	    saas_monitor_update $2
	    ;;
	devops)
	    saas_devops_update $2
	    ;;
    pipeline)
	    saas_pipeline_update $2
	    ;;
	deploy)
	    saas_deploy_update $2
	    ;;
	repo)
	    saas_repo_update $2
	    ;;
    code)
	    saas_code_update $2
	    ;;
    cmp)
        saas_cmp_update $2
	    ;;
    bastion)
        saas_bastion_update $2
	    ;;
    websocket)
        websocket_update $2
        ;;
    dev)
        saas_devops_update $2
        saas_pipeline_update $2
        saas_deploy_update $2
        saas_repo_update $2
        saas_code_update $2
        ;;
    all)
	    saas_rbac_update $2
	    saas_workbench_update $2
	    saas_cmdb_update $2
	    saas_control_update $2
	    saas_job_update $2
	    saas_cmp_update $2
	    saas_bastion_update $2
        saas_monitor_update $2
        saas_devops_update $2
        saas_pipeline_update $2
        saas_deploy_update $2
        saas_repo_update $2
        saas_code_update $2
        shell_log "======Update: Agent Plugins======"
        opsany_k8s_agent_packages_init ce 2>&1 | tee -a ${SHELL_LOG}
        ;;
    agent)
        shell_log "======Update: Agent Plugins======"
        opsany_k8s_agent_packages_init ce 2>&1 | tee -a ${SHELL_LOG}
        ;;
	help|*)
	    echo $"Usage: $0 {(ops|dev|all|agent|help) version}"
	    ;;
    esac
}

main $1 $2
