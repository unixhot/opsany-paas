# -*- coding: utf-8 -*-
"""
Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
http://opensource.org/licenses/MIT
Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
""" # noqa
import logging

from django.conf import settings
from django.views.generic import View
from django.http import JsonResponse

from api import models, forms, servicemanager, hostcheck, utils
from api.baseview import BaseView, AgentView, AppView
from api.constants import HOST_TYPE_AGENT, DEFAULT_DATA_ROOT, MODE_PROD, MODE_TEST
from api.response import OKJsonResponse, FailJsonResponse
from api.utils import (get_server_category, has_active_server, check_agent_health,
                       has_active_thirdserver, active_role_conflict,
                       conflicting_server, server_roles_from_payload,
                       servers_for_mode)
from api.deployment import DeployController

logger = logging.getLogger("root")


class AgentViewSet(BaseView):
    def put(self, request, agent_ip):
        try:
            # 必须限定 agent 类型：同一台机器可能同时存在 SSH 主机记录，
            # 只按 ip_address 取会命中多行并抛 MultipleObjectsReturned。
            bk_server = models.BkServer.objects.get(ip_address=agent_ip,
                                                    host_type=HOST_TYPE_AGENT)
        except Exception as e:
            return FailJsonResponse("active server ip %s exception: %s" % (agent_ip, e))

        if not bk_server.is_active:
            role, other = active_role_conflict(bk_server)
            if role:
                return FailJsonResponse(
                    "%s 环境已有激活主机（%s），请先停用该主机或调整当前主机的角色"
                    % ("测试" if role == "test" else "正式", other.ip_address))

        try:
            resp = check_agent_health(bk_server)
            bk_server.is_active = True
            bk_server.mac = resp.get("mac", "")
            bk_server.save()
            return OKJsonResponse(data={"agent_ip": bk_server.ip_address})
        except Exception as e:
            bk_server.is_active = False
            bk_server.save()
            err_msg = "active server ip %s exception: %s" % (agent_ip, e)
            logger.exception(err_msg)
            return FailJsonResponse(err_msg)

    def post(self, request):
        form_data = forms.AgentRegisterForm(request.json_data)
        if not form_data.is_valid():
            err_msg = form_data.errors
            return FailJsonResponse(err_msg)

        data = form_data.clean()

        server_category = get_server_category(data["mode"])
        server_params = {
            "ip_address": data["agent_ip"],
            "app_port": data["web_port"],
            "ip_port": data["agent_port"],
            "category": server_category,
            # agent 注册只对应 agent 类型；不带这一条时，若同 IP 的 SSH 记录
            # 字段恰好一致会命中多行
            "host_type": HOST_TYPE_AGENT,
        }
        try:
            bk_server = models.BkServer.objects.get(**server_params)
            # 老记录可能只有 category：注册时把对应角色补上
            if data["mode"] == "test" and not bk_server.is_test_host:
                bk_server.is_test_host = True
                bk_server.save(update_fields=["is_test_host", "updated_at"])
            elif data["mode"] != "test" and not bk_server.is_prod_host:
                bk_server.is_prod_host = True
                bk_server.save(update_fields=["is_prod_host", "updated_at"])
        except models.BkServer.DoesNotExist:
            server_params["is_active"] = False
            server_params["is_test_host"] = data["mode"] == "test"
            server_params["is_prod_host"] = data["mode"] != "test"
            bk_server = models.BkServer.objects.create(**server_params)
        return OKJsonResponse(data={"sid": bk_server.s_id, "token": bk_server.token})


class AgentActiveViewSet(BaseView):
    def put(self, request, server_id):
        try:
            bk_server = models.BkServer.objects.get(id=server_id)
        except models.BkServer.DoesNotExist:
            return FailJsonResponse("id %s server not registered" % server_id)

        if not bk_server.is_active:
            role, other = active_role_conflict(bk_server)
            if role:
                return FailJsonResponse(
                    "%s 环境已有激活主机（%s），请先停用该主机或调整当前主机的角色"
                    % ("测试" if role == "test" else "正式", other.ip_address))

        # 按主机类型分派：agent 走原来的 healthz，ssh/k8s 走各自的连通性检查
        host_type = getattr(bk_server, "host_type", HOST_TYPE_AGENT) or HOST_TYPE_AGENT
        try:
            if host_type == HOST_TYPE_AGENT:
                resp = check_agent_health(bk_server)
                bk_server.mac = resp.get("mac", "")
            else:
                result = hostcheck.check(bk_server)
                if not result.ok:
                    raise Exception(result.message)
            from django.utils import timezone
            bk_server.is_active = True
            bk_server.status = "ok"
            bk_server.last_error = ""
            bk_server.last_check_at = timezone.now()
            bk_server.save()
            return OKJsonResponse(data={"server_id": server_id})
        except Exception as e:
            bk_server.is_active = False
            bk_server.status = "error"
            bk_server.last_error = str(e)[:500]
            bk_server.save()
            err_msg = "active server id %s exception: %s" % (server_id, e)
            logger.exception(err_msg)
            return FailJsonResponse(err_msg)


