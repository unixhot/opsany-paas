#!/bin/bash
#******************************************
# Author:       Jason Zhao
# Email:        zhaoshundong@opsany.com
# Organization: OpsAny https://www.opsany.com/
# Description:  OpsAny Community Edition Update Script
#******************************************

# Data/Time Variables
CTIME=$(date "+%Y-%m-%d-%H-%M")

# Shell Envionment Variables
CDIR=$(pwd)
SHELL_NAME="opsany-ce-update.sh"
SHELL_LOG="${CDIR}/${SHELL_NAME}.log"
ADMIN_PASSWORD=""

# Memory-tiered worker profiles + install memory gates (shipped in install/).
# shellcheck source=./worker-profile.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/worker-profile.sh"
# Shared Prometheus -> OpsAny / OpsAnt registration helpers (single implementation
# used by prom-install.sh, this script and saas-ce-install.sh).
# shellcheck source=./lib/prom-register.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/prom-register.sh"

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
    mkdir -p ${INSTALL_PATH}/conf/opsany-paas/{paas,esb,login,appengine,websocket}
    mkdir -p ${INSTALL_PATH}/logs/{rbac,workbench,cmdb,control,job,monitor,cmp,bastion,devops,pipeline,repo,code,deploy,proxy,opsany-mcp-server}
    chmod -R 777 ${INSTALL_PATH}/uploads/guacamole
    # copy init script to websocket
    docker cp ../saas/ opsany-paas-websocket:/opt/opsany/
    docker cp ./init/ opsany-paas-websocket:/opt/opsany/

fi

# PaaS Service Update
paas_update(){
    #paas
    shell_log "======Update paas Service======"
    # PaaS Config
    UPDATE_VERSION=$1
    /bin/cp conf/opsany-paas/paas/paas.ini ${INSTALL_PATH}/conf/opsany-paas/paas/paas.ini
    # Re-apply after the repo ini template was copied back, BEFORE docker run below.
    opsany_worker_profile_apply "${INSTALL_PATH}/conf" quiet
    /bin/cp conf/opsany-paas/paas/settings_production.py.paas ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas
    sed -i "s/PAAS_LOGIN_IP/${PAAS_LOGIN_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas
    sed -i "s/PAAS_APPENGINE_IP/${PAAS_APPENGINE_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas
    sed -i "s/LOCAL_IP/${LOCAL_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas
    sed -i "s/MYSQL_OPSANY_PASSWORD/${MYSQL_OPSANY_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas
    # 模板覆盖后幂等恢复/轮换默认密钥，避免占位符或默认值上线
    bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/security-rotate-default-secrets.sh" --quiet

    # Starter container
    docker pull ${PAAS_DOCKER_REG}/opsany-paas-paas:${UPDATE_VERSION}
    docker stop opsany-paas-paas && docker rm opsany-paas-paas 
    docker run -d --restart=always --name opsany-paas-paas \
    -p 8001:8001 -v ${INSTALL_PATH}/logs:/opt/opsany/logs \
    -v ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas:/opt/opsany/paas/paas/conf/settings_production.py \
    -v ${INSTALL_PATH}/conf/opsany-paas/paas/paas.ini:/etc/supervisord.d/paas.ini \
    -v /etc/localtime:/etc/localtime:ro \
    ${PAAS_DOCKER_REG}/opsany-paas-paas:${UPDATE_VERSION}

    # paas 自身的 Django 迁移。
    # 升级/安装脚本原来只跑 login 与 appengine，paas 新增的迁移（例如
    # app/0009 给 paas_app_secureinfo 加 VCS 私钥字段）从来不会执行，
    # 升级完页面一用就报「列不存在」。
    # migrate 本身幂等：没有待应用的迁移时直接输出 No migrations to apply，
    # 所以每次升级都放心执行，不需要额外的版本判断或标记文件。
    # engine 故意不放进来：engine_servers 这张表由 appengine 的 api 迁移维护，
    # paas 侧的 engine 迁移是历史遗留（0001 里也建了这张表），一起跑会撞列。
    # 以后 paas 哪个 app 新增迁移，把 app 名加到 for 列表里。
    for _paas_migrate_app in app; do
        docker exec -e DJANGO_SETTINGS_MODULE=settings -e BK_ENV=production \
            opsany-paas-paas /bin/sh -c \
            "python3 /opt/opsany/paas/paas/manage.py migrate ${_paas_migrate_app} --fake-initial --noinput" \
            || shell_error_log "paas migrate ${_paas_migrate_app} failed, please check database, then retry: docker exec -e DJANGO_SETTINGS_MODULE=settings -e BK_ENV=production opsany-paas-paas /bin/sh -c 'python3 /opt/opsany/paas/paas/manage.py migrate ${_paas_migrate_app} --fake-initial --noinput'"
    done
}

guacd_update(){
    # Guacd
    shell_log "======Start Guacd======"
    GUACD_IMAGE="${PAAS_DOCKER_REG}/guacd:${UPDATE_VERSION}"
    docker_image_ensure "${GUACD_IMAGE}" || return 1
    GUACD_IMAGE="${DOCKER_IMAGE_RESOLVED}"
    docker stop opsany-base-guacd && docker rm opsany-base-guacd
    docker run -d --restart=always --name opsany-base-guacd \
    -p 4822:4822 \
    -v ${INSTALL_PATH}/uploads/guacamole:/srv/guacamole \
    -v /etc/localtime:/etc/localtime:ro \
    ${GUACD_IMAGE}
}

mysql_update(){
    # MySQL
    shell_log "======Base Service: Update MySQL======"
    docker pull ${PAAS_DOCKER_REG}/mysql:${UPDATE_VERSION}
    /bin/cp conf/mysql/mysqld.cnf ${INSTALL_PATH}/conf/mysql/mysqld.cnf
    opsany_mysql_profile_apply "${INSTALL_PATH}/conf"
    docker stop opsany-base-mysql && docker rm opsany-base-mysql
    docker run -d --restart=always --name opsany-base-mysql \
    -e MYSQL_ROOT_PASSWORD="$MYSQL_ROOT_PASSWORD" \
    -p 3306:3306 -v ${INSTALL_PATH}/mysql-volume:/var/lib/mysql \
    -v ${INSTALL_PATH}/conf/mysql/mysqld.cnf:/etc/mysql/conf.d/mysqld.cnf \
    -v ${INSTALL_PATH}/logs:/var/log/mysql \
    -v /etc/localtime:/etc/localtime:ro \
    ${PAAS_DOCKER_REG}/mysql:${UPDATE_VERSION} --character-set-server=utf8mb4 --collation-server=utf8mb4_unicode_ci
}

redis_update(){
    # Redis
    shell_log "======Base Service: Update Redis======"
    docker pull ${PAAS_DOCKER_REG}/redis:${UPDATE_VERSION}
    docker stop opsany-base-redis && docker rm opsany-base-redis
    docker run -d --restart=always --name opsany-base-redis \
    -p 6379:6379 -v ${INSTALL_PATH}/redis-volume:/data \
    -v ${INSTALL_PATH}/redis-volume/redis.conf:/data/redis.conf \
    -v /etc/localtime:/etc/localtime:ro \
    ${PAAS_DOCKER_REG}/redis:${UPDATE_VERSION} redis-server /data/redis.conf
}

mongodb_update(){
    # MongoDB
    # 必须显式 --ulimit nofile=64000:64000：v2.3.4 存量容器继承 dockerd 默认软限制 1024，
    # WiredTiger 集合/索引/连接一多就 EMFILE -> WT_PANIC 崩溃（应用侧 pymongo connection closed / 页面 500）。
    # 升级时执行一次 ./opsany-ce-update.sh mongodb 4.4.1-bionic 重建容器即可持久带上该限制，
    # 数据目录 ${INSTALL_PATH}/mongodb-volume 保持不变。
    shell_log "======Base Service: Update MongoDB======"
    docker pull ${PAAS_DOCKER_REG}/mongo:${UPDATE_VERSION}
    docker stop opsany-base-mongodb && docker rm opsany-base-mongodb
    docker run -d --ulimit nofile=64000:64000 --restart=always --name opsany-base-mongodb \
    -e MONGO_INITDB_ROOT_USERNAME="$MONGO_INITDB_ROOT_USERNAME" \
    -e MONGO_INITDB_ROOT_PASSWORD="$MONGO_INITDB_ROOT_PASSWORD" \
    -p 27017:27017 -e TZ=Asia/Shanghai -v ${INSTALL_PATH}/mongodb-volume:/data/db \
    -v /etc/localtime:/etc/localtime:ro \
    ${PAAS_DOCKER_REG}/mongo:${UPDATE_VERSION}
}

