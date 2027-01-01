#!/bin/bash
#******************************************
# Author:       Jason Zhao
# Email:        zhaoshundong@opsany.com
# Organization: OpsAny https://www.opsany.com/
# Description:  OpsAny Community Edition Offline Image Export Script
#******************************************
# 用法: ./opsany-ce-offline.sh {base|paas|ce|all|help}
#   base  基础组件（数据库/缓存/代理/监控告警/CI 依赖）
#   paas  PaaS 平台服务 + MCP Server + Proxy
#   ce    社区版 SaaS
#   all   以上全部（推荐）
#
# 产出: /opt/opsany-v<SAAS_VERSION>-x86_64/images/*.tar
# 导入: 目标机器上 docker load -i *.tar
#******************************************

# Data/Time Variables
CTIME=$(date "+%Y-%m-%d-%H-%M")

# 🔴 版本口径：与 saas-ce-install.sh / paas-install.sh / prom-install.sh 保持一致
SAAS_VERSION="2.4.0"
PAAS_VERSION="4.0.5"

REG="registry.cn-beijing.aliyuncs.com/opsany"
PKG_DIR="/opt/opsany-v${SAAS_VERSION}-x86_64/images"

# ---------------------------------------------------------------- 镜像清单
# 全部用「镜像名:tag」表示，pull 与 save 由同一份清单驱动，
# 避免出现「pull 了没 save」或「save 的名字写错」这类静默漏包。

# 基础组件：版本取自 paas-install.sh（数据库/缓存/代理）与 saas-ce-install.sh（监控组件）
BASE_IMAGES=(
    "mysql:8.4.10"                      # paas-install.sh: 8.4.10（8.0.30 已注释）
    "redis:7.2.14-alpine"               # paas-install.sh: 7.2.14（6.2.19 已注释）
    "mongo:4.4.1-bionic"
    "openresty:1.31.1.1-alpine"         # paas-install.sh: 1.31.1.1（1.17.8.2 已注释）
    "guacd:1.6.0"
    "consul:1.12.3"
    "prometheus:v2.55.1"                # 2.43+ 才支持 scrape_config_files（node_exporter 认证 job）
    "alertmanager:v0.27.0"
    "blackbox-exporter:v0.25.0"
    "snmp-exporter:v0.31.0"            # saas-ce-install.sh: v0.31.0（SNMP 采集，缺包会触发外网 pull）
    "jenkins:2.452.2-lts"
    "nexus3:3.37.0"
)

# 可选：节点采集器（Prometheus 监控裸机时需要，agent 由 control 下发）
OPTIONAL_IMAGES=(
    "node-exporter:v1.3.1"
)

# 应用引擎「平台构建」时用的运行时基础镜像。
# 应用中心用 SSH / K8s 主机部署自研应用时，平台会渲染 Dockerfile 并 docker build，
# 这里缺一个就会在构建阶段去外网拉、内网必然失败。
#   python:3.12.14-slim-bookworm  —— Python 应用的运行时（也是 Go 应用的运行时底座）
#   golang:1.22                   —— Go 应用的**构建**镜像（Debian 12 + 预装 Go，
#                                    不需要在容器里再装 Go）
# 注意：golang 不能写成 golang:1.22-alpine —— musl 与 glibc 的差异在接入 CGO 依赖时
# 很容易踩到，平台默认值已经统一到 Debian 版。
APP_RUNTIME_IMAGES=(
    "python:3.12.14-slim-bookworm"
    "docker.io/library/golang:1.22"
)

# Zabbix：默认不装，监控主推内置 Prometheus。
# 需要 Zabbix 监控时把下面三行取消注释，并同步放开 base_save 里的循环。
ZABBIX_IMAGES=(
    # "zabbix-server-mysql:8.0.0-ubuntu"
    # "zabbix-web-nginx-mysql:8.0.0-ubuntu"
    # "zabbix-agent2:8.0.0-ubuntu"
)

# PaaS 平台服务：5 个主服务随 opsany-paas 根 VERSION 发版；
# mcp-server / proxy 与 saas-ce-install.sh 一致，用 SAAS_VERSION
PAAS_IMAGES=(
    "opsany-paas-login:${PAAS_VERSION}"
    "opsany-paas-paas:${PAAS_VERSION}"
    "opsany-paas-esb:${PAAS_VERSION}"
    "opsany-paas-appengine:${PAAS_VERSION}"
    "opsany-paas-websocket:${PAAS_VERSION}"
    "opsany-paas-mcp-server:${SAAS_VERSION}"
    "opsany-proxy-opsant:${SAAS_VERSION}"
)

