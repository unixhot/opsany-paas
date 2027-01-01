# -*- coding: utf-8 -*-
"""
SSH 执行器：直连 Linux 主机，用 docker 把应用跑起来。

和老 PaaSAgent 的关系：
    agent  = appengine --HTTP--> paasagent 容器 --脚本--> uwsgi + supervisord
    ssh    = appengine --SSH---> 目标主机        --docker--> 容器

两者是同一件事的两种承载方式，所以日志结构、事件状态机、失败语义都保持一致；
区别在于 SSH 这条链路不需要在目标主机上装任何常驻组件，只要 sshd + docker。
"""
import logging
import os
import posixpath
import re
import time
from urllib.parse import quote, urlparse, urlunparse

from django.conf import settings

from api import models, ports
from api.constants import (BUILD_MODE_BUILD, BUILD_MODE_IMPORT, BUILD_MODE_IMAGE,
                           INSTANCE_STATUS_RUNNING, INSTANCE_STATUS_FAILED,
                           STAGE_PREPARE, STAGE_BUILD, STAGE_MIGRATE, STAGE_STOP,
                           STAGE_RUN, STAGE_HEALTH)
from api.crypto import decrypt
from api.executor.base import BaseDeployer, DeployError
from common.ssh import SSHRunner, SSHError

logger = logging.getLogger("root")


