#!/bin/bash
#******************************************
# Description:  OpsAny security baseline - rotate legacy default secrets
# 适用：从使用默认 ESB_TOKEN / SECRET_KEY 的旧版本升级上来的部署
#
# 用法：
#   bash security-rotate-default-secrets.sh          # 手工执行
#   bash security-rotate-default-secrets.sh --quiet  # 安装/升级脚本调用
#
# 密钥持久化（重要）：
#   有效值写入 ${INSTALL_PATH}/conf/.security-secrets（权限 600）。
#   安装脚本首次安装时把生成的随机值收进该文件；后续升级脚本先用模板覆盖
#   挂载配置，再从该文件恢复原值，因此【升级不会轮换 secret_key、不会让
#   用户反复重新登录】。只有文件不存在/值损坏/仍是默认固定值时才生成新随机值。
#
# 行为（幂等，可重复执行）：
#   1. ESB_TOKEN：login / esb / paas 三处统一。
#   2. login SECRET_KEY（bk_token AES 密钥）：独立持久化。
#   3. esb SECRET_KEY：独立持久化。
#   4. paas / appengine 的 Django SECRET_KEY：各自独立持久化（模板原有固定值同样视为不安全）。
#   5. ENGINE_API_TOKEN：paas 与 appengine 两处统一。
#   6. MCP_AUTH_TOKEN: MCP Server auth token, written to conf/.mcp_auth_token,
#      识别并轮换历史默认 UUID；MCP 独有，轮换仅影响 MCP 客户端。
#   7. 每次执行前备份当前四份配置到 conf/.security-rotate-backup-<时间戳>/。
#
# 注意：MCP 的 apiService.bk_app_secret 复用 cmdb 应用密钥（.cmdb_secret_key），
#       轮换需同步 ESB paas_app 表，属实施动作，本脚本不自动轮换。
#******************************************
set -e

INSTALL_PATH="${INSTALL_PATH:-/data/opsany}"
PAAS_CONF="${INSTALL_PATH}/conf/opsany-paas"

LOGIN_CONF="${PAAS_CONF}/login/settings_production.py.login"
ESB_CONF="${PAAS_CONF}/esb/settings_production.py.esb"
PAAS_CONF_FILE="${PAAS_CONF}/paas/settings_production.py.paas"
# appengine 容器挂载路径沿用 settings_production.py.appengine（文件名）
APPENGINE_CONF="${PAAS_CONF}/appengine/settings_production.py.appengine"
SECRETS_FILE="${INSTALL_PATH}/conf/.security-secrets"

LEGACY_ESB_TOKEN='41f076b7-afce-46eb-9e85-dab245eb0931'
LEGACY_LOGIN_SECRET='jO149njrTj4kEx6ZbUH8Zc53bfQJctINWaEzTWIsOoxSDNwK2I'
LEGACY_ESB_SECRET='iXNyPrK6vEyiz97S0ydm8mnYSr6mmAiGFfCdI4yJpNsvYkNNnF'
PLACEHOLDER_ESB='__REPLACE_AT_INSTALL_ESB_TOKEN__'
DEV_ESB='DEV_ONLY_ESB_TOKEN_NOT_FOR_PRODUCTION'
PLACEHOLDER_LOGIN='__REPLACE_AT_INSTALL_LOGIN_SECRET_KEY__'
PLACEHOLDER_ESB_SECRET='__REPLACE_AT_INSTALL_ESB_SECRET_KEY__'
PLACEHOLDER_ENGINE='__REPLACE_AT_INSTALL_ENGINE_TOKEN__'
LEGACY_DJANGO_SECRET='XEz7VLlQNdIq9iFl1t6LtWobQEcG4ayoPa2esHwatkHZxiuDf0'
PLACEHOLDER_PAAS_SECRET='__REPLACE_AT_INSTALL_PAAS_SECRET_KEY__'
PLACEHOLDER_APPENGINE_SECRET='__REPLACE_AT_INSTALL_APPENGINE_SECRET_KEY__'
# MCP Server auth token: historical public value (was hard-coded in config.yaml)
LEGACY_MCP_AUTH_TOKEN='3b28271d-b61e-41ea-accc-ae9d31f29e9a'
MCP_AUTH_TOKEN_FILE="${INSTALL_PATH}/conf/.mcp_auth_token"