class AgentTestViewSet(BaseView):
    """连接测试：替代老链路的“激活”按钮，但只做探测、不改启用状态。

    这样用户可以先“测试通过”再决定是否启用，避免把一台坏机器设成启用后所有部署都失败。
    """

    def post(self, request, server_id):
        try:
            bk_server = models.BkServer.objects.get(id=server_id)
        except models.BkServer.DoesNotExist:
            return FailJsonResponse("id %s server not registered" % server_id)

        result = hostcheck.check(bk_server)

        from django.utils import timezone
        bk_server.last_check_at = timezone.now()
        bk_server.status = "ok" if result.ok else "error"
        bk_server.last_error = "" if result.ok else result.message[:500]
        bk_server.save(update_fields=["last_check_at", "status", "last_error", "updated_at"])

        if result.ok:
            return OKJsonResponse(message=result.message, data=result.as_dict())
        return FailJsonResponse(result.message, data=result.as_dict())


class AgentSaveViewSet(BaseView):
    """保存主机（含 SSH 密码/私钥、kubeconfig 的加密落库）。

    为什么不在 paas 侧直接写库：凭据用 appengine 的 SECRET_KEY 派生密钥加密，
    paas 的 SECRET_KEY 与 appengine 不同，两边各自加密会导致对方解不开。
    所以凭据的加密只在一个地方做。
    """

    def post(self, request):
        data = request.json_data or {}
        host_type = data.get("host_type") or HOST_TYPE_AGENT

        from api.constants import HOST_TYPE_CHOICES, SERVER_CATEGORY_CHOICES
        if host_type not in [c[0] for c in HOST_TYPE_CHOICES]:
            return FailJsonResponse("未知的主机类型：%s" % host_type)

        from api.executor import factory
        if host_type != HOST_TYPE_AGENT and not factory.new_host_types_enabled():
            return FailJsonResponse("当前版本未启用 SSH / Kubernetes 类型的主机")
        if host_type == "k8s" and not factory.k8s_enabled():
            return FailJsonResponse("Kubernetes 类型暂未开放")

        ip_address = (data.get("ip_address") or "").strip()
        if not ip_address:
            return FailJsonResponse("服务器 IP 不能为空")

        category = data.get("category") or "tapp"
        if category not in [c[0] for c in SERVER_CATEGORY_CHOICES]:
            return FailJsonResponse("服务器类别不正确")

        # 主机角色：一台机器可以同时承载测试与生产
        test_host, prod_host = server_roles_from_payload(data, category)
        if not (test_host or prod_host):
            return FailJsonResponse("请至少勾选一个可用环境（测试 / 生产）")

        from api.crypto import encrypt

        server_id = data.get("server_id")
        if not server_id:
            # 一台机器只应有一条记录：同 IP + 同类型已存在时不再插新行，
            # 提示用户去编辑那条记录并勾选需要的环境（多角色就在一条记录上表达）。
            existing = models.BkServer.objects.filter(
                ip_address=ip_address, host_type=host_type).first()
            if existing:
                return FailJsonResponse(
                    "该 IP 已存在一条 %s 类型的主机记录，请直接编辑它"
                    "（同一台机器可同时勾选测试与生产），不要再新增一条" % host_type)

        defaults = {
            "host_type": host_type,
            "category": category,
            "is_test_host": test_host,
            "is_prod_host": prod_host,
            "ip_address": ip_address,
            "ip_port": str(data.get("ip_port") or ""),
            "app_port": str(data.get("app_port") or ""),
            "ssh_port": int(data.get("ssh_port") or 22),
            "ssh_user": data.get("ssh_user") or "",
            "auth_type": data.get("auth_type") or "password",
            "data_root": data.get("data_root") or DEFAULT_DATA_ROOT,
            "k8s_api": data.get("k8s_api") or "",
            "k8s_namespace": data.get("k8s_namespace") or "default",
            "info": data.get("info") or "",
        }
        # 凭据只在用户重新填写时才更新，避免“编辑时密码框留空”把已有凭据清掉
        credential = data.get("credential")
        if credential:
            defaults["credential_enc"] = encrypt(credential)
        kubeconfig = data.get("kubeconfig")
        if kubeconfig:
            defaults["kubeconfig_enc"] = encrypt(kubeconfig)

        try:
            if server_id:
                models.BkServer.objects.filter(id=server_id).update(**defaults)
                bk_server = models.BkServer.objects.get(id=server_id)
            else:
                bk_server = models.BkServer.objects.create(
                    name=data.get("name") or ip_address,
                    is_active=False, status="unknown",
                    **defaults)
        except Exception as e:
            logger.exception("save host failed")
            return FailJsonResponse("保存主机失败：%s" % e)

        return OKJsonResponse(message="保存成功", data={
            "server_id": bk_server.id,
            "s_id": str(bk_server.s_id),
            "token": str(bk_server.token),
            "host_type": bk_server.host_type,
        })


