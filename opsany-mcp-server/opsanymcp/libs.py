import hmac
import json
import os
from pathlib import Path
from typing import Optional

from starlette.requests import Request
from starlette.responses import Response

import yaml

import urllib3
urllib3.disable_warnings()


def load_yaml_config(config_path=None) -> tuple:
    if not config_path:
        current_dir = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        project_config_path = os.path.join(current_dir, "config", "config.yaml")
        user_config_path = os.path.join(str(Path.home()), ".opsany-mcp-server", "config")
        if os.path.exists(project_config_path):
            config_path = project_config_path
        elif os.path.exists(user_config_path):
            config_path = user_config_path
        else:
            config_path = project_config_path
    try:
        with open(config_path, 'r', encoding='utf-8') as file:
            config = yaml.safe_load(file)
        if not isinstance(config, dict):
            return False, f"错误: 配置文件 config 格式不正确"

        api_service = config.get("apiService")
        if not isinstance(api_service, dict):
            return False, f"错误: 配置文件 config.apiService 格式不正确"
        if not all([k in api_service for k in ["url", "bk_app_code", "bk_app_secret"]]):
            return False, f"错误: 配置文件 config.apiService 缺少必要项"
        return True, config
    except FileNotFoundError:
        return False, f"错误: 配置文件 '{config_path}' 不存在"
    except yaml.YAMLError as e:
        return False, f"错误: 无法解析 YAML 文件 '{config_path}': {e}"
    except Exception as e:
        return False, f"错误: 未知的错误: {str(e)}"


def _unauthorized(message="Invalid mcp auth token"):
    return Response(
        content=json.dumps({"error": message}),
        status_code=401,
        media_type="application/json",
    )


def check_auth(request, expected_token: Optional[str]) -> Optional[Response]:
    """检查 mcp-auth-token，失败返回 401。

    注意：ASGI scope 的 headers 是原始 bytes，不能直接 decode 任意字节；
    非法 UTF-8 也必须稳定返回 401，而不是抛出 UnicodeDecodeError 变成 500。
    """
    if not expected_token:
        # 服务端未配置 token 时 fail-closed，避免空 token 意外放行
        return _unauthorized()

    if isinstance(request, Request):
        # Starlette Request.headers 使用 latin-1 解码，不会抛 UnicodeDecodeError
        auth_token = request.headers.get("mcp-auth-token", "")
    else:
        raw_token = None
        for key, value in request.get("headers", []):
            if key.lower() == b"mcp-auth-token":
                raw_token = value
                break
        if not raw_token:
            return _unauthorized("Missing Authorization header: mcp-auth-token")
        try:
            auth_token = raw_token.decode("utf-8") if isinstance(raw_token, (bytes, bytearray)) else str(raw_token)
        except UnicodeDecodeError:
            return _unauthorized()

    if not auth_token:
        return _unauthorized("Missing Authorization header: mcp-auth-token")

    if not hmac.compare_digest(str(auth_token), str(expected_token)):
        return _unauthorized()
    return None