QUIET=0
[ "$1" = "--quiet" ] && QUIET=1

log() { [ "${QUIET}" -eq 0 ] && echo -e "\033[32m[security-rotate] $1\033[0m" || true; }
warn() { echo -e "\033[33m[security-rotate] $1\033[0m" >&2; }
die() { echo -e "\033[31m[security-rotate] $1\033[0m" >&2; exit 1; }

[ -d "${PAAS_CONF}" ] || { [ "${QUIET}" -eq 0 ] && die "Configuration directory not found: ${PAAS_CONF}" || exit 0; }

umask 077
BACKUP_DIR="${INSTALL_PATH}/conf/.security-rotate-backup-$(date +%Y%m%d-%H%M%S)"
mkdir -p "${BACKUP_DIR}"
for f in "${LOGIN_CONF}" "${ESB_CONF}" "${PAAS_CONF_FILE}" "${APPENGINE_CONF}"; do
    [ -f "$f" ] && cp -p "$f" "${BACKUP_DIR}/$(basename "$f")"
done

read_py_str() {
    local file="$1" key="$2"
    [ -f "$file" ] || return 0
    grep -m1 "^${key} = '" "$file" | sed -n "s/^${key} = '\(.*\)'.*/\1/p"
}

replace_py_str() {
    local file="$1" key="$2" value="$3"
    [ -f "$file" ] || return 0
    sed -i "s|^${key} = '.*'|${key} = '${value}'|" "$file"
    log "$(basename "$file"): ${key} updated"
}

read_secret_file() {
    local key="$1"
    [ -f "${SECRETS_FILE}" ] || return 0
    grep -m1 "^${key}=" "${SECRETS_FILE}" | sed -n "s/^${key}=//p"
}

write_secret_file() {
    local key="$1" value="$2"
    if [ ! -f "${SECRETS_FILE}" ]; then
        umask 077
        : > "${SECRETS_FILE}"
    fi
    if grep -q "^${key}=" "${SECRETS_FILE}"; then
        sed -i "s|^${key}=.*|${key}=${value}|" "${SECRETS_FILE}"
    else
        printf '%s=%s\n' "${key}" "${value}" >> "${SECRETS_FILE}"
    fi
    chmod 600 "${SECRETS_FILE}"
}

is_placeholder() {
    case "$1" in
        ""|"${LEGACY_ESB_TOKEN}"|"${LEGACY_LOGIN_SECRET}"|"${LEGACY_ESB_SECRET}"|"${PLACEHOLDER_ESB}"|"${DEV_ESB}"|"${PLACEHOLDER_LOGIN}"|"${PLACEHOLDER_ESB_SECRET}"|"${PLACEHOLDER_ENGINE}"|"${LEGACY_DJANGO_SECRET}"|"${PLACEHOLDER_PAAS_SECRET}"|"${PLACEHOLDER_APPENGINE_SECRET}"|"${LEGACY_MCP_AUTH_TOKEN}"|"CHANGEME_MCP_AUTH_TOKEN"|"MCP_AUTH_TOKEN")
            return 0 ;;
        *) return 1 ;;
    esac
}

# --- ESB_TOKEN：三处必须一致 ---
LOGIN_ESB=$(read_py_str "${LOGIN_CONF}" ESB_TOKEN)
ESB_ESB=$(read_py_str "${ESB_CONF}" ESB_TOKEN)
PAAS_ESB=$(read_py_str "${PAAS_CONF_FILE}" ESB_TOKEN)
PERSIST_ESB=$(read_secret_file ESB_TOKEN)

NEW_ESB=""
ROTATED_ESB=0
if ! is_placeholder "${PERSIST_ESB}"; then
    NEW_ESB="${PERSIST_ESB}"