openresty_update(){
    shell_log "======PaaS Service: Update openresty======"
    # 版本参数可传 openresty 镜像 tag；传产品版本（如 2.4.0）或留空时使用默认 1.31.1.1-alpine。
    # v2.4.0 起 OpenResty 不再映射 8012，8012 由 OpsAnt Agent Mesh 独占。
    local or_tag="${1:-}"
    case "${or_tag}" in
        ""|2.4.0|2.4.*)
            or_tag="1.31.1.1-alpine"
            ;;
    esac
    # OpenResty
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/nginx-conf.d/opsany_paas.conf
    sed -i "s/LOCAL_IP/${LOCAL_IP}/g" ${INSTALL_PATH}/conf/nginx-conf.d/opsany_paas.conf
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/nginx-conf.d/opsany_proxy.conf
    sed -i "s/LOCAL_IP/${LOCAL_IP}/g" ${INSTALL_PATH}/conf/nginx-conf.d/opsany_proxy.conf
    # 存量环境自愈：放行登录页 Logo/背景图目录（/uploads/login/img/），避免升级后预览仍 404
    for _cfg in ${INSTALL_PATH}/conf/nginx-conf.d/opsany_paas.conf ${INSTALL_PATH}/conf/nginx-conf.d/opsany_proxy.conf; do
        [ -f "${_cfg}" ] || continue
        if ! grep -q "/uploads/login/img/" "${_cfg}"; then
            sed -i "/location \^~ \/uploads\/workbench\//a\\    location ^~ /uploads/login/img/ { autoindex off; root /opt/opsany/; add_header X-Content-Type-Options nosniff always; }" "${_cfg}"
        fi
    done
    # 存量环境自愈：补齐 nginx-exporter 采集入口 /stub_status。
    # v2.3.4 的 opsany_paas.conf 仍是旧模板（无 /uploads/workbench/ 锚点、无 stub_status），
    # 升级不会覆盖 nginx-conf.d 模板，不补会导致 OpenResty 监控插件 nginx_up=0、面板无数据。
    _paas_cfg="${INSTALL_PATH}/conf/nginx-conf.d/opsany_paas.conf"
    if [ -f "${_paas_cfg}" ] && ! grep -q "location = /stub_status" "${_paas_cfg}" && grep -q "^    server_name ${DOMAIN_NAME};" "${_paas_cfg}"; then
        sed -i "/^    server_name ${DOMAIN_NAME};/a\\    location = /stub_status { stub_status; allow 127.0.0.1; allow 10.0.0.0/8; allow 172.16.0.0/12; allow 192.168.0.0/16; deny all; }" "${_paas_cfg}"
    fi
    OPENRESTY_IMAGE="${PAAS_DOCKER_REG}/openresty:${or_tag}"
    docker_image_ensure "${OPENRESTY_IMAGE}" || return 1
    OPENRESTY_IMAGE="${DOCKER_IMAGE_RESOLVED}"
    docker stop opsany-base-openresty && docker rm opsany-base-openresty
    docker run -d --restart=always --name opsany-base-openresty \
    -p 80:80 -p 443:443 -p 8011:8011 \
    -v ${INSTALL_PATH}/logs:/opt/opsany/logs \
    -v ${INSTALL_PATH}/conf/nginx-conf.d:/etc/nginx/conf.d \
    -v ${INSTALL_PATH}/conf/nginx.conf:/etc/nginx/nginx.conf \
    -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
    -v /etc/localtime:/etc/localtime:ro \
    ${OPENRESTY_IMAGE}
}

mcp_update(){
    shell_log "======Start OpsAny MCP Server======"
    docker pull ${PAAS_DOCKER_REG}/opsany-paas-mcp-server:${UPDATE_VERSION}
    docker stop opsany-paas-mcp-server && docker rm opsany-paas-mcp-server
    # MCP Configure
    mkdir -p ${INSTALL_PATH}/conf/opsany-paas/mcp-server
    # 先轮换/恢复 MCP_AUTH_TOKEN（识别历史默认 UUID），再读取注入配置。
    # 单独执行 `opsany-ce-update.sh mcp` 分支不经过其它组件的 rotate 调用点，故此处必须自带。
    bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/security-rotate-default-secrets.sh" --quiet
    MCP_AUTH_TOKEN=$(cat ${INSTALL_PATH}/conf/.mcp_auth_token)

    /bin/cp conf/opsany-paas/mcp-server/config.yaml ${INSTALL_PATH}/conf/opsany-paas/mcp-server/config.yaml
    /bin/cp conf/opsany-paas/mcp-server/mcp-supervisor.ini ${INSTALL_PATH}/conf/opsany-paas/mcp-server/mcp-supervisor.ini
    CMDB_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.cmdb_secret_key)
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-paas/mcp-server/config.yaml
    sed -i "s/CMDB_SECRET_KEY/${CMDB_SECRET_KEY}/g" ${INSTALL_PATH}/conf/opsany-paas/mcp-server/config.yaml
    sed -i "s/MCP_AUTH_TOKEN/${MCP_AUTH_TOKEN}/g" ${INSTALL_PATH}/conf/opsany-paas/mcp-server/config.yaml

    # Starter container
    docker run -d --restart=always --name opsany-paas-mcp-server \
       -p 8020:8020 \
       -v ${INSTALL_PATH}/conf/opsany-paas/mcp-server/config.yaml:/opt/opsany/opsany-mcp-server/config/config.yaml \
       -v ${INSTALL_PATH}/conf/opsany-paas/mcp-server/mcp-supervisor.ini:/etc/supervisord.d/mcp.ini \
       -v ${INSTALL_PATH}/logs:/opt/opsany/logs \
       -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
       -v /etc/localtime:/etc/localtime:ro \
       ${PAAS_DOCKER_REG}/opsany-paas-mcp-server:${UPDATE_VERSION}

    # MCP JSON
    MCP_AUTH_TOKEN=$(cat ${INSTALL_PATH}/conf/.mcp_auth_token)
    /bin/cp conf/opsany-paas/mcp-server/mcp.json ${INSTALL_PATH}/conf/opsany-paas/mcp-server/mcp.json
    sed -i "s/MCP_AUTH_TOKEN/${MCP_AUTH_TOKEN}/g" ${INSTALL_PATH}/conf/opsany-paas/mcp-server/mcp.json
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-paas/mcp-server/mcp.json
    shell_warning_log "======OpsAny: MCP Server Config JSON======"
    cat ${INSTALL_PATH}/conf/opsany-paas/mcp-server/mcp.json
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
    sync_login_logo "${INSTALL_PATH}/uploads/login/img/bk_login.png"
    #Login Config
    UPDATE_VERSION=$1
    RBAC_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.rbac_secret_key)
    /bin/cp conf/opsany-paas/login/login.ini ${INSTALL_PATH}/conf/opsany-paas/login/login.ini
    # Re-apply after the repo ini template was copied back, BEFORE docker run below.
    opsany_worker_profile_apply "${INSTALL_PATH}/conf" quiet
    /bin/cp conf/opsany-paas/login/settings_production.py.login ${INSTALL_PATH}/conf/opsany-paas/login/settings_production.py.login
    sed -i "s/RBAC_SECRET_KEY/${RBAC_SECRET_KEY}/g" ${INSTALL_PATH}/conf/opsany-paas/login/settings_production.py.login
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-paas/login/settings_production.py.login
    sed -i "s/LOCAL_IP/${LOCAL_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/login/settings_production.py.login
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/login/settings_production.py.login
    sed -i "s/MYSQL_OPSANY_PASSWORD/${MYSQL_OPSANY_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-paas/login/settings_production.py.login
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-paas/login/settings_production.py.login
    # 模板覆盖后幂等恢复/轮换默认密钥
    bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/security-rotate-default-secrets.sh" --quiet

    # Starter container
    docker pull ${PAAS_DOCKER_REG}/opsany-paas-login:${UPDATE_VERSION}
    docker stop opsany-paas-login && docker rm opsany-paas-login 
    docker run -d --restart=always --name opsany-paas-login \
    -p 8003:8003 -v ${INSTALL_PATH}/logs:/opt/opsany/logs \
    -v ${INSTALL_PATH}/conf/opsany-paas/login/settings_production.py.login:/opt/opsany/paas/login/conf/settings_production.py \
    -v ${INSTALL_PATH}/conf/opsany-paas/login/login.ini:/etc/supervisord.d/login.ini \
    -v /etc/localtime:/etc/localtime:ro \
    ${PAAS_DOCKER_REG}/opsany-paas-login:${UPDATE_VERSION}

    # OpsAny Database Init
    docker exec -e DJANGO_SETTINGS_MODULE=settings -e BK_ENV="production" \
        opsany-paas-login /bin/sh -c "python3 /opt/opsany/paas/login/manage.py migrate"
}

