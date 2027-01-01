# -*- coding: utf-8 -*-
"""
主机连接测试。

这是替代原来“激活 Agent”按钮能力的核心：
老链路靠 `GET /v1/app/healthz` 判断 agent 活着；
新链路直接 SSH 上去看 docker、磁盘、端口，把“能不能在这台机上部署”一次说清楚，
而不是等用户点了部署才失败。
"""
import logging

from api import utils
from api.constants import HOST_TYPE_AGENT, HOST_TYPE_SSH, HOST_TYPE_K8S
from api.crypto import decrypt
from common.ssh import SSHRunner

logger = logging.getLogger("root")


class CheckResult(object):

    def __init__(self, ok, message, details=None):
        self.ok = ok
        self.message = message
        self.details = details or []

    def as_dict(self):
        return {"ok": self.ok, "message": self.message, "details": self.details}


def check(bk_server):
    host_type = getattr(bk_server, "host_type", None) or HOST_TYPE_AGENT
    try:
        if host_type == HOST_TYPE_SSH:
            return _check_ssh(bk_server)
        if host_type == HOST_TYPE_K8S:
            return _check_k8s(bk_server)
        return _check_agent(bk_server)
    except Exception as e:
        logger.exception("host check failed: %s", bk_server.id)
        return CheckResult(False, str(e))


# ----------------------------------------------------------------------
def _check_agent(bk_server):
    try:
        resp = utils.check_agent_health(bk_server)
    except Exception as e:
        return CheckResult(False, "PaaSAgent 不可达：%s" % e)
    mac = (resp or {}).get("mac", "") if isinstance(resp, dict) else ""
    return CheckResult(True, "PaaSAgent 正常", [{"item": "agent", "value": mac or "ok"}])


def _check_ssh(bk_server):
    from api.constants import AUTH_TYPE_KEY
    secret = decrypt(bk_server.credential_enc)
    if not secret:
        return CheckResult(False, "没有读取到 SSH 凭据，请重新录入密码或私钥")

    kwargs = {"private_key": secret} if bk_server.auth_type == AUTH_TYPE_KEY else {"password": secret}
    ssh = SSHRunner(host=bk_server.ip_address, port=bk_server.ssh_port or 22,
                    username=bk_server.ssh_user or "root", timeout=10, **kwargs)
    details = []

    try:
        ssh.connect()
    except Exception as e:
        return CheckResult(False, "SSH 登录失败：%s" % e)

    try:
        code, out = ssh.run("docker version --format '{{.Server.Version}}' 2>&1")
        if code != 0:
            return CheckResult(False, "目标主机上的 docker 不可用：%s" % (out or "").strip()[:300])
        docker_version = (out or "").strip().splitlines()[-1] if (out or "").strip() else ""
        details.append({"item": "docker", "value": docker_version or "ok"})

        # 磁盘：镜像和日志都会落在 data_root
        from api.constants import DEFAULT_DATA_ROOT
        root = bk_server.data_root or DEFAULT_DATA_ROOT
        code, out = ssh.run("df -Ph %s 2>/dev/null | tail -1 || df -Ph / | tail -1" % root)
        if code == 0 and out.strip():
            parts = out.split()
            if len(parts) >= 4:
                details.append({"item": "磁盘可用", "value": " ".join(parts[1:4])})

        # 端口段：抽查 3 个端点，被占用说明这台机可能已经跑着别的应用
        import random
        from api.constants import PORT_RANGE_START, PORT_RANGE_END
        samples = random.sample(range(PORT_RANGE_START, PORT_RANGE_END), 3)
        busy = []
        for port in samples:
            code, out = ssh.run("ss -lnt 2>/dev/null | grep -q ':%s ' && echo busy || echo free" % port)
            if "busy" in (out or ""):
                busy.append(port)
        details.append({"item": "端口段", "value": "%s-%s，抽查 %s 个%s"
                        % (PORT_RANGE_START, PORT_RANGE_END, len(samples),
                           "，占用 %s" % busy if busy else "，均空闲")})

        # 目录可写：部署时会往里写 logs/data
        code, out = ssh.run("mkdir -p %s && test -w %s && echo ok" % (root, root))
        if code != 0:
            return CheckResult(False, "数据目录 %s 不可写：%s" % (root, (out or "").strip()[:200]))
        details.append({"item": "数据目录", "value": root})

        # 出口检查：平台构建模式要能访问代码仓库，这里只提示不阻断
        return CheckResult(True, "SSH 主机可用，可以在上面部署容器", details)
    finally:
        ssh.close()


def _check_k8s(bk_server):
    from api.executor.k8s import K8sDeployer
    from django.conf import settings

    if not getattr(settings, "ENABLE_K8S_HOST_TYPE", False):
        return CheckResult(False, "Kubernetes 类型暂未开放")

    if not decrypt(bk_server.kubeconfig_enc):
        return CheckResult(False, "没有配置 kubeconfig")

    try:
        deployer = K8sDeployer(bk_server, _DummyApp(), "test", {}, _DummyEvent())
        client = deployer._clients()
        v1 = client.CoreV1Api()
        nodes = v1.list_node()
        ready = [n.metadata.name for n in (nodes.items or [])
                 if any(c.type == "Ready" and c.status == "True" for c in (n.status.conditions or []))]
        if not ready:
            return CheckResult(False, "集群里没有 Ready 的节点")
        return CheckResult(True, "Kubernetes 集群可用，Ready 节点 %s 个" % len(ready),
                           [{"item": "节点", "value": ", ".join(ready[:5])}])
    except Exception as e:
        return CheckResult(False, "连接 Kubernetes 失败：%s" % e)


class _DummyApp(object):
    app_code = ""
    app_lang = ""
    token = ""


class _DummyEvent(object):
    id = ""
