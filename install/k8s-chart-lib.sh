#!/bin/bash
#******************************************
# Author:       OpsAny
# Email:        dev@opsany.com
# Organization: OpsAny https://www.opsany.com/
# Description:  Kubernetes 部署/升级公共函数
#               Qdrant / ClickHouse / OTel Collector / blackbox-exporter 四个独立 Helm Chart
#               由 install 与 opsany-ee 下的 K8s 安装/升级脚本共同 source。
#               调用方需先设置 INSTALL_PATH，并已 source install-k8s.config。
#******************************************

# 本文件位于 ${INSTALL_PATH}/install 或仓库 install/ 目录
OPSANY_K8S_CHART_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# 仓库内置 Chart 源目录（安装包 /opt/opsany-paas/kubernetes）
OPSANY_K8S_HELM_SRC="${OPSANY_K8S_CHART_LIB_DIR}/../kubernetes/helm"
OPSANY_K8S_CONF_SRC="${OPSANY_K8S_CHART_LIB_DIR}/conf"
OPSANY_K8S_STORAGE_CLASS="${K8S_STORAGE_CLASS:-nfs-sc-opsany}"
OPSANY_K8S_NAMESPACE="${OPSANY_K8S_NAMESPACE:-opsany}"

# ------------------------------------------------------------
# Helm Chart values.yaml 占位符渲染（安装/升级时统一执行，values.yaml 不写死镜像地址）
#   PAAS_DOCKER_REG        -> install-k8s.config 的镜像仓库前缀
#   __IMAGE_PULL_SECRETS__ -> imagePullSecrets: []（默认）
#                             或 Helm 标准块语法（IMAGE_PULL_SECRETS，逗号分隔多个）
# 已渲染过的 values.yaml 不含占位符，重复执行无副作用。
# ------------------------------------------------------------
opsany_k8s_values_render(){
    local dir="${1%/}"
    local values="${dir}/values.yaml"
    [ -f "${values}" ] || return 0
    if ! grep -qE 'PAAS_DOCKER_REG|__IMAGE_PULL_SECRETS__' "${values}" 2>/dev/null; then
        return 0
    fi
    if grep -q 'PAAS_DOCKER_REG' "${values}" 2>/dev/null; then
        local reg="${PAAS_DOCKER_REG:-}"
        if [ -z "${reg}" ]; then
            echo "PAAS_DOCKER_REG is empty: set it in install-k8s.config before deploying ${dir}" >&2
            return 1
        fi
        reg="${reg%/}"
        sed -i "s#PAAS_DOCKER_REG#${reg}#g" "${values}" || return 1
    fi
    if grep -q '__IMAGE_PULL_SECRETS__' "${values}" 2>/dev/null; then
        # 变量名 IMAGE_PULL_SECRETS（多个用英文逗号分隔），兼容早期 K8S_IMAGE_PULL_SECRET；
        # 默认空 -> imagePullSecrets: []；有值 -> Helm 标准块语法：
        #   imagePullSecrets:
        #     - name: default-secret
        local pull="${IMAGE_PULL_SECRETS:-${K8S_IMAGE_PULL_SECRET:-}}"
        pull="$(printf '%s' "${pull}" | tr -d '[:space:]')"
        local tmp="${values}.opsany.tmp"
        local line indent s old_ifs
        : > "${tmp}" || return 1
        while IFS= read -r line || [ -n "${line}" ]; do
            case "${line}" in
                *imagePullSecrets:*__IMAGE_PULL_SECRETS__*)
                    indent="${line%%imagePullSecrets:*}"
                    if [ -z "${pull}" ]; then
                        printf '%simagePullSecrets: []\n' "${indent}" >> "${tmp}"
                    else
                        printf '%simagePullSecrets:\n' "${indent}" >> "${tmp}"
                        old_ifs="${IFS}"
                        IFS=','
                        for s in ${pull}; do
                            [ -n "${s}" ] && printf '%s  - name: %s\n' "${indent}" "${s}" >> "${tmp}"
                        done
                        IFS="${old_ifs}"
                    fi
                    ;;
                *)
                    printf '%s\n' "${line}" >> "${tmp}"
                    ;;
            esac
        done < "${values}"
        mv -f "${tmp}" "${values}" || return 1
    fi
    return 0
}

