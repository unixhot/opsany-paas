#!/bin/bash
#******************************************
# Author:       Jason Zhao
# Email:        zhaoshundong@opsany.com
# Organization: OpsAny https://www.opsany.com/
# Description:  Zabbix Standalone Update Script
#******************************************
#
# 为什么单独一个脚本，而不是放进 opsany-ce-update.sh：
#   Zabbix 跨大版本升级（6.0 / 7.0 -> 8.0）不只是换镜像：
#     1. 必须先把 zabbix 库备份出来（server 启动时会自动做 schema 升级，不可逆）；
#     2. web 与 server 的版本必须同步，升级期间要停 web，避免写脏数据；
#     3. 升级后模板 / 告警介质 / alertscripts 需要人工核对；
#     4. 还要重跑 OpsAny 的监控对接脚本、逐台升级受管主机的 agent2。
#   这些步骤需要人工判断和外部系统配合，塞进 CE 一键升级里风险太高，
#   所以拆成独立脚本，并且按「阶段」执行，便于在阶段之间插人工操作。
#
# 典型用法：
#   ./zabbix-update.sh --dry-run              # 先看计划，不动任何容器
#   ./zabbix-update.sh precheck               # 体检：容器、镜像、DB 连通性
#   ./zabbix-update.sh backup                 # 备份 zabbix 库
#   ./zabbix-update.sh all                    # 备份 -> 停服 -> 升 server -> 升 web -> 升 agent2 -> 体检
#   ./zabbix-update.sh server                 # 只升 server（含等待 schema 升级）
#   ./zabbix-update.sh rollback               # 用升级时保留的旧容器回滚
#
#******************************************

# Data/Time Variables
CTIME=$(date "+%Y-%m-%d-%H-%M")

# Shell Envionment Variables
CDIR=$(pwd)
SHELL_NAME="zabbix-update.sh"
SHELL_LOG="${CDIR}/${SHELL_NAME}.log"

# Defaults
TARGET_TAG="8.0.0-ubuntu"
STAGE="all"
ASSUME_YES="0"
DRY_RUN="0"
SKIP_BACKUP="0"
WAIT_TIMEOUT="900"
WEB_WAIT_TIMEOUT="300"
KEEP_BACKUP="5"
SERVER_NAME=""
WEB_NAME=""
AGENT_NAME=""

SERVER_CANDIDATES="opsany-zabbix-server-8.0.0 opsany-zabbix-server-7.0.32 opsany-zabbix-server-7.0.3 opsany-zabbix-server-6.0 opsany-zabbix-server-st2"
WEB_CANDIDATES="opsany-zabbix-web-8.0.0 opsany-zabbix-web-7.0.32 opsany-zabbix-web-7.0.3 opsany-zabbix-web-6.0 opsany-zabbix-web"
AGENT_CANDIDATES="opsany-zabbix-agent2-8.0.0 opsany-zabbix-agent2"

usage(){
cat <<EOF
Usage: ./${SHELL_NAME} [stage] [options]

stage（默认 all）:
  all         完整流程：precheck -> backup -> stop -> server -> web -> agent2 -> verify
  precheck    升级前体检（容器、镜像、DB 连通性、配置变量），不改动任何东西
  backup      只做 zabbix 数据库备份
  stop        只停 web / server（升 server 前需要）
  server      升级 Zabbix Server 并等待 DB schema 升级完成
  web         升级 Zabbix Web 并等 8006 就绪
  agent2      升级本机 Zabbix Agent2
  verify      升级后体检 + 打印必须人工完成的事项
  rollback    用升级时保留的旧容器回滚到升级前

options:
  --tag TAG          目标镜像 tag（默认 ${TARGET_TAG}）
  --yes, -y          跳过确认（无人值守；不建议在未备份的情况下使用）
  --dry-run          只打印将要执行的命令，不执行
  --skip-backup      跳过备份阶段（不推荐，需配合 --yes）
  --timeout SEC      server 等待 schema 升级 + 启动的超时秒数（默认 ${WAIT_TIMEOUT}）
  --web-timeout SEC  web 等待 8006 就绪的超时秒数（默认 ${WEB_WAIT_TIMEOUT}）
  --keep-backup N    数据库备份保留份数（默认 ${KEEP_BACKUP}）
  --help, -h         显示本帮助

说明：
  - 必须先 cd 到 \${INSTALL_PATH}/install（与其它安装脚本一致）
  - 容器名沿用升级前的名字，只替换镜像 tag；env、端口映射、挂载全部从旧容器
    docker inspect 原样继承，因此独立部署(3307)与一体化部署(3306)都适用
  - 升级前会把旧容器重命名为 <name>.bak-<时间>，新容器健康检查失败会自动回滚
EOF
}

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
    echo -e "\033[31m---------------- $CTIME ${SHELL_NAME} : ${LOG_INFO} ----------------\033[0m"
    echo "$CTIME ${SHELL_NAME} : ${LOG_INFO}" >> ${SHELL_LOG}
}