class SSHDeployer(BaseDeployer):

    host_type = "ssh"

    # 预检时采集：主机上实际存在的 IPv4 地址
    _host_ips = frozenset()
    # 登记的 IP 不在主机网卡上时置 True，容器改为监听所有地址
    _bind_fallback = False

    # ------------------------------------------------------------------
    def _credential(self):
        """凭据：password / key 两种，都存在 credential_enc 里"""
        from api.constants import AUTH_TYPE_KEY
        secret = decrypt(self.host.credential_enc)
        if (self.host.auth_type or "") == AUTH_TYPE_KEY:
            return {"private_key": secret}
        return {"password": secret}

    def _make_ssh(self):
        kwargs = self._credential()
        return SSHRunner(
            host=self.host.ip_address,
            port=self.host.ssh_port or 22,
            username=self.host.ssh_user or "root",
            timeout=getattr(settings, "SSH_CONNECT_TIMEOUT", 15),
            **kwargs
        )

    # ------------------------------------------------------------------
    # 上线
    # ------------------------------------------------------------------
    def online(self):
        build_mode = self.resolve_build_mode()
        self.stage(STAGE_PREPARE, "目标主机：%s（类型 ssh，构建方式 %s）"
                   % (self.host.ip_address, build_mode))

        instance = self._instance()
        image = self._image_for(build_mode)

        with self._make_ssh() as ssh:
            self._preflight(ssh)

            self.stage(STAGE_BUILD, "准备镜像：%s" % image)
            self._prepare_image(ssh, build_mode, image)

            if getattr(settings, "CONTAINER_MIGRATE_ENABLED", True):
                self._migrate(ssh, image)

            self.stage(STAGE_STOP, "停止旧实例（如果有）")
            self._stop_container(ssh, self.container_name())

            self.stage(STAGE_RUN, "启动容器 %s → 宿主端口 %s" % (self.container_name(), instance.port))
            self._run_container(ssh, image, instance.port)

            self.stage(STAGE_HEALTH, "等待应用健康（最多 %s 秒）"
                       % getattr(settings, "CONTAINER_HEALTH_TIMEOUT", 120))
            ok, detail = self._wait_healthy(ssh, instance.port)
            if not ok:
                self.log("健康检查失败：%s" % detail)
                self.log("开始回滚：恢复上一个镜像")
                self._rollback(ssh, instance)
                raise DeployError("应用启动后健康检查未通过：%s" % detail)

        instance.image = image
        instance.runtime_ref = self.container_name()
        instance.status = INSTANCE_STATUS_RUNNING
        instance.health = "healthy"
        instance.save(update_fields=["image", "runtime_ref", "status", "health", "updated_at"])

        self.log("镜像 %s 已就绪并通过健康检查" % image)
        return True

    # ------------------------------------------------------------------
    def offline(self):
        self.stage(STAGE_STOP, "下架：停止容器 %s" % self.container_name())
        with self._make_ssh() as ssh:
            self._stop_container(ssh, self.container_name())

        instance = models.BkAppInstance.objects.filter(
            app_code=self.bk_app.app_code, mode=self.mode).first()
        if instance:
            instance.status = "stopped"
            instance.health = "unknown"
            instance.save(update_fields=["status", "health", "updated_at"])
            # 端口保留：重新上线时复用同一个端口，URL 因此保持不变
        self.log("下架完成")
        return True

    def health_check(self):
        instance = models.BkAppInstance.objects.filter(
            app_code=self.bk_app.app_code, mode=self.mode).first()
        if not instance or not instance.port:
            raise DeployError("应用尚未部署到这台主机")
        with self._make_ssh() as ssh:
            ok, detail = self._probe(ssh, instance.port)
        if not ok:
            raise DeployError(detail)
        return True

    # ------------------------------------------------------------------
    # 各阶段实现
    # ------------------------------------------------------------------
    def _instance(self):
        instance, _ = models.BkAppInstance.objects.get_or_create(
            app_code=self.bk_app.app_code, mode=self.mode,
            defaults={"host": self.host, "runtime_ref": self.container_name(),
                      "image": "", "status": "deploying"})
        changed = []
        if instance.host_id != self.host.id:
            instance.host = self.host
            changed.append("host")
        port = ports.allocate(self.host, self.bk_app.app_code, self.mode)
        if instance.port != port:
            instance.port = port
            changed.append("port")
        # 记录上一版本镜像，健康检查失败时用它回滚
        if instance.image:
            instance.prev_image = instance.image
            changed.append("prev_image")
        instance.status = "deploying"
        changed.append("status")
        if changed:
            instance.save(update_fields=list(set(changed)) + ["updated_at"])
        return instance

    def _image_for(self, build_mode):
        from api.constants import IMAGE_NAME_PREFIX
        app_code = self.bk_app.app_code
        explicit = self.deploy_config.get("image") or ""
        if build_mode == BUILD_MODE_IMAGE and explicit:
            return explicit

        registry = getattr(settings, "APP_IMAGE_REGISTRY", "") or ""
        tag = self.deploy_config.get("image_tag") or time.strftime("%Y%m%d%H%M%S")
        name = "%s/%s" % (registry.rstrip("/"), IMAGE_NAME_PREFIX) if registry \
            else IMAGE_NAME_PREFIX
        return "%s/%s:%s" % (name, app_code, tag)

    def _preflight(self, ssh):
        code, out = ssh.run("docker version --format '{{.Server.Version}}' 2>&1")
        if code != 0:
            raise DeployError("目标主机上的 docker 不可用：%s" % out.strip()[:300])
        self.log("docker 版本：%s" % out.strip().splitlines()[-1] if out.strip() else "docker ok")

        # 端口要绑到 host.ip_address 上，所以这个地址必须是主机自己的网卡地址。
        # 用户如果把 IP 填成域名、NAT 外部地址或负载均衡地址，`-p <ip>:port` 会报
        # "cannot assign requested address"，容器起不来。这里提前判定并降级。
        code, out = ssh.run(
            "ip -4 addr show 2>/dev/null | awk '/inet /{print $2}' | cut -d/ -f1")
        host_ips = set((out or "").split())
        if host_ips:
            self._host_ips = host_ips
            bind_ip = self.bind_address()
            if bind_ip and bind_ip not in host_ips:
                self.log(
                    "提示：%s 不是目标主机上的网卡地址（实际有 %s），"
                    "容器将改为监听所有地址；请用防火墙限制 17000-17999 的访问来源。"
                    % (bind_ip, ", ".join(sorted(host_ips))))
                self._bind_fallback = True

    def _prepare_image(self, ssh, build_mode, image):
        if build_mode == BUILD_MODE_IMAGE:
            self._pull(ssh, image)
        elif build_mode == BUILD_MODE_IMPORT:
            self._import_tar(ssh, image)
        elif build_mode == BUILD_MODE_BUILD:
            self._build(ssh, image)
        else:
            raise DeployError("未知的构建方式：%s" % build_mode)

    def _pull(self, ssh, image):
        self.log("$ docker pull %s" % image)
        code, out = ssh.run("docker pull %s 2>&1" % image,
                            on_line=self._line_logger(), timeout=1800)
        if code != 0:
            # 内网环境拉不到仓库时，只要本地已经有这个 tag 就继续
            check, _ = ssh.run("docker image inspect %s >/dev/null 2>&1" % image)
            if check == 0:
                self.log("远程仓库不可达，但目标主机上已存在该镜像，继续使用本地镜像")
                return
            raise DeployError("拉取镜像失败：%s\n%s" % (image, out[-800:]))

    def _import_tar(self, ssh, image):
        """导入手工构建的镜像。

        tar 包有两种来源，都要支持：
        ① 已经在**目标主机**上 —— 内网场景的常规做法（运维在内网构建好，scp 到目标机），
           平台不再传输，直接 `docker load`，1GB 的镜像也只要几秒；
        ② 在 **appengine 本地**（挂载卷里）—— 平台负责上传到目标主机再 load。

        早期实现只判断了 ②（`os.path.exists` 查的是 appengine 容器内路径），
        而用户在页面上填的通常是目标机上的路径，导致 import 模式永远报“包不存在”。
        """
        tar_path = (self.deploy_config.get("image_tar") or "").strip()
        if not tar_path:
            raise DeployError("“导入手工构建的镜像”需要提供镜像 tar 包路径")

        remote_tar = "/tmp/opsany-image-%s-%s.tar" % (self.bk_app.app_code, int(time.time()))
        uploaded = False

        if os.path.exists(tar_path):
            # 来源 ②：appengine 本地有文件，传到目标主机
            size_mb = os.path.getsize(tar_path) / 1024.0 / 1024.0
            self.log("上传镜像包 %.1f MB → %s" % (size_mb, remote_tar))
            ssh.put_file(tar_path, remote_tar)
            uploaded = True
        else:
            # 来源 ①：检查目标主机上是否已有这个文件
            code, out = ssh.run("if [ -f '%s' ]; then echo __FOUND__; fi" % tar_path)
            if "__FOUND__" not in (out or ""):
                raise DeployError(
                    "镜像 tar 包不存在：%s\n"
                    "请确认路径是【目标主机 %s】上的绝对路径（推荐，内网场景直接把 "
                    "docker save 的包拷到目标机），或者文件在应用引擎可访问的挂载目录里。"
                    % (tar_path, self.host.ip_address))
            remote_tar = tar_path
            self.log("使用目标主机上已有的镜像包 %s，跳过传输" % tar_path)

        try:
            self.log("$ docker load -i %s" % remote_tar)
            code, out = ssh.run("docker load -i %s 2>&1" % remote_tar,
                                on_line=self._line_logger(), timeout=3600)
            if code != 0:
                raise DeployError("导入镜像失败：%s" % out[-800:])

            # load 出来的镜像名由 tar 里的内容决定，用户不需要（也不该）自己填。
            # docker load 会输出 "Loaded image: repo:tag"；若 tar 里没有 tag，
            # 输出的是 "Loaded image ID: sha256:..."，这种情况必须让用户指定名称。
            source = (self.deploy_config.get("image_loaded_as") or "").strip()
            if not source:
                for line in (out or "").splitlines():
                    matched = re.search(r"Loaded image(?: ID)?:\s*(\S+)", line)
                    if not matched:
                        continue
                    candidate = matched.group(1).strip()
                    if candidate and not candidate.startswith("sha256:"):
                        source = candidate
                        break

            if not source:
                raise DeployError(
                    "镜像已导入，但无法确定镜像名（tar 里可能没有 tag）。"
                    "请在部署参数里用 image_loaded_as 指定 tar 包内原有的镜像名后重试。")

            if source != image:
                self.log("$ docker tag %s %s" % (source, image))
                code, tag_out = ssh.run("docker tag %s %s 2>&1" % (source, image))
                if code != 0:
                    raise DeployError("给导入的镜像打标签失败：%s" % (tag_out or "")[-400:])
        finally:
            # 只清理平台自己传上去的临时包，用户放在目标机上的文件不动
            if uploaded:
                ssh.run("rm -f %s" % remote_tar)

    def _build(self, ssh, image):
        """在目标主机上 clone + docker build。

        选择在目标主机构建而不是平台侧构建，是为了避免把整个仓库经过 SSH 传一遍；
        代价是目标主机要能访问代码仓库。内网访问不到仓库的客户应该用 import 模式。
        """
        deploy_vars = self.deploy_config.get("deploy_vars") or {}
        repo = deploy_vars.get("VCS_PATH") or deploy_vars.get("vcs_path") or ""
        branch = deploy_vars.get("VCS_VERSION") or deploy_vars.get("vcs_version") or ""
        vcs_type = (deploy_vars.get("VCS_TYPE") or "").lower()
        username = deploy_vars.get("VCS_USERNAME") or ""
        password = deploy_vars.get("VCS_PASSWORD") or ""
        build_dir = "/tmp/opsany-build-%s-%s" % (self.bk_app.app_code, int(time.time()))

        if not repo:
            raise DeployError("平台构建需要代码仓库地址，请在应用详情里配置代码库（VCS）")

        if vcs_type == "svn":
            # 老 PaaSAgent 的 build 脚本会走 svn checkout，SSH 引擎这边只实现了 git clone。
            # 直接报出来，别让它以「git clone 一个 svn 地址」的形式失败。
            raise DeployError(
                "SSH 引擎目前只支持 Git 仓库，暂不支持 SVN。请把代码库改成 Git 地址，"
                "或改用 PaaSAgent 类型的主机部署")

        # 私有仓库要靠账号密码：老 PaaSAgent 链路就是这么做的（build 脚本只拿到
        # $VCS_PATH，凭据由 agent 在调用前拼进 URL），SSH 引擎之前漏了这一步。
        repo_url = _with_git_credentials(repo, username, password)

        try:
            ssh.check("rm -rf %s && mkdir -p %s" % (build_dir, build_dir))

            # SSH 协议的仓库靠私钥：临时写到目标机，clone 完立刻删
            from api.executor import gitcred
            key_path, key_env = gitcred.prepare(ssh, self.bk_app.app_code, deploy_vars)
            try:
                clone_cmd = "git clone --depth 1 %s %s" % (repo_url, build_dir)
                if branch:
                    clone_cmd = "git clone --depth 1 -b %s %s %s" % (branch, repo_url, build_dir)
                if key_env:
                    clone_cmd = "%s %s" % (key_env, clone_cmd)
                self.log("$ %s" % _mask_url_credentials(clone_cmd))
                ssh.check(clone_cmd, on_line=self._line_logger(), timeout=1800,
                          error_message="拉取代码失败，请确认目标主机可以访问代码仓库、"
                                        "凭据（账号密码或 SSH 私钥）正确；"
                                        "内网环境请改用“导入手工构建的镜像”")
            finally:
                gitcred.cleanup(ssh, key_path)

            dockerfile = posixpath.join(build_dir, "Dockerfile")
            code, _ = ssh.run("test -f %s" % dockerfile)
            if code != 0:
                self.log("仓库中没有 Dockerfile，使用平台模板生成")
                self._upload_templates(ssh, build_dir)

            self.log("$ docker build -t %s %s" % (image, build_dir))
            ssh.check("docker build -t %s %s" % (image, build_dir),
                      on_line=self._line_logger(), timeout=3600,
                      error_message="镜像构建失败，请查看上方构建日志")
        finally:
            ssh.run("rm -rf %s" % build_dir)

    def _upload_templates(self, ssh, build_dir):
        """仓库里没有 Dockerfile 时，把平台模板补进构建目录。

        两个细节：
        1. 逐个文件上传并**跳过仓库里已存在的文件**——用户可能自己维护了 .dockerignore
           或 app.yml，整体覆盖会悄悄丢掉他们的配置；
        2. 上传完必须清理本地临时目录（render_templates 每次都会新建一个）。
        """
        from api.build import context as build_context

        # 先列仓库文件再渲染模板：运行时（Python / Go）要靠仓库里的真实文件判断
        # （go.mod / manage.py ...），比「创建应用时选的语言」可靠得多。
        code, out = ssh.run(
            "cd %s 2>/dev/null && find . -maxdepth 3 -type f | sed 's|^\\./||'" % build_dir)
        existing = set((out or "").split()) if code == 0 else set()

        local_dir = build_context.render_templates(self.bk_app, self.mode, self.deploy_config,
                                                   repo_files=existing)
        try:
            for root, _, files in os.walk(local_dir):
                for name in files:
                    local_path = os.path.join(root, name)
                    rel = os.path.relpath(local_path, local_dir).replace(os.sep, "/")
                    if rel in existing:
                        self.log("仓库中已有 %s，保留仓库里的版本" % rel)
                        continue
                    remote_path = posixpath.join(build_dir, rel)
                    # 模板可能带子目录（docker/entrypoint.sh 这类），远端没有这个目录
                    # 时 scp 会直接 Errno 2；先建好再传。
                    remote_dir = posixpath.dirname(remote_path)
                    if remote_dir and remote_dir != build_dir:
                        ssh.check("mkdir -p %s" % remote_dir,
                                  error_message="创建构建目录失败：%s" % remote_dir)
                    ssh.put_file(local_path, remote_path)
                    self.log("补充模板文件 %s" % rel)
        finally:
            build_context.cleanup(local_dir)

    def _migrate(self, ssh, image):
        """数据库迁移单独一步，失败即中止，不起新容器。

        paasagent 时代 migrate 是在 build 脚本里跑的，语义就是“部署时执行、失败即失败”，
        这里保持一致；绝不能把 migrate 放进容器 CMD（多副本/重启时会互相抢锁）。
        """
        cmd = self.deploy_config.get("migrate_cmd") or ""
        if not cmd:
            return
        self.stage(STAGE_MIGRATE, "执行数据库迁移")
        envs = self._docker_env_flags()
        self.log("$ docker run --rm %s %s %s" % (envs, image, cmd))
        code, out = ssh.run("docker run --rm %s %s %s 2>&1" % (envs, image, cmd),
                            on_line=self._line_logger(), timeout=1800)
        if code != 0:
            raise DeployError("数据库迁移失败，已中止部署（未替换线上容器）：%s" % out[-800:])

    def _stop_container(self, ssh, name):
        self.log("$ docker rm -f %s" % name)
        ssh.run("docker rm -f %s >/dev/null 2>&1 || true" % name)

    def _docker_env_flags(self):
        flags = []
        for key, value in self.app_envs().items():
            escaped = str(value).replace("\\", "\\\\").replace('"', '\\"').replace("$", "\\$")
            flags.append('-e "%s=%s"' % (key, escaped))
        return " ".join(flags)

    def bind_address(self):
        """容器端口绑定的地址（`docker run -p <bind>:<port>:<cport>`）。

        默认用主机登记的 IP，这样应用不会监听在所有网卡上；也可以在部署参数里
        用 `bind_ip` 覆盖（比如主机有多块网卡、登记的是管理网段）。

        如果这个地址不在主机网卡上（填了域名 / NAT 外部地址 / 负载均衡地址），
        返回空串表示监听所有地址——否则 `docker run -p <ip>:...` 会直接报
        "cannot assign requested address"。
        """
        if self._bind_fallback:
            return ""
        return (self.deploy_config.get("bind_ip") or self.host.ip_address or "").strip()

    def probe_address(self):
        """健康检查用的地址，必须与 bind_address 一致。

        Docker 的 `-p 10.0.0.3:17000:8080` 只把端口绑在 10.0.0.3 上，
        127.0.0.1 不会监听。早期实现这里写死 127.0.0.1，导致绑定内网 IP 后
        健康检查必然 Connection refused、部署全部失败。
        """
        bind = self.bind_address()
        if not bind or bind in ("0.0.0.0", "::"):
            return "127.0.0.1"
        return bind

    def _run_container(self, ssh, image, port):
        name = self.container_name()
        bind_ip = self.bind_address() or "0.0.0.0"
        cport = self.container_port()
        envs = self._docker_env_flags()
        volumes = self._volume_flags()

        cmd = ("docker run -d --name %s --restart=always "
               "-p %s:%s:%s %s %s %s"
               % (name, bind_ip, port, cport, envs, volumes, image))
        self.log("$ %s" % _mask_docker_run(cmd))
        code, out = ssh.run(cmd + " 2>&1", on_line=self._line_logger(), timeout=600)
        if code != 0:
            raise DeployError("启动容器失败：%s" % out[-800:])

        # 立刻回显容器是否还活着，能快速区分“启动即崩”
        code, out = ssh.run("docker inspect -f '{{.State.Status}}' %s 2>&1" % name)
        self.log("容器状态：%s" % out.strip())

    def _volume_flags(self):
        from api.constants import DEFAULT_DATA_ROOT
        root = (self.host.data_root or DEFAULT_DATA_ROOT).rstrip("/")
        base = "%s/%s/%s" % (root, self.bk_app.app_code, self.mode)
        return ("-v %s/logs:/app/logs -v %s/data:/app/data" % (base, base))

    def _line_logger(self):
        # git 失败时会把完整 URL 打进 stderr（含密码），这里逐行脱敏
        return lambda line: self.log(_mask_url_credentials(line))

    def _probe(self, ssh, port):
        path = self.health_path()
        prefix = self.url_prefix()
        addr = self.probe_address()
        candidates = ["%s%s" % (prefix, path), path]
        last = ""
        for candidate in candidates:
            cmd = ("curl -s -o /dev/null -w '%%{http_code}' --max-time 5 "
                   "http://%s:%s%s" % (addr, port, candidate))
            code, out = ssh.run(cmd)
            status = (out or "").strip()
            last = "%s -> HTTP %s" % (candidate, status or "无响应")
            if code == 0 and status in ("200", "204", "301", "302"):
                return True, last
        return False, "健康检查未通过（%s）" % last

    def _container_logs(self, ssh, reason):
        """带上容器最后几行日志，否则用户只知道“没起来”，不知道是为什么。

        这是 SSH 类型相对 paasagent 的一个优势：容器日志就在目标主机上，
        可以直接取回来放进部署日志。
        """
        code, logs = ssh.run("docker logs --tail 60 %s 2>&1" % self.container_name())
        tail = (logs or "").strip()[-1500:]
        return "%s。容器最近日志：\n%s" % (reason, tail or "（无输出）")

    def _wait_healthy(self, ssh, port):
        timeout = int(getattr(settings, "CONTAINER_HEALTH_TIMEOUT", 120))
        interval = 3
        waited = 0
        restarting = 0
        while waited <= timeout:
            # 容器已经退出就不用再等了；`--restart=always` 下崩溃会变成 restarting，
            # 这种情况也要尽早失败，而不是空等满超时（用户看不到任何原因）。
            code, out = ssh.run("docker inspect -f '{{.State.Status}}' %s 2>/dev/null"
                                % self.container_name())
            status = (out or "").strip()
            if status in ("exited", "dead"):
                return False, self._container_logs(ssh, "容器启动后已退出")
            if status == "restarting":
                restarting += 1
                if restarting >= 3:
                    return False, self._container_logs(ssh, "容器反复重启（restarting）")

            ok, detail = self._probe(ssh, port)
            if ok:
                self.log(detail)
                return True, detail
            if waited == 0:
                self.log("第 1 次探测：%s（继续等待）" % detail)
            waited += interval
            time.sleep(interval)
        return False, self._container_logs(ssh, "%s 秒内未就绪" % timeout)

    def _rollback(self, ssh, instance):
        prev = instance.prev_image
        if not prev:
            self.log("没有上一版本镜像，无法回滚，容器保持停止状态")
            return
        try:
            self._stop_container(ssh, self.container_name())
            ssh.check("docker image inspect %s >/dev/null 2>&1" % prev,
                      error_message="上一版本镜像 %s 在主机上已不存在，无法回滚" % prev)
            self._run_container(ssh, prev, instance.port)
            instance.image = prev
            instance.status = INSTANCE_STATUS_RUNNING
            instance.save(update_fields=["image", "status", "updated_at"])
            self.log("已回滚到 %s" % prev)
        except Exception as e:
            instance.status = INSTANCE_STATUS_FAILED
            instance.save(update_fields=["status", "updated_at"])
            self.log("回滚失败：%s" % e)


