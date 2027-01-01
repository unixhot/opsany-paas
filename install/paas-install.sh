#!/bin/bash
#******************************************
# Author:       Jason Zhao
# Email:        zhaoshundong@opsany.com
# Organization: OpsAny https://www.opsany.com/
# Description:  OpsAny PaaS Install Script
#******************************************

# Shell Environment Variables
CDIR=$(pwd)
SHELL_NAME="paas-install.sh"
SHELL_LOG="${CDIR}/${SHELL_NAME}.log"
PAAS_VERSION=4.0.5

# Memory-tiered worker profiles + install memory gates (shipped in install/).
# shellcheck source=./worker-profile.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/worker-profile.sh"

# Shell Log Record
shell_log(){
    LOG_INFO=$1
    echo -e "\033[32m---------------- $(date "+%Y-%m-%d-%H-%M") ${SHELL_NAME} : ${LOG_INFO} ----------------\033[0m"
    echo "$(date "+%Y-%m-%d-%H-%M") ${SHELL_NAME} : ${LOG_INFO}" >> ${SHELL_LOG}
}

shell_warning_log(){
    LOG_INFO=$1
    echo -e "\033[33m---------------- $(date "+%Y-%m-%d-%H-%M") ${SHELL_NAME} : ${LOG_INFO} ----------------\033[0m"
    echo "$(date "+%Y-%m-%d-%H-%M") ${SHELL_NAME} : ${LOG_INFO}" >> ${SHELL_LOG}
}

shell_error_log(){
    LOG_INFO=$1
    echo -e "\033[31m---------------- $(date "+%Y-%m-%d-%H-%M") ${SHELL_NAME} : ${LOG_INFO} ----------------\033[0m"
    echo "$(date "+%Y-%m-%d-%H-%M") ${SHELL_NAME} : ${LOG_INFO}" >> ${SHELL_LOG}
}

# ===================== Host Dependency Check =====================
# Commands this script and saas-ce-install.sh invoke ON THE HOST. Everything else
# (python3, mysql server, redis, mongo, nginx ...) runs inside containers and MUST NOT be
# required here.
#
#   docker              -> run / exec / cp / pull / restart
#   sed, grep, awk      -> rewrite the mounted config templates, read .passwd_env
#   cat, head, tr       -> generate passwords and secret keys from /dev/urandom
#   mkdir, cp, mv, rm   -> lay out ${INSTALL_PATH}, copy conf/, drop temp files
#   chmod, date, sleep  -> permissions, log timestamps, wait for MySQL to come up
#   openssl             -> self-signed server certificate, all random secrets
#                          (SECRET_KEY / ESB_TOKEN / Consul ACL token)
#   （MySQL 客户端不再要求宿主机安装：建库 / 建用户 / 授权 / 导入 SQL 全部在
#     mysql 容器内执行，见 mysql_exec / mysql_import，宿主机只需要 docker）
#   tar, wget           -> download the agent package and unpack release archives
#                          (saas-ce-install.sh)
#
# Secret format rule -- do NOT change these to `openssl rand -hex 18` or `-hex 32`.
# SaaS app secrets are validated as UUIDs: paas/saas/views.py:_save_bk_app_token() writes
# them into engine.BkAppToken.key, which is a models.UUIDField, so Django runs
# uuid.UUID(hex=value) before saving. Only two forms pass that check:
#   32 hex chars   -> UUID compact form (16 bytes, 128 bit)  <-- what we generate
#   8-4-4-4-12     -> the classic dashed UUID (uuid -v4 output)
# 36 plain hex chars (openssl rand -hex 18) matches the varchar(36) width but is NOT a
# valid UUID -> "badly formed hexadecimal UUID string" and the whole SaaS registration
# aborts. 64 chars (hex 32) additionally overflows paas_app.auth_token varchar(36).
# Django SECRET_KEY values are separate: 50 chars from /dev/urandom (Django W009 wants >=50).
REQUIRED_CMDS="bash docker sed grep awk cat head tr mkdir cp mv rm chmod date sleep openssl tar wget"