# help 不需要 install.config，先短路
for _arg in "$@"; do
    case "$_arg" in -h|--help|help) usage; exit 0;; esac
done

# Install Inspection
if [ ! -f ./install.config ];then
    shell_error_log "Please Change Directory to \${INSTALL_PATH}/install"
    exit 1
else
    grep '^[A-Z]' install.config > install.env
    source ./install.env && rm -f install.env
    if [ -z "${ADMIN_PASSWORD}" ] && [ -f "${INSTALL_PATH}/conf/.passwd_env" ];then
        source ${INSTALL_PATH}/conf/.passwd_env
    fi
fi

BACKUP_DIR="${INSTALL_PATH}/backup/zabbix"

# ---------------------------------------------------------------- 通用工具

# 执行命令；--dry-run 时只打印（密码字段打码）
run(){
    if [ "$DRY_RUN" = "1" ];then
        printf '  \033[36m[dry-run]\033[0m'
        local a
        for a in "$@"; do
            case "$a" in
                *PASSWORD=*) printf ' %s' "${a%%=*}=******" ;;
                *) printf ' %s' "$a" ;;
            esac
        done
        printf '\n'
        return 0
    fi
    "$@"
}

confirm(){
    local msg=$1
    [ "$ASSUME_YES" = "1" ] && return 0
    [ "$DRY_RUN" = "1" ] && return 0
    local ans
    read -r -p "${msg} [y/N] " ans
    case "$ans" in y|Y|yes|YES) return 0;; *) return 1;; esac
}

die(){
    shell_error_log "$1"
    exit 1
}

img(){
    # $1 镜像名 $2 tag
    if [ -n "${PAAS_DOCKER_REG}" ];then
        echo "${PAAS_DOCKER_REG}/$1:$2"
    else
        echo "$1:$2"
    fi
}

# 在候选名里找出实际存在的容器（含已停止）
find_container(){
    local name
    for name in "$@"; do
        if [ -n "$(docker ps -aq -f "name=^/${name}$")" ];then
            echo "$name"
            return 0
        fi
    done
    return 1
}

container_running(){
    docker ps --format '{{.Names}}' 2>/dev/null | grep -qx "$1"
}

# 取旧容器的某个环境变量值
env_value(){
    docker inspect "$1" --format '{{range .Config.Env}}{{println .}}{{end}}' 2>/dev/null \
        | awk -v k="$2" 'index($0, k"=")==1 {print substr($0, length(k)+2); exit}'
}

# 旧容器的 env -> docker run 的 -e 参数（只保留与 zabbix 相关的，避免带入无关变量）
spec_envs(){
    docker inspect "$1" --format '{{range .Config.Env}}{{println .}}{{end}}' 2>/dev/null \
        | grep -E '^(DB_SERVER_|MYSQL_|ZBX_|PHP_TZ)' \
        | sed 's/^/-e /'
}

