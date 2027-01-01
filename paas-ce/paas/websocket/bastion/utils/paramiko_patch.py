# -*- coding: utf-8 -*-
"""
paramiko 兼容性补丁 —— 适配老机器（旧版 SSH 服务端）

背景:
    paramiko 3.x 客户端用 RSA 密钥做用户认证时，通过 auth_handler._finalize_pubkey_algorithm
    读取服务端 EXT_INFO 中的 server-sig-algs 来选择签名算法；老机器（旧版 SSH 服务端）
    不发送 EXT_INFO，paramiko 会回退到 rsa-sha2-512/rsa-sha2-256，导致认证失败。

    原先的解决办法是手工修改
    /usr/local/lib/python3.7/site-packages/paramiko/transport.py
    在 start_client() 中加一行:
        self.server_extensions = {"server-sig-algs": "ssh-rsa"}
    每台机器都要改且 pip 重装/升级 paramiko 后会被覆盖。

    现改为应用启动时 monkey-patch，随代码发布自动生效，无需手工改源码。

原理:
    预设 server_extensions = {"server-sig-algs": "ssh-rsa"} 后:
    - 老服务端不回 EXT_INFO -> 该预设保留 -> paramiko 认证时选用 ssh-rsa（SHA-1）
    - 新服务端回 EXT_INFO   -> _parse_ext_info 用真实值覆盖预设 -> 行为与原版一致

    因此该补丁对老机器生效、对新机器无副作用，且覆盖所有连接入口
    （SSHClient.connect / Transport / sshtunnel.SSHTunnelForwarder 均走 start_client）。
"""

import logging

logger = logging.getLogger("app")

_PATCHED_FLAG = "_opsany_sig_algs_patched"


def apply_paramiko_patch():
    """
    给 paramiko Transport.start_client 打补丁（幂等，可安全重复调用）。
    返回 True 表示补丁已生效（或早已生效），False 表示 paramiko 不可用。
    """
    try:
        import paramiko.transport
    except ImportError:
        logger.warning("[WARN] paramiko not installed, skip paramiko sig-algs patch")
        return False

    Transport = paramiko.transport.Transport
    if getattr(Transport, _PATCHED_FLAG, False):
        return True

    _orig_start_client = Transport.start_client

    def _patched_start_client(self, *args, **kwargs):
        # 与原手工补丁位置一致：在协商线程启动前预设 server-sig-algs
        try:
            self.server_extensions = {"server-sig-algs": "ssh-rsa"}
        except Exception:
            pass
        return _orig_start_client(self, *args, **kwargs)

    _patched_start_client.__name__ = getattr(_orig_start_client, "__name__", "_patched_start_client")
    _patched_start_client.__doc__ = getattr(_orig_start_client, "__doc__", None)

    Transport.start_client = _patched_start_client
    setattr(Transport, _PATCHED_FLAG, True)
    logger.info("[INFO] paramiko Transport.start_client patched: server-sig-algs=ssh-rsa (for legacy servers)")
    return True
