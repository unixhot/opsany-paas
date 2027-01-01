# -*- coding: utf-8 -*-
"""
PaaSAgent 执行器 —— 4.1 里做的是「等价迁移」。

改造前 `DeployController._request()` 直接拼 HTTP 打到 `http://ip:ip_port/v1/app/online`，
这里把那段逻辑原样搬进来，**请求体字段、header、异常处理一个字都不改**，
保证 host_type=agent 的老机器行为与升级前完全一致。
"""
import logging

from api import utils
from api.executor.base import BaseDeployer, DeployError
from common import http

logger = logging.getLogger("root")


class AgentDeployer(BaseDeployer):

    host_type = "agent"

    def online(self):
        # 与改造前完全一致：平台侧**不写阶段日志、不改事件状态**——
        # 老链路上日志和状态都由 agent 执行后回调
        # `POST /v1/apps/<code>/events/<event_id>` 写入。
        # 这里如果顺手 stage()/set_status()，会让老用户看到多出来的日志行、
        # 事件状态从 READY 变 PENDING，属于对老环境的可见变化，因此不做。
        self._request("online")
        logger.info("deploy task delivered to agent %s:%s (app=%s event=%s)",
                    self.host.ip_address, self.host.ip_port,
                    self.bk_app.app_code, self.event.id)
        return True

    def offline(self):
        self._request("offline")
        logger.info("offline task delivered to agent %s:%s (app=%s event=%s)",
                    self.host.ip_address, self.host.ip_port,
                    self.bk_app.app_code, self.event.id)
        return True

    def health_check(self):
        return utils.check_agent_health(self.host)

    # ------------------------------------------------------------------
    def _request(self, handle):
        params = {
            "app_code": self.bk_app.app_code,
            "event_id": str(self.event.id),
            "deploy_token": self.deploy_config.get("deploy_token", ''),
            "deploy_vars": self.deploy_config.get("deploy_vars", {}),
            "saas_settings": self.deploy_config.get("saas_settings", {}),
            "mode": self.mode,
            "envs": self.bk_app.app_envs[self.mode],
        }
        url = "http://%s:%s/v1/app/%s" % (self.host.ip_address, self.host.ip_port, handle)
        try:
            resp = http.http_request(
                method="POST",
                url=url,
                headers=utils.agent_header(self.host.s_id, self.host.token),
                json=params
            )
        except Exception as e:
            raise DeployError("调用 PaaSAgent 失败（%s）：%s" % (url, e))

        if not isinstance(resp, dict):
            raise DeployError("PaaSAgent 返回了非预期响应：%s" % str(resp)[:200])
        # 注意默认值用 1（失败）而不是 0：paasagent 正常一定带 error 字段，
        # 缺字段说明响应异常，按失败处理才不会出现“其实没部署却报成功”。
        if resp.get("error", 1) != 0:
            raise DeployError(resp.get("msg") or "PaaSAgent 返回失败")
        return resp