check_dependencies(){
    shell_log "======Check Host Dependencies======"
    local missing="" found="" docker_hint="" count=0
    for cmd in ${REQUIRED_CMDS}; do
        if command -v "${cmd}" > /dev/null 2>&1; then
            found="${found} ${cmd}"
            count=$((count + 1))
        else
            missing="${missing} ${cmd}"
        fi
    done

    # setenforce is only used on RedHat-family hosts, where SELinux is present by default.
    if [ -f /etc/redhat-release ]; then
        if command -v setenforce > /dev/null 2>&1; then
            found="${found} setenforce"
            count=$((count + 1))
        else
            missing="${missing} setenforce"
        fi
    fi

    # /etc/localtime is bind-mounted into every container. When the file is missing,
    # Docker creates an empty directory instead, which breaks the container timezone.
    if [ -f /etc/localtime ]; then
        found="${found} /etc/localtime"
        count=$((count + 1))
    else
        missing="${missing} /etc/localtime"
    fi

    # The docker CLI alone is not enough, the daemon must be reachable as well.
    if docker info > /dev/null 2>&1; then
        found="${found} docker-daemon"
        count=$((count + 1))
    else
        missing="${missing} docker-daemon"
        docker_hint="docker daemon is not reachable: not running, or this user lacks permission"
    fi

    # Print once, after every check has run. Ten-odd per-line [ OK ] entries pushed the
    # warnings that actually mattered off the screen, and the whole list on one line is
    # what an operator copies into a ticket anyway.
    if [ -n "${missing}" ]; then
        shell_warning_log "  [MISS]${missing}"
        if [ -n "${docker_hint}" ]; then
            shell_error_log "  ${docker_hint}"
        fi
        shell_error_log "Dependency check FAILED. Install the missing items and run this script again. Nothing was modified."
        exit 1
    fi
    shell_log "  [ OK ] ${count} checks:${found}"
    shell_log "======Check Host Dependencies: PASSED======"
}

# Only the real install action needs these tools; `help` must not print a check report.
if [ "${1:-}" = "install" ]; then
    check_dependencies || exit 1
    check_memory || exit 1
fi

# Install Check
if [ ! -f ./install.config ];then
      shell_error_log "Please Copy install.config and Change: cp install.config.example install.config"
      exit
else
    PRESTR='Ops'
    STR=`head /dev/urandom | tr -dc A-Za-z0-9 | head -c 5`
    NUM=`echo $RANDOM`
    NEW_PASSWORD=$PRESTR$STR$NUM
    sed -i "s/INIT_PASSWORD/${NEW_PASSWORD}/g" install.config
    source ./install.config
fi

# paas-install.sh is a first-time-only installer.
# It creates ${INSTALL_PATH} together with every config file and data volume underneath,
# and regenerates PAAS_SECRET_KEY / ESB_TOKEN / all SaaS secrets on the way. Running it a
# second time on an existing deployment invalidates every session and breaks the platform,
# so it must refuse to start when the install directory is already there.
check_install_path(){
    if [ -z "${INSTALL_PATH}" ];then
        shell_error_log "INSTALL_PATH is empty. Please set INSTALL_PATH in install.config first."
        exit 1
    fi
    if [ -d "${INSTALL_PATH}" ];then
        shell_error_log "Install directory already exists: ${INSTALL_PATH}"
        shell_error_log "OpsAny PaaS is already installed on this host."
        shell_error_log "paas-install.sh cannot be executed again. Choose one of:"
        shell_error_log "  1) Upgrade the existing deployment : ./opsany-ce-update.sh"
        shell_error_log "  2) Reinstall from scratch           : back up your data, then remove ${INSTALL_PATH} manually"
        exit 1
    fi
}

