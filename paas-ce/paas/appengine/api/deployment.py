# -*- coding: utf-8 -*-
"""
Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
http://opensource.org/licenses/MIT
Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.

部署控制器：把「应用 + 环境」的一次部署，分派给对应主机类型的执行器。

改造前后对外行为保持不变：
- 接口还是 `POST /v1/apps/<code>/<mode>/releases/` 和 `DELETE`；
- 返回还是 `(event_id, error_code, message)`；
- 事件状态机还是 READY → PENDING/STARTED → SUCCESS/FAILURE；
- 日志还是写 `engine_app_event_logs`，paas 侧轮询逻辑一行未改。

唯一的差别在内部：host_type=agent 走原来的 HTTP 下发（行为完全一致），
host_type=ssh/k8s 在 appengine 进程内直接执行，执行完把路由写进入口 nginx。
"""
import logging
import threading

from django.conf import settings
from django.db import connection

from api import models
from api import servicemanager
from api import utils
from api.constants import HOST_TYPE_AGENT, MODE_PROD, MODE_TEST
from api.executor import factory
from api.executor.base import (STATUS_FAILURE, STATUS_SUCCESS, BaseDeployer,
                               DeployError)
from common import http

logger = logging.getLogger("root")


def _mask_url(url):
    """把连接串里的密码换成 ******，用于写进部署日志。"""
    try:
        from urllib.parse import urlparse, urlunparse
        parsed = urlparse(str(url))
        if not parsed.password:
            return str(url)
        netloc = parsed.netloc.replace(parsed.password, "******")
        return urlunparse(parsed._replace(netloc=netloc))
    except Exception:
        return str(url)


