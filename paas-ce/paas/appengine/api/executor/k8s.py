# -*- coding: utf-8 -*-
"""
Kubernetes 执行器。

4.1 的定位：**代码完整、默认不开放**。
- 页面上的 Kubernetes 选项置灰，后端 `ENABLE_K8S_HOST_TYPE=False` 时即使被伪造请求也拒绝；
- 没有真实集群可验证之前，它不参与任何存量路径，因此不会影响老用户。

与 SSH 类型的差异只有两处：
1. 没法 `docker load`，镜像必须先推到 registry；
2. 路由走 Service(NodePort) 或 Ingress，而不是宿主端口。
"""
import logging
import time

from django.conf import settings

from api import models
from api.constants import (BUILD_MODE_IMPORT, INSTANCE_STATUS_RUNNING,
                           INSTANCE_STATUS_FAILED, STAGE_PREPARE, STAGE_BUILD,
                           STAGE_STOP, STAGE_RUN, STAGE_HEALTH)
from api.crypto import decrypt
from api.executor.base import BaseDeployer, DeployError

logger = logging.getLogger("root")

NODEPORT_MIN = 30000
NODEPORT_MAX = 30999


class K8sDeployer(BaseDeployer):

    host_type = "k8s"

    # ------------------------------------------------------------------
    def _clients(self):
        try:
            from kubernetes import client, config
        except ImportError:
            raise DeployError(
                "当前 appengine 镜像未内置 kubernetes 客户端，无法使用 Kubernetes 类型的主机。"
                "请升级到包含 kubernetes 依赖的版本。")

        kubeconfig = decrypt(self.host.kubeconfig_enc)
        if not kubeconfig:
            raise DeployError("该 Kubernetes 主机没有配置 kubeconfig")

        import os
        import tempfile
        fd, path = tempfile.mkstemp(suffix=".yaml")
        try:
            with os.fdopen(fd, "w") as f:
                f.write(kubeconfig)
            config.load_kube_config(config_file=path)
        finally:
            try:
                os.unlink(path)
            except OSError:
                pass

        return client

    def _namespace(self):
        return self.host.k8s_namespace or "default"

    def _deployment_name(self):
        return "opsany-app-%s-%s" % (self.bk_app.app_code, self.mode)

    # ------------------------------------------------------------------
    def online(self):
        build_mode = self.resolve_build_mode()
        if build_mode == BUILD_MODE_IMPORT:
            raise DeployError("Kubernetes 无法 docker load，请把镜像推到集群可访问的仓库后选择“直接使用已有镜像”")

        image = self.deploy_config.get("image") or ""
        if not image:
            raise DeployError("Kubernetes 类型需要填写镜像地址（含仓库前缀与 tag）")

        self.stage(STAGE_PREPARE, "目标集群：%s / namespace %s"
                   % (self.host.k8s_api or self.host.ip_address, self._namespace()))
        client = self._clients()
        apps_api = client.AppsV1Api()
        core_api = client.CoreV1Api()

        self.stage(STAGE_BUILD, "镜像 %s（由集群自行拉取）" % image)
        self.log("Kubernetes 不支持在集群内构建镜像，镜像需提前推送至仓库")

        self.stage(STAGE_STOP, "更新 Deployment %s" % self._deployment_name())
        self._apply_deployment(apps_api, client, image)

        self.stage(STAGE_RUN, "等待 Pod 就绪")
        node_port = self._apply_service(core_api, client)
        self._wait_rollout(apps_api)

        self.stage(STAGE_HEALTH, "检查 Service 端口 %s" % node_port)
        instance, _ = models.BkAppInstance.objects.get_or_create(
            app_code=self.bk_app.app_code, mode=self.mode,
            defaults={"host": self.host, "runtime_ref": self._deployment_name(),
                      "image": image, "status": "deploying"})
        instance.host = self.host
        instance.image = image
        instance.runtime_ref = self._deployment_name()
        instance.port = node_port
        instance.status = INSTANCE_STATUS_RUNNING
        instance.health = "healthy"
        instance.save()

        self.log("Deployment 已就绪，NodePort %s" % node_port)
        return True

    def offline(self):
        client = self._clients()
        apps_api = client.AppsV1Api()
        core_api = client.CoreV1Api()
        namespace = self._namespace()
        name = self._deployment_name()

        self.stage(STAGE_STOP, "删除 Deployment / Service %s" % name)
        for fn, kwargs in (
            (apps_api.delete_namespaced_deployment,
             dict(name=name, namespace=namespace, body=client.V1DeleteOptions())),
            (core_api.delete_namespaced_service,
             dict(name=name, namespace=namespace, body=client.V1DeleteOptions())),
        ):
            try:
                fn(**kwargs)
            except Exception as e:
                if "Not Found" in str(e) or "404" in str(e):
                    self.log("%s 不存在，跳过" % name)
                    continue
                raise DeployError("删除 %s 失败：%s" % (name, e))

        models.BkAppInstance.objects.filter(
            app_code=self.bk_app.app_code, mode=self.mode).update(status="stopped", port=0)
        self.log("下架完成（镜像保留在仓库里）")
        return True

    def health_check(self):
        client = self._clients()
        apps_api = client.AppsV1Api()
        name = self._deployment_name()
        try:
            dep = apps_api.read_namespaced_deployment(name=name, namespace=self._namespace())
        except Exception as e:
            raise DeployError("读取 Deployment 失败：%s" % e)
        ready = dep.status.ready_replicas or 0
        if ready < 1:
            raise DeployError("Deployment 没有就绪的副本")
        return True

    # ------------------------------------------------------------------
    def _apply_deployment(self, apps_api, client, image):
        namespace = self._namespace()
        name = self._deployment_name()
        envs = [client.V1EnvVar(name=k, value=v) for k, v in self.app_envs().items()]
        cport = self.container_port()

        container = client.V1Container(
            name="app",
            image=image,
            image_pull_policy=self.deploy_config.get("image_pull_policy") or "IfNotPresent",
            ports=[client.V1ContainerPort(container_port=cport)],
            env=envs,
            readiness_probe=client.V1Probe(
                http_get=client.V1HTTPGetAction(path=self.health_path(), port=cport),
                initial_delay_seconds=10, period_seconds=5, failure_threshold=12),
            liveness_probe=client.V1Probe(
                http_get=client.V1HTTPGetAction(path=self.health_path(), port=cport),
                initial_delay_seconds=30, period_seconds=15, failure_threshold=4),
        )
        # 单副本：应用普遍带 DB migration，多副本滚动会抢锁
        template = client.V1PodTemplateSpec(
            metadata=client.V1ObjectMeta(labels={"app": name}),
            spec=client.V1PodSpec(containers=[container]),
        )
        body = client.V1Deployment(
            api_version="apps/v1", kind="Deployment",
            metadata=client.V1ObjectMeta(name=name, namespace=namespace, labels={"app": name}),
            spec=client.V1DeploymentSpec(
                replicas=1,
                selector=client.V1LabelSelector(match_labels={"app": name}),
                strategy=client.V1DeploymentStrategy(
                    type="RollingUpdate",
                    rolling_update=client.V1RollingUpdateDeployment(max_surge=0, max_unavailable=1)),
                template=template,
            ),
        )
        try:
            apps_api.read_namespaced_deployment(name=name, namespace=namespace)
            apps_api.replace_namespaced_deployment(name=name, namespace=namespace, body=body)
            self.log("已更新 Deployment %s" % name)
        except Exception as e:
            if "Not Found" not in str(e) and "404" not in str(e):
                raise
            apps_api.create_namespaced_deployment(namespace=namespace, body=body)
            self.log("已创建 Deployment %s" % name)

    def _apply_service(self, core_api, client):
        namespace = self._namespace()
        name = self._deployment_name()
        port = self.container_port()
        body = client.V1Service(
            api_version="v1", kind="Service",
            metadata=client.V1ObjectMeta(name=name, namespace=namespace, labels={"app": name}),
            spec=client.V1ServiceSpec(
                type="NodePort",
                selector={"app": name},
                ports=[client.V1ServicePort(port=port, target_port=port, protocol="TCP")],
            ),
        )
        try:
            core_api.read_namespaced_service(name=name, namespace=namespace)
            svc = core_api.replace_namespaced_service(name=name, namespace=namespace, body=body)
        except Exception as e:
            if "Not Found" not in str(e) and "404" not in str(e):
                raise
            svc = core_api.create_namespaced_service(namespace=namespace, body=body)

        node_port = svc.spec.ports[0].node_port
        if node_port and not (NODEPORT_MIN <= node_port <= NODEPORT_MAX):
            self.log("提示：NodePort %s 不在平台约定的 %s-%s 段内，"
                     "请确认集群的 nodePort 范围设置" % (node_port, NODEPORT_MIN, NODEPORT_MAX))
        return node_port

    def _wait_rollout(self, apps_api):
        timeout = int(getattr(settings, "K8S_ROLLOUT_TIMEOUT", 180))
        name = self._deployment_name()
        namespace = self._namespace()
        waited = 0
        while waited <= timeout:
            dep = apps_api.read_namespaced_deployment(name=name, namespace=namespace)
            ready = dep.status.ready_replicas or 0
            if ready >= 1:
                return True
            waited += 5
            time.sleep(5)
        # 失败时把 Pod 日志捞出来，避免用户无处排查
        try:
            core_api = self._clients().CoreV1Api()
            pods = core_api.list_namespaced_pod(namespace=namespace, label_selector="app=%s" % name)
            for pod in (pods.items or [])[:1]:
                logs = core_api.read_namespaced_pod_log(name=pod.metadata.name, namespace=namespace,
                                                       tail_lines=60)
                self.log("Pod %s 日志：\n%s" % (pod.metadata.name, logs))
        except Exception:
            logger.exception("fetch pod logs failed")
        raise DeployError("%s 秒内 Pod 未就绪" % timeout)
