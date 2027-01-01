# -*- coding: utf-8 -*-
"""
极简 SSH 执行封装。

只做三件事：跑命令（能逐行回调）、传文件、清理。不做连接池——
部署是低频操作，每次新建连接反而更省心（不会因为长连接超时踩坑）。
"""
import logging
import stat

logger = logging.getLogger("root")


class SSHError(Exception):
    pass


class SSHRunner(object):

    def __init__(self, host, port=22, username="root", password=None,
                 private_key=None, timeout=15):
        self.host = host
        self.port = int(port or 22)
        self.username = username or "root"
        self.password = password
        self.private_key = private_key
        self.timeout = timeout
        self._client = None

    # ------------------------------------------------------------------
    def connect(self):
        if self._client is not None:
            return self._client
        try:
            import paramiko
        except ImportError:
            raise SSHError("目标主机需要 SSH 通道，但服务端未安装 paramiko，"
                           "请重新构建 appengine 镜像（requirements.txt 已包含 paramiko）")

        client = paramiko.SSHClient()
        client.set_missing_host_key_policy(paramiko.AutoAddPolicy())
        try:
            kwargs = dict(hostname=self.host, port=self.port, username=self.username,
                          timeout=self.timeout, banner_timeout=self.timeout,
                          auth_timeout=self.timeout, allow_agent=False, look_for_keys=False)
            if self.private_key:
                kwargs["pkey"] = self._load_key(paramiko, self.private_key)
                if self.password:
                    kwargs["passphrase"] = self.password
            else:
                kwargs["password"] = self.password or ""
            client.connect(**kwargs)
        except SSHError:
            raise
        except Exception as e:
            raise SSHError("SSH 连接 %s:%s 失败：%s" % (self.host, self.port, e))
        self._client = client
        return client

    @staticmethod
    def _load_key(paramiko, private_key):
        import io
        data = private_key if isinstance(private_key, bytes) else private_key.encode("utf-8")
        last_error = None
        for key_cls in (paramiko.RSAKey, paramiko.ECDSAKey, paramiko.Ed25519Key):
            try:
                return key_cls.from_private_key(io.StringIO(data.decode("utf-8")))
            except Exception as e:  # noqa: BLE001 - 逐个算法试探
                last_error = e
        raise SSHError("解析 SSH 私钥失败：%s" % last_error)

    # ------------------------------------------------------------------
    def run(self, command, on_line=None, timeout=1800, sudo=False):
        """执行命令，返回 (exit_code, full_output)。

        on_line 用于把输出实时回写事件日志；命令执行期间不会阻塞日志展示。
        """
        client = self.connect()
        if sudo and self.username != "root":
            command = "sudo -n " + command
        try:
            chan = client.get_transport().open_session(timeout=self.timeout)
            chan.settimeout(timeout)
            chan.set_combine_stderr(True)
            chan.exec_command(command)
        except Exception as e:
            raise SSHError("在 %s 上执行命令失败：%s" % (self.host, e))

        lines = []
        buf = b""
        try:
            while True:
                if chan.recv_ready():
                    chunk = chan.recv(65536)
                    if not chunk:
                        break
                    buf += chunk
                    while b"\n" in buf:
                        raw, buf = buf.split(b"\n", 1)
                        line = raw.decode("utf-8", "replace").rstrip("\r")
                        lines.append(line)
                        if on_line:
                            on_line(line)
                elif chan.exit_status_ready():
                    # 已退出，把残留数据读完
                    while chan.recv_ready():
                        chunk = chan.recv(65536)
                        if not chunk:
                            break
                        buf += chunk
                    break
                else:
                    import select
                    select.select([chan], [], [], 1.0)
        except Exception as e:
            raise SSHError("读取命令输出失败：%s" % e)

        if buf:
            line = buf.decode("utf-8", "replace").rstrip("\r")
            if line:
                lines.append(line)
                if on_line:
                    on_line(line)

        exit_code = chan.recv_exit_status()
        chan.close()
        return exit_code, "\n".join(lines)

    def check(self, command, on_line=None, timeout=1800, error_message=None):
        """执行并断言退出码为 0，失败时抛 SSHError（带最后若干行输出，便于定位）"""
        code, output = self.run(command, on_line=on_line, timeout=timeout)
        if code != 0:
            tail = "\n".join(output.splitlines()[-15:])
            raise SSHError(error_message or ("命令执行失败（exit=%s）：%s\n%s"
                                            % (code, command, tail)))
        return output

    # ------------------------------------------------------------------
    def put_file(self, local_path, remote_path):
        client = self.connect()
        sftp = None
        try:
            sftp = client.open_sftp()
            sftp.put(local_path, remote_path)
        except Exception as e:
            raise SSHError("传输文件到 %s 失败：%s" % (self.host, e))
        finally:
            if sftp:
                sftp.close()

    def put_text(self, content, remote_path, mode=0o600):
        client = self.connect()
        sftp = None
        try:
            sftp = client.open_sftp()
            with sftp.file(remote_path, "w") as f:
                f.write(content)
            sftp.chmod(remote_path, mode)
        except Exception as e:
            raise SSHError("写入远端文件 %s 失败：%s" % (remote_path, e))
        finally:
            if sftp:
                sftp.close()

    def put_dir(self, local_dir, remote_dir):
        """递归上传目录（只用于模板这类小体积内容）"""
        import os
        client = self.connect()
        sftp = None
        try:
            sftp = client.open_sftp()
            self._mkdir_p(sftp, remote_dir)
            for root, dirs, files in os.walk(local_dir):
                rel = os.path.relpath(root, local_dir)
                target = remote_dir if rel == "." else "%s/%s" % (remote_dir, rel.replace(os.sep, "/"))
                self._mkdir_p(sftp, target)
                for name in files:
                    sftp.put(os.path.join(root, name), "%s/%s" % (target, name))
        except Exception as e:
            raise SSHError("上传目录到 %s 失败：%s" % (self.host, e))
        finally:
            if sftp:
                sftp.close()

    @staticmethod
    def _mkdir_p(sftp, path):
        parts = [p for p in path.split("/") if p]
        current = "/" if path.startswith("/") else ""
        for part in parts:
            current = "%s/%s" % (current.rstrip("/"), part) if current else part
            try:
                sftp.stat(current)
            except IOError:
                sftp.mkdir(current)

    # ------------------------------------------------------------------
    def close(self):
        if self._client is not None:
            try:
                self._client.close()
            except Exception:
                pass
            self._client = None

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc_val, exc_tb):
        self.close()
        return False
