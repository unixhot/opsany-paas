#!/bin/bash
#******************************************
# Description: MySQL 客户端封装 —— 让安装脚本不依赖宿主机的 mysql / mysqladmin
#
# 建库 / 建用户 / 授权 / 导入 SQL 全部经由 mysql 容器执行，宿主机只需要 docker。
#
# 执行路径由 MYSQL_CLIENT_MODE 决定（install.config 可配）：
#   auto      默认。MYSQL_SERVER_IP 是本机地址 -> 用本机容器；否则 -> 起临时客户端容器
#   container 强制用本机容器（docker exec，走 socket，最快）
#   remote    强制用临时客户端容器连 MYSQL_SERVER_IP（外部 RDS / 托管库场景）
#
# 为什么默认 auto：auto 判错的唯一后果是「多起一个客户端容器」，仍然连对库；
# 而写死 container 时，用户一旦把 MYSQL_SERVER_IP 指向外部 RDS，脚本会静默把库
# 建到本机容器里 —— 安装看起来成功，实际连的是另一个库，排查成本极高。
#
# MYSQL_CLIENT_ARGS 用于透传客户端参数，例如云端 RDS 需要关闭 TLS：
#   MYSQL_CLIENT_ARGS="--ssl-mode=DISABLED"
#
# 依赖调用方已 source install.config，即以下变量已就绪：
#   LOCAL_IP / MYSQL_SERVER_IP / MYSQL_SERVER_PORT / MYSQL_ROOT_PASSWORD / PAAS_DOCKER_REG
#******************************************

MYSQL_CT="opsany-base-mysql"
MYSQL_CLIENT_MODE="${MYSQL_CLIENT_MODE:-auto}"
MYSQL_CLIENT_ARGS="${MYSQL_CLIENT_ARGS:-}"

# 是否走本机容器。注意镜像名在函数内求值，避免 source 顺序导致 PAAS_DOCKER_REG 为空。
mysql_is_local(){
    case "${MYSQL_CLIENT_MODE}" in
        container) return 0 ;;
        remote)    return 1 ;;
    esac
    case "${MYSQL_SERVER_IP}" in
        "${LOCAL_IP}"|127.0.0.1|localhost) ;;
        *) return 1 ;;
    esac
    docker exec "${MYSQL_CT}" true >/dev/null 2>&1
}

# 执行 SQL。参数原样透传给 mysql 客户端，因此下面两种写法都支持：
#   mysql_exec -e "SELECT 1"
#   mysql_exec rbac -e "SELECT 1"      # 指定库
# 这里不加 -i：没有 stdin 重定向时 docker exec -i 会让客户端进入交互模式等输入。
# 注意调用方不要写不带 -e 也没有重定向的 mysql_exec <db>，那会等 stdin（与原脚本一致）。
mysql_exec(){
    if mysql_is_local; then
        docker exec -e MYSQL_PWD="${MYSQL_ROOT_PASSWORD}" "${MYSQL_CT}" \
            mysql -u root ${MYSQL_CLIENT_ARGS} "$@"
    else
        docker run --rm --network host \
            -e MYSQL_PWD="${MYSQL_ROOT_PASSWORD}" \
            "${PAAS_DOCKER_REG}/mysql:8.4.10" \
            mysql -h "${MYSQL_SERVER_IP}" -P "${MYSQL_SERVER_PORT:-3306}" -u root \
                  ${MYSQL_CLIENT_ARGS} "$@"
    fi
}

# 导入 SQL 文件。用 stdin 重定向，宿主机上的任意路径都能直接导入，
# 不要求先把文件拷进容器，也不受容器内路径布局影响。
mysql_import(){
    local db="$1" file="$2"
    if mysql_is_local; then
        docker exec -i -e MYSQL_PWD="${MYSQL_ROOT_PASSWORD}" "${MYSQL_CT}" \
            mysql -u root ${MYSQL_CLIENT_ARGS} "${db}" < "${file}"
    else
        docker run --rm -i --network host \
            -e MYSQL_PWD="${MYSQL_ROOT_PASSWORD}" \
            "${PAAS_DOCKER_REG}/mysql:8.4.10" \
            mysql -h "${MYSQL_SERVER_IP}" -P "${MYSQL_SERVER_PORT:-3306}" -u root \
                  ${MYSQL_CLIENT_ARGS} "${db}" < "${file}"
    fi
}

mysql_ping(){
    if mysql_is_local; then
        docker exec -e MYSQL_PWD="${MYSQL_ROOT_PASSWORD}" "${MYSQL_CT}" \
            mysqladmin -u root ${MYSQL_CLIENT_ARGS} ping >/dev/null 2>&1
    else
        docker run --rm --network host \
            -e MYSQL_PWD="${MYSQL_ROOT_PASSWORD}" \
            "${PAAS_DOCKER_REG}/mysql:8.4.10" \
            mysqladmin -h "${MYSQL_SERVER_IP}" -P "${MYSQL_SERVER_PORT:-3306}" \
                       -u root ping >/dev/null 2>&1
    fi
}

# 建库 + 建用户 + 授权，三条语句合并成一次客户端调用。
# 第三个参数可指定字符集（默认 utf8；itam 等需要 utf8mb4）。
# 密码由脚本生成为 [A-Za-z0-9] 组合，单引号包裹是安全的。
mysql_saas_init(){
    local db="$1" pass="$2" charset="${3:-utf8}"
    mysql_exec -e "CREATE DATABASE IF NOT EXISTS \`${db}\` DEFAULT CHARACTER SET ${charset} COLLATE ${charset}_general_ci;
CREATE USER IF NOT EXISTS '${db}'@'%' IDENTIFIED BY '${pass}';
GRANT ALL ON \`${db}\`.* TO '${db}'@'%';"
}
