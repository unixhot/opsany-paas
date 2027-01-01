# -*- coding: utf-8 -*-
"""
主机凭据的加解密。

SSH 密码、私钥、kubeconfig 属于高敏感信息，落库前统一 AES-GCM 加密。
密钥由 settings.SECRET_KEY 派生，因此：

- 换 SECRET_KEY 之后旧的凭据无法解密，需要重新录入（这一点写进了升级说明）；
- 密文自带随机 nonce，同一明文两次加密结果不同，无法用密文比对撞库。
"""
import base64
import hashlib
import logging

from django.conf import settings

logger = logging.getLogger("root")

_PREFIX = "gcm1$"


def _get_key():
    raw = "{}::opsany-host-credential".format(settings.SECRET_KEY).encode("utf-8")
    return hashlib.sha256(raw).digest()


def _load_aesgcm():
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
    return AESGCM


def is_encrypted(value):
    return isinstance(value, str) and value.startswith(_PREFIX)


def encrypt(plain_text):
    """明文 -> 密文。空值原样返回，避免库里出现无意义的密文。"""
    if not plain_text:
        return ""
    try:
        AESGCM = _load_aesgcm()
    except ImportError:
        # 没有 cryptography 时退化为 base64，仅用于开发环境，
        # 生产镜像的 requirements.txt 里已经带上 cryptography。
        logger.warning("cryptography not installed, host credential is stored with base64 only")
        return _PREFIX + "b64$" + base64.b64encode(plain_text.encode("utf-8")).decode("ascii")

    import os
    key = _get_key()
    nonce = os.urandom(12)
    cipher = AESGCM(key).encrypt(nonce, plain_text.encode("utf-8"), None)
    payload = base64.b64encode(nonce + cipher).decode("ascii")
    return _PREFIX + payload


def decrypt(cipher_text):
    """密文 -> 明文。非法/空值返回空串，不抛异常，避免因为一条坏数据让页面 500。"""
    if not cipher_text:
        return ""
    if not is_encrypted(cipher_text):
        # 兼容历史明文数据（理论上不该出现）
        return cipher_text

    body = cipher_text[len(_PREFIX):]
    if body.startswith("b64$"):
        try:
            return base64.b64decode(body[4:]).decode("utf-8")
        except Exception:
            logger.exception("decode credential failed")
            return ""

    try:
        AESGCM = _load_aesgcm()
        raw = base64.b64decode(body)
        nonce, cipher = raw[:12], raw[12:]
        return AESGCM(_get_key()).decrypt(nonce, cipher, None).decode("utf-8")
    except Exception:
        logger.exception("decrypt credential failed, maybe SECRET_KEY changed")
        return ""