else
    for v in "${LOGIN_ESB}" "${ESB_ESB}" "${PAAS_ESB}"; do
        if ! is_placeholder "${v}"; then NEW_ESB="${v}"; break; fi
    done
    if [ -z "${NEW_ESB}" ]; then
        NEW_ESB=$(openssl rand -hex 16)
        ROTATED_ESB=1
    fi
fi
CHANGED_ESB=0
if [ "$(read_py_str "${LOGIN_CONF}" ESB_TOKEN)" != "${NEW_ESB}" ]; then
    replace_py_str "${LOGIN_CONF}" ESB_TOKEN "${NEW_ESB}"; CHANGED_ESB=1
fi
if [ "$(read_py_str "${ESB_CONF}" ESB_TOKEN)" != "${NEW_ESB}" ]; then
    replace_py_str "${ESB_CONF}" ESB_TOKEN "${NEW_ESB}"; CHANGED_ESB=1
fi
if [ "$(read_py_str "${PAAS_CONF_FILE}" ESB_TOKEN)" != "${NEW_ESB}" ]; then
    replace_py_str "${PAAS_CONF_FILE}" ESB_TOKEN "${NEW_ESB}"; CHANGED_ESB=1
fi
write_secret_file ESB_TOKEN "${NEW_ESB}"
if [ "${ROTATED_ESB}" -eq 1 ]; then
    warn "ESB_TOKEN: generated and persisted a new random value; all three configs are in sync"
elif [ "${CHANGED_ESB}" -eq 1 ]; then
    log "ESB_TOKEN: restored from persisted secrets (after template overwrite, no rotation)"
fi

# --- login SECRET_KEY（bk_token AES 密钥）---
LOGIN_SECRET=$(read_py_str "${LOGIN_CONF}" SECRET_KEY)
PERSIST_LOGIN=$(read_secret_file LOGIN_SECRET_KEY)
NEW_LOGIN_SECRET=""
ROTATED_LOGIN=0
if ! is_placeholder "${PERSIST_LOGIN}"; then
    NEW_LOGIN_SECRET="${PERSIST_LOGIN}"
elif ! is_placeholder "${LOGIN_SECRET}"; then
    NEW_LOGIN_SECRET="${LOGIN_SECRET}"
else
    NEW_LOGIN_SECRET=$(cat /dev/urandom | LC_ALL=C tr -dc 'a-zA-Z0-9' | head -c 50)
    ROTATED_LOGIN=1
fi
CHANGED_LOGIN=0
if [ "$(read_py_str "${LOGIN_CONF}" SECRET_KEY)" != "${NEW_LOGIN_SECRET}" ]; then
    replace_py_str "${LOGIN_CONF}" SECRET_KEY "${NEW_LOGIN_SECRET}"; CHANGED_LOGIN=1
fi
write_secret_file LOGIN_SECRET_KEY "${NEW_LOGIN_SECRET}"
if [ "${ROTATED_LOGIN}" -eq 1 ]; then
    warn "login SECRET_KEY: rotated and persisted. All existing bk_token sessions are invalidated; users must sign in again once."
elif [ "${CHANGED_LOGIN}" -eq 1 ]; then
    log "login SECRET_KEY: restored from persisted secrets (after upgrade overwrite, no rotation, no re-login needed)"
fi

# --- esb SECRET_KEY ---
ESB_SECRET=$(read_py_str "${ESB_CONF}" SECRET_KEY)
PERSIST_ESB_SECRET=$(read_secret_file ESB_SECRET_KEY)
NEW_ESB_SECRET=""
ROTATED_ESB_SECRET=0
if ! is_placeholder "${PERSIST_ESB_SECRET}"; then
    NEW_ESB_SECRET="${PERSIST_ESB_SECRET}"
elif ! is_placeholder "${ESB_SECRET}"; then
    NEW_ESB_SECRET="${ESB_SECRET}"
else
    NEW_ESB_SECRET=$(cat /dev/urandom | LC_ALL=C tr -dc 'a-zA-Z0-9' | head -c 50)
    ROTATED_ESB_SECRET=1