# 批量渲染 ${INSTALL_PATH}/kubernetes/helm 下的全部 Chart（安装脚本复制完 Chart 后调用）
opsany_k8s_values_render_all(){
    local root="${1:-${INSTALL_PATH}/kubernetes/helm}"
    local f
    [ -d "${root}" ] || return 0
    for f in "${root}"/opsany-paas/*/values.yaml \
             "${root}"/opsany-saas/*/values.yaml \
             "${root}"/opsany-ee/*/values.yaml \
             "${root}"/opsany-base/*/values.yaml; do
        [ -f "${f}" ] || continue
        opsany_k8s_values_render "$(dirname "${f}")" || return 1
    done
    return 0
}

# helm 包装：执行 helm 前自动渲染参数中的 Chart 目录 values.yaml，避免各脚本逐个 sed。
# source 本库的脚本里的 helm upgrade/install 会自动走这里；已渲染过的 values 再执行无副作用。
helm(){
    local arg
    for arg in "$@"; do
        if [ -d "${arg}" ] && [ -f "${arg}/values.yaml" ]; then
            opsany_k8s_values_render "${arg}" || return 1
        fi
    done
    command helm "$@"
}

# 把仓库中的 chart 同步到 ${INSTALL_PATH}/kubernetes/helm（首次安装或升级时 chart 模板/values 会更新）
# $1 相对于 kubernetes/helm 的路径，如 opsany-base/qdrant
opsany_k8s_chart_sync(){
    local rel="$1"
    local src="${OPSANY_K8S_HELM_SRC}/${rel}"
    local dst="${INSTALL_PATH}/kubernetes/helm/${rel}"
    if [ ! -d "${src}" ];then
        echo "Chart source not found: ${src}"
        return 1
    fi
    mkdir -p "${dst}"
    # 源与目标为同一目录时（例如直接从 ${INSTALL_PATH}/install 执行）跳过，避免 cp 报 same file
    if [ "$(cd "${src}" && pwd -P)" = "$(cd "${dst}" && pwd -P)" ];then
        return 0
    fi
    /bin/cp -rf "${src}/." "${dst}/"
}

# 等待 Deployment 就绪（失败只提示，不阻断后续步骤）
opsany_k8s_wait_deploy(){
    local name="$1"
    local timeout="${2:-180s}"
    if command -v kubectl >/dev/null 2>&1; then
        kubectl rollout status "deployment/${name}" -n "${OPSANY_K8S_NAMESPACE}" --timeout="${timeout}" 2>/dev/null \
            || echo "Warning: deployment/${name} not ready within ${timeout}, please check: kubectl get pod -n ${OPSANY_K8S_NAMESPACE}"
    fi
}

# ------------------------------------------------------------
# Qdrant：LLMOps 知识库向量库（独立 chart: opsany-base/qdrant）
# 只更换镜像/重建工作负载，PVC 中的数据卷（向量索引）保留
# ------------------------------------------------------------
opsany_k8s_qdrant_deploy(){
    local version="${QDRANT_VERSION:-v1.20.2}"
    opsany_k8s_chart_sync opsany-base/qdrant || return 1
    helm upgrade --install opsany-base-qdrant \
        "${INSTALL_PATH}/kubernetes/helm/opsany-base/qdrant" \
        -n "${OPSANY_K8S_NAMESPACE}" \
        --set-string image.tag="${version}" \
        --set-string persistence.storageClass="${OPSANY_K8S_STORAGE_CLASS}"
    opsany_k8s_wait_deploy opsany-base-qdrant 180s
}

