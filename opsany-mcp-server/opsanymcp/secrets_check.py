# -*- coding: utf-8 -*-
"""生产凭据 fail-fast 校验（仅依赖标准库，便于单测）。

规则：
  - server.auth_token / apiService.bk_app_secret 为空、占位符、或已知默认固定值
    -> 生产环境拒绝启动（fail-fast）。
  - cmdb 应用密钥轮换需同步 ESB paas_app 表，属实施动作，
    服务端无法自动完成 -> 仅告警，不阻断。
  - 本地开发显式设置 MCP_ALLOW_INSECURE=1 可跳过强校验（严禁用于生产）。
"""

import os

# 历史默认固定值（永不视为有效凭据）
LEGACY_AUTH_TOKEN = "3b28271d-b61e-41ea-accc-ae9d31f29e9a"
LEGACY_CMDB_SECRET = "5770f498-3325-43b0-9645-8c0b4bfc8baf"

# 占位符 + 默认固定值，统一小写比较
INSECURE_VALUES = {
    "changeme", "changeme_mcp_auth_token", "changeme_mcp_cmdb_secret",
    "mcp_auth_token", "cmdb_secret_key",
    LEGACY_AUTH_TOKEN.lower(), LEGACY_CMDB_SECRET.lower(),
}


def _norm(value) -> str:
    return "" if value is None else str(value).strip().lower()


def check_credentials(auth_token, bk_app_secret) -> tuple:
    """返回 (fatal_fields, warning_message)。

    fatal_fields 非空表示必须拒绝启动；warning_message 为非空时仅告警。
    """
    fatal = []
    warning = ""

    token = _norm(auth_token)
    if not token or token in INSECURE_VALUES or token == LEGACY_AUTH_TOKEN.lower():
        fatal.append("server.auth_token")

    secret = _norm(bk_app_secret)
    if secret == LEGACY_CMDB_SECRET.lower():
        # cmdb secret 轮换需同步 ESB paas_app，属实施动作：告警不阻断
        warning = (
            "WARNING: apiService.bk_app_secret 仍为已知默认固定值，"
            "请按升级文档轮换 cmdb 应用密钥并同步 ESB 平台注册（本服务端无法自动轮换）。"
        )
    elif not secret or secret in INSECURE_VALUES:
        fatal.append("apiService.bk_app_secret")

    return fatal, warning


def assert_production_secrets(config: dict) -> tuple:
    """从 opsany_config 取凭据校验；返回 (fatal_message, warning_message)。

    MCP_ALLOW_INSECURE=1 时跳过强校验（仅本地开发使用）。
    """
    if os.environ.get("MCP_ALLOW_INSECURE", "") == "1":
        return "", ""

    server_cfg = config.get("server", {}) or {}
    api_service = config.get("apiService", {}) or {}
    fatal_fields, warning = check_credentials(
        server_cfg.get("auth_token"), api_service.get("bk_app_secret")
    )
    if fatal_fields:
        msg = (
            "FATAL: 检测到占位符或默认凭据，拒绝启动：" + ", ".join(fatal_fields)
            + "。请先执行安装/升级脚本（security-rotate-default-secrets.sh）注入随机密钥；"
            "本地开发可设置 MCP_ALLOW_INSECURE=1（严禁用于生产）。"
        )
        return msg, warning
    return "", warning