# 旧容器的端口映射 -> -p 参数（保留客户自定义端口）
spec_ports(){
    local line cport hostport
    while IFS= read -r line; do
        [ -z "$line" ] && continue
        cport=${line%%/*}          # "10051/tcp -> 0.0.0.0:10051" -> "10051"
        hostport=${line##*:}       # -> "10051"
        [ -n "$hostport" ] && printf -- '-p\n%s:%s\n' "$hostport" "$cport"
    done < <(docker port "$1" 2>/dev/null)
}

# 旧容器的挂载 -> -v 参数（保留 alertscripts 等自定义目录）
spec_mounts(){
    docker inspect "$1" --format \
        '{{range .Mounts}}{{.Source}}:{{.Destination}}{{if .RW}}{{else}}:ro{{end}}{{println}}{{end}}' 2>/dev/null \
        | sed 's/^/-v /'
}

# 把旧容器规格抓到全局数组（必须在容器还在的时候调用）
declare -a C_ENVS=() C_PORTS=() C_MOUNTS=()
capture_spec(){
    local name=$1 check_ports=${2:-1}
    mapfile -t C_ENVS < <(spec_envs "$name")
    mapfile -t C_PORTS < <(spec_ports "$name")
    mapfile -t C_MOUNTS < <(spec_mounts "$name")
    if [ "$check_ports" = "1" ] && [ ${#C_PORTS[@]} -eq 0 ];then
        shell_warning_log "未从 ${name} 取到端口映射，将使用安装脚本默认端口"
    fi
    if [ ${#C_MOUNTS[@]} -eq 0 ];then
        shell_warning_log "未从 ${name} 取到挂载，将使用安装脚本默认挂载"
    fi
}

# 8.0 新增的缓存参数：旧容器没有就补上（有则保留客户设置）
ensure_server_env(){
    local extra=()
    local dump
    dump=$(printf '%s\n' "${C_ENVS[@]}")
    grep -q 'ZBX_CACHESIZE=' <<< "$dump" || extra+=("-e" "ZBX_CACHESIZE=256M")
    grep -q 'ZBX_HISTORYCACHESIZE=' <<< "$dump" || extra+=("-e" "ZBX_HISTORYCACHESIZE=128M")
    grep -q 'ZBX_TRENDCACHESIZE=' <<< "$dump" || extra+=("-e" "ZBX_TRENDCACHESIZE=128M")
    if [ ${#extra[@]} -gt 0 ];then
        C_ENVS+=("${extra[@]}")
        shell_log "补默认缓存参数：ZBX_CACHESIZE=256M / ZBX_HISTORYCACHESIZE=128M / ZBX_TRENDCACHESIZE=128M"
    fi
}

# 端口/挂载缺失时的兜底
default_ports(){
    case "$1" in
        server) printf -- '-p\n10051:10051\n' ;;
        web)    printf -- '-p\n8006:8080\n' ;;
    esac
}

# 重建容器：旧容器改名保留（回滚用），新容器起不来就自动回滚
# $1 容器名 $2 新镜像 $3.. 额外参数
recreate_container(){
    local name=$1 image=$2; shift 2
    local extra=("$@")
    local old="${name}.bak-${CTIME}"

    run docker pull "$image" || { shell_error_log "拉取 ${image} 失败，未改动现有容器"; return 1; }

    run docker stop "$name" >/dev/null 2>&1
    run docker rename "$name" "$old" || { shell_error_log "重命名 ${name} 失败，未改动现有容器"; return 1; }

    if ! run docker run --restart=always --name "$name" -t \
            "${C_ENVS[@]}" "${C_PORTS[@]}" "${C_MOUNTS[@]}" "${extra[@]}" -d "$image"; then
        shell_error_log "启动新容器 ${name} 失败，回滚到升级前"
        rollback_container "$name" "$old"
        return 1
    fi
    [ "$DRY_RUN" = "1" ] || sleep 3
    if ! container_running "$name";then
        shell_error_log "新容器 ${name} 未处于运行状态，回滚到升级前"
        docker logs --tail 30 "$name" 2>&1 | sed 's/^/    /'
        rollback_container "$name" "$old"
        return 1
    fi
    shell_log "容器 ${name} 已用 ${image} 重建（旧容器保留为 ${old}）"
    return 0
}

rollback_container(){
    local name=$1 old=$2
    docker rm -f "$name" >/dev/null 2>&1
    if docker rename "$old" "$name" >/dev/null 2>&1; then
        docker start "$name" >/dev/null 2>&1
        shell_warning_log "已回滚：${name} 恢复为升级前的容器"
    else
        shell_error_log "回滚失败：找不到 ${old}，请手工处理"
    fi
}

# ---------------------------------------------------------------- 阶段实现

stage_precheck(){
    shell_log "======Precheck======"
    command -v docker >/dev/null 2>&1 || die "未找到 docker 命令"
    docker info >/dev/null 2>&1 || die "docker 守护进程不可用"

    [ -n "${INSTALL_PATH}" ] || die "install.config 缺少 INSTALL_PATH"

    SERVER_NAME=$(find_container ${SERVER_CANDIDATES}) || true
    WEB_NAME=$(find_container ${WEB_CANDIDATES}) || true
    AGENT_NAME=$(find_container ${AGENT_CANDIDATES}) || true

    shell_log "Server 容器: ${SERVER_NAME:-未找到}"
    shell_log "Web 容器   : ${WEB_NAME:-未找到}"
    shell_log "Agent2 容器: ${AGENT_NAME:-未找到（受管主机上的 agent 需单独升级）}"
    [ -n "${SERVER_NAME}" ] || die "未找到 Zabbix Server 容器，无法升级"

    # 旧容器版本信息
    local old_image dbhost dbport dbname
    old_image=$(docker inspect "$SERVER_NAME" --format '{{.Config.Image}}' 2>/dev/null)
    dbhost=$(env_value "$SERVER_NAME" DB_SERVER_HOST)
    dbport=$(env_value "$SERVER_NAME" DB_SERVER_PORT)
    dbname=$(env_value "$SERVER_NAME" MYSQL_DATABASE)
    shell_log "当前镜像   : ${old_image}"
    shell_log "目标镜像   : $(img zabbix-server-mysql ${TARGET_TAG})"
    shell_log "数据库     : ${dbhost:-未在容器 env 中声明}:${dbport:-3306}/${dbname:-${ZABBIX_DB_NAME}}"
    shell_log "备份目录   : ${BACKUP_DIR}"

    # 磁盘空间（备份大概等于库大小，粗估留 1G）
    local avail
    avail=$(df -Pm "${INSTALL_PATH}" 2>/dev/null | awk 'NR==2 {print $4}')
    if [ -n "$avail" ] && [ "$avail" -lt 1024 ];then
        shell_warning_log "磁盘剩余 ${avail}MB，可能不足以存放数据库备份，请先清理"
    fi

    shell_log "Precheck 完成"
}

stage_backup(){
    local dbhost dbport dbname dbuser dbpass client_image file
    [ -n "${SERVER_NAME}" ] || SERVER_NAME=$(find_container ${SERVER_CANDIDATES}) || die "未找到 Zabbix Server 容器"

    if [ "$SKIP_BACKUP" = "1" ];then
        shell_warning_log "已指定 --skip-backup，跳过数据库备份（schema 升级不可逆，请确认已有其它备份）"
        return 0
    fi

    dbhost=$(env_value "$SERVER_NAME" DB_SERVER_HOST); dbhost=${dbhost:-127.0.0.1}
    dbport=$(env_value "$SERVER_NAME" DB_SERVER_PORT); dbport=${dbport:-3306}
    dbname=$(env_value "$SERVER_NAME" MYSQL_DATABASE); dbname=${dbname:-${ZABBIX_DB_NAME}}
    dbuser=$(env_value "$SERVER_NAME" MYSQL_USER); dbuser=${dbuser:-${ZABBIX_DB_USER}}
    dbpass=$(env_value "$SERVER_NAME" MYSQL_PASSWORD); dbpass=${dbpass:-${ZABBIX_DB_PASSWORD}}
    local rootpass
    rootpass=$(env_value "$SERVER_NAME" MYSQL_ROOT_PASSWORD)

    shell_log "======Backup Zabbix DB (${dbname} @ ${dbhost}:${dbport})======"

    client_image=$(img mysql 8.0)
    if ! docker image inspect "$client_image" >/dev/null 2>&1;then
        # 离线环境里 registry 前缀可能取不到，退回本机已有的 mysql 镜像
        if docker image inspect "$(docker inspect "$SERVER_NAME" --format '{{.Config.Image}}' 2>/dev/null)" >/dev/null 2>&1;then
            client_image=$(docker inspect "$SERVER_NAME" --format '{{.Config.Image}}')
        else
            client_image="mysql:8.0"
        fi
    fi

    mkdir -p "$BACKUP_DIR" || die "创建备份目录 ${BACKUP_DIR} 失败"
    file="${BACKUP_DIR}/zabbix-${dbname}-${CTIME}.sql.gz"

    # 优先 root（权限最全），没有 root 密码就用业务账号
    local dump_user dump_pass
    if [ -n "$rootpass" ];then
        dump_user="root"; dump_pass="$rootpass"
    else
        dump_user="$dbuser"; dump_pass="$dbpass"
    fi

    if [ "$DRY_RUN" = "1" ];then
        run docker run --rm --network host -e "MYSQL_PWD=******" "$client_image" \
            mysqldump --single-transaction --quick --routines --triggers --events \
            -h "$dbhost" -P "$dbport" -u "$dump_user" "$dbname"
        echo "  [dry-run] > ${file}"
        return 0
    fi

    docker run --rm --network host -e "MYSQL_PWD=${dump_pass}" "$client_image" \
        mysqldump --single-transaction --quick --routines --triggers --events \
        -h "$dbhost" -P "$dbport" -u "$dump_user" "$dbname" 2>"${SHELL_LOG}.bak.err" \
        | gzip > "$file"

    if [ ! -s "$file" ] || ! gzip -t "$file" 2>/dev/null;then
        shell_error_log "数据库备份失败，错误如下；**不要继续升级**"
        sed 's/^/    /' "${SHELL_LOG}.bak.err" | tail -20
        rm -f "$file"
        die "备份失败，已中止"
    fi
    rm -f "${SHELL_LOG}.bak.err"
    shell_log "备份完成：${file}（$(du -h "$file" | awk '{print $1}')）"

    # 只保留最近 N 份
    ls -1t "${BACKUP_DIR}"/zabbix-*.sql.gz 2>/dev/null | tail -n +$((KEEP_BACKUP + 1)) | while read -r old; do
        shell_warning_log "清理过期备份：${old}"
        rm -f "$old"
    done
    return 0
}

stage_stop(){
    shell_log "======Stop Zabbix Web/Server======"
    if [ -n "${WEB_NAME}" ] && container_running "$WEB_NAME";then
        run docker stop "$WEB_NAME" || shell_warning_log "停止 ${WEB_NAME} 失败"
    fi
    if [ -n "${SERVER_NAME}" ] && container_running "$SERVER_NAME";then
        run docker stop "$SERVER_NAME" || shell_warning_log "停止 ${SERVER_NAME} 失败"
    fi
    shell_log "已停止（agent2 保持运行，不影响本机数据采集）"
}

wait_server(){
    local name=$1 deadline=$((SECONDS + WAIT_TIMEOUT)) last_note=0
    if [ "$DRY_RUN" = "1" ];then
        printf '  [36m[dry-run][0m 跳过等待 server 启动（真实执行时最长等 %ss）
' "$WAIT_TIMEOUT"
        return 0
    fi
    shell_log "等待 Server 启动并完成数据库 schema 升级（最长 ${WAIT_TIMEOUT}s）..."
    while [ $SECONDS -lt $deadline ]; do
        if ! container_running "$name";then
            shell_error_log "容器 ${name} 已退出"
            docker logs --tail 40 "$name" 2>&1 | sed 's/^/    /'
            return 1
        fi
        local logs
        logs=$(docker logs --tail 200 "$name" 2>&1)
        if grep -qi "cannot connect to database\|database error\|upgrade.*failed\|unsupported database" <<< "$logs";then
            shell_error_log "Server 启动日志出现数据库错误"
            tail -40 <<< "$logs" | sed 's/^/    /'
            return 1
        fi
        if grep -q "server #0 started" <<< "$logs";then
            shell_log "Server 已启动（schema 升级完成）"
            return 0
        fi
        # 每 60 秒提示一次，避免长时间无输出让人以为卡住
        if [ $((SECONDS - last_note)) -ge 60 ];then
            last_note=$SECONDS
            shell_log "仍在升级/启动中（已等待 $((SECONDS))s）..."
        fi
        sleep 5
    done
    shell_error_log "等待超时（${WAIT_TIMEOUT}s）。可加大 --timeout，或查看：docker logs -f ${name}"
    return 1
}

stage_server(){
    [ -n "${SERVER_NAME}" ] || SERVER_NAME=$(find_container ${SERVER_CANDIDATES}) || die "未找到 Zabbix Server 容器"
    shell_log "======Update Zabbix Server (${SERVER_NAME} -> ${TARGET_TAG})======"
    capture_spec "$SERVER_NAME"
    ensure_server_env
    [ ${#C_PORTS[@]} -eq 0 ] && mapfile -t C_PORTS < <(default_ports server)
    [ ${#C_MOUNTS[@]} -eq 0 ] && mapfile -t C_MOUNTS < <(
        printf -- '-v\n%s\n' \
          "${INSTALL_PATH}/zabbix-volume/alertscripts:/usr/lib/zabbix/alertscripts" \
          "${INSTALL_PATH}/zabbix-volume/externalscripts:/usr/lib/zabbix/externalscripts" \
          "${INSTALL_PATH}/zabbix-volume/snmptraps:/var/lib/zabbix/snmptraps" \
          "/etc/localtime:/etc/localtime:ro"
    )

    recreate_container "$SERVER_NAME" "$(img zabbix-server-mysql ${TARGET_TAG})" || die "Server 升级失败，已回滚"
    wait_server "$SERVER_NAME" || die "Server 未能完成启动/schema 升级，请人工检查（旧容器保留为 ${SERVER_NAME}.bak-${CTIME}）"
}

wait_web(){
    local port=$1 deadline=$((SECONDS + WEB_WAIT_TIMEOUT)) code
    if [ "$DRY_RUN" = "1" ];then
        printf '  [36m[dry-run][0m 跳过等待 web 就绪（真实执行时最长等 %ss）
' "$WEB_WAIT_TIMEOUT"
        return 0
    fi
    shell_log "等待 Web 就绪（http://127.0.0.1:${port}/，最长 ${WEB_WAIT_TIMEOUT}s）..."
    while [ $SECONDS -lt $deadline ]; do
        code=$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:${port}/" 2>/dev/null)
        case "$code" in
            200|302) shell_log "Web 已就绪（HTTP ${code}）"; return 0 ;;
        esac
        sleep 3
    done
    shell_error_log "Web 未在 ${WEB_WAIT_TIMEOUT}s 内就绪（最后状态码：${code:-无响应}）"
    return 1
}

stage_web(){
    [ -n "${WEB_NAME}" ] || WEB_NAME=$(find_container ${WEB_CANDIDATES}) || die "未找到 Zabbix Web 容器"
    shell_log "======Update Zabbix Web (${WEB_NAME} -> ${TARGET_TAG})======"
    capture_spec "$WEB_NAME"
    local port=8006
    if [ ${#C_PORTS[@]} -eq 0 ];then
        mapfile -t C_PORTS < <(default_ports web)
    else
        # 取宿主机端口用于健康检查（-p 参数是成对出现的）
        local i
        for ((i=0; i<${#C_PORTS[@]}; i++)); do
            if [ "${C_PORTS[$i]}" = "-p" ];then
                port=${C_PORTS[$((i+1))]%%:*}
                break
            fi
        done
    fi
    [ ${#C_MOUNTS[@]} -eq 0 ] && mapfile -t C_MOUNTS < <(printf -- '-v\n%s\n' "/etc/localtime:/etc/localtime:ro")

    recreate_container "$WEB_NAME" "$(img zabbix-web-nginx-mysql ${TARGET_TAG})" || die "Web 升级失败，已回滚"
    wait_web "$port" || shell_warning_log "Web 未就绪，请手工检查：docker logs -f ${WEB_NAME}"
}

stage_agent2(){
    if [ -z "${AGENT_NAME}" ];then
        AGENT_NAME=$(find_container ${AGENT_CANDIDATES}) || true
    fi
    if [ -z "${AGENT_NAME}" ];then
        shell_warning_log "本机未找到 Zabbix Agent2 容器，跳过（受管主机需单独升级 agent）"
        return 0
    fi
    shell_log "======Update Zabbix Agent2 (${AGENT_NAME} -> ${TARGET_TAG})======"
    capture_spec "$AGENT_NAME" 0
    [ ${#C_MOUNTS[@]} -eq 0 ] && mapfile -t C_MOUNTS < <(printf -- '-v\n%s\n' "/etc/localtime:/etc/localtime:ro")
    recreate_container "$AGENT_NAME" "$(img zabbix-agent2 ${TARGET_TAG})" || shell_warning_log "Agent2 升级失败，已回滚（不影响 Server/Web）"
}

stage_verify(){
    shell_log "======Verify======"
    local ok=1

    if [ -n "${SERVER_NAME}" ];then
        if container_running "$SERVER_NAME";then
            shell_log "Server 运行中：$(docker inspect "$SERVER_NAME" --format '{{.Config.Image}}')"
        else
            shell_error_log "Server 未运行"; ok=0
        fi
    fi
    if [ -n "${WEB_NAME}" ];then
        if container_running "$WEB_NAME";then
            shell_log "Web 运行中：$(docker inspect "$WEB_NAME" --format '{{.Config.Image}}')"
            local code
            code=$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:8006/" 2>/dev/null)
            shell_log "Web HTTP 状态：${code:-无响应}"
        else
            shell_error_log "Web 未运行"; ok=0
        fi
    fi

    echo
    docker ps --filter "name=opsany-zabbix" --format '  {{.Names}}  {{.Image}}  {{.Status}}'
    echo

    if [ $ok -eq 1 ];then
        shell_log "容器层面体检通过，仍需完成下面的人工步骤"
    else
        shell_error_log "容器层面体检未通过，请先处理上面的错误"
    fi
    manual_checklist
}

manual_checklist(){
cat <<EOF

================= 升级后必须人工完成的事项 =================

1) Zabbix Web 自检
   - 打开 http://${LOCAL_IP}:8006/ 登录
   - 「报告 → 系统信息」：确认 Zabbix server 与前端版本一致、数据库已升级到 8.0
   - 「管理 → 常规」：核对时区、housekeeping 等是否沿用原值

2) 模板与监控项
   - 「数据采集 → 模板」：确认自建模板未被覆盖
   - 8.0 有部分内置监控项 key 调整，若系统信息提示模板需要更新，按提示重新链接并更新

3) OpsAny 监控对接（管控平台 Zabbix 记录 + 监控面板数据源）
   等价于执行 ./saas-ce-install.sh zabbix_add；也可手工执行：
   cd ${INSTALL_PATH}/install
   python3 ../saas/init-ce-monitor-zabbix.py \\
     --domain ${DOMAIN_NAME} --private_ip ${LOCAL_IP} \\
     --paas_username admin --paas_password "<平台 admin 密码>" \\
     --zabbix_ip ${LOCAL_IP} --zabbix_password zabbix \\
     --zabbix_api_password ${ZABBIX_API_PASSWORD:-<见 install.config>} \\
     --modify_zabbix_password ${ZABBIX_ADMIN_PASSWORD:-<见 install.config>} \\
     --zabbix_version 8.0

4) 受管主机 Agent2
   - 7.0 与 8.0 的 agent 与 server 不能混用，需逐台升级
   - 插件中心 → Zabbix Agent2 插件重新分发；或在主机上重跑 agent 安装脚本
   - 升级后确认 agent 版本与 server 一致、主机可用性变绿

5) 告警链路
   - 「告警 → 媒介 / 动作 / 用户」：发一条测试告警
   - 检查 ${INSTALL_PATH}/zabbix-volume/alertscripts 下自定义脚本仍可执行（容器内路径不变）

6) 观察 24 小时
   - docker logs -f ${SERVER_NAME:-opsany-zabbix-server} 观察队列、housekeeping、升级报错
   - 「监控 → 最新数据」确认主机数据持续上报

回滚（用升级时保留的旧容器）：
   cd ${INSTALL_PATH}/install && ./${SHELL_NAME} rollback

============================================================
EOF
}

stage_rollback(){
    shell_log "======Rollback======"
    [ -n "${SERVER_NAME}" ] || SERVER_NAME=$(find_container ${SERVER_CANDIDATES}) || die "未找到 Zabbix Server 容器"
    local base old
    base=${SERVER_NAME%%.bak-*}
    # 注意：容器名不是文件，必须从 docker ps 里找，不能用 ls
    old=$(docker ps -a --format '{{.Names}}' 2>/dev/null | grep -E "^${base}\.bak-" | sort | tail -1)
    if [ -z "$old" ];then
        die "未找到 ${base}.bak-* 备份容器，无法自动回滚"
    fi
    shell_warning_log "将用 ${old} 覆盖当前的 ${base}（当前容器会被删除）"
    confirm "确认回滚？" || die "已取消"
    rollback_container "$base" "$old"
    shell_log "回滚完成。若已升级过数据库 schema，8.0 的库无法被 7.0 直接使用，请同时恢复备份：${BACKUP_DIR}"
}

# ---------------------------------------------------------------- Main

main(){
    while [ $# -gt 0 ]; do
        case "$1" in
            all|precheck|backup|stop|server|web|agent2|verify|rollback) STAGE=$1 ;;
            --tag) TARGET_TAG=$2; shift ;;
            --tag=*) TARGET_TAG=${1#*=} ;;
            --yes|-y) ASSUME_YES=1 ;;
            --dry-run) DRY_RUN=1 ;;
            --skip-backup) SKIP_BACKUP=1 ;;
            --timeout) WAIT_TIMEOUT=$2; shift ;;
            --web-timeout) WEB_WAIT_TIMEOUT=$2; shift ;;
            --keep-backup) KEEP_BACKUP=$2; shift ;;
            *) shell_error_log "未知参数：$1"; usage; exit 1 ;;
        esac
        shift
    done

    # 参数合法性
    [ -n "${TARGET_TAG}" ] || die "--tag 不能为空"
    [[ "${WAIT_TIMEOUT}" =~ ^[0-9]+$ ]]   || die "--timeout 必须是整数秒"
    [[ "${WEB_WAIT_TIMEOUT}" =~ ^[0-9]+$ ]] || die "--web-timeout 必须是整数秒"
    [[ "${KEEP_BACKUP}" =~ ^[0-9]+$ ]]    || die "--keep-backup 必须是整数"

    case "$STAGE" in
        precheck) stage_precheck ;;
        backup)   stage_precheck; stage_backup ;;
        stop)     stage_precheck; stage_stop ;;
        server)   stage_precheck; stage_server; stage_verify ;;
        web)      stage_precheck; stage_web; stage_verify ;;
        agent2)   stage_precheck; stage_agent2; stage_verify ;;
        verify)   stage_precheck; stage_verify ;;
        rollback) stage_rollback ;;
        all)
            stage_precheck
            if [ "$DRY_RUN" != "1" ];then
                echo
                shell_warning_log "即将执行：备份数据库 -> 停 web/server -> 升级 server(schema 升级) -> 升级 web -> 升级 agent2"
                confirm "确认继续？" || die "已取消"
            fi
            stage_backup
            stage_stop
            stage_server
            stage_web
            stage_agent2
            stage_verify
            ;;
    esac
}

main "$@"
