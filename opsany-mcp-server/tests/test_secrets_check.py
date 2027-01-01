# -*- coding: utf-8 -*-
"""生产凭据 fail-fast 单测（纯标准库，无需 mcp 依赖）。

运行： python tests/test_secrets_check.py
"""
import os
import sys
import importlib.util

_BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# 直接按文件路径加载，避免触发 opsanymcp/__init__.py 连带 import starlette
_spec = importlib.util.spec_from_file_location(
    "secrets_check", os.path.join(_BASE, "opsanymcp", "secrets_check.py"))
_mod = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_mod)
check_credentials = _mod.check_credentials
assert_production_secrets = _mod.assert_production_secrets

CASES = [
    # (auth_token, bk_app_secret, expect_fatal_fields, expect_warning)
    ("CHANGEME_MCP_AUTH_TOKEN", "a-random-secret", ["server.auth_token"], False),
    ("", "a-random-secret", ["server.auth_token"], False),
    ("3b28271d-b61e-41ea-accc-ae9d31f29e9a", "a-random-secret", ["server.auth_token"], False),
    ("real-random-token", "CHANGEME_MCP_CMDB_SECRET", ["apiService.bk_app_secret"], False),
    ("real-random-token", "", ["apiService.bk_app_secret"], False),
    ("real-random-token", "5770f498-3325-43b0-9645-8c0b4bfc8baf", [], True),  # 老 cmdb secret 仅告警
    ("real-random-token", "a-random-secret", [], False),  # 全部正常
]

passed = 0
for token, secret, expect_fatal, expect_warn in CASES:
    fatal, warning = check_credentials(token, secret)
    fatal_fields = [f for f in ("server.auth_token", "apiService.bk_app_secret") if f in fatal]
    has_warn = bool(warning)
    ok = (fatal_fields == expect_fatal) and (has_warn == expect_warn)
    print(("PASS" if ok else "FAIL") + f" token={token[:18]!r:22} secret={secret[:18]!r:22} -> fatal={fatal_fields} warn={has_warn}")
    passed += 1 if ok else 0

# MCP_ALLOW_INSECURE 放行测试
os.environ["MCP_ALLOW_INSECURE"] = "1"
cfg = {"server": {"auth_token": "CHANGEME_MCP_AUTH_TOKEN"},
       "apiService": {"bk_app_secret": ""}}
fatal_msg, warn_msg = assert_production_secrets(cfg)
ok = fatal_msg == "" and warn_msg == ""
print(("PASS" if ok else "FAIL") + " MCP_ALLOW_INSECURE=1 bypass")
passed += 1 if ok else 0
del os.environ["MCP_ALLOW_INSECURE"]

# assert_production_secrets 正常路径返回空
cfg_ok = {"server": {"auth_token": "ok-token"}, "apiService": {"bk_app_secret": "ok-secret"}}
fatal_msg, warn_msg = assert_production_secrets(cfg_ok)
ok = fatal_msg == "" and warn_msg == ""
print(("PASS" if ok else "FAIL") + " assert_production_secrets normal config")
passed += 1 if ok else 0

total = len(CASES) + 2
print(f"\n{passed}/{total} passed")
sys.exit(0 if passed == total else 1)