esb_update(){
#esb
    shell_log "Start esb Service"

# ESB Components Update
    shell_log "======ESB Update======"
    /bin/cp -r ../paas-ce/paas/esb/components/generic/apis/* ${INSTALL_PATH}/esb/apis/

    # ESB Config
    UPDATE_VERSION=$1
    /bin/cp conf/opsany-paas/esb/esb.ini ${INSTALL_PATH}/conf/opsany-paas/esb/esb.ini
    # Re-apply after the repo ini template was copied back, BEFORE docker run below.
    opsany_worker_profile_apply "${INSTALL_PATH}/conf" quiet
    /bin/cp conf/opsany-paas/esb/settings_production.py.esb ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb
    sed -i "s/LOCAL_IP/${LOCAL_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb
    sed -i "s/PAAS_LOGIN_IP/${PAAS_LOGIN_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb
    sed -i "s/PAAS_PAAS_IP/${PAAS_PAAS_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb
    sed -i "s/REDIS_SERVER_IP/${REDIS_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb
    sed -i "s/REDIS_SERVER_PASSWORD/${REDIS_SERVER_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb
    sed -i "s/MYSQL_OPSANY_PASSWORD/${MYSQL_OPSANY_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb
    # 模板覆盖后幂等恢复/轮换默认密钥
    bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/security-rotate-default-secrets.sh" --quiet

    # Starter container
    docker pull ${PAAS_DOCKER_REG}/opsany-paas-esb:${UPDATE_VERSION}
    docker stop opsany-paas-esb && docker rm opsany-paas-esb 
    docker run -d --restart=always --name opsany-paas-esb \
    -p 8002:8002 -v ${INSTALL_PATH}/logs:/opt/opsany/logs \
    -v ${INSTALL_PATH}/esb/apis:/opt/opsany/paas/esb/components/generic/apis \
    -v ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb:/opt/opsany/paas/esb/configs/default.py \
    -v ${INSTALL_PATH}/conf/opsany-paas/esb/esb.ini:/etc/supervisord.d/esb.ini \
    -v /etc/localtime:/etc/localtime:ro \
    ${PAAS_DOCKER_REG}/opsany-paas-esb:${UPDATE_VERSION}

    # 组件 / 通道 / API 文档落库（仅升级路径，必须在容器替换之后执行）：
    #   存量环境用管理命令增量同步——按 path 幂等 upsert，不 DROP 表，
    #   保留运行期新增或调整过的通道（界面新增、手工改 timeout 等）。
    #   🔴 顺序不能反：老镜像里这几个命令仍是 Django 1.x 的 option_list 写法，
    #      Django 4.2 下 BaseCommand.option_list 已删除，用旧容器跑必然 AttributeError。
    #      同步只读配置 + 写库，不依赖 ESB 自身 HTTP 服务，新容器起来即可执行。
    #   全新安装不走这里：paas-install.sh 仍一次性灌 esb_channel.sql（459 条，秒级），
    #   换成命令要逐个 import 445 个组件模块再逐条写库，首装会明显变慢。
    # 失败不中断升级：同步命令失败只告警并给出重试口径。
    for _i in 1 2 3 4 5 6 7 8 9 10; do
        docker exec opsany-paas-esb true >/dev/null 2>&1 && break
        sleep 2
    done
    if docker exec -e BK_ENV=production opsany-paas-esb /bin/sh -c \
        "cd /opt/opsany/paas/esb && python manage.py sync_system_and_channel_data && python manage.py sync_api_docs && python manage.py prune_esb_systems" >> ${SHELL_LOG} 2>&1; then
        shell_log "ESB component/channel/API docs sync completed"
    else
        shell_warning_log "ESB component/channel/API docs sync failed (does not block the upgrade), retry manually: docker exec -e BK_ENV=production opsany-paas-esb sh -c 'cd /opt/opsany/paas/esb && python manage.py sync_system_and_channel_data && python manage.py sync_api_docs && python manage.py prune_esb_systems'"
        tail -20 ${SHELL_LOG}
    fi
}  

appengine_update(){
 #appengine
    # App Engine Config
    UPDATE_VERSION=$1
    /bin/cp conf/opsany-paas/appengine/appengine.ini ${INSTALL_PATH}/conf/opsany-paas/appengine/appengine.ini
    # Re-apply after the repo ini template was copied back, BEFORE docker run below.
    opsany_worker_profile_apply "${INSTALL_PATH}/conf" quiet
    /bin/cp conf/opsany-paas/appengine/settings_production.py.appengine ${INSTALL_PATH}/conf/opsany-paas/appengine/settings_production.py.appengine
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/appengine/settings_production.py.appengine
    sed -i "s/MYSQL_OPSANY_PASSWORD/${MYSQL_OPSANY_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-paas/appengine/settings_production.py.appengine
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-paas/appengine/settings_production.py.appengine
    # 模板覆盖后幂等恢复 ENGINE_API_TOKEN，须与 paas 保持一致
    bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/security-rotate-default-secrets.sh" --quiet
    shell_log "Start appengine Service"

    # Starter container
    # 4.1: appengine needs read/write access to conf.d to manage the entry nginx routes, and docker.sock so it can reload it
    docker pull ${PAAS_DOCKER_REG}/opsany-paas-appengine:${UPDATE_VERSION}
    docker stop opsany-paas-appengine && docker rm opsany-paas-appengine
    docker run -d --restart=always --name opsany-paas-appengine \
    -p 8000:8000 -v ${INSTALL_PATH}/logs:/opt/opsany/logs \
    -v ${INSTALL_PATH}/conf/opsany-paas/appengine/settings_production.py.appengine:/opt/opsany/paas/appengine/controller/settings.py \
    -v ${INSTALL_PATH}/conf/opsany-paas/appengine/appengine.ini:/etc/supervisord.d/appengine.ini \
    -v /etc/localtime:/etc/localtime:ro \
    -v ${INSTALL_PATH}/conf/nginx-conf.d:/opt/opsany/conf/nginx-conf.d \
    -v /var/run/docker.sock:/var/run/docker.sock \
    ${PAAS_DOCKER_REG}/opsany-paas-appengine:${UPDATE_VERSION}


    docker exec opsany-paas-appengine /bin/sh -c \
        "python3 /opt/opsany/paas/appengine/manage.py migrate api --fake-initial --noinput" \
        || shell_error_log "appengine migrate failed, please check database, then retry: docker exec opsany-paas-appengine /bin/sh -c 'python3 /opt/opsany/paas/appengine/manage.py migrate api --fake-initial --noinput'"
}  

# Update Proxy

# Fail loudly if a sed did not land. Both files are generated, and a miss stays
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
# covers the access address.
ensure_agentmesh_config(){
    [ -z "${PROXY_LOCAL_IP}" ] && PROXY_LOCAL_IP="${LOCAL_IP}"
    local mesh_dir="${INSTALL_PATH}/conf/agentmesh"
    local vol_dir="${INSTALL_PATH}/agentmesh-volume"
    mkdir -p "${mesh_dir}" "${vol_dir}" || return 1

    local src_policy="" p
    for p in "${CDIR}/conf/agentmesh/policy.json" "${CDIR}/../conf/agentmesh/policy.json" "${mesh_dir}/policy.json"; do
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

proxy_update(){
    shell_log "======Update Proxy======"
    UPDATE_VERSION=$1
    # Proxy config
    # Connection ports must never reach the templates empty: sed then replaces the
    # placeholder with nothing and Django dies with invalid literal for int().
    if [ -z "${MYSQL_SERVER_PORT}" ]; then
        MYSQL_SERVER_PORT="3306"
        shell_warning_log "MYSQL_SERVER_PORT missing from install.config, using 3306"
    fi
    if [ -z "${REDIS_SERVER_PORT}" ]; then
        REDIS_SERVER_PORT="6379"
        shell_warning_log "REDIS_SERVER_PORT missing from install.config, using 6379"
    fi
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
    #/bin/cp conf/proxy/saltapi.ini ${INSTALL_PATH}/conf/proxy/saltapi.ini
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
    #/bin/cp conf/salt/master.d/api.conf ${INSTALL_PATH}/proxy-volume/etc/salt/master.d/
    #/bin/cp conf/salt/master.d/user.conf ${INSTALL_PATH}/proxy-volume/etc/salt/master.d/
    /bin/cp conf/salt/master ${INSTALL_PATH}/proxy-volume/etc/salt/
    /bin/cp conf/salt/minion ${INSTALL_PATH}/proxy-volume/etc/salt/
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
    # 旧版本 OpenResty（v2.4.0 之前安装）仍映射 8012：先升级 OpenResty 到 1.31.1.1-alpine
    # 释放 8012，再升级 OpsAnt（Agent Mesh 需要 8012）
    if [ "${p8012_conflict}" = "opsany-base-openresty " ]; then
        shell_warning_log "Old OpenResty container opsany-base-openresty maps 8012 (8011-8012 range); upgrading OpenResty to 1.31.1.1-alpine first to free 8012"
        openresty_update "1.31.1.1-alpine" || return 1
        p8012_conflict=$(docker ps --format '{{.Names}} {{.Ports}}' 2>/dev/null | grep -E '(:|-)8012->' | grep -v '^opsany-proxy-opsant' | awk '{print $1}' | tr '\n' ' ')
    fi
    if [ -n "${p8012_conflict}" ]; then
        shell_error_log "Port 8012 is already used by container(s): ${p8012_conflict}"
        shell_error_log "  Agent Mesh needs 8012. Free the port first, then rerun this script."
        shell_error_log "  If it is old OpenResty run: ./opsany-ce-update.sh openresty <openresty-tag> first."
        shell_error_log "  The existing proxy container was NOT removed."
        return 1
    fi

    # Starter container
    docker pull ${PAAS_DOCKER_REG}/opsany-proxy-opsant:${UPDATE_VERSION}
    docker stop opsany-paas-proxy >/dev/null 2>&1
    docker rm -f opsany-paas-proxy >/dev/null 2>&1
    docker stop opsany-proxy-proxy >/dev/null 2>&1
    docker rm -f opsany-proxy-proxy >/dev/null 2>&1
    docker stop opsany-proxy-opsant >/dev/null 2>&1
    docker rm -f opsany-proxy-opsant >/dev/null 2>&1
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
        ${PAAS_DOCKER_REG}/opsany-proxy-opsant:${UPDATE_VERSION}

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
    # OpsAnt 控制台登录名：新装默认 opsant（2.4.0 之前用的是 opsany）。
    # 已记录过账号的环境沿用原值，避免改名后旧密码哈希与审计记录失效。
    OPSANT_WEB_USER="opsant"
    if grep -q "^OPSANT_WEB_USER=" ${INSTALL_PATH}/conf/.passwd_env 2>/dev/null; then
        OPSANT_WEB_USER=$(grep "^OPSANT_WEB_USER=" ${INSTALL_PATH}/conf/.passwd_env | head -1 | cut -d= -f2-)
    fi
    docker exec -e OPS_ANY_ENV=production \
        opsany-proxy-opsant /bin/sh -c "/usr/local/bin/python3 /opt/opsany-proxy/manage.py init_opsant_admin --username=${OPSANT_WEB_USER} --email=proxy@example.com --password=${MYSQL_OPSANY_PASSWORD}" >> ${SHELL_LOG} 2>&1
    if ! grep -q "^OPSANT_WEB_USER=" ${INSTALL_PATH}/conf/.passwd_env 2>/dev/null;then
        echo "OPSANT_WEB_USER=${OPSANT_WEB_USER}" >> ${INSTALL_PATH}/conf/.passwd_env
    fi
    if ! grep -q "^OPSANT_WEB_PASSWORD=" ${INSTALL_PATH}/conf/.passwd_env 2>/dev/null;then
        echo "OPSANT_WEB_PASSWORD=${MYSQL_OPSANY_PASSWORD}" >> ${INSTALL_PATH}/conf/.passwd_env
    fi
    chmod 600 ${INSTALL_PATH}/conf/.passwd_env 2>/dev/null
    opsant_prom_integration
}

# 把内置 Prometheus / Alertmanager / Consul 的接入信息写进 OpsAnt，并让管控平台自动登记。
#
# 为什么必须有这一步：
#   管控平台只在「创建控制器」时触发一次 prom 自动接入；全新部署的顺序是
#   「先建控制器 → 后起 Prometheus」，那次同步必然因为 OpsAnt 侧还没有配置而 skipped，
#   之后再无人重试 —— 表现为「监控集成失败，Prometheus 页面空空」。
#   OpsAnt 自己的安装脚本有 prometheus_init() 负责写这份配置，
#   但 OpsAny 这套部署脚本直接拉容器，不会跑它，所以这里补上（幂等）。
opsant_prom_integration(){
    # Unified implementation in lib/prom-register.sh (English diagnostics). It never
    # blocks the proxy update: missing Prometheus / legacy proxy / older control only
    # produce an informational skip message.
    prom_opsant_register || true
    return 0
}

# ============================================================
# 升级内置 Prometheus（老版本升级用）
#   老环境镜像还是 v2.35.0、配置还是 consul_sd（未挂载 file_sd 目标目录）；
#   新版监控依赖 file_sd 目标（由管控平台经控制器下发）以及 v2.55.1
#   （scrape_config_files 需要 2.43+）。
#   保留原有指标数据、web.yml 的 basic auth（bcrypt）与 snmp.yml 凭据，不重置口令。
# ============================================================
prometheus_update(){
    # v2.4.0 起内置 Prometheus 的安装/升级统一由 prom-install.sh all 完成
    # （包含备份、promtool 配置预校验与失败回滚、内置告警规则导入、OpsAny + OpsAnt 注册）。
    # 本分支保留为兼容别名，不再维护第二套配置渲染逻辑。
    shell_log "======Update Prometheus (via prom-install.sh all)======"
    if ! docker ps -a --format '{{.Names}}' | grep -qx 'opsany-base-prometheus-server'; then
        shell_warning_log "Prometheus container not found (proxy-only deployment has no built-in monitoring), skipping"
        return 0
    fi
    local script_dir
    script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    if [ ! -f "${script_dir}/prom-install.sh" ]; then
        shell_error_log "prom-install.sh not found in ${script_dir}, cannot update Prometheus"
        return 1
    fi
    ( cd "${script_dir}" && bash ./prom-install.sh all )
}

websocket_update(){
# Websocket
    UPDATE_VERSION=$1
    BASTION_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.bastion_secret_key)
    /bin/cp conf/opsany-paas/websocket/websocket.ini ${INSTALL_PATH}/conf/opsany-paas/websocket/websocket.ini
    # Re-apply after the repo ini template was copied back, BEFORE docker run below.
    opsany_worker_profile_apply "${INSTALL_PATH}/conf" quiet
    /bin/cp conf/opsany-paas/websocket/settings_production.py.websocket ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket
    /bin/cp conf/opsany-paas/websocket/settings_production.py.websocket.init ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket.init
    sed -i "s/BASTION_SECRET_KEY/${BASTION_SECRET_KEY}/g" ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket.init
    sed -i "s/WEBSOCKET_GUACD_HOST/${WEBSOCKET_GUACD_HOST}/g" ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket
    sed -i "s/REDIS_SERVER_IP/${REDIS_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket
    sed -i "s/REDIS_SERVER_USER/${REDIS_SERVER_USER}/g" ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket
    sed -i "s/REDIS_SERVER_PORT/${REDIS_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket
    sed -i "s/REDIS_SERVER_PASSWORD/${REDIS_SERVER_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket
    sed -i "s/MYSQL_OPSANY_PASSWORD/${MYSQL_OPSANY_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket
    sed -i "s/PAAS_PAAS_IP/${PAAS_PAAS_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket.init

    # Starter container
    docker pull ${PAAS_DOCKER_REG}/opsany-paas-websocket:${UPDATE_VERSION}
    docker stop opsany-paas-websocket && docker rm opsany-paas-websocket
    docker run -d --ulimit nofile=65535 --restart=always --name opsany-paas-websocket \
    -p 8004:8004 -v ${INSTALL_PATH}/logs:/opt/opsany/logs \
    -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
    -v ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket:/opt/opsany/websocket/config/prod.py \
    -v ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket.init:/opt/opsany/websocket/config/__init__.py \
    -v ${INSTALL_PATH}/conf/opsany-paas/websocket/websocket.ini:/etc/supervisord.d/websocket.ini \
    -v /usr/share/zoneinfo:/usr/share/zoneinfo \
    -v /etc/localtime:/etc/localtime:ro \
    ${PAAS_DOCKER_REG}/opsany-paas-websocket:${UPDATE_VERSION}
    docker cp ../saas/ opsany-paas-websocket:/opt/opsany/
    docker cp ./init/ opsany-paas-websocket:/opt/opsany/
}

saas_rbac_update(){
    shell_log "======Update RBAC======"
    # Modify configuration
    UPDATE_VERSION=$1
    RBAC_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.rbac_secret_key)
    /bin/cp conf/opsany-saas/rbac/* ${INSTALL_PATH}/conf/opsany-saas/rbac/
    # Re-apply p8g idle-worker trims AFTER the repo templates were copied back
    # (they ship processes=16); non-p8g tiers keep their existing update path.
    opsany_worker_profile_apply_app_p8g "${INSTALL_PATH}/conf" rbac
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

    # Starter container
    docker pull ${PAAS_DOCKER_REG}/opsany-saas-ce-rbac:${UPDATE_VERSION}
    docker stop opsany-saas-ce-rbac && docker rm opsany-saas-ce-rbac
    docker run -d --restart=always --name opsany-saas-ce-rbac \
       -p 7001:80 \
       -v ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-supervisor.ini:/etc/supervisord.d/rbac.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-uwsgi.ini:/opt/opsany/uwsgi/rbac.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-init.py:/opt/opsany/rbac/config/__init__.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-prod.py:/opt/opsany/rbac/config/prod.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-nginx.conf:/etc/nginx/http.d/default.conf \
       -v ${INSTALL_PATH}/conf/opsany-saas/rbac/rbac-nginx-main.conf:/etc/nginx/nginx.conf \
       -v ${INSTALL_PATH}/logs/rbac:/opt/opsany/logs/rbac \
       -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
       -v /etc/localtime:/etc/localtime:ro \
       ${PAAS_DOCKER_REG}/opsany-saas-ce-rbac:${UPDATE_VERSION}
    
    # Django migrate
    docker exec -e BK_ENV="production" opsany-saas-ce-rbac /bin/sh -c \
    "python /opt/opsany/rbac/manage.py migrate --noinput && python /opt/opsany/rbac/manage.py createcachetable django_cache > /dev/null" >> ${SHELL_LOG} 2>&1

    docker exec -e BK_ENV="production" opsany-saas-ce-rbac /bin/sh -c \
    "python /opt/opsany/rbac/manage.py migrate_djcelery_tasks 2>&1 || echo '[WARN] rbac migrate_djcelery_tasks failed, see ${SHELL_LOG}'" >> ${SHELL_LOG} 2>&1
    update_saas_version rbac 统一权限 ${RBAC_SECRET_KEY}
}

saas_workbench_update(){
    shell_log "======Update workbench======"
    # Modify configuration
    UPDATE_VERSION=$1
    WORKBENCH_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.workbench_secret_key)
    /bin/cp conf/opsany-saas/workbench/* ${INSTALL_PATH}/conf/opsany-saas/workbench/
    # Re-apply p8g idle-worker trims AFTER the repo templates were copied back
    # (they ship processes=16); non-p8g tiers keep their existing update path.
    opsany_worker_profile_apply_app_p8g "${INSTALL_PATH}/conf" workbench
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

    # Starter container
    docker pull ${PAAS_DOCKER_REG}/opsany-saas-ce-workbench:${UPDATE_VERSION}
    docker stop opsany-saas-ce-workbench && docker rm opsany-saas-ce-workbench
    docker run -d --restart=always --name opsany-saas-ce-workbench \
       -p 7002:80 \
       -v ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-supervisor.ini:/etc/supervisord.d/workbench.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-uwsgi.ini:/opt/opsany/uwsgi/workbench.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-init.py:/opt/opsany/workbench/config/__init__.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-prod.py:/opt/opsany/workbench/config/prod.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-nginx.conf:/etc/nginx/http.d/default.conf \
       -v ${INSTALL_PATH}/conf/opsany-saas/workbench/workbench-nginx-main.conf:/etc/nginx/nginx.conf \
       -v ${INSTALL_PATH}/logs/workbench:/opt/opsany/logs/workbench \
       -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
       -v /etc/localtime:/etc/localtime:ro \
       ${PAAS_DOCKER_REG}/opsany-saas-ce-workbench:${UPDATE_VERSION}
    # Django migrate
    docker exec -e BK_ENV="production" opsany-saas-ce-workbench /bin/sh -c \
    "python /opt/opsany/workbench/manage.py migrate --noinput && python /opt/opsany/workbench/manage.py createcachetable django_cache > /dev/null" >> ${SHELL_LOG} 2>&1

    docker exec -e BK_ENV="production" opsany-saas-ce-workbench /bin/sh -c \
    "python /opt/opsany/workbench/manage.py migrate_djcelery_tasks 2>&1 || echo '[WARN] workbench migrate_djcelery_tasks failed, see ${SHELL_LOG}'" >> ${SHELL_LOG} 2>&1
    update_saas_version workbench 工作台 ${WORKBENCH_SECRET_KEY}
}

saas_cmdb_update(){
    shell_log "======Update cmdb======"
    # Modify configuration
    UPDATE_VERSION=$1
    CMDB_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.cmdb_secret_key)
    /bin/cp conf/opsany-saas/cmdb/* ${INSTALL_PATH}/conf/opsany-saas/cmdb/
    # Re-apply p8g idle-worker trims AFTER the repo templates were copied back
    # (they ship processes=16); non-p8g tiers keep their existing update path.
    opsany_worker_profile_apply_app_p8g "${INSTALL_PATH}/conf" cmdb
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

    # Starter container
    docker pull ${PAAS_DOCKER_REG}/opsany-saas-ce-cmdb:${UPDATE_VERSION}
    docker stop opsany-saas-ce-cmdb && docker rm opsany-saas-ce-cmdb
    docker run -d --restart=always --name opsany-saas-ce-cmdb \
       -p 7003:80 \
       -v ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-supervisor.ini:/etc/supervisord.d/cmdb.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-uwsgi.ini:/opt/opsany/uwsgi/cmdb.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-init.py:/opt/opsany/cmdb/config/__init__.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-prod.py:/opt/opsany/cmdb/config/prod.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-nginx.conf:/etc/nginx/http.d/default.conf \
       -v ${INSTALL_PATH}/conf/opsany-saas/cmdb/cmdb-nginx-main.conf:/etc/nginx/nginx.conf \
       -v ${INSTALL_PATH}/logs/cmdb:/opt/opsany/logs/cmdb \
       -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
       -v /etc/localtime:/etc/localtime:ro \
       ${PAAS_DOCKER_REG}/opsany-saas-ce-cmdb:${UPDATE_VERSION}
    
    # Django migrate
    docker exec -e BK_ENV="production" opsany-saas-ce-cmdb /bin/sh -c \
    "python /opt/opsany/cmdb/manage.py migrate --noinput && python /opt/opsany/cmdb/manage.py createcachetable django_cache > /dev/null" >> ${SHELL_LOG} 2>&1

    docker exec -e BK_ENV="production" opsany-saas-ce-cmdb /bin/sh -c \
    "python /opt/opsany/cmdb/manage.py migrate_djcelery_tasks 2>&1 || echo '[WARN] cmdb migrate_djcelery_tasks failed, see ${SHELL_LOG}'" >> ${SHELL_LOG} 2>&1
    update_saas_version cmdb 资源平台 ${CMDB_SECRET_KEY}
}

saas_control_update(){
    shell_log "======Update control======"
    # Modify configuration
    UPDATE_VERSION=$1
    CONTROL_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.control_secret_key)
    /bin/cp conf/opsany-saas/control/* ${INSTALL_PATH}/conf/opsany-saas/control/
    # Re-apply p8g idle-worker trims AFTER the repo templates were copied back
    # (they ship processes=16); non-p8g tiers keep their existing update path.
    opsany_worker_profile_apply_app_p8g "${INSTALL_PATH}/conf" control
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

    # Starter container
    docker pull ${PAAS_DOCKER_REG}/opsany-saas-ce-control:${UPDATE_VERSION}
    docker stop opsany-saas-ce-control && docker rm opsany-saas-ce-control
    docker run -d --restart=always --name opsany-saas-ce-control \
       -p 7004:80 \
       -v ${INSTALL_PATH}/conf/opsany-saas/control/control-supervisor.ini:/etc/supervisord.d/control.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/control/control-uwsgi.ini:/opt/opsany/uwsgi/control.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/control/control-init.py:/opt/opsany/control/config/__init__.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/control/control-prod.py:/opt/opsany/control/config/prod.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/control/control-nginx.conf:/etc/nginx/http.d/default.conf \
       -v ${INSTALL_PATH}/conf/opsany-saas/control/control-nginx-main.conf:/etc/nginx/nginx.conf \
       -v ${INSTALL_PATH}/logs:/opt/opsany/logs \
       -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
       -v /etc/localtime:/etc/localtime:ro \
       ${PAAS_DOCKER_REG}/opsany-saas-ce-control:${UPDATE_VERSION}
    
    # Django migrate
    docker exec -e BK_ENV="production" opsany-saas-ce-control /bin/sh -c \
    "python /opt/opsany/control/manage.py migrate --noinput && python /opt/opsany/control/manage.py createcachetable django_cache > /dev/null" >> ${SHELL_LOG} 2>&1
    update_saas_version control 管控平台 ${CONTROL_SECRET_KEY}

    # 插件中心：按 uploads/agent 真实文件补齐插件包台账（幂等，重复升级不会重复登记）
    #
    # 【暂停】升级流程里不再自动执行。
    #   原因：升级脚本先跑，此时 uploads/agent 下还没有 agent 包 —— 运维的顺序是
    #   「先跑 opsany-ce-update.sh，再手工下载 agent 并上传」。在 agent 还没落盘的
    #   时候初始化插件台账，只会按空目录跑一遍，既登记不到插件包，还可能把
    #   「插件包缺失」的体检结论写进库。
    #
    #   手工补跑的方式（agent 上传完成后再执行）：
    #     bash opsany-ce-update.sh <相同版本号>   # 重新跑一遍升级，此时 uploads 有包
    #   或者直接调脚本里的初始化逻辑：
    #     python3 ../saas/init_agent_packages.py --edition ce \
    #       --upload-dir ${INSTALL_PATH}/uploads \
    #       --public-base http://${LOCAL_IP}:8010
    #
    #   等 agent 包随安装包一起分发后，再打开下面这行。
    # agent_package_init
}

saas_job_update(){
    shell_log "======Update job======"
    # Modify configuration
    UPDATE_VERSION=$1
    JOB_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.job_secret_key)
    /bin/cp conf/opsany-saas/job/* ${INSTALL_PATH}/conf/opsany-saas/job/
    # Re-apply p8g idle-worker trims AFTER the repo templates were copied back
    # (they ship processes=16); non-p8g tiers keep their existing update path.
    opsany_worker_profile_apply_app_p8g "${INSTALL_PATH}/conf" job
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

    # Starter container
    docker pull ${PAAS_DOCKER_REG}/opsany-saas-ce-job:${UPDATE_VERSION}
    docker stop opsany-saas-ce-job && docker rm opsany-saas-ce-job
    docker run -d --restart=always --name opsany-saas-ce-job \
       -p 7005:80 \
       -v ${INSTALL_PATH}/conf/opsany-saas/job/job-supervisor.ini:/etc/supervisord.d/job.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/job/job-uwsgi.ini:/opt/opsany/uwsgi/job.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/job/job-init.py:/opt/opsany/job/config/__init__.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/job/job-prod.py:/opt/opsany/job/config/prod.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/job/job-nginx.conf:/etc/nginx/http.d/default.conf \
       -v ${INSTALL_PATH}/conf/opsany-saas/job/job-nginx-main.conf:/etc/nginx/nginx.conf \
       -v ${INSTALL_PATH}/logs/job:/opt/opsany/logs/job \
       -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
       -v /etc/localtime:/etc/localtime:ro \
       ${PAAS_DOCKER_REG}/opsany-saas-ce-job:${UPDATE_VERSION}
    
    # Django migrate
    docker exec -e BK_ENV="production" opsany-saas-ce-job /bin/sh -c \
    "python /opt/opsany/job/manage.py migrate --noinput && python /opt/opsany/job/manage.py createcachetable django_cache > /dev/null" >> ${SHELL_LOG} 2>&1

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
    update_saas_version job 作业平台 ${JOB_SECRET_KEY}
}

saas_monitor_update(){
    shell_log "======Update monitor======"

    # Modify configuration
    UPDATE_VERSION=$1
    MONITOR_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.monitor_secret_key)
    /bin/cp conf/opsany-saas/monitor/* ${INSTALL_PATH}/conf/opsany-saas/monitor/
    # Re-apply p8g idle-worker trims AFTER the repo templates were copied back
    # (they ship processes=16); non-p8g tiers keep their existing update path.
    opsany_worker_profile_apply_app_p8g "${INSTALL_PATH}/conf" monitor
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
    
    # Starter container
    docker pull ${PAAS_DOCKER_REG}/opsany-saas-ce-monitor:${UPDATE_VERSION}
    docker stop opsany-saas-ce-monitor && docker rm opsany-saas-ce-monitor
    ensure_alert_sync_token
    sed -i "s|ALERT_SYNC_TOKEN_PLACEHOLDER|${OPSANY_ALERT_SYNC_TOKEN}|g" ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-prod.py
    docker run -d --restart=always --name opsany-saas-ce-monitor \
       -p 7006:80 \
       -v ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-supervisor.ini:/etc/supervisord.d/monitor.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-uwsgi.ini:/opt/opsany/uwsgi/monitor.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-init.py:/opt/opsany/monitor/config/__init__.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-prod.py:/opt/opsany/monitor/config/prod.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-nginx.conf:/etc/nginx/http.d/default.conf \
       -v ${INSTALL_PATH}/conf/opsany-saas/monitor/monitor-nginx-main.conf:/etc/nginx/nginx.conf \
       -v ${INSTALL_PATH}/logs/monitor:/opt/opsany/logs/monitor \
       -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
       -e OPSANY_ALERT_SYNC_TOKEN=${OPSANY_ALERT_SYNC_TOKEN} \
       -v /etc/localtime:/etc/localtime:ro \
       ${PAAS_DOCKER_REG}/opsany-saas-ce-monitor:${UPDATE_VERSION}
    
    # Django migrate
    docker exec -e BK_ENV="production" opsany-saas-ce-monitor /bin/sh -c \
    "python /opt/opsany/monitor/manage.py migrate --noinput && python /opt/opsany/monitor/manage.py createcachetable django_cache > /dev/null && python /opt/opsany/monitor/manage.py import_panels --keep-user-edit > /dev/null" >> ${SHELL_LOG} 2>&1

    # 初始化监控面板的数据源（幂等，已有则跳过）
    # 面板卡片按数据源取数，这张表升级流程原本不写 → 升完面板全是
    # 「未配置数据源」；而 Prometheus 地址口令在安装时就已注册，无须用户手填。
    docker exec -e BK_ENV="production" opsany-saas-ce-monitor /bin/sh -c     "python /opt/opsany/monitor/manage.py init_datasource --url 'http://${LOCAL_IP}:9090' --username 'admin' --password '${PROM_SERVER_PASSWD}'" >> ${SHELL_LOG} 2>&1 ||     shell_warning_log "Failed to initialize the monitor panel datasource; add Prometheus manually under Monitor > Datasource"
    docker exec -e BK_ENV="production" opsany-saas-ce-monitor /bin/sh -c     "python /opt/opsany/monitor/manage.py init_probe_node --host '${LOCAL_IP}' --port 9115" >> ${SHELL_LOG} 2>&1 ||     shell_warning_log "Failed to initialize the built-in probe node; add it manually under Monitor > Service Probe > Probe Node (${LOCAL_IP}:9115)"

    # 初始化 Prometheus 告警规则（幂等）
    # 原来只有新装流程（saas-ce-install.sh）会导这套规则，老用户升级上来告警规则
    # 是空的 —— 面板能看指标但没有一条规则在跑。init_alert_rule.py 走
    # /prom/init-alert-rule/ 接口，服务端 init=True 分支对「规则已存在」直接跳过，
    # 重复执行安全。
    # 两个路径坑，改之前先看：
    #   1. 规则目录必须在 ${CDIR} 下打（不是 CDIR/init），源路径写 ${CDIR}/init/alert-rules
    #   2. 容器内 cwd 必须是 /opt/opsany，脚本按 init/alert-rules 找规则
    #      （用 cd /opt/opsany/init/ 会拼成 init/init/alert-rules，一个都导不进去）
    if [ -d "${CDIR}/init/alert-rules" ];then
        docker cp "${CDIR}/init/alert-rules" opsany-paas-websocket:/opt/opsany/init/ >> ${SHELL_LOG} 2>&1
        docker exec opsany-paas-websocket /bin/sh -c \
            "cd /opt/opsany && python3 init/init_alert_rule.py --domain https://${DOMAIN_NAME} --paas_username admin --paas_password ${ADMIN_PASSWORD}" >> ${SHELL_LOG} 2>&1 \
            || shell_warning_log "Failed to initialize alert rules; import them manually under Monitor > Alert Rules"
    else
        shell_warning_log "${CDIR}/init/alert-rules not found, skipping alert rule initialization"
    fi


    update_saas_version monitor 基础监控 ${MONITOR_SECRET_KEY}

    # Grafana dashboard 更新已移除：Grafana 不再是默认组件，监控面板由
    # monitor 平台的自研面板承担；升级不再导入/覆盖 Grafana dashboard。

}

saas_cmp_update(){
    shell_log "======Update cmp======"

    #CMP Configure
    UPDATE_VERSION=$1
    CMP_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.cmp_secret_key)
    /bin/cp conf/opsany-saas/cmp/* ${INSTALL_PATH}/conf/opsany-saas/cmp/
    # Re-apply p8g idle-worker trims AFTER the repo templates were copied back
    # (they ship processes=16); non-p8g tiers keep their existing update path.
    opsany_worker_profile_apply_app_p8g "${INSTALL_PATH}/conf" cmp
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
    
    # Starter container
    docker pull ${PAAS_DOCKER_REG}/opsany-saas-ce-cmp:${UPDATE_VERSION}
    docker stop opsany-saas-ce-cmp && docker rm opsany-saas-ce-cmp
    docker run -d --restart=always --name opsany-saas-ce-cmp \
       -p 7007:80 \
       -v ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-supervisor.ini:/etc/supervisord.d/cmp.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-uwsgi.ini:/opt/opsany/uwsgi/cmp.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-init.py:/opt/opsany/cmp/config/__init__.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-prod.py:/opt/opsany/cmp/config/prod.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-nginx.conf:/etc/nginx/http.d/default.conf \
       -v ${INSTALL_PATH}/conf/opsany-saas/cmp/cmp-nginx-main.conf:/etc/nginx/nginx.conf \
       -v ${INSTALL_PATH}/logs/cmp:/opt/opsany/logs/cmp \
       -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
       -v /etc/localtime:/etc/localtime:ro \
       ${PAAS_DOCKER_REG}/opsany-saas-ce-cmp:${UPDATE_VERSION}
    
    # Django migrate
    docker exec -e BK_ENV="production" opsany-saas-ce-cmp /bin/sh -c \
    "python /opt/opsany/cmp/manage.py migrate --noinput && python /opt/opsany/cmp/manage.py createcachetable django_cache > /dev/null" >> ${SHELL_LOG} 2>&1


    docker exec -e BK_ENV="production" opsany-saas-ce-cmp /bin/sh -c \
    "python /opt/opsany/cmp/manage.py migrate_djcelery_tasks 2>&1 || echo '[WARN] cmp migrate_djcelery_tasks failed, see ${SHELL_LOG}'" >> ${SHELL_LOG} 2>&1

    # 补齐内置概览页面板（幂等）
    # 原来只有新装流程会建内置面板，升级从不调用 → 版本新增的内置面板
    # （如「私有云数据总览」）老用户永远拿不到，而新装用户有，两边表现不一致。
    # init_home_page_default_panel_inst 按 unique 查，已存在且有卡片就跳过，
    # 所以每次升级跑一遍是安全的。
    docker exec -e BK_ENV="production" opsany-saas-ce-cmp /bin/sh -c \
    "python /opt/opsany/cmp/manage.py init_home_page_panels" >> ${SHELL_LOG} 2>&1 \
    || shell_warning_log "Failed to add built-in overview panels (does not block the upgrade), run manually: docker exec -e BK_ENV=production opsany-saas-ce-cmp sh -c 'cd /opt/opsany/cmp && python manage.py init_home_page_panels'"

    update_saas_version cmp 云管平台 ${CMP_SECRET_KEY}
}

saas_bastion_update(){
    shell_log "======Update bastion======"

    # Bastion Configure
    UPDATE_VERSION=$1
    BASTION_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.bastion_secret_key)
    /bin/cp conf/opsany-saas/bastion/* ${INSTALL_PATH}/conf/opsany-saas/bastion/
    # Re-apply p8g idle-worker trims AFTER the repo templates were copied back
    # (they ship processes=16); non-p8g tiers keep their existing update path.
    opsany_worker_profile_apply_app_p8g "${INSTALL_PATH}/conf" bastion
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

    # Starter container
    docker pull ${PAAS_DOCKER_REG}/opsany-saas-ce-bastion:${UPDATE_VERSION}
    docker stop opsany-saas-ce-bastion && docker rm opsany-saas-ce-bastion
    docker run -d --restart=always --name opsany-saas-ce-bastion \
       -p 7008:80 \
       -v ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-supervisor.ini:/etc/supervisord.d/bastion.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-uwsgi.ini:/opt/opsany/uwsgi/bastion.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-init.py:/opt/opsany/bastion/config/__init__.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-prod.py:/opt/opsany/bastion/config/prod.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-nginx.conf:/etc/nginx/http.d/default.conf \
       -v ${INSTALL_PATH}/conf/opsany-saas/bastion/bastion-nginx-main.conf:/etc/nginx/nginx.conf \
       -v ${INSTALL_PATH}/logs:/opt/opsany/logs \
       -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
       -v /etc/localtime:/etc/localtime:ro \
       ${PAAS_DOCKER_REG}/opsany-saas-ce-bastion:${UPDATE_VERSION}
    
    # Django migrate
    docker exec -e BK_ENV="production" opsany-saas-ce-bastion /bin/sh -c \
    "python /opt/opsany/bastion/manage.py migrate --noinput && python /opt/opsany/bastion/manage.py createcachetable django_cache > /dev/null" >> ${SHELL_LOG} 2>&1
    update_saas_version bastion 堡垒机 ${BASTION_SECRET_KEY}
}

saas_devops_update(){
    shell_log "======Update devops======"

    # DevOps Configure
    UPDATE_VERSION=$1
    DEVOPS_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.devops_secret_key)
    /bin/cp conf/opsany-saas/devops/* ${INSTALL_PATH}/conf/opsany-saas/devops/
    # Re-apply p8g idle-worker trims AFTER the repo templates were copied back
    # (they ship processes=16); non-p8g tiers keep their existing update path.
    opsany_worker_profile_apply_app_p8g "${INSTALL_PATH}/conf" devops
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
    
    # Starter container   
    docker pull ${PAAS_DOCKER_REG}/opsany-saas-ce-devops:${UPDATE_VERSION}
    docker stop opsany-saas-ce-devops && docker rm opsany-saas-ce-devops
    docker run -d --restart=always --name opsany-saas-ce-devops \
       -p 7009:80 \
       -v ${INSTALL_PATH}/conf/opsany-saas/devops/devops-supervisor.ini:/etc/supervisord.d/devops.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/devops/devops-uwsgi.ini:/opt/opsany/uwsgi/devops.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/devops/devops-init.py:/opt/opsany/devops/config/__init__.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/devops/devops-prod.py:/opt/opsany/devops/config/prod.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/devops/devops-nginx.conf:/etc/nginx/http.d/default.conf \
       -v ${INSTALL_PATH}/conf/opsany-saas/devops/devops-nginx-main.conf:/etc/nginx/nginx.conf \
       -v ${INSTALL_PATH}/logs:/opt/opsany/logs \
       -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
       -v /etc/localtime:/etc/localtime:ro \
       ${PAAS_DOCKER_REG}/opsany-saas-ce-devops:${UPDATE_VERSION}
        # Django migrate
    docker exec -e BK_ENV="production" opsany-saas-ce-devops /bin/sh -c \
    "python /opt/opsany/devops/manage.py migrate --noinput && python /opt/opsany/devops/manage.py createcachetable django_cache > /dev/null" >> ${SHELL_LOG} 2>&1
    update_saas_version devops 应用平台 ${DEVOPS_SECRET_KEY}
}

saas_pipeline_update(){
    shell_log "======Update pipeline======"
    # Modify configuration
    /bin/cp -r ./conf/opsany-saas/pipeline/* ${INSTALL_PATH}/conf/opsany-saas/pipeline/
    # Re-apply p8g idle-worker trims AFTER the repo templates were copied back
    # (they ship processes=16); non-p8g tiers keep their existing update path.
    opsany_worker_profile_apply_app_p8g "${INSTALL_PATH}/conf" pipeline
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

    # Starter container
    docker pull ${PAAS_DOCKER_REG}/opsany-saas-ce-pipeline:${UPDATE_VERSION}
    docker stop opsany-saas-ce-pipeline && docker rm opsany-saas-ce-pipeline
    docker run -d --restart=always --name opsany-saas-ce-pipeline \
       -p 7017:80 \
       -v ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-supervisor.ini:/etc/supervisord.d/pipeline.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-uwsgi.ini:/opt/opsany/uwsgi/pipeline.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-init.py:/opt/opsany/pipeline/config/__init__.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-prod.py:/opt/opsany/pipeline/config/prod.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-nginx.conf:/etc/nginx/http.d/default.conf \
       -v ${INSTALL_PATH}/conf/opsany-saas/pipeline/pipeline-nginx-main.conf:/etc/nginx/nginx.conf \
       -v ${INSTALL_PATH}/logs/pipeline:/opt/opsany/logs/pipeline \
       -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
       -v /etc/localtime:/etc/localtime:ro \
       ${PAAS_DOCKER_REG}/opsany-saas-ce-pipeline:${UPDATE_VERSION}
    
    # Django migrate
    docker exec -e BK_ENV="production" opsany-saas-ce-pipeline /bin/sh -c \
    "python /opt/opsany/pipeline/manage.py migrate --noinput && python /opt/opsany/pipeline/manage.py createcachetable django_cache > /dev/null" >> ${SHELL_LOG} 2>&1
    update_saas_version pipeline 流水线 ${PIPELINE_SECRET_KEY}
}

saas_deploy_update(){
    shell_log "======Update deploy======"
    # Modify configuration
    /bin/cp -r ./conf/opsany-saas/deploy/* ${INSTALL_PATH}/conf/opsany-saas/deploy/
    # Re-apply p8g idle-worker trims AFTER the repo templates were copied back
    # (they ship processes=16); non-p8g tiers keep their existing update path.
    opsany_worker_profile_apply_app_p8g "${INSTALL_PATH}/conf" deploy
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

    # Starter container
    docker pull ${PAAS_DOCKER_REG}/opsany-saas-ce-deploy:${UPDATE_VERSION}
    docker stop opsany-saas-ce-deploy && docker rm opsany-saas-ce-deploy
    docker run -d --restart=always --name opsany-saas-ce-deploy \
       -p 7018:80 \
       -v ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-supervisor.ini:/etc/supervisord.d/deploy.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-uwsgi.ini:/opt/opsany/uwsgi/deploy.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-init.py:/opt/opsany/deploy/config/__init__.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-prod.py:/opt/opsany/deploy/config/prod.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-nginx.conf:/etc/nginx/http.d/default.conf \
       -v ${INSTALL_PATH}/conf/opsany-saas/deploy/deploy-nginx-main.conf:/etc/nginx/nginx.conf \
       -v ${INSTALL_PATH}/logs/deploy:/opt/opsany/logs/deploy \
       -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
       -v /etc/localtime:/etc/localtime:ro \
       ${PAAS_DOCKER_REG}/opsany-saas-ce-deploy:${UPDATE_VERSION}
    
    # Django migrate
    docker exec -e BK_ENV="production" opsany-saas-ce-deploy /bin/sh -c \
    "python /opt/opsany/deploy/manage.py migrate --noinput && python /opt/opsany/deploy/manage.py createcachetable django_cache > /dev/null" >> ${SHELL_LOG} 2>&1


    docker exec -e BK_ENV="production" opsany-saas-ce-deploy /bin/sh -c \
    "python /opt/opsany/deploy/manage.py migrate_workflow_to_mysql 2>&1 || echo '[WARN] deploy migrate_workflow_to_mysql failed, see ${SHELL_LOG}'" >> ${SHELL_LOG} 2>&1

    update_saas_version deploy 持续部署 ${DEPLOY_SECRET_KEY}
}

saas_repo_update(){
    shell_log "======Update repo======"
    # Modify configuration
    /bin/cp -r ./conf/opsany-saas/repo/* ${INSTALL_PATH}/conf/opsany-saas/repo/
    # Re-apply p8g idle-worker trims AFTER the repo templates were copied back
    # (they ship processes=16); non-p8g tiers keep their existing update path.
    opsany_worker_profile_apply_app_p8g "${INSTALL_PATH}/conf" repo
    REPO_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.repo_secret_key)
    # repo Configure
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

    # Starter container
    docker pull ${PAAS_DOCKER_REG}/opsany-saas-ce-repo:${UPDATE_VERSION}
    docker stop opsany-saas-ce-repo && docker rm opsany-saas-ce-repo
    docker run -d --restart=always --name opsany-saas-ce-repo \
       -p 7020:80 \
       -v ${INSTALL_PATH}/conf/opsany-saas/repo/repo-supervisor.ini:/etc/supervisord.d/repo.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/repo/repo-uwsgi.ini:/opt/opsany/uwsgi/repo.ini \
       -v ${INSTALL_PATH}/conf/opsany-saas/repo/repo-init.py:/opt/opsany/repo/config/__init__.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/repo/repo-prod.py:/opt/opsany/repo/config/prod.py \
       -v ${INSTALL_PATH}/conf/opsany-saas/repo/repo-nginx.conf:/etc/nginx/http.d/default.conf \
       -v ${INSTALL_PATH}/conf/opsany-saas/repo/repo-nginx-main.conf:/etc/nginx/nginx.conf \
       -v ${INSTALL_PATH}/logs:/opt/opsany/logs \
       -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
       -v /etc/localtime:/etc/localtime:ro \
       ${PAAS_DOCKER_REG}/opsany-saas-ce-repo:${UPDATE_VERSION}
    
    # Django migrate
    docker exec -e BK_ENV="production" opsany-saas-ce-repo /bin/sh -c \
    "python /opt/opsany/repo/manage.py migrate --noinput && python /opt/opsany/repo/manage.py createcachetable django_cache > /dev/null" >> ${SHELL_LOG}
    update_saas_version repo 制品仓库 ${REPO_SECRET_KEY}
}


saas_code_update(){
    shell_log "======Update code======"

    # Dashboard Configure
    UPDATE_VERSION=$1
    CODE_SECRET_KEY=$(cat ${INSTALL_PATH}/conf/.code_secret_key)
    mkdir -p ${INSTALL_PATH}/conf/opsany-saas/code
    /bin/cp conf/opsany-saas/code/* ${INSTALL_PATH}/conf/opsany-saas/code/
    # Go edition config: render code-config.json with sed and mount it into the container (same as the Django edition, template is JSON instead of .py)
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-saas/code/code-config.json
    sed -i "s/PAAS_ESB_IP/${PAAS_ESB_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/code/code-config.json
    sed -i "s/PAAS_LOGIN_IP/${PAAS_LOGIN_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/code/code-config.json
    sed -i "s/CODE_SECRET_KEY/${CODE_SECRET_KEY}/g" ${INSTALL_PATH}/conf/opsany-saas/code/code-config.json
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-saas/code/code-config.json
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-saas/code/code-config.json
    sed -i "s/MYSQL_OPSANY_CODE_PASSWORD/${MYSQL_OPSANY_CODE_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-saas/code/code-config.json

    # Git bare repo data dir (the Go edition keeps repos inside the container, so it must be persisted -- without the mount all repos are lost)
    mkdir -p ${INSTALL_PATH}/code-volume/git

    # Starter container
    docker pull ${PAAS_DOCKER_REG}/opsany-saas-ce-code:${UPDATE_VERSION}
    docker stop opsany-saas-ce-code && docker rm opsany-saas-ce-code
    # NOTE Go edition: config comes from the mounted code-config.json (no -e env vars); uwsgi.ini / init.py / prod.py / uploads are no longer mounted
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
       ${PAAS_DOCKER_REG}/opsany-saas-ce-code:${UPDATE_VERSION}

    # No migrate step needed -- the Go binary runs AutoMigrate on startup
    update_saas_version code 代码仓库 ${CODE_SECRET_KEY}
}

# $1 app_code, $2 app_name, $3 secret_key
update_saas_version(){
      docker exec opsany-paas-websocket /bin/sh -c "python3 /opt/opsany/saas/register_online_saas.py --paas_domain https://${DOMAIN_NAME} --username admin --password ${ADMIN_PASSWORD} --saas_app_code $1 --saas_app_name $2 --saas_app_version ${UPDATE_VERSION} --saas_app_secret_key $3 --is_update true"
}

# 插件中心 Agent 插件包初始化（幂等：新装、升级、重复执行都安全）
# 做五件事：解压离线包 → 历史布局补位到标准布局 → 对齐安装脚本 →
#           按 uploads/agent 真实文件补齐 control 库台账 → 按上线门槛体检
# 插件集由 PLUGIN_EDITION 控制：默认 ce（社区版），企业版入口脚本会传 ee。
# 全部逻辑在 ../saas/init_agent_packages.py 里，这里只负责选执行通道：
#   宿主机有 python3 就直接跑；没有就 docker cp 进 control 容器用 --in-container 跑
agent_package_init(){
    shell_log "======Update: Agent Package======"
    cd ${CDIR}
    local agent_py="../saas/init_agent_packages.py"
    if [ ! -f "${agent_py}" ];then
        shell_warning_log "${agent_py} not found, skip agent package init"
        return 0
    fi
    if command -v python3 >/dev/null 2>&1;then
        python3 ${agent_py} --edition ${PLUGIN_EDITION:-ce} --upload-dir ${INSTALL_PATH}/uploads --public-base ${OPSANT_PUBLIC_BASE:-http://${LOCAL_IP}:8010} 2>&1 | tee -a ${SHELL_LOG}
    else
        docker cp ${agent_py} opsany-saas-ce-control:/tmp/init_agent_packages.py
        # 权威脚本目录一起送进去，否则容器内找不到 deploy/agent-plugins，脚本对齐会被跳过
        local script_arg=""
        if [ -d ../deploy/agent-plugins ];then
            docker exec opsany-saas-ce-control rm -rf /tmp/agent-plugins
            docker cp ../deploy/agent-plugins opsany-saas-ce-control:/tmp/agent-plugins
            script_arg="--script-source /tmp/agent-plugins"
        fi
        docker exec -e BK_ENV=production opsany-saas-ce-control \
            python /tmp/init_agent_packages.py --in-container --edition ${PLUGIN_EDITION:-ce} \
            --upload-dir /opt/opsany/uploads ${script_arg} --public-base ${OPSANT_PUBLIC_BASE:-http://${LOCAL_IP}:8010} 2>&1 | tee -a ${SHELL_LOG}
    fi
}


# Main
# 平台间告警导出鉴权 token（复用 .passwd_env 里的值，首次没有就生成）
ensure_alert_sync_token(){
    if [ -z "${OPSANY_ALERT_SYNC_TOKEN}" ] && [ -f "${INSTALL_PATH}/conf/.passwd_env" ]; then
        OPSANY_ALERT_SYNC_TOKEN=$(grep '^OPSANY_ALERT_SYNC_TOKEN=' ${INSTALL_PATH}/conf/.passwd_env 2>/dev/null | head -1 | cut -d= -f2-)
    fi
    if [ -z "${OPSANY_ALERT_SYNC_TOKEN}" ]; then
        OPSANY_ALERT_SYNC_TOKEN=$(openssl rand -hex 32)
        mkdir -p ${INSTALL_PATH}/conf
        echo "OPSANY_ALERT_SYNC_TOKEN=${OPSANY_ALERT_SYNC_TOKEN}" >> ${INSTALL_PATH}/conf/.passwd_env
        chmod 600 ${INSTALL_PATH}/conf/.passwd_env 2>/dev/null
    fi
    export OPSANY_ALERT_SYNC_TOKEN
}

# 数据权限迁移（rbac 数据权限 V2）
#   1) 把 cmdb 旧「资源授权」迁移到 rbac（命令内部有一次性闸门：已有成功记录就跳过，
#      避免每次升级都用 cmdb 原值覆盖 rbac 侧做过的修改；需要重跑加 --force）
#   2) 迁移完成后让 cmdb 落「已迁移」标记 → 判定来源自动切到 rbac
#   失败只告警，不中断升级；可手工执行 ./opsany-ce-update.sh data-auth 重试
data_auth_migrate(){
    if ! docker ps --format '{{.Names}}' | grep -q '^opsany-saas-ce-rbac$'; then
        return 0
    fi
    if ! docker exec opsany-saas-ce-rbac /bin/sh -c \
        "test -f /opt/opsany/rbac/rbac/management/commands/import_data_auth_from_cmdb.pyc -o -f /opt/opsany/rbac/rbac/management/commands/import_data_auth_from_cmdb.py"; then
        shell_warning_log "rbac image has no data-permission migration command, skipping (normal for older-version upgrades)"
        return 0
    fi
    shell_log "======Data Auth Migration======"
    docker exec -e BK_ENV=production opsany-saas-ce-rbac /bin/sh -c \
        "cd /opt/opsany/rbac && python manage.py import_data_auth_from_cmdb --apply --source-version ${UPDATE_VERSION:-unknown}" 2>&1 | tee -a ${SHELL_LOG}
    MIGRATE_RC=${PIPESTATUS[0]}
    if [ "${MIGRATE_RC}" -eq 0 ]; then
        if docker exec -e BK_ENV=production opsany-saas-ce-cmdb /bin/sh -c \
            "cd /opt/opsany/cmdb && python manage.py sync_data_auth_status" >> ${SHELL_LOG} 2>&1; then
            shell_log "Data permission migration completed, decision source switched to rbac"
        else
            shell_warning_log "Failed to sync decision source, run manually: docker exec -e BK_ENV=production opsany-saas-ce-cmdb sh -c 'cd /opt/opsany/cmdb && python manage.py sync_data_auth_status'"
        fi
    else
        shell_warning_log "Data permission migration failed (does not block the upgrade), retry manually: ./opsany-ce-update.sh data-auth"
    fi
}

# Only PaaS / SaaS containers read the uWSGI ini files rendered by the memory-tiered
# worker profile. Infrastructure containers (redis/mysql/guacd/openresty/prometheus)
# and data-only actions (data-auth) are unrelated to it, so skip rendering and the
# profile log output for them.
worker_profile_needed(){
    case "$1" in
        paas|paas-all|login|esb|appengine|websocket|proxy|opsant|all|base|dev|rbac|workbench|cmdb|control|job|cmp|bastion|monitor|devops|pipeline|deploy|repo|code|mcp)
            return 0 ;;
        *)
            return 1 ;;
    esac
}

main(){
    # Render the mounted conf for this host's memory tier BEFORE any container is
    # replaced. PaaS update branches copy the repo ini templates back over the mounted
    # conf, so they re-apply right after their own cp (see below); this front pass also
    # covers branches that copy no ini and hosts upgrading from a pre-profile install.
    if worker_profile_needed "$1"; then
        opsany_worker_profile_apply "${INSTALL_PATH}/conf"
    fi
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
        saas_monitor_update $2
        data_auth_migrate
		;;
    paas)
        paas_update $2
        ;;
    paas-all)
        # PaaS 5 个基础服务版本始终一致，一次全量更新
        paas_update $2
        login_update $2
        appengine_update $2
        esb_update $2
        websocket_update $2
        ;;
    guacd)
        guacd_update $2
        ;;
    redis)
        redis_update $2
        ;;
    mysql)
        mysql_update $2
        ;;
    mongodb)
        mongodb_update $2
        ;;
    openresty)
        openresty_update $2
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
    prometheus)
        prometheus_update
        ;;

    proxy)
        proxy_update $2
        ;;
    opsant)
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
    mcp)
        mcp_update $2
	    ;;
    bastion)
        saas_bastion_update $2
	    ;;
    websocket)
        websocket_update $2
        ;;
    ops)
	    saas_rbac_update $2
	    saas_workbench_update $2
	    saas_cmdb_update $2
	    saas_control_update $2
	    saas_job_update $2
	    saas_cmp_update $2
	    saas_bastion_update $2
        saas_monitor_update $2
        mcp_update $2
        data_auth_migrate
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
        mcp_update $2
        # 先升级 OpenResty 到 1.31.1.1-alpine（释放 8012），再升级 OpsAnt（Agent Mesh 需要 8012）
        openresty_update "1.31.1.1-alpine"
        proxy_update $2
        ;;
	help|*)
	    echo $"Usage: $0 {(paas|paas-all|login|esb|appengine|proxy|opsant|websocket|prometheus|rbac|workbench|cmdb|control|job|cmp|bastion|base|monitor|devops|mcp|openresty|guacd|redis|mysql|mongodb|all|help) version}"
	    ;;
    esac
    # Final idempotent pass: catches any conf copied after the front pass above.
    # Containers replaced by this run already mounted the correct values (the front
    # pass plus per-branch re-apply run BEFORE their docker run); only services this
    # upgrade did NOT restart still need a restart to pick up changed ini files.
    if worker_profile_needed "$1"; then
        opsany_worker_profile_apply "${INSTALL_PATH}/conf" quiet
        shell_warning_log "Worker profile applied to mounted conf; containers replaced by this upgrade already read it, other running services pick it up on their next restart."
    fi
}

main $1 $2