class AgentInlineTestView(BaseView):
    """未保存主机时的连接测试。

    弹窗里用户刚填完 IP / 端口 / 密码就想先验证能不能连上，此时主机还没落库。
    这里用表单参数临时构造一个未保存的 BkServer 做探测，不写数据库。
    """

    def post(self, request):
        from api.crypto import encrypt

        data = request.json_data or {}
        ip_address = (data.get("server_ip") or "").strip()
        if not ip_address:
            return FailJsonResponse("请先填写服务器 IP")

        host_type = data.get("host_type") or HOST_TYPE_AGENT

        if host_type == HOST_TYPE_AGENT and not data.get("server_port"):
            return FailJsonResponse("请先填写 Agent 端口")

        try:
            dummy = models.BkServer(
                name="inline-test",
                ip_address=ip_address,
                host_type=host_type,
                category=data.get("server_cate") or "tapp",
                ip_port=str(data.get("server_port") or ""),
                app_port=str(data.get("app_port") or ""),
                ssh_port=int(data.get("ssh_port") or 22),
                ssh_user=data.get("ssh_user") or "",
                auth_type=data.get("auth_type") or "password",
                data_root=data.get("data_root") or DEFAULT_DATA_ROOT,
                k8s_api=data.get("k8s_api") or "",
                k8s_namespace=data.get("k8s_namespace") or "default",
            )
        except (TypeError, ValueError) as e:
            return FailJsonResponse("参数不正确：%s" % e)

        credential = data.get("credential")
        if credential:
            dummy.credential_enc = encrypt(credential)
        kubeconfig = data.get("kubeconfig")
        if kubeconfig:
            dummy.kubeconfig_enc = encrypt(kubeconfig)

        result = hostcheck.check(dummy)
        if result.ok:
            return OKJsonResponse(message=result.message, data=result.as_dict())
        return FailJsonResponse(result.message, data=result.as_dict())


class MetaView(View):
    """给 paas 页面用的能力开关，避免前端硬编码“哪个类型可选”"""

    def get(self, request):
        from api import nginx
        from api.constants import (AGENT_SUPPORTED_BUILD_MODES, BUILD_MODE_IMAGE,
                                   K8S_SUPPORTED_BUILD_MODES, SSH_SUPPORTED_BUILD_MODES)
        from api.executor import factory

        payload = {
            "host_types": factory.available_host_types(),
            "new_host_types_enabled": factory.new_host_types_enabled(),
            "k8s_enabled": factory.k8s_enabled(),
            "nginx_managed": nginx.is_ready(),
        }

        mode = request.GET.get("mode", "")
        if mode in ("test", "prod"):
            server = (servers_for_mode(mode, active_only=True).first()
                      or servers_for_mode(mode, active_only=False).first())
            host_type = (getattr(server, "host_type", None) or HOST_TYPE_AGENT) if server else HOST_TYPE_AGENT
            build_modes = {
                "agent": list(AGENT_SUPPORTED_BUILD_MODES),
                "ssh": list(SSH_SUPPORTED_BUILD_MODES),
                "k8s": list(K8S_SUPPORTED_BUILD_MODES),
            }.get(host_type, [BUILD_MODE_IMAGE])
            payload.update({
                "host_type": host_type,
                "build_modes": build_modes,
                # 生产默认“直接用镜像”，测试默认“平台构建”
                "default_build_mode": BUILD_MODE_IMAGE if mode == "prod" else build_modes[0],
                "has_server": bool(server),
            })
        return OKJsonResponse(data=payload)


