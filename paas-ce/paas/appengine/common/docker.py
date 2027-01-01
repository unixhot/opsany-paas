# -*- coding: utf-8 -*-
"""
通过 Docker Engine API（unix socket）在指定容器里执行命令。

为什么需要它：入口 nginx 是独立容器，appengine 要让它 reload 只能借宿主机的 docker。
不走 `docker` CLI 是因为 appengine 镜像里没有也不需要装 docker 客户端，
直接说 HTTP 协议反而更稳（也避免往镜像里塞一个 30MB 的二进制）。

没挂载 socket 时所有调用都会抛 DockerUnavailable，调用方负责降级，
不会因为这一点让整个部署流程崩掉。
"""
import http.client
import json
import logging
import os
import socket

logger = logging.getLogger("root")

DEFAULT_SOCKET = "/var/run/docker.sock"


class DockerError(Exception):
    pass


class DockerUnavailable(DockerError):
    pass


class _UnixHTTPConnection(http.client.HTTPConnection):

    def __init__(self, socket_path, timeout=120):
        super(_UnixHTTPConnection, self).__init__("localhost", timeout=timeout)
        self._socket_path = socket_path

    def connect(self):
        sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        sock.settimeout(self.timeout)
        sock.connect(self._socket_path)
        self.sock = sock


def _socket_path():
    return os.environ.get("DOCKER_SOCKET") or DEFAULT_SOCKET


def available():
    return os.path.exists(_socket_path())


class _Session(object):

    def __init__(self, timeout=120):
        path = _socket_path()
        if not os.path.exists(path):
            raise DockerUnavailable(
                "未找到 docker socket（%s）。appengine 容器需要挂载 /var/run/docker.sock "
                "才能自动重载入口 nginx；请按升级说明更新 appengine 的启动参数。" % path)
        self.conn = _UnixHTTPConnection(path, timeout=timeout)

    def request(self, method, url, body=None):
        headers = {"Content-Type": "application/json"}
        payload = None if body is None else json.dumps(body).encode("utf-8")
        try:
            self.conn.request(method, url, body=payload, headers=headers)
            return self.conn.getresponse()
        except FileNotFoundError:
            raise DockerUnavailable("docker socket 不存在")
        except (socket.timeout, OSError) as e:
            raise DockerError("访问 docker socket 失败：%s" % e)

    def json(self, method, url, body=None):
        resp = self.request(method, url, body)
        raw = resp.read()
        if resp.status >= 400:
            raise DockerError("docker api %s %s 返回 %s：%s"
                              % (method, url, resp.status, raw.decode("utf-8", "replace")[:300]))
        try:
            return json.loads(raw.decode("utf-8"))
        except Exception:
            return {}

    def close(self):
        try:
            self.conn.close()
        except Exception:
            pass


def run_in_container(container, cmd, timeout=120):
    """在容器里执行命令，返回 (exit_code, output)。"""
    if isinstance(cmd, str):
        cmd = ["/bin/sh", "-c", cmd]

    session = _Session(timeout=timeout)
    try:
        created = session.json("POST", "/containers/%s/exec" % container, {
            "Cmd": cmd,
            "AttachStdout": True,
            "AttachStderr": True,
            "Tty": True,
        })
        exec_id = created.get("Id")
        if not exec_id:
            raise DockerError("创建 exec 失败：%s" % created)

        resp = session.request("POST", "/exec/%s/start" % exec_id,
                               {"Detach": False, "Tty": True})
        output = resp.read().decode("utf-8", "replace")

        info = session.json("GET", "/exec/%s/json" % exec_id)
        return info.get("ExitCode", -1), output
    finally:
        session.close()


def container_running(container):
    try:
        session = _Session(timeout=15)
        try:
            info = session.json("GET", "/containers/%s/json" % container)
            return bool(info.get("State", {}).get("Running"))
        finally:
            session.close()
    except DockerError:
        return False