# Create Self-signed Server Certificate
ssl_make(){
    shell_log "======Init: Create Self-signed Server Certificate======"
    # create dir for ssl
    if [ ! -d ./conf/nginx-conf.d/ssl ];then
      mkdir -p ./conf/nginx-conf.d/ssl
    fi
    cp ./conf/openssl.cnf ./conf/nginx-conf.d/ssl/
    cd ./conf/nginx-conf.d/ssl
    openssl genrsa -des3 -passout pass:opsany -out $DOMAIN_NAME.key 2048 >/dev/null 2>&1

    #Create server certificate signing request
    SUBJECT="/C=CN/ST=BeiJing/L=BeiJing/O=BeiJing/OU=OpsAny/CN=OpsAny"
    openssl req -new -passin pass:opsany -subj $SUBJECT -key $DOMAIN_NAME.key -out $DOMAIN_NAME.csr >/dev/null 2>&1

    #Remove password
    mv $DOMAIN_NAME.key $DOMAIN_NAME.origin.key
    openssl rsa -passin pass:opsany -in $DOMAIN_NAME.origin.key  -out $DOMAIN_NAME.key >/dev/null 2>&1

    #Sign SSL certificate
    openssl x509 -req -days 3650 -extfile openssl.cnf -extensions 'v3_req'  -in $DOMAIN_NAME.csr -signkey $DOMAIN_NAME.key -out $DOMAIN_NAME.crt >/dev/null 2>&1
    openssl x509 -in ${DOMAIN_NAME}.crt -out ${DOMAIN_NAME}.pem -outform PEM >/dev/null 2>&1
    mv ${DOMAIN_NAME}.pem ${DOMAIN_NAME}.origin.pem
    cat ${DOMAIN_NAME}.key ${DOMAIN_NAME}.origin.pem > ${DOMAIN_NAME}.pem
    rm -f ./conf/openssl.cnf
}


# Check Install requirement
install_check(){
  shell_warning_log "======Begin: Getting started is the first step to success.======"
  if [ -f /etc/redhat-release ];then
      setenforce 0
  fi
}

