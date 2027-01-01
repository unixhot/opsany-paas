# -*- coding: utf-8 -*-
"""
部署执行器的公共基类。

三种主机类型（agent / ssh / k8s）共用同一套「事件日志 + 状态机」，
差异只在“怎么把镜像跑起来”这一层，所以放在基类里的都是与运行方式无关的东西。
"""
import logging

from api import models
from api.constants import STAGE_LABELS

logger = logging.getLogger("root")

STATUS_STARTED = "STARTED"
STATUS_PENDING = "PENDING"
STATUS_SUCCESS = "SUCCESS"
STATUS_FAILURE = "FAILURE"


class DeployError(Exception):
    """部署过程中可以直接展示给用户的错误"""


class BaseDeployer(object):

    #: agent / ssh / k8s，由子类覆盖
    host_type = None

    def __init__(self, host, bk_app, mode, deploy_config, event):
        self.host = host
        self.bk_app = bk_app
        self.mode = mode
        self.deploy_config = deploy_config or {}
        self.event = event
        self._stage = None

    # ------------------------------------------------------------------
    # 日志与状态
    # ------------------------------------------------------------------
    def log(self, text):
        """逐行写事件日志。

        老链路里这是 paasagent 通过 `POST /v1/apps/<code>/events/<id>` 回写的，
        新执行器直接在进程内写，省掉一次 HTTP 往返，但落库结构完全一致，
        paas 侧的轮询展示逻辑因此一行都不用改。
        """
        if not text:
            return
        try:
            models.BkAppEventLog.objects.create(bk_app_event=self.event, log=str(text))
        except Exception:
            # 日志写失败绝不能中断部署本身
            logger.exception("write deploy log failed")

    def log_lines(self, lines):
        for line in lines or []:
            self.log(line)

    def set_status(self, status):
        self.event.status = status
        self.event.save(update_fields=["status", "updated_at"])

    def stage(self, stage_name, message=""):
        """进入某个阶段：既切换状态为 PENDING，也打一条带阶段名的分隔日志"""
        self._stage = stage_name
        label = STAGE_LABELS.get(stage_name, stage_name)
        self.set_status(STATUS_PENDING)
        self.log("")
        self.log("=" * 20 + " " + label + " " + "=" * 20)
        if message:
            self.log(message)

    # ------------------------------------------------------------------
    # 子类必须实现
    # ------------------------------------------------------------------
    def online(self):
        raise NotImplementedError

    def offline(self):
        raise NotImplementedError

    def health_check(self):
        raise NotImplementedError

    # ------------------------------------------------------------------
    # 公共小工具
    # ------------------------------------------------------------------
    def build_modes(self):
        from api.constants import (AGENT_SUPPORTED_BUILD_MODES, SSH_SUPPORTED_BUILD_MODES,
                                   K8S_SUPPORTED_BUILD_MODES, HOST_TYPE_AGENT, HOST_TYPE_SSH,
                                   HOST_TYPE_K8S)
        return {
            HOST_TYPE_AGENT: AGENT_SUPPORTED_BUILD_MODES,
            HOST_TYPE_SSH: SSH_SUPPORTED_BUILD_MODES,
            HOST_TYPE_K8S: K8S_SUPPORTED_BUILD_MODES,
        }.get(self.host_type, ())

    def resolve_build_mode(self):
        """取本次部署的构建方式，并对主机类型做一次能力校验。"""
        from api.constants import BUILD_MODE_IMAGE
        build_mode = self.deploy_config.get("build_mode") or BUILD_MODE_IMAGE
        supported = self.build_modes()
        if supported and build_mode not in supported:
            raise DeployError(
                "%s 类型的主机不支持“%s”这种构建方式，可选项：%s"
                % (self.host_type, build_mode, "、".join(supported)))
        return build_mode

    def container_port(self):
        from api.constants import CONTAINER_PORT_DEFAULT
        try:
            return int(self.deploy_config.get("container_port") or CONTAINER_PORT_DEFAULT)
        except (TypeError, ValueError):
            return CONTAINER_PORT_DEFAULT

    def health_path(self):
        from api.constants import HEALTH_PATH_DEFAULT
        return self.deploy_config.get("health_path") or HEALTH_PATH_DEFAULT

    def container_name(self):
        from api.constants import CONTAINER_NAME_PREFIX
        return "%s-%s-%s" % (CONTAINER_NAME_PREFIX, self.bk_app.app_code, self.mode)

    def app_envs(self):
        """本次要注入容器的环境变量。

        `deploy_config["envs"]` 是 paas 侧合并好的结果（平台内置 + AppEnvVar + 数据库信息），
        老 agent 走的就是这一份；容器模式下额外补上 BK_ENV / 端口等运行时约定。
        """
        from api.constants import MODE_PROD
        envs = {}
        for key, value in (self.deploy_config.get("envs") or {}).items():
            envs[str(key)] = "" if value is None else str(value)

        envs.setdefault("BK_ENV", "production" if self.mode == MODE_PROD else "testing")
        envs.setdefault("BK_APP_CODE", self.bk_app.app_code)
        envs.setdefault("BK_RUN_MODE", self.mode)
        envs.setdefault("APP_CODE", self.bk_app.app_code)
        envs.setdefault("APP_ID", self.bk_app.app_code)
        envs.setdefault("APP_TOKEN", self._app_token())

        # 容器内进程监听的端口，模板与 Dockerfile 都读它
        envs.setdefault("PORT", str(self.container_port()))
        envs.setdefault("APP_PORT", str(self.container_port()))
        # 应用需要知道自己挂在哪前缀下（/o/<code> 或 /t/<code>）
        envs.setdefault("SCRIPT_NAME", self.url_prefix())
        envs.setdefault("FORCE_SCRIPT_NAME", self.url_prefix())

        # celery 开关：容器内 entrypoint 只认 "1"/"0"，而老链路的
        # RabbitmqManager 返回的是 "true"/"false"。两套格式混在一个 envs 里时，
        # 无条件按 triggers 归一化，否则会出现「勾了 celery 但 entrypoint 判不出来」。
        triggers = self.deploy_config.get("triggers") or {}
        envs["IS_USE_CELERY"] = "1" if triggers.get("is_use_celery") else "0"
        envs["IS_USE_CELERY_BEAT"] = "1" if triggers.get("is_use_celery_beat") else "0"

        return envs

    def url_prefix(self):
        from api.constants import MODE_TEST
        return "/t/%s" % self.bk_app.app_code if self.mode == MODE_TEST else "/o/%s" % self.bk_app.app_code

    def _app_token(self):
        """应用 token 可能不存在（例如刚注册还没写 token），这里不能因为取不到就抛异常"""
        try:
            return str(self.bk_app.token or "")
        except Exception:
            return ""