class DeployController(object):

    def __init__(self, bk_app, mode, deploy_config):
        self.bk_app = bk_app
        self.mode = mode
        self.deploy_config = deploy_config or {}
        self.bk_app_event = None

    # ------------------------------------------------------------------
    def _init_envs(self):
        envs = self.deploy_config.get("envs", {})
        self._set_envs(envs)

    def _set_envs(self, envs):
        for key, value in envs.items():
            models.BkAppEnv.objects.update_or_create(
                bk_app=self.bk_app, mode=self.mode, key=key,
                defaults={'key': key, 'value': value}
            )

    # ------------------------------------------------------------------
    def online(self):
        self.bk_app_event = models.BkAppEvent.objects.create(
            bk_app=self.bk_app,
            event_type="app.%s.deploy" % self.mode,
            status="READY"
        )
        self._init_envs()

        service_envs = {}
        try:
            service_names = self._use_third_service()
            for service_name in service_names:
                service_envs.update(self._apply_third_service(service_name))
        except Exception as e:
            logger.exception(str(e))
            self._fail_bk_app_event(str(e))
            return self.bk_app_event.id, 20300, str(e)

        if service_envs:
            self._set_envs(service_envs)
            # 本次部署的执行器直接读 self.deploy_config["envs"]（不像老链路那样
            # 由 paasagent 再回 paas 拉一次），不合并进去的话，刚申请到的 broker
            # 地址要等下一次部署才进容器 —— 表现就是「第一次勾 celery 起不来」。
            self.deploy_config.setdefault("envs", {}).update(service_envs)

        try:
            bk_servers = self._assign_servers()
        except Exception as e:
            logger.exception(str(e))
            self._fail_bk_app_event(str(e))
            return self.bk_app_event.id, 1, str(e)

        try:
            if self._is_legacy_path(bk_servers):
                # 老行为：把任务交给 agent，立即返回，日志由 agent 回写。
                # 必须逐个下发——改造前 `_request()` 就是 for 循环所有主机，
                # 历史数据里同一个类别可能存在多台 is_active 的机器。
                for server in bk_servers:
                    deployer = factory.get_deployer(server, self.bk_app, self.mode,
                                                    self.deploy_config, self.bk_app_event)
                    deployer.online()
                return self.bk_app_event.id, 0, "job delivered"

            # 新类型：在后台线程里真正执行，接口立刻返回 event_id，前端照旧轮询日志
            self._run_async(bk_servers, "online")
            return self.bk_app_event.id, 0, "job delivered"
        except Exception as e:
            logger.exception(str(e))
            self._fail_bk_app_event(str(e))
            return self.bk_app_event.id, 1, str(e)

    def offline(self):
        self.bk_app_event = models.BkAppEvent.objects.create(
            bk_app=self.bk_app,
            event_type="app.%s.offline" % self.mode,
            status="READY"
        )
        host_flag = utils.mode_host_flag(self.mode)
        try:
            assigned_servers = list(
                self.bk_app.bkserver_set.filter(**{host_flag: True}, is_active=True))
            if not assigned_servers:
                # 新类型下架不一定有 hosting ship 记录（实例是直接落到 BkAppInstance 的），
                # 这里用实例表兜底，避免容器残留继续占用端口。
                instance = (models.BkAppInstance.objects
                            .filter(app_code=self.bk_app.app_code, mode=self.mode)
                            .select_related("host").first())
                if instance and (instance.host.host_type or HOST_TYPE_AGENT) != HOST_TYPE_AGENT:
                    assigned_servers = [instance.host]

            if not assigned_servers:
                # 三种情况都会走到这里：
                #   1. 从来没有部署成功过；
                #   2. 部署成功过，但主机记录被删了（老链路的容器随主机一起清理）；
                #   3. 容器已被手工清掉。
                # 这三种情况下「下架」的目标状态（不在运行）本来就已经达成，
                # 再抛错只会让用户以为引擎坏了。做成幂等成功，并把排查命令
                # 写进日志，万一真有残留容器也能自己清掉。
                msg = ("%s 环境没有该应用的部署实例（未部署过，或主机记录已被删除），"
                       "无需下架。若确认主机上还有残留容器，可执行："
                       "docker ps -a --filter name=%s- -q | xargs -r docker rm -f"
                       % (self.mode, self.bk_app.app_code))
                models.BkAppEventLog.objects.create(bk_app_event=self.bk_app_event, log=msg)
                self.bk_app_event.status = STATUS_SUCCESS
                self.bk_app_event.save(update_fields=["status", "updated_at"])
                return self.bk_app_event.id, 0, msg

            if self._is_legacy_path(assigned_servers):
                for server in assigned_servers:
                    deployer = factory.get_deployer(server, self.bk_app, self.mode,
                                                    self.deploy_config, self.bk_app_event)
                    deployer.offline()
                return self.bk_app_event.id, 0, "job delivered"

            self._run_async(assigned_servers, "offline")
            return self.bk_app_event.id, 0, "job delivered"
        except Exception as e:
            logger.exception(str(e))
            self._fail_bk_app_event(str(e))
            return self.bk_app_event.id, 1, str(e)

    # ------------------------------------------------------------------
    # 删除应用
    # ------------------------------------------------------------------
    def delete_app(self):
        """删除应用：先清运行时，再清数据。

        为什么要先清运行时：只删数据库记录会留下看不见的容器，
        端口继续被占用（17000-17999 段），同名重建还会撞容器名，
        而用户在界面上已经找不到任何入口去处理它。

        返回 (ok, message, data)：
        - 任一环境的容器清理失败就整体失败，**不删数据**，把残留列出来；
          否则会出现「记录没了、容器还在」的最坏情况。
        """
        app_code = self.bk_app.app_code
        removed = []
        failures = []

        for mode in (MODE_TEST, MODE_PROD):
            instances = list(models.BkAppInstance.objects
                             .filter(app_code=app_code, mode=mode)
                             .select_related("host"))
            if not instances:
                continue

            event = models.BkAppEvent.objects.create(
                bk_app=self.bk_app, event_type="app.%s.offline" % mode, status="READY")
            for instance in instances:
                host = instance.host
                if host is None:
                    failures.append(
                        "%s 环境的实例缺少主机记录，无法清理容器 %s"
                        % (mode, instance.runtime_ref or instance.id))
                    continue
                try:
                    deployer = factory.get_deployer(host, self.bk_app, mode, {}, event)
                    deployer.offline()
                    removed.append("%s@%s" % (instance.runtime_ref or mode, host.ip_address))
                    instance.delete()
                except Exception as e:
                    logger.exception("删除应用时清理容器失败: app=%s mode=%s", app_code, mode)
                    failures.append(
                        "%s 环境（主机 %s）：%s" % (mode, host.ip_address, e))
            event.status = STATUS_FAILURE if failures else STATUS_SUCCESS
            event.save(update_fields=["status", "updated_at"])

            if failures:
                # 一个环境没清干净就停，别继续删数据
                return False, "清理运行实例失败，应用未删除：%s" % "；".join(failures), {
                    "removed": removed}

        # 数据清理：顺序按外键依赖来，先子后父
        models.BkAppInstance.objects.filter(app_code=app_code).delete()
        models.BkAppEnv.objects.filter(bk_app=self.bk_app).delete()
        models.BkAppService.objects.filter(app_code=app_code).delete()
        models.BkHostingShip.objects.filter(bk_app=self.bk_app).delete()
        models.BkAppEventLog.objects.filter(bk_app_event__bk_app=self.bk_app).delete()
        models.BkAppEvent.objects.filter(bk_app=self.bk_app).delete()
        models.BkAppToken.objects.filter(bk_app=self.bk_app).delete()
        self.bk_app.delete()

        # 入口路由由实例表推导，实例删完后 sync 一次即可摘掉 /t/<code>、/o/<code>
        try:
            from api import nginx
            if nginx.is_ready():
                changed, message = nginx.sync(operator="appengine-delete")
                logger.info("删除应用后同步入口路由: %s", message)
        except Exception:
            # 路由同步失败不影响删除结果，但要留下日志，便于人工清理
            logger.exception("删除应用后同步入口路由失败: app=%s", app_code)

        return True, "应用已删除", {"removed": removed}

    # ------------------------------------------------------------------
    # 分派与执行
    # ------------------------------------------------------------------
    def _is_legacy_path(self, bk_servers):
        if getattr(settings, "USE_LEGACY_DEPLOY_PATH", False):
            return True
        if not bk_servers:
            return False
        return all((getattr(s, "host_type", None) or HOST_TYPE_AGENT) == HOST_TYPE_AGENT
                   for s in bk_servers)

    def _is_legacy_only(self):
        """当前环境是否只有 PaaSAgent 主机。

        按**本环境对应的类别**判断，而不是全局：一个客户完全可能
        测试环境用 SSH、正式环境还在用老 agent，两边行为必须各自正确。
        """
        host_flag = utils.mode_host_flag(self.mode)
        servers = list(models.BkServer.objects.filter(**{host_flag: True}, is_active=True))
        if not servers:
            # 没有已激活主机时保持老行为，让 _assign_servers 抛原来的错误信息
            return True
        return all((getattr(s, "host_type", None) or HOST_TYPE_AGENT) == HOST_TYPE_AGENT
                   for s in servers)

    def _run_async(self, bk_servers, action):
        bk_app_id = self.bk_app.id
        event_id = self.bk_app_event.id
        mode = self.mode
        deploy_config = dict(self.deploy_config)
        server_ids = [s.id for s in bk_servers]

        def _worker():
            # 线程里重新查询对象：Django 的 model 实例与数据库连接/缓存绑定在创建它的线程上，
            # 跨线程直接复用在 gunicorn + gevent 下偶发问题，重查一次最省心。
            from api import models as _models
            try:
                bk_app = _models.BkApp.objects.get(id=bk_app_id)
                event = _models.BkAppEvent.objects.get(id=event_id)

                for server_id in server_ids:
                    server = _models.BkServer.objects.get(id=server_id)
                    deployer = factory.get_deployer(server, bk_app, mode, deploy_config, event)
                    if action == "online":
                        deployer.online()
                    else:
                        deployer.offline()

                self._sync_routes(event_id)

                event.status = STATUS_SUCCESS
                event.save(update_fields=["status", "updated_at"])
                _models.BkAppEventLog.objects.create(
                    bk_app_event=event, log="部署完成" if action == "online" else "下架完成")
            except DeployError as e:
                self._fail_event(event_id, str(e))
            except Exception as e:
                logger.exception("deploy worker failed")
                self._fail_event(event_id, str(e))
            finally:
                # 线程里用到的数据库连接必须显式关闭，否则会泄漏
                try:
                    connection.close()
                except Exception:
                    pass

        thread = threading.Thread(
            target=_worker,
            name="deploy-%s-%s" % (self.bk_app.app_code, event_id),
            daemon=True)
        thread.start()
        logger.info("deploy task started in background: app=%s event=%s action=%s",
                    self.bk_app.app_code, event_id, action)

    def _sync_routes(self, event_id=None):
        from api import nginx
        event = models.BkAppEvent.objects.get(id=event_id or self.bk_app_event.id)

        if not nginx.is_ready():
            if models.BkAppInstance.objects.filter(app_code=self.bk_app.app_code).exists():
                models.BkAppEventLog.objects.create(
                    bk_app_event=event,
                    log=("提示：入口 nginx 未托管（NGINX_MANAGE_ENABLED=False 或配置目录未挂载），"
                         "路由需要人工处理"))
            return

        try:
            changed, message = nginx.sync(operator="appengine")
            models.BkAppEventLog.objects.create(
                bk_app_event=event, log="入口路由：%s" % message)
        except Exception as e:
            # 路由失败等于“部署了但访问不到”，必须让本次部署判定为失败
            raise DeployError("更新入口路由失败：%s" % e)

    def _fail_event(self, event_id, message):
        event = models.BkAppEvent.objects.get(id=event_id)
        event.status = STATUS_FAILURE
        event.save(update_fields=["status", "updated_at"])
        models.BkAppEventLog.objects.create(bk_app_event=event, log=str(message))

    # ------------------------------------------------------------------
    # 主机与第三方服务
    # ------------------------------------------------------------------
    def _assign_servers(self):
        host_flag = utils.mode_host_flag(self.mode)
        assigned_servers = self.bk_app.bkserver_set.filter(**{host_flag: True}, is_active=True)
        if assigned_servers:
            return [assigned_servers[0], ]  # only one can active
        bk_server = models.BkServer.objects.filter(**{host_flag: True}, is_active=True).first()
        if bk_server is None:
            raise DeployError(
                "no %s servers avaliable. you need to install PaasAgent "
                "on at least one server and register the server to PaaS, "
                "or add an SSH host in 主机管理" % self.mode)
        # BkHostingShip will be deprecated
        models.BkHostingShip.objects.create(bk_app=self.bk_app, bk_server=bk_server, is_master=True)
        return [bk_server, ]

    def _use_third_service(self):
        """勾了 celery 就要准备 broker。

        老链路（只有 PaaSAgent 主机）继续走 RabbitMQ：由 RabbitmqManager
        建 vhost / 账号并返回连接串。

        容器链路（SSH / K8s）以前一律不申请，理由是「容器里 broker 由用户
        在环境变量里自己配」。实际使用中这等于勾了 celery 也连不上，所以改成：
        优先用 Redis（隔离靠 db 号，不需要建资源），其次 RabbitMQ，两者都没有
        时给出明确提示，而不是静默起一个连不上 broker 的 worker。

        用户已经自己配置 broker 时一律不动，避免覆盖他显式设置的值。
        """
        triggers = self.deploy_config.get("triggers", {})
        if not triggers.get("is_use_celery"):
            return []

        if self._has_user_broker():
            self._log("检测到应用已配置 CELERY_BROKER_URL，沿用现有值，不自动申请第三方服务")
            return []

        if not self._is_legacy_only():
            for category in (models.THIRD_SERVER_CATEGORY_REDIS,
                             models.THIRD_SERVER_CATEGORY_MQ):
                if models.ThirdServer.objects.filter(category=category, is_active=True).exists():
                    return [category]
            self._log("已勾选 celery，但没有可用的 Redis / RabbitMQ 第三方服务，"
                      "celery 将无法连接 broker。请到「开发者中心 - 第三方服务」注册并激活一个，"
                      "或在应用环境变量里手工配置 CELERY_BROKER_URL")
            return []

        return [models.THIRD_SERVER_CATEGORY_MQ]

    def _has_user_broker(self):
        """用户是否自己配了 broker（含老链路的 BK_BROKER_URL）。

        只能看 `deploy_config["envs"]` ——它是本次部署真正会注入容器的环境变量，
        来源是 paas 侧的应用环境变量表（AppEnvVar）。

        🔴 不能查 appengine 的 BkAppEnv：那张表是 `_set_envs` 写出去的产物，
        只被老链路的 AgentDeployer 读取，容器链路并不会从它取值。之前用
        BkAppEnv 判断，导致「第一次自动分配 → 写进 BkAppEnv → 第二次误判成
        用户已配置 → 不再注入」，第二次部署的容器里没有 broker。
        """
        envs = self.deploy_config.get("envs") or {}
        for key in ("CELERY_BROKER_URL", "BK_BROKER_URL"):
            if (envs.get(key) or "").strip():
                return True
        return False

    def _log(self, message):
        try:
            models.BkAppEventLog.objects.create(bk_app_event=self.bk_app_event,
                                                log=str(message))
        except Exception:
            logger.exception("write deploy log failed")

    def _apply_third_service(self, service_name):
        triggers = self.deploy_config.get("triggers", {})
        service_manager = servicemanager.ServiceManagerFactory(service_name)
        envs = service_manager.apply(self.bk_app, self.mode, triggers)

        # 把分配结果告诉用户：否则「勾了 celery 就好了」这件事完全不可见，
        # 出问题时也不知道 broker 到底连到哪、该怎么改。
        url = envs.get("CELERY_BROKER_URL") or envs.get("BK_BROKER_URL") or ""
        if url:
            self._log("已自动分配 %s 作为 celery broker：%s" % (service_name, _mask_url(url)))
            self._log("如需改用其它实例，在「应用环境变量」里配置 "
                      "CELERY_BROKER_URL=<连接串> 即可覆盖，下次部署生效")
        return envs

    def _fail_bk_app_event(self, message):
        self.bk_app_event.status = STATUS_FAILURE
        self.bk_app_event.save(update_fields=["status", "updated_at"])
        try:
            models.BkAppEventLog.objects.create(bk_app_event=self.bk_app_event, log=str(message))
        except Exception:
            logger.exception("write failure log failed")