fi
CHANGED_ESB_SECRET=0
if [ "$(read_py_str "${ESB_CONF}" SECRET_KEY)" != "${NEW_ESB_SECRET}" ]; then
    replace_py_str "${ESB_CONF}" SECRET_KEY "${NEW_ESB_SECRET}"; CHANGED_ESB_SECRET=1
fi
write_secret_file ESB_SECRET_KEY "${NEW_ESB_SECRET}"
if [ "${ROTATED_ESB_SECRET}" -eq 1 ]; then
    warn "esb SECRET_KEY: generated and persisted a new random value"
elif [ "${CHANGED_ESB_SECRET}" -eq 1 ]; then
    log "esb SECRET_KEY: restored from persisted secrets (no rotation)"
fi

# --- paas Django SECRET_KEY ---
PAAS_SECRET=$(read_py_str "${PAAS_CONF_FILE}" SECRET_KEY)
PERSIST_PAAS_SECRET=$(read_secret_file PAAS_SECRET_KEY)
NEW_PAAS_SECRET=""
ROTATED_PAAS_SECRET=0
if ! is_placeholder "${PERSIST_PAAS_SECRET}"; then
    NEW_PAAS_SECRET="${PERSIST_PAAS_SECRET}"
elif ! is_placeholder "${PAAS_SECRET}"; then
    NEW_PAAS_SECRET="${PAAS_SECRET}"
else
    NEW_PAAS_SECRET=$(cat /dev/urandom | LC_ALL=C tr -dc 'a-zA-Z0-9' | head -c 50)
    ROTATED_PAAS_SECRET=1
fi
CHANGED_PAAS_SECRET=0
if [ "$(read_py_str "${PAAS_CONF_FILE}" SECRET_KEY)" != "${NEW_PAAS_SECRET}" ]; then
    replace_py_str "${PAAS_CONF_FILE}" SECRET_KEY "${NEW_PAAS_SECRET}"; CHANGED_PAAS_SECRET=1
fi
write_secret_file PAAS_SECRET_KEY "${NEW_PAAS_SECRET}"
if [ "${ROTATED_PAAS_SECRET}" -eq 1 ]; then
    warn "paas SECRET_KEY: generated and persisted a new random value"
elif [ "${CHANGED_PAAS_SECRET}" -eq 1 ]; then
    log "paas SECRET_KEY: restored from persisted secrets (after upgrade overwrite, no rotation)"
fi

# --- appengine Django SECRET_KEY ---
APPENGINE_SECRET=$(read_py_str "${APPENGINE_CONF}" SECRET_KEY)
PERSIST_APPENGINE_SECRET=$(read_secret_file APPENGINE_SECRET_KEY)
NEW_APPENGINE_SECRET=""
ROTATED_APPENGINE_SECRET=0
if ! is_placeholder "${PERSIST_APPENGINE_SECRET}"; then
    NEW_APPENGINE_SECRET="${PERSIST_APPENGINE_SECRET}"
elif ! is_placeholder "${APPENGINE_SECRET}"; then
    NEW_APPENGINE_SECRET="${APPENGINE_SECRET}"
else
    NEW_APPENGINE_SECRET=$(cat /dev/urandom | LC_ALL=C tr -dc 'a-zA-Z0-9' | head -c 50)
    ROTATED_APPENGINE_SECRET=1
fi
CHANGED_APPENGINE_SECRET=0
if [ "$(read_py_str "${APPENGINE_CONF}" SECRET_KEY)" != "${NEW_APPENGINE_SECRET}" ]; then
    replace_py_str "${APPENGINE_CONF}" SECRET_KEY "${NEW_APPENGINE_SECRET}"; CHANGED_APPENGINE_SECRET=1
fi
write_secret_file APPENGINE_SECRET_KEY "${NEW_APPENGINE_SECRET}"
if [ "${ROTATED_APPENGINE_SECRET}" -eq 1 ]; then
    warn "appengine SECRET_KEY: generated and persisted a new random value"
elif [ "${CHANGED_APPENGINE_SECRET}" -eq 1 ]; then
    log "appengine SECRET_KEY: restored from persisted secrets (after upgrade overwrite, no rotation)"
fi