class AppViewSet(AppView):
    def post(self, request):
        form_data = forms.AppInitForm(request.json_data)
        if not form_data.is_valid():
            err_msg = form_data.errors
            return FailJsonResponse(err_msg)

        ## _UFO
        auth_token = request.GET.get("auth_token")
        data = form_data.clean()
        bk_app, created = models.BkApp.objects.update_or_create(
            app_code=data["app_code"],
            defaults={"name": data["name"], "app_lang": data["app_lang"]})
        if bk_app and created:
            # edited by _UFO
            # models.BkAppToken.objects.create(bk_app=bk_app)
            if auth_token:
                models.BkAppToken.objects.create(bk_app=bk_app,key=auth_token)
            else:
                models.BkAppToken.objects.create(bk_app=bk_app)

        return OKJsonResponse(data=bk_app.serializer_data())

    def get(self, request, app_code):
        try:
            bk_app = models.BkApp.objects.get(app_code=app_code)
        except Exception as e:
            return FailJsonResponse(str(e))
        return OKJsonResponse(data=bk_app.serializer_data())

    def delete(self, request, app_code):
        """删除应用：清理两个环境的运行实例，再删引擎侧数据。

        幂等：记录不存在时直接返回成功，便于前端重试。
        """
        try:
            bk_app = models.BkApp.objects.get(app_code=app_code)
        except models.BkApp.DoesNotExist:
            return OKJsonResponse(message="应用不存在，视为已删除", data={})

        controller = DeployController(bk_app, MODE_TEST, {})
        ok, message, data = controller.delete_app()
        if ok:
            return OKJsonResponse(message=message, data=data)
        return FailJsonResponse(message, data=data)


class RepoBranchesView(AppView):
    """列出代码仓库的分支，供部署页选择。

    在**目标主机**上跑 git ls-remote —— 构建就是在那台机器上 git clone 的，
    只有它能代表「这台机器能拉到哪些分支」（平台容器里没有 git，
    也不应该为了列分支去装一个）。
    """

    def post(self, request):
        data = request.json_data or {}
        mode = (data.get("mode") or "test").strip()
        if mode not in (MODE_TEST, MODE_PROD):
            return FailJsonResponse("环境参数不正确")

        repo = (data.get("vcs_url") or "").strip()
        if not repo:
            return FailJsonResponse("应用还没有配置代码仓库")

        vcs_type = (data.get("vcs_type") or "git").strip().lower()
        if vcs_type == "svn":
            return FailJsonResponse("SVN 暂不支持分支列表，请手工填写分支/版本")

        host = utils.servers_for_mode(mode, active_only=True).first()
        if host is None:
            return FailJsonResponse("当前环境没有已激活的主机，无法读取分支")

        from api.constants import AUTH_TYPE_KEY
        from api.crypto import decrypt
        from api.executor.ssh import _with_git_credentials
        from common.ssh import SSHRunner

        secret = decrypt(host.credential_enc)
        cred = ({"private_key": secret}
                if (host.auth_type or "") == AUTH_TYPE_KEY else {"password": secret})
        runner = SSHRunner(host=host.ip_address, port=host.ssh_port or 22,
                           username=host.ssh_user or "root",
                           timeout=getattr(settings, "SSH_CONNECT_TIMEOUT", 15), **cred)

        url = _with_git_credentials(repo, data.get("vcs_username") or "",
                                    data.get("vcs_password") or "")
        # 统一走非交互、不落 known_hosts 的形式，避免首次连接卡在 yes/no
        env = "GIT_TERMINAL_PROMPT=0 GIT_SSH_COMMAND='ssh -o StrictHostKeyChecking=no -o BatchMode=yes'"
        app_code = (data.get("app_code")
                    or request.headers.get("X-App-Code") or "app")

        from api.executor import gitcred
        key_path, key_env = "", ""
        try:
            # SSH 协议的仓库要带私钥
            key_path, key_env = gitcred.prepare(runner, app_code, data)
            if key_env:
                env = "GIT_TERMINAL_PROMPT=0 %s" % key_env

            code, out = runner.run("%s git ls-remote --heads %s" % (env, url), timeout=60)
            if code != 0:
                return FailJsonResponse(
                    "读取分支失败（主机 %s）：%s" % (host.ip_address, (out or "").strip()[:300]))

            branches = []
            for line in (out or "").splitlines():
                parts = line.split()
                if len(parts) == 2 and parts[1].startswith("refs/heads/"):
                    branches.append(parts[1][len("refs/heads/"):])
            if not branches:
                return FailJsonResponse("仓库里没有分支（可能是空仓库）")

            default_branch = ""
            code, head_out = runner.run(
                "%s git ls-remote --symref %s HEAD" % (env, url), timeout=60)
            for line in (head_out or "").splitlines():
                if line.startswith("ref:") and line.endswith("HEAD"):
                    default_branch = line.split()[1].replace("refs/heads/", "", 1).strip()
                    break
            if default_branch not in branches:
                default_branch = branches[0]

            return OKJsonResponse(data={"default_branch": default_branch,
                                        "branches": sorted(branches)})
        except Exception as e:
            logger.exception("列出仓库分支失败")
            return FailJsonResponse("读取分支失败：%s" % e)
        finally:
            gitcred.cleanup(runner, key_path)
            try:
                runner.close()
            except Exception:
                pass