# Install Initialize
opsany_init(){
    shell_log "======Init: Install Init======"
    mkdir -p ${INSTALL_PATH}/{uploads/guacamole,uploads/workbench/icon,conf,esb,logs/proxy,saas/apps,saas/saasapp,proxy-volume/certs,proxy-volume/pki,proxy-volume/srv/pillar,proxy-volume/srv/salt,proxy-volume/etc,paasagent-volume,redis-volume,mongodb-volume,mysql-volume,st2-volume,grafana-volume/plugins,grafana-volume/data}
    mkdir -p ${INSTALL_PATH}/{prometheus-volume/conf,prometheus-volume/data,consul-volume/data,consul-volume/config,uploads/prometheus-config/rules,prometheus-volume/template,prometheus-volume/alertmanager}
    cd $CDIR
    /bin/cp -r ../install/conf ${INSTALL_PATH}/
    # Render the mounted conf for this host's memory tier BEFORE any container starts.
    opsany_worker_profile_apply "${INSTALL_PATH}/conf"
    # MySQL reads its cnf only on container startup, so render it here at install time
    # (the mysql upgrade branch also renders it before rebuilding the container).
    opsany_mysql_profile_apply "${INSTALL_PATH}/conf"
    /bin/cp -r ../install/init ${INSTALL_PATH}/
    /bin/cp -r ./uploads/* ${INSTALL_PATH}/uploads/
    /bin/cp -r ../paas-ce/saas/saas-logo/* ${INSTALL_PATH}/uploads/workbench/icon/
    /bin/cp -r ./conf/prometheus/* ${INSTALL_PATH}/prometheus-volume/conf/
    /bin/cp conf/consul.hcl ${INSTALL_PATH}/consul-volume/config/
    chmod -R 777 ${INSTALL_PATH}/prometheus-volume/
    chmod -R 777 ${INSTALL_PATH}/uploads/guacamole

    ## init for esb
    /bin/cp -r ../paas-ce/paas/esb/components/generic/apis/ ${INSTALL_PATH}/esb/
    
    ## init for saltstack 
    /bin/cp -a ${CDIR}/../install/conf/salt ${INSTALL_PATH}/proxy-volume/etc/
    /bin/cp -a ${CDIR}/../install/conf/salt/certs/* ${INSTALL_PATH}/proxy-volume/certs/

    # init for redis
    /bin/cp ${CDIR}/../install/conf/redis/redis.conf ${INSTALL_PATH}/redis-volume/
    sed -i "s/"REDIS_SERVER_PASSWORD"/"${REDIS_SERVER_PASSWORD}"/g" ${INSTALL_PATH}/redis-volume/redis.conf

    ## SaltStack 兼容标记：全新安装默认不启动 salt-master（新版走 OpsMini/Ansible 纳管）。
    ## 0=不启用；老环境没有该文件，升级脚本按 1（保留 salt）处理。
    ## 需要 salt 的老用户可执行 install/salt-switch.sh enable 即开即用。
    echo 0 > ${INSTALL_PATH}/conf/.salt_enabled
    chmod 600 ${INSTALL_PATH}/conf/.salt_enabled
    shell_log "SaltStack disabled by default on fresh install (install/salt-switch.sh enable to turn on)"
}

# PaaS Share Service Start
paas_install(){
    # Redis
    shell_log "======Base Service: Start Redis======"
    docker run -d --ulimit nofile=64000:64000 --restart=always --name opsany-base-redis \
    -p 6379:6379 -v ${INSTALL_PATH}/redis-volume:/data \
    -v ${INSTALL_PATH}/redis-volume/redis.conf:/data/redis.conf \
    -v /etc/localtime:/etc/localtime:ro \
    ${PAAS_DOCKER_REG}/redis:7.2.14-alpine redis-server /data/redis.conf
    #${PAAS_DOCKER_REG}/redis:6.2.19-alpine redis-server /data/redis.conf
    
    # MySQL
    shell_log "======Base Service: Start MySQL======"
    docker run -d --ulimit nofile=64000:64000 --restart=always --name opsany-base-mysql \
    -e MYSQL_ROOT_PASSWORD="$MYSQL_ROOT_PASSWORD" \
    -p 3306:3306 -v ${INSTALL_PATH}/mysql-volume:/var/lib/mysql \
    -v ${INSTALL_PATH}/conf/mysqld.cnf:/etc/mysql/conf.d/mysqld.cnf \
    -v ${INSTALL_PATH}/logs:/var/log/mysql \
    -v /etc/localtime:/etc/localtime:ro \
    ${PAAS_DOCKER_REG}/mysql:8.4.10 --character-set-server=utf8 --collation-server=utf8_general_ci
    #${PAAS_DOCKER_REG}/mysql:8.0.30 --character-set-server=utf8 --collation-server=utf8_general_ci
    #${PAAS_DOCKER_REG}/mysql:5.6.50 --character-set-server=utf8 --collation-server=utf8_general_ci
    
    # nofile 必须显式放开：不给 --ulimit 时容器继承 dockerd 默认软限制 1024，
    # MongoDB（WiredTiger）集合一多就 EMFILE -> WT_PANIC -> 进程 abort（Got signal 6），
    # 应用侧表现为 pymongo.errors.AutoReconnect: connection closed，页面 500。
    # MongoDB 官方建议 >= 64000；MySQL 表多、Redis 客户端多时同理。
    # 存量环境（已装好的）升级时用 ./opsany-ce-update.sh mongodb 4.4.1-bionic 重建（带 ulimit）。
    # MongoDB
    shell_log "======Base Service: Start MongoDB======"
    docker run -d --ulimit nofile=64000:64000 --restart=always --name opsany-base-mongodb \
    -e MONGO_INITDB_ROOT_USERNAME="$MONGO_INITDB_ROOT_USERNAME" \
    -e MONGO_INITDB_ROOT_PASSWORD="$MONGO_INITDB_ROOT_PASSWORD" \
    -p 27017:27017 -e TZ=Asia/Shanghai -v ${INSTALL_PATH}/mongodb-volume:/data/db \
    ${PAAS_DOCKER_REG}/mongo:4.4.1-bionic
    
    # Guacd
    shell_log "======Base Service: Start Guacd======"
    docker run -d --restart=always --name opsany-base-guacd \
    -p 4822:4822 \
    -v ${INSTALL_PATH}/uploads/guacamole:/srv/guacamole \
    -v /etc/localtime:/etc/localtime:ro \
    ${PAAS_DOCKER_REG}/guacd:1.6.0
}

# MySQL 客户端封装：建库 / 建用户 / 导入 SQL 全部走容器，宿主机不需要 mysql 客户端
# shellcheck source=./mysql-client.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/mysql-client.sh"


# MySQL Initialize
mysql_init(){
    shell_log "======Base Service: MySQL Initialize======"
    sleep 15
    cd ${CDIR}/../install/
    # 不再需要把 init/ 拷进容器：mysql_import 用 stdin 重定向直接从宿主机文件读取，
    # 本机与外部库两种模式路径完全一致。
    # Check MySQL Status
    max_attempts=60
    attempt=0
    while [ $attempt -lt $max_attempts ]; do
        shell_log "Trying to connect to mysql..."
        if mysql_ping; then
            shell_log "MySQL has started."
            break
        else
            shell_log "The MySQL service is not started. Wait 10 seconds and try again."
            sleep 10
            attempt=$((attempt + 1))
        fi
    done
    # 5 条 DDL 合并成一次调用：本机模式省 4 次 docker exec，外部模式省 4 次容器启动。
    # 密码由脚本生成为 [A-Za-z0-9] 组合，单引号包裹是安全的。
    mysql_exec -e "CREATE DATABASE IF NOT EXISTS opsany_paas DEFAULT CHARACTER SET utf8 COLLATE utf8_general_ci;
CREATE DATABASE IF NOT EXISTS opsany_proxy DEFAULT CHARACTER SET utf8 COLLATE utf8_general_ci;
CREATE USER IF NOT EXISTS opsany@'%' IDENTIFIED BY '${MYSQL_OPSANY_PASSWORD}';
GRANT ALL ON opsany_paas.* TO opsany@'%';
GRANT ALL ON opsany_proxy.* TO opsany@'%';"
    mysql_import opsany_paas init/opsany-paas.sql
    mysql_import opsany_paas ./init/esb-init/esb_api_doc.sql
    mysql_import opsany_paas ./init/esb-init/esb_channel.sql
    mysql_import opsany_paas ./init/esb-init/esb_component_system.sql
}

# PaaS Service Start
paas_start(){
    # paas service
    shell_log "======PaaS Service: Start paas Service======"
    # PaaS Config
    PAAS_SECRET_KEY=$(cat /dev/urandom | LC_ALL=C tr -dc 'a-zA-Z0-9' | head -c 50)
    ESB_TOKEN=$(openssl rand -hex 16)
    # paas 与 appengine 共享的 /v1/ 部署引擎 API token
    ENGINE_API_TOKEN=$(openssl rand -hex 24)
    sed -i "s/PAAS_LOGIN_IP/${PAAS_LOGIN_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas
    sed -i "s/PAAS_APPENGINE_IP/${PAAS_APPENGINE_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas
    sed -i "s/LOCAL_IP/${LOCAL_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas
    sed -i "s/MYSQL_OPSANY_PASSWORD/${MYSQL_OPSANY_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas
    sed -i "s/SECRET_KEY = '.*'/SECRET_KEY = '$PAAS_SECRET_KEY'/g" ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas
    sed -i "s/ESB_TOKEN = '.*'/ESB_TOKEN = '$ESB_TOKEN'/g" ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas
    sed -i "s/ENGINE_API_TOKEN = '.*'/ENGINE_API_TOKEN = '$ENGINE_API_TOKEN'/g" ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas

    docker pull ${PAAS_DOCKER_REG}/opsany-paas-paas:${PAAS_VERSION}
    docker run -d --restart=always --name opsany-paas-paas \
    -p 8001:8001 -v ${INSTALL_PATH}/logs:/opt/opsany/logs \
    -v ${INSTALL_PATH}/conf/opsany-paas/paas/settings_production.py.paas:/opt/opsany/paas/paas/conf/settings_production.py \
    -v ${INSTALL_PATH}/conf/opsany-paas/paas/paas.ini:/etc/supervisord.d/paas.ini \
    -v /etc/localtime:/etc/localtime:ro \
    ${PAAS_DOCKER_REG}/opsany-paas-paas:${PAAS_VERSION}

    # paas 自身的 Django 迁移。
    # 升级/安装脚本原来只跑 login 与 appengine，paas 新增的迁移（例如
    # app/0009 给 paas_app_secureinfo 加 VCS 私钥字段）从来不会执行，
    # 装完页面一用就报「列不存在」。
    # migrate 本身幂等：没有待应用的迁移时直接输出 No migrations to apply，
    # 所以每次都放心执行，不需要额外的版本判断或标记文件。
    # engine 故意不放进来：engine_servers 这张表由 appengine 的 api 迁移维护，
    # paas 侧的 engine 迁移是历史遗留（0001 里也建了这张表），一起跑会撞列。
    # 以后 paas 哪个 app 新增迁移，把 app 名加到 for 列表里。
    for _paas_migrate_app in app; do
        docker exec -e DJANGO_SETTINGS_MODULE=settings -e BK_ENV=production \
            opsany-paas-paas /bin/sh -c \
            "python3 /opt/opsany/paas/paas/manage.py migrate ${_paas_migrate_app} --fake-initial --noinput" \
            || shell_error_log "paas migrate ${_paas_migrate_app} failed, please check database, then retry: docker exec -e DJANGO_SETTINGS_MODULE=settings -e BK_ENV=production opsany-paas-paas /bin/sh -c 'python3 /opt/opsany/paas/paas/manage.py migrate ${_paas_migrate_app} --fake-initial --noinput'"
    done
    
    #login service
    shell_log "======PaaS Service: Start login Service======"

    # RBAC secret key for login
    RBAC_SECRET_KEY=$(openssl rand -hex 16)
    echo $RBAC_SECRET_KEY > ${INSTALL_PATH}/conf/.rbac_secret_key
    LOGIN_SECRET_KEY=$(cat /dev/urandom | LC_ALL=C tr -dc 'a-zA-Z0-9' | head -c 50)

    #Login Config
    sed -i "s/RBAC_SECRET_KEY/${RBAC_SECRET_KEY}/g" ${INSTALL_PATH}/conf/opsany-paas/login/settings_production.py.login
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/opsany-paas/login/settings_production.py.login
    sed -i "s/LOCAL_IP/${LOCAL_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/login/settings_production.py.login
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/login/settings_production.py.login
    sed -i "s/MYSQL_OPSANY_PASSWORD/${MYSQL_OPSANY_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-paas/login/settings_production.py.login
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-paas/login/settings_production.py.login
    sed -i "s/SECRET_KEY = '.*'/SECRET_KEY = '$LOGIN_SECRET_KEY'/g" ${INSTALL_PATH}/conf/opsany-paas/login/settings_production.py.login
    sed -i "s/ESB_TOKEN = '.*'/ESB_TOKEN = '$ESB_TOKEN'/g" ${INSTALL_PATH}/conf/opsany-paas/login/settings_production.py.login

    docker pull ${PAAS_DOCKER_REG}/opsany-paas-login:${PAAS_VERSION}
    docker run -d --restart=always --name opsany-paas-login \
    -p 8003:8003 -v ${INSTALL_PATH}/logs:/opt/opsany/logs \
    -v ${INSTALL_PATH}/conf/opsany-paas/login/settings_production.py.login:/opt/opsany/paas/login/conf/settings_production.py \
    -v ${INSTALL_PATH}/conf/opsany-paas/login/login.ini:/etc/supervisord.d/login.ini \
    -v /etc/localtime:/etc/localtime:ro \
    ${PAAS_DOCKER_REG}/opsany-paas-login:${PAAS_VERSION}
    # OpsAny Database Init
    docker exec -e DJANGO_SETTINGS_MODULE=settings -e BK_ENV="production" \
        opsany-paas-login /bin/sh -c "python3 /opt/opsany/paas/login/manage.py migrate"
    
    # esb service
    shell_log "======PaaS Service: Start esb Service======"
    # ESB Config
    ESB_SECRET_KEY=$(cat /dev/urandom | LC_ALL=C tr -dc 'a-zA-Z0-9' | head -c 50)
    sed -i "s/LOCAL_IP/${LOCAL_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb
    sed -i "s/PAAS_LOGIN_IP/${PAAS_LOGIN_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb
    sed -i "s/PAAS_PAAS_IP/${PAAS_PAAS_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb
    sed -i "s/REDIS_SERVER_IP/${REDIS_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb
    sed -i "s/REDIS_SERVER_PASSWORD/${REDIS_SERVER_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb
    sed -i "s/MYSQL_OPSANY_PASSWORD/${MYSQL_OPSANY_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb
    sed -i "s/SECRET_KEY = '.*'/SECRET_KEY = '$ESB_SECRET_KEY'/g" ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb
    sed -i "s/ESB_TOKEN = '.*'/ESB_TOKEN = '$ESB_TOKEN'/g" ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb

    docker pull ${PAAS_DOCKER_REG}/opsany-paas-esb:${PAAS_VERSION}
    docker run -d --restart=always --name opsany-paas-esb \
    -p 8002:8002 -v ${INSTALL_PATH}/logs:/opt/opsany/logs \
    -v ${INSTALL_PATH}/esb/apis:/opt/opsany/paas/esb/components/generic/apis \
    -v ${INSTALL_PATH}/conf/opsany-paas/esb/settings_production.py.esb:/opt/opsany/paas/esb/configs/default.py \
    -v ${INSTALL_PATH}/conf/opsany-paas/esb/esb.ini:/etc/supervisord.d/esb.ini \
    -v /etc/localtime:/etc/localtime:ro \
    ${PAAS_DOCKER_REG}/opsany-paas-esb:${PAAS_VERSION}
    
    # appengine service
    shell_log "======PaaS Service: Start appengine Service======"
    # App Engine Config
    APPENGINE_SECRET_KEY=$(cat /dev/urandom | LC_ALL=C tr -dc 'a-zA-Z0-9' | head -c 50)
    sed -i "s/MYSQL_SERVER_IP/${MYSQL_SERVER_IP}/g" ${INSTALL_PATH}/conf/opsany-paas/appengine/settings_production.py.appengine
    sed -i "s/MYSQL_OPSANY_PASSWORD/${MYSQL_OPSANY_PASSWORD}/g" ${INSTALL_PATH}/conf/opsany-paas/appengine/settings_production.py.appengine
    sed -i "s/MYSQL_SERVER_PORT/${MYSQL_SERVER_PORT}/g" ${INSTALL_PATH}/conf/opsany-paas/appengine/settings_production.py.appengine
    sed -i "s/SECRET_KEY = '.*'/SECRET_KEY = '$APPENGINE_SECRET_KEY'/g" ${INSTALL_PATH}/conf/opsany-paas/appengine/settings_production.py.appengine
    # 与 paas 使用同一个 ENGINE_API_TOKEN（同一函数作用域内）
    sed -i "s/ENGINE_API_TOKEN = '.*'/ENGINE_API_TOKEN = '$ENGINE_API_TOKEN'/g" ${INSTALL_PATH}/conf/opsany-paas/appengine/settings_production.py.appengine

    # 4.1: appengine needs read/write access to conf.d to manage the entry nginx routes, and docker.sock so it can reload it
    docker pull ${PAAS_DOCKER_REG}/opsany-paas-appengine:${PAAS_VERSION}
    docker run -d --restart=always --name opsany-paas-appengine \
    -p 8000:8000 -v ${INSTALL_PATH}/logs:/opt/opsany/logs \
    -v ${INSTALL_PATH}/conf/opsany-paas/appengine/settings_production.py.appengine:/opt/opsany/paas/appengine/controller/settings.py \
    -v ${INSTALL_PATH}/conf/opsany-paas/appengine/appengine.ini:/etc/supervisord.d/appengine.ini \
    -v /etc/localtime:/etc/localtime:ro \
    -v ${INSTALL_PATH}/conf/nginx-conf.d:/opt/opsany/conf/nginx-conf.d \
    -v /var/run/docker.sock:/var/run/docker.sock \
    ${PAAS_DOCKER_REG}/opsany-paas-appengine:${PAAS_VERSION}

    # App Engine Database Init
    # Since 4.1 appengine manages its schema with Django migrations (new columns on engine_servers, instance/route tables).
    # Tables for the initial migration are already created by init/opsany-paas.sql, so mark them applied with --fake-initial;
    # later migrations (0002 and up) run normally. Only the api app is targeted here, other apps' migration records are untouched.
    docker exec opsany-paas-appengine /bin/sh -c \
        "python3 /opt/opsany/paas/appengine/manage.py migrate api --fake-initial --noinput" \
        || shell_error_log "appengine migrate failed, please check database, then retry: docker exec opsany-paas-appengine /bin/sh -c 'python3 /opt/opsany/paas/appengine/manage.py migrate api --fake-initial --noinput'"

    # websocket service
    shell_log "======PaaS Service: Start websocket Service======"
    BASTION_SECRET_KEY=$(openssl rand -hex 16)
    echo $BASTION_SECRET_KEY > ${INSTALL_PATH}/conf/.bastion_secret_key   
    # Websocket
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
    
    docker pull ${PAAS_DOCKER_REG}/opsany-paas-websocket:${PAAS_VERSION}
    docker run -d --restart=always --name opsany-paas-websocket \
    -p 8004:8004 -e TZ=Asia/Shanghai -v ${INSTALL_PATH}/logs:/opt/opsany/logs \
    -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
    -v ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket:/opt/opsany/websocket/config/prod.py \
    -v ${INSTALL_PATH}/conf/opsany-paas/websocket/settings_production.py.websocket.init:/opt/opsany/websocket/config/__init__.py \
    -v ${INSTALL_PATH}/conf/opsany-paas/websocket/websocket.ini:/etc/supervisord.d/websocket.ini \
    ${PAAS_DOCKER_REG}/opsany-paas-websocket:${PAAS_VERSION}
    
    #openresty
    shell_log "======PaaS Service: Start openresty Service======"
    # OpenResty
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/nginx-conf.d/opsany_paas.conf
    sed -i "s/LOCAL_IP/${LOCAL_IP}/g" ${INSTALL_PATH}/conf/nginx-conf.d/opsany_paas.conf
    sed -i "s/DOMAIN_NAME/${DOMAIN_NAME}/g" ${INSTALL_PATH}/conf/nginx-conf.d/opsany_proxy.conf
    sed -i "s/LOCAL_IP/${LOCAL_IP}/g" ${INSTALL_PATH}/conf/nginx-conf.d/opsany_proxy.conf
    docker run -d --restart=always --name opsany-base-openresty \
    -p 80:80 -p 443:443 -p 8011:8011 \
    -v ${INSTALL_PATH}/logs:/opt/opsany/logs \
    -v ${INSTALL_PATH}/conf/nginx-conf.d:/etc/nginx/conf.d \
    -v ${INSTALL_PATH}/conf/nginx.conf:/etc/nginx/nginx.conf \
    -v ${INSTALL_PATH}/uploads:/opt/opsany/uploads \
    -v /etc/localtime:/etc/localtime:ro \
    ${PAAS_DOCKER_REG}/openresty:1.31.1.1-alpine
    #${PAAS_DOCKER_REG}/openresty:1.17.8.2-alpine

    # copy init script to websocket
    docker cp ${CDIR}/../saas/ opsany-paas-websocket:/opt/opsany/
    docker cp ${CDIR}/init/ opsany-paas-websocket:/opt/opsany/
    shell_warning_log "======End: The end is a new beginning.======"
}

# Main
main(){
    case "$1" in
	install)
          check_install_path
          install_check
          ssl_make
          opsany_init
          paas_install
          sleep 10
          mysql_init
          paas_start
          # 首次安装把生成的随机密钥收进持久化文件，供后续升级复用
          bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/security-rotate-default-secrets.sh" --quiet
	  ;;
	help|*)
		echo $"Usage: $0 {install|help}"
	        ;;
    esac
}

main $1

