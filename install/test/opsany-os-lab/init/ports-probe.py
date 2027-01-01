#!/usr/bin/env python3
"""OpsAny OS Lab 端口占位服务.

让每台容器里 8888 / 9100 / 10050 真的有进程监听并可被采集：

  8888  OpsMini 风格 HTTP -> GET / 返回主机身份 JSON
  9100  Prometheus /metrics -> node_exporter 风格的节点指标文本
  10050 Zabbix agent -> 支持 ZBXD 协议，回应 agent.ping 等常用 key

用途是让 OpsAny 的纳管/采集链路能真跑通。要装真实 Agent 时先在容器内执行：
  systemctl disable --now opsany-lab-ports
再启动你自己的 OpsMini / node_exporter / zabbix-agent。
"""
import json
import os
import socket
import socketserver
import struct
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer

# ThreadingHTTPServer 是 Python 3.7+ 才有；openSUSE Leap 15.6 自带 Python 3.6，
# 用 ThreadingMixIn + HTTPServer 组合出等价实现，兼容 3.6 ~ 3.13。
try:
    from http.server import ThreadingHTTPServer
except ImportError:
    class ThreadingHTTPServer(socketserver.ThreadingMixIn, HTTPServer):
        daemon_threads = True
        allow_reuse_address = True

ZBXD = b"ZBXD\x01"
# 容器内 /run 是 tmpfs；允许覆盖便于在其它环境验证脚本
RUN_DIR = os.environ.get("LAB_RUN_DIR", "/run/opsany-lab")


def host_info():
    info = {}
    try:
        with open("/etc/os-release") as fh:
            for line in fh:
                if "=" in line:
                    key, val = line.strip().split("=", 1)
                    info[key] = val.strip('"')
    except OSError:
        pass
    info["hostname"] = socket.gethostname()
    try:
        with open("/etc/machine-id") as fh:
            info["machine_id"] = fh.read().strip()
    except OSError:
        info["machine_id"] = "unknown"
    try:
        with open("/proc/uptime") as fh:
            info["uptime_seconds"] = float(fh.read().split()[0])
    except (OSError, ValueError, IndexError):
        info["uptime_seconds"] = 0.0
    info["lab"] = "opsany-os-lab"
    return info


def esc(value):
    return str(value).replace("\\", "\\\\").replace("\n", "\\n").replace('"', '\\"')


def metrics(info):
    labels = (
        'hostname="%s",id="%s",name="%s",pretty_name="%s",version_id="%s"'
        % (
            esc(info["hostname"]),
            esc(info.get("ID", "unknown")),
            esc(info.get("NAME", "unknown")),
            esc(info.get("PRETTY_NAME", "unknown")),
            esc(info.get("VERSION_ID", "unknown")),
        )
    )
    return "\n".join(
        [
            "# HELP node_os_info Operating system information of the lab host.",
            "# TYPE node_os_info gauge",
            "node_os_info{%s} 1" % labels,
            "# HELP node_uname_info Labeled system information provided by uname.",
            "# TYPE node_uname_info gauge",
            'node_uname_info{hostname="%s"} 1' % esc(info["hostname"]),
            "# HELP node_lab_uptime_seconds Uptime of the container host.",
            "# TYPE node_lab_uptime_seconds gauge",
            "node_lab_uptime_seconds %s" % info["uptime_seconds"],
            "# HELP node_lab_info Lab host identity.",
            "# TYPE node_lab_info gauge",
            'node_lab_info{hostname="%s",machine_id="%s",lab="opsany-os-lab"} 1'
            % (esc(info["hostname"]), esc(info["machine_id"])),
            "",
        ]
    )


class HTTPHandler(BaseHTTPRequestHandler):
    def do_GET(self):
        info = host_info()
        if self.server.server_port == 9100 or self.path.startswith("/metrics"):
            body = metrics(info).encode("utf-8")
            ctype = "text/plain; version=0.0.4; charset=utf-8"
        else:
            body = json.dumps(info, ensure_ascii=False, indent=2).encode("utf-8")
            ctype = "application/json; charset=utf-8"
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


class ZabbixHandler(socketserver.BaseRequestHandler):
    def handle(self):
        self.request.settimeout(5)
        try:
            raw = self.request.recv(65536)
        except OSError:
            return
        if not raw:
            return
        key = raw[13:] if raw.startswith(ZBXD) else raw
        key = key.decode("utf-8", "ignore").strip()
        base = key.split("[")[0].split("\n")[0].strip()
        info = host_info()
        answers = {
            "agent.ping": "1",
            "agent.version": "OpsAny-OS-Lab-1.0",
            "system.hostname": info["hostname"],
            "system.uname": "Linux %s" % info["hostname"],
            "system.localtime": "0",
            "proc.num": "1",
            "vfs.fs.size": "0",
        }
        value = answers.get(base, "ZBX_NOTSUPPORTED: Unsupported item key.")
        payload = value.encode("utf-8")
        try:
            self.request.sendall(ZBXD + struct.pack("<Q", len(payload)) + payload)
        except OSError:
            pass


def serve_http(port):
    server = ThreadingHTTPServer(("0.0.0.0", port), HTTPHandler)
    server.daemon_threads = True
    server.serve_forever()


def serve_zabbix():
    class Server(socketserver.ThreadingTCPServer):
        allow_reuse_address = True
        daemon_threads = True

    with Server(("0.0.0.0", 10050), ZabbixHandler) as server:
        server.serve_forever()


def main():
    os.makedirs(RUN_DIR, exist_ok=True)
    workers = [
        threading.Thread(target=serve_http, args=(8888,), daemon=True),
        threading.Thread(target=serve_http, args=(9100,), daemon=True),
        threading.Thread(target=serve_zabbix, daemon=True),
    ]
    for worker in workers:
        worker.start()
    with open(os.path.join(RUN_DIR, "ports-ok"), "w") as fh:
        fh.write("OK")
    for worker in workers:
        worker.join()


if __name__ == "__main__":
    main()