class AppReleaseViewSet(AppView):
    def post(self, request, app_code, mode):
        try:
            bk_app = models.BkApp.objects.get(app_code=app_code)
        except Exception as e:
            return FailJsonResponse(str(e))

        # add saas fields in envs only for agent
        if request.json_data.get('is_saas', False):
            saas_settings = request.json_data.get('saas_settings', {})
            saas_settings['is_saas'] = 'true'
        else:
            saas_settings = {'is_saas': 'false'}

        deploy_config = {
            "envs": request.json_data.get('envs', {}),
            "triggers": request.json_data.get('triggers', {}),
            "deploy_token": request.json_data.get("deploy_token", ''),
            "deploy_vars": request.json_data.get("deploy_vars", {}),
            "saas_settings": saas_settings,
        }
        # 4.1：容器类型主机的构建方式；PaaSAgent 场景前端不传，这里就是空的，
        # 老链路读不到这些 key，行为与升级前一致。
        for key in ("build_mode", "image", "image_tar", "container_port",
                    "health_path", "migrate_cmd", "base_image"):
            if request.json_data.get(key) not in (None, ""):
                deploy_config[key] = request.json_data[key]

        deploy_controller = DeployController(bk_app, mode, deploy_config)
        event_id, error_code, message = deploy_controller.online()

        data = {"event_id": event_id, "error_code": error_code}
        if error_code == 0:
            return OKJsonResponse(data=data)

        return FailJsonResponse(message, data=data)

    def delete(self, request, app_code, mode):
        try:
            bk_app = models.BkApp.objects.get(app_code=app_code)
        except Exception as e:
            return FailJsonResponse(str(e))

        deploy_controller = DeployController(bk_app, mode, {})
        event_id, error_code, message = deploy_controller.offline()
        data = {"event_id": event_id, "error_code": error_code}
        if error_code == 0:
            return OKJsonResponse(data=data)
        return FailJsonResponse(message, data=data)


class AppLogsViewSet(AppView):
    def get(self, request, app_code, event_id):
        try:
            bk_app = models.BkApp.objects.get(app_code=app_code)
            bk_app_event = models.BkAppEvent.objects.get(id=event_id, bk_app=bk_app)
        except Exception as e:
            return FailJsonResponse(str(e))
        return OKJsonResponse(data=bk_app_event.serializer_data())


class AppEventLogsViewSet(AgentView):

    def post(self, request, app_code, event_id):
        try:
            bk_app = models.BkApp.objects.get(app_code=app_code)
            bk_app_event = models.BkAppEvent.objects.get(id=event_id, bk_app=bk_app)
        except Exception as e:
            return FailJsonResponse(str(e))

        form_data = forms.AppEventLogsForm(request.json_data)
        if not form_data.is_valid():
            err_msg = form_data.errors
            return FailJsonResponse(err_msg)

        data = form_data.clean()
        bk_app_event.status = data["status"]
        bk_app_event.save()

        models.BkAppEventLog.objects.create(bk_app_event=bk_app_event, log=data["log"])

        return OKJsonResponse(data={"event_id": event_id})