# --- ENGINE_API_TOKEN：paas 与 appengine 必须一致 ---
PAAS_ENGINE=$(read_py_str "${PAAS_CONF_FILE}" ENGINE_API_TOKEN)
APPENGINE_ENGINE=$(read_py_str "${APPENGINE_CONF}" ENGINE_API_TOKEN)
PERSIST_ENGINE=$(read_secret_file ENGINE_API_TOKEN)
NEW_ENGINE=""
ROTATED_ENGINE=0
if ! is_placeholder "${PERSIST_ENGINE}"; then
    NEW_ENGINE="${PERSIST_ENGINE}"
else
    for v in "${PAAS_ENGINE}" "${APPENGINE_ENGINE}"; do
        if ! is_placeholder "${v}"; then NEW_ENGINE="${v}"; break; fi
    done
    if [ -z "${NEW_ENGINE}" ]; then
        NEW_ENGINE=$(openssl rand -hex 24)
        ROTATED_ENGINE=1
    fi
fi
CHANGED_ENGINE=0
if [ "$(read_py_str "${PAAS_CONF_FILE}" ENGINE_API_TOKEN)" != "${NEW_ENGINE}" ]; then
    replace_py_str "${PAAS_CONF_FILE}" ENGINE_API_TOKEN "${NEW_ENGINE}"; CHANGED_ENGINE=1
fi
if [ "$(read_py_str "${APPENGINE_CONF}" ENGINE_API_TOKEN)" != "${NEW_ENGINE}" ]; then
    replace_py_str "${APPENGINE_CONF}" ENGINE_API_TOKEN "${NEW_ENGINE}"; CHANGED_ENGINE=1
fi
write_secret_file ENGINE_API_TOKEN "${NEW_ENGINE}"
if [ "${ROTATED_ENGINE}" -eq 1 ]; then
    warn "ENGINE_API_TOKEN: generated and persisted a new random value; paas and appengine are in sync"
elif [ "${CHANGED_ENGINE}" -eq 1 ]; then
    log "ENGINE_API_TOKEN: restored from persisted secrets (no rotation)"
fi

# --- MCP_AUTH_TOKEN: MCP Server auth token ---
# 持久化键名复用 MCP_AUTH_TOKEN，值写入 conf/.mcp_auth_token 供 mcp_update 读取。
# 旧版本升级上来若是历史默认 UUID / 占位符 / 空，则生成新随机值（仅影响 MCP 客户端）。
CURRENT_MCP_TOKEN=""
[ -f "${MCP_AUTH_TOKEN_FILE}" ] && CURRENT_MCP_TOKEN=$(cat "${MCP_AUTH_TOKEN_FILE}" 2>/dev/null | tr -d '\r\n')
PERSIST_MCP=$(read_secret_file MCP_AUTH_TOKEN)
NEW_MCP=""
if ! is_placeholder "${PERSIST_MCP}"; then
    NEW_MCP="${PERSIST_MCP}"
elif ! is_placeholder "${CURRENT_MCP_TOKEN}"; then
    NEW_MCP="${CURRENT_MCP_TOKEN}"
else
    NEW_MCP=$(openssl rand -hex 16)
fi
# 同步两个持久化位置：.security-secrets（统一账本）与 .mcp_auth_token（脚本读取）
write_secret_file MCP_AUTH_TOKEN "${NEW_MCP}"
if [ "$(cat "${MCP_AUTH_TOKEN_FILE}" 2>/dev/null | tr -d '\r\n')" != "${NEW_MCP}" ]; then
    umask 077
    printf '%s\n' "${NEW_MCP}" > "${MCP_AUTH_TOKEN_FILE}"
    chmod 600 "${MCP_AUTH_TOKEN_FILE}"
fi
if [ -n "${CURRENT_MCP_TOKEN}" ] && [ "${CURRENT_MCP_TOKEN}" != "${NEW_MCP}" ]; then
    log "MCP_AUTH_TOKEN: restored from persisted secrets (no rotation)"
fi

log "Done. Persisted secrets file: ${SECRETS_FILE} (mode 600). If any secret was rotated, restart the affected containers (including opsany-paas-mcp-server)."