# 社区版 SaaS：与 saas-ce-install.sh 的安装函数逐一对应（含 code）
CE_IMAGES=(
    "opsany-saas-ce-rbac:${SAAS_VERSION}"
    "opsany-saas-ce-workbench:${SAAS_VERSION}"
    "opsany-saas-ce-cmdb:${SAAS_VERSION}"
    "opsany-saas-ce-control:${SAAS_VERSION}"
    "opsany-saas-ce-job:${SAAS_VERSION}"
    "opsany-saas-ce-monitor:${SAAS_VERSION}"
    "opsany-saas-ce-cmp:${SAAS_VERSION}"
    "opsany-saas-ce-bastion:${SAAS_VERSION}"
    "opsany-saas-ce-devops:${SAAS_VERSION}"
    "opsany-saas-ce-pipeline:${SAAS_VERSION}"
    "opsany-saas-ce-deploy:${SAAS_VERSION}"
    "opsany-saas-ce-repo:${SAAS_VERSION}"
    "opsany-saas-ce-code:${SAAS_VERSION}"
)

# ---------------------------------------------------------------- 通用函数
save_images(){
    local failed=0
    mkdir -p "${PKG_DIR}"
    cd "${PKG_DIR}" || { echo "无法进入 ${PKG_DIR}"; exit 1; }

    for img in "$@"; do
        [ -z "${img}" ] && continue
        # 清单里可以写带 registry 的绝对名（如 docker.io/library/golang:1.22），
        # 也可以只写镜像名（此时拼上 OpsAny 仓库前缀）。判据是第一段含域名点。
        local first="${img%%/*}"
        local full
        case "${first}" in
            *.*) full="${img}" ;;
            *)   full="${REG}/${img}" ;;
        esac
        # 文件名只用 basename，避免 docker.io/library/xxx 这种前缀把路径撑坏
        local base="${full##*/}"
        local name="${base%%:*}"
        local tag="${base##*:}"
        # 文件名统一: <镜像名>-<tag>-x86.tar（镜像名不含 registry 前缀）
        local tar="${name}-${tag}-x86.tar"

        echo "---- pulling ${full}"
        if ! docker pull "${full}"; then
            echo "!! 拉取失败: ${full}"
            failed=$((failed + 1))
            continue
        fi

        echo "---- saving  ${tar}"
        if ! docker save -o "${tar}" "${full}"; then
            echo "!! 导出失败: ${img}"
            failed=$((failed + 1))
        fi
    done

    if [ ${failed} -ne 0 ]; then
        echo "!! 有 ${failed} 个镜像失败，请检查网络或 tag 是否存在"
        return 1
    fi
}

base_save(){
    echo "======基础组件======"
    save_images "${BASE_IMAGES[@]}" "${OPTIONAL_IMAGES[@]}" "${APP_RUNTIME_IMAGES[@]}"
    # Zabbix 默认关闭；需要时放开下一行并取消 ZABBIX_IMAGES 里的注释
    # save_images "${ZABBIX_IMAGES[@]}"
}

paas_save(){
    echo "======PaaS 服务======"
    save_images "${PAAS_IMAGES[@]}"
}

ce_save(){
    echo "======社区版 SaaS======"
    save_images "${CE_IMAGES[@]}"
}

summary(){
    echo
    echo "======导出结果======"
    echo "目录: ${PKG_DIR}"
    echo "文件数: $(ls -1 "${PKG_DIR}"/*.tar 2>/dev/null | wc -l)"
    echo "总大小: $(du -sh "${PKG_DIR}" 2>/dev/null | awk '{print $1}')"
    echo "版本:   SaaS ${SAAS_VERSION} / PaaS ${PAAS_VERSION}"
}

# Main
main(){
    case "$1" in
    base)
        base_save && summary
        ;;
    paas)
        paas_save && summary
        ;;
    ce)
        ce_save && summary
        ;;
    all)
        base_save && paas_save && ce_save && summary
        ;;
    help|*)
        echo "Usage: $0 {base|paas|ce|all|help}"
        echo "  base  基础组件（MySQL/Redis/Mongo/OpenResty/Prometheus 等）"
        echo "  paas  PaaS 5 个服务 + MCP Server + Proxy"
        echo "  ce    社区版 13 个 SaaS"
        echo "  all   全部（推荐）"
        ;;
    esac
}

main $1