# ------------------------------------------------------------
# 可观测平台（OTel 版）三个基础组件，均为独立 chart：
#   clickhouse        -> opsany-observe-clickhouse
#   blackbox-exporter -> opsany-observe-blackbox-exporter
#   otel-collector    -> opsany-observe-otel-collector
# Docker 版由 otel-install.sh 管理，这里是对应的 Kubernetes 版本。
# 配置模板从 install/conf/{clickhouse,otel-collector} 复制后写入 chart files/，
# 密码/地址/版本通过 --set-string 注入，不再 sed 模板文件。
# ------------------------------------------------------------
opsany_k8s_observe_deps_prepare(){
    # 1. 配置模板同步到 ${INSTALL_PATH}/conf
    mkdir -p "${INSTALL_PATH}/conf/clickhouse/init" "${INSTALL_PATH}/conf/otel-collector"
    /bin/cp -rf "${OPSANY_K8S_CONF_SRC}/clickhouse/." "${INSTALL_PATH}/conf/clickhouse/"
    /bin/cp -f "${OPSANY_K8S_CONF_SRC}/otel-collector/config.yaml" "${INSTALL_PATH}/conf/otel-collector/"
    # blackbox.yml / probe.yaml 是运行时由 otel-probe-sync.sh 从平台下发的，已存在就不覆盖
    [ -f "${INSTALL_PATH}/conf/otel-collector/blackbox.yml" ] \
        || /bin/cp -f "${OPSANY_K8S_CONF_SRC}/otel-collector/blackbox.yml" "${INSTALL_PATH}/conf/otel-collector/"
    if [ ! -f "${INSTALL_PATH}/conf/otel-collector/probe.yaml" ];then
        echo "{}" > "${INSTALL_PATH}/conf/otel-collector/probe.yaml"
    fi

    # 2. chart 同步
    opsany_k8s_chart_sync opsany-base/clickhouse || return 1
    opsany_k8s_chart_sync opsany-base/blackbox-exporter || return 1
    opsany_k8s_chart_sync opsany-base/otel-collector || return 1

    # 3. 配置文件写入 chart files/（chart 模板用 .Files.Get 读取）
    local ch_files="${INSTALL_PATH}/kubernetes/helm/opsany-base/clickhouse/files"
    local otel_files="${INSTALL_PATH}/kubernetes/helm/opsany-base/otel-collector/files"
    local bb_files="${INSTALL_PATH}/kubernetes/helm/opsany-base/blackbox-exporter/files"
    mkdir -p "${ch_files}" "${otel_files}" "${bb_files}"
    /bin/cp -f "${INSTALL_PATH}/conf/clickhouse/config.xml" "${ch_files}/config.xml"
    /bin/cp -f "${INSTALL_PATH}/conf/clickhouse/users.xml" "${ch_files}/users.xml"
    /bin/cp -f "${INSTALL_PATH}/conf/clickhouse/init/01-observe-schema.sql" "${ch_files}/01-observe-schema.sql"
    /bin/cp -f "${INSTALL_PATH}/conf/otel-collector/config.yaml" "${otel_files}/config.yaml"
    /bin/cp -f "${INSTALL_PATH}/conf/otel-collector/probe.yaml" "${otel_files}/probe.yaml"
    /bin/cp -f "${INSTALL_PATH}/conf/otel-collector/blackbox.yml" "${bb_files}/blackbox.yml"
}

opsany_k8s_observe_deps_deploy(){
    opsany_k8s_observe_deps_prepare || return 1

    local ch_pw="${CLICKHOUSE_PASSWORD:-OpsAny@2020}"
    local wr_pw="${OBSERVE_WRITER_PASSWORD:-OpsAny@2020}"
    local rd_pw="${OBSERVE_READER_PASSWORD:-OpsAny@2020}"
    # DDL 账号留空回退 writer 密码（与 users.xml 一致）
    local ddl_pw="${OBSERVE_ADMIN_PASSWORD:-${wr_pw}}"
    local ch_ver="${CLICKHOUSE_VERSION:-26.8.36.3-jammy}"
    local otel_ver="${OTEL_COLLECTOR_VERSION:-0.166.0-nightly.b9425f2}"
    local bb_ver="${BLACKBOX_VERSION:-v0.25.0}"

    # ClickHouse：数据在 PVC，升级只重建 Pod
    helm upgrade --install opsany-observe-clickhouse \
        "${INSTALL_PATH}/kubernetes/helm/opsany-base/clickhouse" \
        -n "${OPSANY_K8S_NAMESPACE}" \
        --set-string image.tag="${ch_ver}" \
        --set-string auth.adminPassword="${ch_pw}" \
        --set-string auth.writerPassword="${wr_pw}" \
        --set-string auth.readerPassword="${rd_pw}" \
        --set-string auth.ddlPassword="${ddl_pw}" \
        --set-string persistence.storageClass="${OPSANY_K8S_STORAGE_CLASS}"

    # blackbox-exporter：拨测探针（HTTP/TCP/TLS/ICMP）
    helm upgrade --install opsany-observe-blackbox-exporter \
        "${INSTALL_PATH}/kubernetes/helm/opsany-base/blackbox-exporter" \
        -n "${OPSANY_K8S_NAMESPACE}" \
        --set-string image.tag="${bb_ver}"

    # OTel Collector：网关，OTLP -> ClickHouse
    helm upgrade --install opsany-observe-otel-collector \
        "${INSTALL_PATH}/kubernetes/helm/opsany-base/otel-collector" \
        -n "${OPSANY_K8S_NAMESPACE}" \
        --set-string image.tag="${otel_ver}" \
        --set-string clickhouse.host="opsany-observe-clickhouse" \
        --set-string clickhouse.nativePort="9000" \
        --set-string clickhouse.metricsPort="9363" \
        --set-string auth.writerPassword="${wr_pw}" \
        --set-string auth.readerPassword="${rd_pw}" \
        --set-string ingestNode="${OBSERVE_INGEST_NODE:-opsany-observe-otel-collector}" \
        --set-string persistence.storageClass="${OPSANY_K8S_STORAGE_CLASS}"

    opsany_k8s_wait_deploy opsany-observe-clickhouse 240s
    opsany_k8s_wait_deploy opsany-observe-blackbox-exporter 120s
    opsany_k8s_wait_deploy opsany-observe-otel-collector 180s
}

