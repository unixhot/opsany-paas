#!/bin/bash
#******************************************
# Author:       Jason Zhao
# Email:        zhaoshundong@opsany.com
# Organization: OpsAny https://www.opsany.com/
# Description:  OpsAny Agent 插件包初始化（手工执行，幂等）
#******************************************
#
# 为什么是手工脚本，而不是放在 saas-ce-install.sh / 升级脚本里自动执行：
#   OpsAny 平台是先安装、后放置 Agent 安装包与插件包的。安装脚本执行的那一刻，
#   uploads/agent 下往往还是空的，自动跑只会空转；升级时插件包也可能还没换新。
#   所以安装完成后、以及每次更新 Agent 插件包之后，由人工执行本脚本。
#
# 幂等：按 uploads/agent/<code>/<version>/ 的真实文件补齐管控平台台账，
#       重复执行不会产生重复记录，新装 / 升级 / 反复执行都安全。
#
# 用法：
#   ./agent-plugins-init.sh                 # 社区版（默认）
#   ./agent-plugins-init.sh --edition=ee    # 企业版
#   ./agent-plugins-init.sh --k8s           # Kubernetes 部署（自动识别 control Pod）
#   ./agent-plugins-init.sh --k8s --edition=ee
#   ./agent-plugins-init.sh --help

set -o pipefail

CTIME=$(date "+%Y-%m-%d-%H-%M")
CDIR=$(cd "$(dirname "$0")" && pwd)
SHELL_NAME="agent-plugins-init.sh"
SHELL_LOG="${CDIR}/${SHELL_NAME}.log"
EDITION="ce"
USE_K8S="false"

usage(){
    cat <<EOF
用法: ./${SHELL_NAME} [--edition=ce|ee] [--k8s]

  --edition=ce   社区版（默认）
  --edition=ee   企业版
  --k8s          Kubernetes 部署（进入 control Pod 执行）
                 默认上传目录 /data/k8s-nfs/opsany-uploads，Pod 内 /opt/opsany/uploads

前置条件：
  1. OpsAny 已安装完成（Docker: opsany-saas-<edition>-control 容器；K8s: control Pod Running）
  2. Agent 插件包已放到 uploads/agent/<code>/<version>/ 或 uploads/opsany-agent-*.tar.gz

说明：本脚本幂等，可重复执行；安装完成后与每次更新插件包后各执行一次。
      K8s 全新安装/整站升级（opsany-ce-k8s-update.sh all / opsany-ee-k8s-update.sh all）
      已自动执行本初始化，本脚本用于存量集群人工补跑。
EOF
}

for arg in "$@"; do
    case "${arg}" in
        --edition=*) EDITION="${arg#*=}" ;;
        --k8s) USE_K8S="true" ;;
        -h|--help) usage; exit 0 ;;
        *) echo "未知参数: ${arg}"; usage; exit 1 ;;
    esac
done

case "${EDITION}" in
    ce|ee) ;;
    *) echo "错误: --edition 只支持 ce 或 ee"; exit 1 ;;
esac

shell_log(){
    LOG_INFO=$1
    echo -e "\033[32m---------------- $CTIME ${SHELL_NAME} : ${LOG_INFO} ----------------\033[0m"
    echo "$CTIME ${SHELL_NAME} : ${LOG_INFO}" >> "${SHELL_LOG}"
}

shell_warning_log(){
    LOG_INFO=$1
    echo -e "\033[33m---------------- $CTIME ${SHELL_NAME} : ${LOG_INFO} ----------------\033[0m"
    echo "$CTIME ${SHELL_NAME} : ${LOG_INFO}" >> "${SHELL_LOG}"
}