class HealthCheckView(View):

    def _check_db(self):
        import django.db
        with django.db.connection.cursor() as c:
            c.execute("SELECT 0")

    def _check_agent(self):
        bk_servers = models.BkServer.objects.filter(is_active=True)

        for bk_server in bk_servers:
            host_type = getattr(bk_server, "host_type", HOST_TYPE_AGENT) or HOST_TYPE_AGENT
            if host_type != HOST_TYPE_AGENT:
                # 新类型主机的健康不影响 /v1/healthz 的整体结论：
                # 老用户拿这个接口做监控探活，语义必须保持不变。
                continue
            check_agent_health(bk_server)
        # 没有已注册的 PaaSAgent 主机（默认不安装 paasagent / 只使用 SSH、K8s 主机）
        # 时不再判定失败，避免自检长期提示 paasagent health check failed。

    def get(self, request):
        try:
            self._check_db()
        except Exception:
            # 探活接口不回显内部数据库/连接细节
            logger.exception("database health check failed")
            return FailJsonResponse("database health check failed")

        try:
            self._check_agent()
        except Exception:
            logger.exception("paasagent health check failed")
            return FailJsonResponse("paasagent health check failed")
        else:
            return OKJsonResponse()


class AgentHealthCheckView(View):
    def get(self, request, server_id):
        try:
            bk_server = models.BkServer.objects.get(id=int(server_id))
            host_type = getattr(bk_server, "host_type", HOST_TYPE_AGENT) or HOST_TYPE_AGENT
            if host_type == HOST_TYPE_AGENT:
                check_agent_health(bk_server)
                return OKJsonResponse()
            result = hostcheck.check(bk_server)
            if not result.ok:
                raise Exception(result.message)
            return OKJsonResponse(data=result.as_dict())
        except Exception:
            # 不向客户端回显连接错误；详细异常只写入服务端日志供运维排查。
            logger.exception("agent health check failed (server_id=%s)", server_id)
            return FailJsonResponse("health check failed")


class ServiceHealthCheckView(View):
    def get(self, request, server_name, server_id):
        try:
            server_manager = servicemanager.ServiceManagerFactory(server_name)
            server_manager.health_check(server_id)
            return OKJsonResponse()
        except Exception:
            # 同上，屏蔽服务健康探测的连接错误回显
            logger.exception("service health check failed (service=%s, server_id=%s)",
                             server_name, server_id)
            return FailJsonResponse("health check failed")


SUPPORTED_THIRD_SERVICES = (models.THIRD_SERVER_CATEGORY_MQ,
                            models.THIRD_SERVER_CATEGORY_REDIS)


class ServiceServerViewSet(BaseView):
    def post(self, request, service_name):
        if service_name not in SUPPORTED_THIRD_SERVICES:
            return FailJsonResponse("not support %s server register" % service_name)

        category = service_name
        form_data = forms.ServiceServerRegisterForm({"server_ip": request.json_data.get("server_ip")})
        if not form_data.is_valid():
            err_msg = form_data.errors
            return FailJsonResponse(err_msg)

        data = form_data.clean()
        server_ip = data["server_ip"]

        if models.ThirdServer.objects.filter(category=category, is_active=True):
            return FailJsonResponse(
                "the %s cluster has been already activated, thus ip %s cannot be activated again"
                % (category, server_ip))

        server, _ = servicemanager.update_or_create_service_server(
            service_name,
            server_ip=server_ip,
            username=request.json_data.get('username', 'admin'),
            password=request.json_data.get('password', 'admin')
        )

        service_manager = servicemanager.ServiceManagerFactory(service_name)
        try:
            service_manager.health_check(server.id)
            server.is_active = True
            server.save()
            return OKJsonResponse()
        except Exception as e:
            err_msg = "%s registered, but active failed: %s" % (server_ip, e)
            logger.exception(err_msg)
            return FailJsonResponse(err_msg)

    def put(self, request, service_name, server_id):
        if service_name not in SUPPORTED_THIRD_SERVICES:
            return FailJsonResponse("not support %s server register" % service_name)

        try:
            service_server = models.ThirdServer.objects.get(id=server_id, category=service_name)
        except models.ThirdServer.DoesNotExist:
            return FailJsonResponse("id %s server not registered" % server_id)

        if not service_server.is_active and has_active_thirdserver(service_server.category):
            return FailJsonResponse(
                "the %s cluster has been already activated, thus id %s cannot be activated again"
                % (service_server.category, server_id))

        service_manager = servicemanager.ServiceManagerFactory(service_server.category)
        try:
            service_manager.health_check(server_id)
            service_server.is_active = True
            service_server.save()
            return OKJsonResponse()
        except Exception as e:
            service_server.is_active = False
            service_server.save()
            err_msg = "%s registered, but active failed: %s" % (server_id, e)
            logger.exception(err_msg)
            return FailJsonResponse(err_msg)


