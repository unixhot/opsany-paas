#!/bin/bash
#******************************************
# Description:  OpsAny SaltStack (salt-master) switch
# Usage:        cd ${INSTALL_PATH}/install && ./salt-switch.sh enable|disable|status
# Note:         2.4.0 起全新安装默认不启动 salt-master（新版走 OpsMini/Ansible 纳管）；
#               老环境升级由升级脚本按 .salt_enabled 标记自动保留。
#               本脚本只改挂载配置与 supervisor 状态，不重建镜像、不重建容器。
#******************************************

ACTION=${1:-status}

# Resolve INSTALL_PATH the same way as the other install scripts
if [ -f ./install.config ];then
    INSTALL_PATH=$(grep '^INSTALL_PATH=' ./install.config | head -1 | cut -d= -f2-)
fi
if [ -z "${INSTALL_PATH}" ];then
    echo "ERROR: Please change directory to \${INSTALL_PATH}/install (install.config not found)."
    exit 1
fi

CONF_FILE="${INSTALL_PATH}/conf/proxy/saltmaster.ini"
MARKER="${INSTALL_PATH}/conf/.salt_enabled"
CONTAINER="opsany-proxy-opsant"

if [ ! -f "${CONF_FILE}" ];then
    echo "ERROR: ${CONF_FILE} not found. Is OpsAny installed on this host?"
    exit 1
fi

case "${ACTION}" in
    enable)
        echo 1 > "${MARKER}"
        chmod 600 "${MARKER}"
        sed -i 's/^autostart=false/autostart=true/' "${CONF_FILE}"
        docker exec ${CONTAINER} supervisorctl reread
        docker exec ${CONTAINER} supervisorctl update
        docker exec ${CONTAINER} supervisorctl start salt-master || true
        echo "salt-master enabled (autostart=true, .salt_enabled=1)."
        ;;
    disable)
        echo 0 > "${MARKER}"
        chmod 600 "${MARKER}"
        sed -i 's/^autostart=true/autostart=false/' "${CONF_FILE}"
        docker exec ${CONTAINER} supervisorctl stop salt-master || true
        echo "salt-master disabled (autostart=false, .salt_enabled=0)."
        ;;
    status)
        VAL=1
        [ -f "${MARKER}" ] && VAL=$(cat "${MARKER}")
        echo ".salt_enabled=${VAL} (1=legacy enabled / 0=fresh install default)"
        grep '^autostart=' "${CONF_FILE}"
        docker exec ${CONTAINER} supervisorctl status salt-master
        ;;
    *)
        echo "Usage: $0 enable|disable|status"
        exit 1
        ;;
esac