# K8s 模式：直接复用 k8s-chart-lib 的初始化函数（需 install-k8s.config）
if [ "${USE_K8S}" = "true" ]; then
    if [ ! -f "${CDIR}/install-k8s.config" ]; then
        echo "错误: 未找到 ${CDIR}/install-k8s.config"
        exit 1
    fi
    set -a
    # shellcheck disable=SC1090
    source "${CDIR}/install-k8s.config"
    set +a
    # shellcheck source=./k8s-chart-lib.sh
    source "${CDIR}/k8s-chart-lib.sh"
    shell_log "======Agent Plugins Init (k8s, edition=${EDITION})======"
    opsany_k8s_agent_packages_init "${EDITION}" 2>&1 | tee -a "${SHELL_LOG}"
    rc=${PIPESTATUS[0]}
    if [ "${rc}" = "0" ]; then
        shell_log "完成。可在「管控平台 → 插件管理」确认插件版本与上线状态。"
    else
        shell_warning_log "执行返回非 0（${rc}），请查看上面的输出与 ${SHELL_LOG}"
    fi
    exit "${rc}"
fi

# 配置
if [ ! -f "${CDIR}/install.config" ]; then
    echo "错误: 未找到 ${CDIR}/install.config"
    echo "请先执行: cp install.config.example install.config，并按环境修改"
    exit 1
fi
# shellcheck source=./install.config
source "${CDIR}/install.config"

CONTROL_CT="opsany-saas-${EDITION}-control"
AGENT_PY="${CDIR}/../saas/init_agent_packages.py"
AGENT_UPLOAD_DIR="${INSTALL_PATH}/uploads"

shell_log "======Agent Plugins Init (edition=${EDITION})======"

if ! docker inspect "${CONTROL_CT}" >/dev/null 2>&1; then
    shell_warning_log "未找到容器 ${CONTROL_CT}，请先完成 OpsAny 安装"
    exit 1
fi

if [ ! -f "${AGENT_PY}" ]; then
    shell_warning_log "未找到 ${AGENT_PY}"
    shell_warning_log "本脚本需要完整的 opsany-paas 目录（install 与 saas 同级）"
    exit 1
fi

if [ ! -d "${AGENT_UPLOAD_DIR}/agent" ]; then
    shell_warning_log "${AGENT_UPLOAD_DIR}/agent 不存在"
    shell_warning_log "请先把 Agent 与插件包放到 ${AGENT_UPLOAD_DIR}/agent/<code>/<version>/ 再执行"
    exit 1
fi

if command -v python3 >/dev/null 2>&1; then
    shell_log "宿主机执行: python3 ${AGENT_PY}"
    python3 "${AGENT_PY}" --edition "${EDITION}" --upload-dir "${AGENT_UPLOAD_DIR}" 2>&1 | tee -a "${SHELL_LOG}"
    RC=${PIPESTATUS[0]}
else
    # 宿主机没有 python3（常见于精简系统）：把脚本送进管控平台容器执行
    shell_log "宿主机无 python3，改用容器 ${CONTROL_CT} 执行"
    docker cp "${AGENT_PY}" "${CONTROL_CT}:/tmp/init_agent_packages.py"
    SCRIPT_ARG=""
    if [ -d "${CDIR}/../deploy/agent-plugins" ]; then
        # 权威脚本目录一起送进去，否则容器内找不到 deploy/agent-plugins，脚本对齐会被跳过
        docker exec "${CONTROL_CT}" rm -rf /tmp/agent-plugins
        docker cp "${CDIR}/../deploy/agent-plugins" "${CONTROL_CT}:/tmp/agent-plugins"
        SCRIPT_ARG="--script-source /tmp/agent-plugins"
    fi
    # shellcheck disable=SC2086
    docker exec -e BK_ENV=production "${CONTROL_CT}" \
        python /tmp/init_agent_packages.py --in-container --edition "${EDITION}" \
        --upload-dir /opt/opsany/uploads ${SCRIPT_ARG} 2>&1 | tee -a "${SHELL_LOG}"
    RC=${PIPESTATUS[0]}
fi

if [ "${RC}" = "0" ]; then
    shell_log "完成。可在「管控平台 → 插件管理」确认插件版本与上线状态。"
else
    shell_warning_log "执行返回非 0（${RC}），请查看上面的输出与 ${SHELL_LOG}"
fi

exit "${RC}"