# AgentRegistryView will be deprecated
class AgentRegistryView(View):

    def post(self, request, *args, **kwargs):
        form_data = forms.AgentRegisterForm(request.POST)
        if not form_data.is_valid():
            err_msg = form_data.errors
            return JsonResponse({"msg": err_msg}, status=400)

        data = form_data.clean()

        server_category = get_server_category(data["mode"])
        is_test = data["mode"] == "test"
        agent_ip = data["agent_ip"]
        server_params = {
            "app_port": data["web_port"],
            "ip_port": data["agent_port"],
            "category": server_category,
            "is_test_host": is_test,
            "is_prod_host": not is_test,
            "is_active": False
        }

        # update_or_create 的 lookup 命中多行会抛 MultipleObjectsReturned，
        # 必须带上 host_type：同 IP 的 SSH 主机记录是合法的另一条。
        bk_server, _ = models.BkServer.objects.update_or_create(
            ip_address=agent_ip, host_type=HOST_TYPE_AGENT, defaults=server_params)

        active_server = models.BkServer.objects.filter(
            **{"is_test_host" if is_test else "is_prod_host": True}, is_active=True)
        if active_server:
            err_msg = "%s environment has already one activated server, thus ip %s cannot be activated again" \
                      % (data["mode"], agent_ip)
            return JsonResponse({"msg": err_msg})
        return JsonResponse({"sid": bk_server.s_id, "token": bk_server.token})

    def get(self, request):
        form_data = forms.AgentServerRegisterForm({"agent_ip": request.GET.get('agent_ip', '')})
        if not form_data.is_valid():
            err_msg = form_data.errors
            return JsonResponse({"msg": err_msg}, status=400)

        data = form_data.clean()
        agent_ip = data["agent_ip"]
        try:
            bk_server = models.BkServer.objects.get(ip_address=agent_ip,
                                                    host_type=HOST_TYPE_AGENT)
        except Exception as e:
            return JsonResponse({"msg": "active server ip %s exception: %s" % (agent_ip, e)}, status=400)

        try:
            resp = check_agent_health(bk_server)
            bk_server.is_active = True
            bk_server.mac = resp.get("mac", "")
            bk_server.save()
            return JsonResponse({"agent_ip": bk_server.ip_address})
        except Exception as e:
            bk_server.is_active = False
            bk_server.save()
            err_msg = "active server ip %s exception: %s" % (agent_ip, e)
            logger.exception(err_msg)
            return JsonResponse({"msg": err_msg}, status=400)


# MqRegistryView will be deprecated
class MqRegistryView(View):
    def post(self, request):
        form_data = forms.ServiceServerRegisterForm({"server_ip": request.POST.get("mq_ip", '')})
        if not form_data.is_valid():
            err_msg = form_data.errors
            return JsonResponse({"msg": err_msg}, status=400)

        data = form_data.clean()
        server_ip = data["server_ip"]

        if models.ThirdServer.objects.filter(category=models.THIRD_SERVER_CATEGORY_MQ, is_active=True):
            err_msg = "the %s cluster has been already activated, thus ip %s cannot be activated again" \
                      % (models.THIRD_SERVER_CATEGORY_MQ, server_ip)
            return JsonResponse({"msg": err_msg})

        server, _ = servicemanager.update_or_create_rabbitmq_server(
            server_ip=server_ip,
            username=request.POST.get('username', 'admin'),
            password=request.POST.get('password', 'admin')
        )

        service_manager = servicemanager.ServiceManagerFactory(models.THIRD_SERVER_CATEGORY_MQ)
        try:
            service_manager.health_check(server.id)
            server.is_active = True
            server.save()
            return JsonResponse({"mq_ip": server_ip})
        except Exception as e:
            err_msg = "%s registered, but active failed: %s" % (server_ip, e)
            logger.exception(err_msg)
            return JsonResponse({"msg": err_msg}, status=400)