# 升级与安装共用（helm upgrade --install 本身幂等，升级时 chart 与镜像 tag 会刷新）
opsany_k8s_observe_deps_update(){
    opsany_k8s_observe_deps_deploy "$@"
}


# ------------------------------------------------------------
# 插件中心 Agent 插件包初始化（Kubernetes）
#
# 背景：插件中心的包文件在共享存储 /data/k8s-nfs/opsany-uploads/agent 下，台账在
# control 库 agent_package_version / agent_package_file。K8s 安装/升级必须先保证
# 安装包落地，再进 control Pod 执行 init_agent_packages.py 补台账，否则插件管理
# 页面会一直显示「在线版本 0 / 总版本 0」。
#
# 与 Docker 版 install/agent-plugins-init.sh 等价，区别仅在于执行通道：
#   docker: docker cp + docker exec opsany-saas-ce-control
#   k8s:    kubectl cp + kubectl exec <control-pod>，uploads 用 NFS 路径
#
# 幂等：可重复执行；首次安装/升级/人工补跑均安全。
# 参数：$1 = edition（ce|ee，默认 ce）
# 环境变量：
#   OPSANY_K8S_UPLOAD_DIR  宿主机 NFS 上传目录，默认 /data/k8s-nfs/opsany-uploads
#   OPSANY_AGENT_VERSION   Agent 包版本，默认取仓库 VERSION 或 2.4.0
#   OPSANY_AGENT_PACKAGE_URL 指定下载地址（离线环境可指向内网镜像）
#   OPSANY_K8S_AGENT_WAIT 等待 control Pod 就绪的秒数，默认 120
# ------------------------------------------------------------
opsany_k8s_agent_packages_init(){
    local edition="${1:-ce}"
    local ns="${OPSANY_K8S_NAMESPACE:-opsany}"
    local upload_dir="${OPSANY_K8S_UPLOAD_DIR:-/data/k8s-nfs/opsany-uploads}"
    local lib_dir="${OPSANY_K8S_CHART_LIB_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
    local agent_py="${lib_dir}/../saas/init_agent_packages.py"
    local script_src="${lib_dir}/../deploy/agent-plugins"
    local wait_seconds="${OPSANY_K8S_AGENT_WAIT:-120}"

    case "${edition}" in
        ce|ee) ;;
        *) echo "opsany_k8s_agent_packages_init: invalid edition: ${edition}" >&2; return 1 ;;
    esac
    if ! command -v kubectl >/dev/null 2>&1; then
        echo "kubectl not found, skip agent packages init" >&2
        return 1
    fi
    if [ ! -f "${agent_py}" ]; then
        echo "init_agent_packages.py not found: ${agent_py}, skip" >&2
        return 1
    fi

    # 1) 定位 Running 的 control Pod（兼容 chart 全名与常见名称）
    local pod="" i=0
    while [ "${i}" -lt "${wait_seconds}" ]; do
        pod=$(kubectl get pods -n "${ns}" \
            -l app.kubernetes.io/name=opsany-saas-control \
            --field-selector=status.phase=Running \
            -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)
        if [ -z "${pod}" ]; then
            pod=$(kubectl get pods -n "${ns}" 2>/dev/null \
                | awk '$3=="Running" && $1 ~ /opsany-saas-control/ {print $1; exit}')
        fi
        [ -n "${pod}" ] && break
        sleep 2
        i=$((i + 2))
    done
    if [ -z "${pod}" ]; then
        echo "control Pod is not Running in namespace ${ns} within ${wait_seconds}s, skip agent packages init" >&2
        return 1
    fi
    echo "Agent plugins init: control pod=${pod}, edition=${edition}"

    # 2) 准备插件包：优先使用离线包/已有的 uploads/agent；缺失时下载整包
    mkdir -p "${upload_dir}" 2>/dev/null || true
    local has_agent_files=""
    if [ -d "${upload_dir}/agent" ]; then
        has_agent_files=$(find "${upload_dir}/agent" -mindepth 1 -maxdepth 1 2>/dev/null | head -1)
    fi
    if [ -z "${has_agent_files}" ] && ! ls "${upload_dir}"/opsany-agent-*.tar.gz >/dev/null 2>&1; then
        local agent_ver="${OPSANY_AGENT_VERSION:-}"
        if [ -z "${agent_ver}" ] && [ -f "${lib_dir}/../VERSION" ]; then
            agent_ver=$(tr -d 'vV \r\n\t' < "${lib_dir}/../VERSION")
        fi
        agent_ver="${agent_ver:-2.4.0}"
        local agent_url="${OPSANY_AGENT_PACKAGE_URL:-https://opsany.oss-cn-beijing.aliyuncs.com/opsany-agent-v${agent_ver}.tar.gz}"
        local agent_tar="${upload_dir}/opsany-agent-v${agent_ver}.tar.gz"
        echo "Agent package not found in ${upload_dir}, downloading ${agent_url} ..."
        if command -v wget >/dev/null 2>&1; then
            wget -q -O "${agent_tar}" "${agent_url}" || rm -f "${agent_tar}"
        elif command -v curl >/dev/null 2>&1; then
            curl -fsSL -o "${agent_tar}" "${agent_url}" || rm -f "${agent_tar}"
        else
            echo "wget/curl not found, cannot download agent package" >&2
        fi
        if [ -s "${agent_tar}" ]; then
            echo "Agent package downloaded: ${agent_tar}"
        else
            echo "Agent package download failed; will initialize from existing files (if any)" >&2
        fi
    fi

    # 3) 把脚本与权威安装脚本目录送进 control Pod（容器里只有运行时工程，不含安装包目录）
    kubectl cp -n "${ns}" "${agent_py}" "${pod}:/tmp/init_agent_packages.py" >/dev/null 2>&1 || {
        echo "kubectl cp init_agent_packages.py failed" >&2
        return 1
    }
    local script_arg=""
    if [ -d "${script_src}" ]; then
        kubectl exec -n "${ns}" "${pod}" -- mkdir -p /tmp/agent-plugins >/dev/null 2>&1 || true
        if kubectl cp -n "${ns}" "${script_src}/." "${pod}:/tmp/agent-plugins/" >/dev/null 2>&1; then
            script_arg="--script-source /tmp/agent-plugins"
        else
            echo "Warning: copy deploy/agent-plugins failed, skip script align" >&2
        fi
    fi

    # 4) 在 control Pod 内执行初始化（--unpack-archive 解压整包；--in-container 直接加载 Django）
    local rc=0
    kubectl exec -n "${ns}" "${pod}" -- \
        python /tmp/init_agent_packages.py --in-container --edition "${edition}" \
        --upload-dir /opt/opsany/uploads --unpack-archive ${script_arg} || rc=$?
    # 清理 Pod 内临时文件
    kubectl exec -n "${ns}" "${pod}" -- rm -rf /tmp/init_agent_packages.py /tmp/agent-plugins >/dev/null 2>&1 || true
    return "${rc}"
}
