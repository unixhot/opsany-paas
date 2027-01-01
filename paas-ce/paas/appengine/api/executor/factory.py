# -*- coding: utf-8 -*-
"""
按主机类型选执行器。

和 paas 里现成的 `ServiceManagerFactory` 是同一个套路，
新增一种主机类型只要在 `_DEPLOYERS` 里加一行，`DeployController` 的调用点不用动。
"""
import logging

from django.conf import settings

from api.constants import HOST_TYPE_AGENT, HOST_TYPE_SSH, HOST_TYPE_K8S
from api.executor.agent import AgentDeployer
from api.executor.base import DeployError
from api.executor.k8s import K8sDeployer
from api.executor.ssh import SSHDeployer

logger = logging.getLogger("root")

_DEPLOYERS = {
    HOST_TYPE_AGENT: AgentDeployer,
    HOST_TYPE_SSH: SSHDeployer,
    HOST_TYPE_K8S: K8sDeployer,
}


def new_host_types_enabled():
    return bool(getattr(settings, "ENABLE_NEW_HOST_TYPES", False))


def k8s_enabled():
    return bool(getattr(settings, "ENABLE_K8S_HOST_TYPE", False)) and new_host_types_enabled()


def get_deployer(host, bk_app, mode, deploy_config, event):
    host_type = getattr(host, "host_type", None) or HOST_TYPE_AGENT

    if host_type not in _DEPLOYERS:
        raise DeployError("未知的主机类型：%s" % host_type)

    # 开关打开前，非 agent 主机一律拒绝，避免误配置的主机被真正使用
    if host_type != HOST_TYPE_AGENT and not new_host_types_enabled():
        raise DeployError(
            "当前版本未启用 SSH / Kubernetes 类型的主机（ENABLE_NEW_HOST_TYPES=False），"
            "请使用 PaaSAgent 类型的主机部署")

    if host_type == HOST_TYPE_K8S and not k8s_enabled():
        raise DeployError("Kubernetes 类型的主机当前未开放（需要同时打开 "
                          "ENABLE_NEW_HOST_TYPES 与 ENABLE_K8S_HOST_TYPE）")

    deployer_cls = _DEPLOYERS[host_type]
    return deployer_cls(host, bk_app, mode, deploy_config, event)


def available_host_types():
    """给页面用：当前版本允许选择的主机类型"""
    types = [HOST_TYPE_AGENT]
    if new_host_types_enabled():
        types.append(HOST_TYPE_SSH)
        if k8s_enabled():
            types.append(HOST_TYPE_K8S)
    return types