def _mask_docker_run(cmd):
    """日志里不要把环境变量原样打出来（含 token / 数据库口令）"""
    import re
    masked, count = re.subn(r'-e "[^"]*"', '-e ***', cmd)
    if count:
        masked += "   # 已隐藏 %s 个环境变量值" % count
    return masked


def _with_git_credentials(repo, username, password):
    """把账号密码拼进 https 地址，让 git clone 能拉私有仓库。

    老 PaaSAgent 链路就是靠这一步：build 脚本只拿到 $VCS_PATH，
    凭据由 agent 在调用前拼好。SSH 引擎原先直接用原始地址，私有仓库必然失败。

    只处理 http(s)：
      - git:// 是匿名协议，本身没有认证概念，拼了也没用；
      - ssh 地址需要密钥，平台没有代管密钥；
      - 用户自己写了 user:pass@ 的，尊重他的写法，不再覆盖。
    """
    if not repo or not (username or password):
        return repo
    try:
        parsed = urlparse(repo)
    except Exception:
        return repo
    if parsed.scheme not in ("http", "https"):
        return repo
    if "@" in (parsed.netloc or ""):
        return repo
    auth = "%s:%s@" % (quote(username or "", safe=""), quote(password or "", safe=""))
    return urlunparse(parsed._replace(netloc=auth + parsed.netloc))


def _mask_url_credentials(text):
    """把 URL 里的 user:password@ 换成 user:******@，用于日志和报错。"""
    if not text:
        return text
    return re.sub(r"(://[^:/@\s]+):([^@\s/]*)@", r"\1:******@", text)
