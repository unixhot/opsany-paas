# -*- coding: utf-8 -*-
"""SSH 协议仓库的凭据处理。

https 仓库靠「账号密码拼进 URL」，SSH 仓库（git@host:repo / ssh://）
靠私钥。平台不代管常驻密钥：每次构建临时写一份到目标主机 /tmp，
clone 完立刻删除，失败也删。

为什么不用 ssh-agent / ~/.ssh/id_rsa：目标主机是共享的，把私钥落到
固定路径会污染机器；临时文件 + umask 077 是影响面最小的做法。
"""
import base64
import time

from api.executor.base import DeployError

SSH_OPTS = "-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes"


def prepare(ssh, app_code, deploy_vars):
    """如果有私钥，写到目标主机并返回 (key_path, env_prefix)。

    env_prefix 形如 `GIT_SSH_COMMAND='ssh -i /tmp/xxx ...'`，直接拼在 git 命令前面。
    没有私钥时返回 ("", "")，调用方无需特殊处理。
    """
    auth_type = (deploy_vars.get("VCS_AUTH_TYPE") or "password").strip().lower()
    private_key = deploy_vars.get("VCS_PRIVATE_KEY") or ""
    if auth_type != "key" or not private_key.strip():
        return "", ""

    # 🔴 必须保证结尾有换行：OpenSSH 私钥最后一行没有换行符时，
    #    ssh 会报 "Load key ...: error in libcrypto"，而不是格式错误，极易误判。
    private_key = private_key.strip() + chr(10)

    path = "/tmp/opsany-gitkey-%s-%s" % (app_code, int(time.time()))
    # 走 base64 而不是 heredoc：私钥里有换行，heredoc 容易被引号/缩进破坏
    b64 = base64.b64encode(private_key.encode("utf-8")).decode("ascii")
    code, out = ssh.run(
        "umask 077 && printf %%s %s | base64 -d > %s && chmod 600 %s"
        % (b64, path, path), timeout=60)
    if code != 0:
        raise DeployError("写入 SSH 私钥失败：%s" % (out or "")[-300:])

    return path, "GIT_SSH_COMMAND='ssh -i %s %s'" % (path, SSH_OPTS)


def cleanup(ssh, key_path):
    """删除临时私钥，任何情况下都不留。"""
    if not key_path:
        return
    try:
        ssh.run("rm -f %s" % key_path, timeout=30)
    except Exception:
        pass
