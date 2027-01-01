# -*- coding: utf-8 -*-
"""
Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
http://opensource.org/licenses/MIT
Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
""" # noqa



import socket

from django.conf import settings
from django.views.generic import View

from common.exceptions import BadRequestException
from common.log import logger
from common.mixins.base import SuperuserRequiredMixin
from common.responses import FailJsonResponse, OKJsonResponse
from common.utils import first_error_message
from common.views.mako import MakoTemplateView
from components.engine import (activate_agent, activate_service, get_engine_meta, save_host,
                               test_host, test_host_inline)
from engine.constants import (HOST_TYPE_AGENT, HOST_TYPE_CHOICES, HOST_TYPE_K8S, HOST_TYPE_SSH)
from engine.forms import ExternalServerForm, ServerForm
from engine.models import THIRD_SERVER_CATEGORY_CHOICES, BkServer, ThirdServer


def _probe_tcp(host, port, timeout=3):
    """快速探测目标端口是否可连。

    只用来拦住「端口填错」这种低级错误（改完保存成功、下一轮部署全挂），
    不做认证，也不代表 sshd 一定可用。
    """
    try:
        with socket.create_connection((host, int(port)), timeout=timeout):
            return True, ""
    except Exception as e:
        return False, str(e)


def _roles_text(server):
    """把主机角色渲染成「测试 / 生产」，用于提示文案。"""
    roles = []
    if server.is_test_host:
        roles.append("测试")
    if server.is_prod_host:
        roles.append("生产")
    return " / ".join(roles) or "未设置"


class ServerView(SuperuserRequiredMixin, MakoTemplateView):
    """AppServer信息页面
    """
    template_name = 'engine/server.html'

    def get_context_data(self, **kwargs):
        context = super(ServerView, self).get_context_data(**kwargs)
        context.update({
            'servers': BkServer.objects.all(),
            'host_types': HOST_TYPE_CHOICES,
            'default_host_type': HOST_TYPE_AGENT,
        })
        return context

    def post(self, request):
        """添加/编辑AppServer信息

        PaaSAgent 走原来的 ORM 直写（行为与改造前完全一致）；
        SSH / Kubernetes 走 appengine，因为凭据必须在那里加密。
        """
        form = ServerForm(request.POST)
        if not form.is_valid():
            message = first_error_message(form)
            raise BadRequestException(message)

        cd = form.cleaned_data
        server_id = cd.get("server_id")
        host_type = cd.get("host_type") or HOST_TYPE_AGENT
        server_ip = cd["server_ip"]
        # 角色：新表单传两个勾选，老调用方只传类别时按类别推导
        is_test_host = cd.get("is_test_host")
        is_prod_host = cd.get("is_prod_host")
        if is_test_host is None and is_prod_host is None:
            server_cate = cd.get("server_cate") or "tapp"
            is_test_host = server_cate != "app"
            is_prod_host = server_cate != "tapp"
        else:
            is_test_host = bool(is_test_host)
            is_prod_host = bool(is_prod_host)
            server_cate = "tapp" if is_test_host else "app"
        if not (is_test_host or is_prod_host):
            raise BadRequestException("请至少勾选一个可用环境（测试 / 生产）")
        roles = set()
        if is_test_host:
            roles.add("test")
        if is_prod_host:
            roles.add("prod")

        if host_type == HOST_TYPE_AGENT:
            server_port = int(cd["server_port"])
            app_port = int(cd["app_port"])

            if BkServer.objects.is_server_exists(server_id, server_ip, server_port,
                                                  host_type=HOST_TYPE_AGENT,
                                                  roles=roles):
                message = "IP为[{ip}], 端口为 [{port}] 的 PaaSAgent 服务器已经存在".format(
                    ip=server_ip, port=server_port)
                return FailJsonResponse(message)

            try:
                data = BkServer.objects.update_or_create_server(
                    server_id, server_ip, server_port, app_port, server_cate,
                    is_test_host=is_test_host, is_prod_host=is_prod_host)
                if server_id:
                    # 从其它类型切回 PaaSAgent 时把类型归位，避免 host_type 与实际不符
                    BkServer.objects.filter(id=server_id).update(host_type=HOST_TYPE_AGENT)
                return OKJsonResponse("保存成功", data=data)
            except Exception as e:
                logger.exception("保存应用服务器信息异常:%s", e)
                return FailJsonResponse("保存出错", data={})

        # ---- SSH / Kubernetes ----
        # 判重口径是「IP + 主机类型」：同一台机器可以既注册 PaaSAgent 又提供 SSH 通道。
        # 同类型下「一台机器只应有一条记录」，能承载哪些环境用角色勾选表达；
        # 但历史数据里可能存在「同 IP 两行」（一行测试、一行生产），
        # 所以编辑时只有「角色重叠」才算重复，避免把老数据锁死改不动。
        type_name = dict(HOST_TYPE_CHOICES).get(host_type, host_type)

        # 编辑时改了 SSH 端口要先探一下：端口填错 = 这台主机从此不可用
        # （部署、下架全部连接失败），而错误要到下一次部署才暴露。
        if server_id and host_type == HOST_TYPE_SSH:
            old_server = BkServer.objects.filter(id=server_id).first()
            new_port = int(cd.get("ssh_port") or 22)
            if (old_server and (old_server.host_type or HOST_TYPE_AGENT) == HOST_TYPE_SSH
                    and old_server.ssh_port != new_port):
                reachable, reason = _probe_tcp(server_ip, new_port)
                if not reachable:
                    return FailJsonResponse(
                        "SSH 端口 {port} 连接失败（{reason}），已取消保存。"
                        "请确认目标机的 sshd 监听在该端口后再试（当前值为 {old}）。".format(
                            port=new_port, reason=reason, old=old_server.ssh_port))

        duplicated = BkServer.objects.filter(ip_address=server_ip, host_type=host_type)
        if server_id:
            duplicated = duplicated.exclude(id=server_id)
            conflicting = [s for s in duplicated if s.roles() & roles]
            if conflicting:
                other = conflicting[0]
                return FailJsonResponse(
                    "IP为[{ip}] 的 {type} 已有一条承载相同环境的记录（可用环境：{env}）。"
                    "一台机器请只保留一条记录：直接编辑那条并勾选所需环境，或先删除它。".format(
                        ip=server_ip, type=type_name, env=_roles_text(other)))
        elif duplicated.exists():
            return FailJsonResponse(
                "IP为[{ip}] 的 {type} 已存在。请直接编辑那条记录，"
                "在同一台机器上勾选测试 / 生产即可，不需要新增第二条。".format(
                    ip=server_ip, type=type_name))

        payload = {
            "server_id": server_id,
            "host_type": host_type,
            "category": server_cate,
            "is_test_host": is_test_host,
            "is_prod_host": is_prod_host,
            "ip_address": server_ip,
            "name": cd.get("name") or server_ip,
            "info": cd.get("info") or "",
            "ssh_port": cd.get("ssh_port") or 22,
            "ssh_user": cd.get("ssh_user") or "",
            "auth_type": cd.get("auth_type") or "password",
            "credential": cd.get("credential") or "",
            "data_root": cd.get("data_root") or "/opt/opsany/apps",
            "k8s_api": cd.get("k8s_api") or "",
            "k8s_namespace": cd.get("k8s_namespace") or "default",
            "kubeconfig": cd.get("kubeconfig") or "",
        }
        ok, message, data = save_host(payload)
        if not ok:
            return FailJsonResponse("保存失败: {}".format(message), data={})
        return OKJsonResponse("保存成功", data=data or {})


class ServerDetailView(SuperuserRequiredMixin, View):
    def delete(self, request, server_id):
        """删除AppServer信息
        """
        if not server_id:
            raise BadRequestException("请选择要删除的服务器")

        try:
            BkServer.objects.filter(id=server_id).delete()
        except Exception:
            logger.exception("删除服务器[id:%s]失败", server_id)
            return FailJsonResponse("删除服务器失败")
        return OKJsonResponse("删除成功")


class ActivateServerView(SuperuserRequiredMixin, View):
    """激活服务器
    """
    def post(self, request):
        server_id = request.POST.get('server_id', '')
        try:
            server = BkServer.objects.get(id=server_id)
        except Exception:
            logger.exception("服务器信息[id:%s]不存在", server_id)
            return FailJsonResponse("服务器信息不存在,请重新添加")

        if server.is_active:
            return OKJsonResponse("服务器已激活")

        # 判断「每个角色只能激活一台」：一台机器勾了两个环境时，两个环境都必须空闲。
        role, active_server = BkServer.objects.role_conflict(server)
        if active_server:
            role_name = "测试" if role == "test" else "正式"
            message = "{}环境已经有一台 [IP:{}, 端口:{}] 被激活<br><br>不能再激活第二台{}环境主机".format(
                role_name, active_server.ip_address, active_server.ip_port, role_name)
            return FailJsonResponse(message)

        ok, message = activate_agent(server_id)
        if not ok:
            return FailJsonResponse("服务器激活失败: {}".format(message))

        return OKJsonResponse("服务器已激活")


class RefreshServerView(SuperuserRequiredMixin, View):
    """刷新agent服务器状态
    """
    def post(self, request):
        server_id = request.POST.get('server_id', '')
        try:
            BkServer.objects.get(id=server_id)
        except Exception:
            logger.exception("服务器信息[id:%s]不存在", server_id)
            return FailJsonResponse("服务器信息不存在,请重新添加")

        ok, message = activate_agent(server_id)
        if not ok:
            return FailJsonResponse("服务器激活失败: {}".format(message))

        return OKJsonResponse("刷新成功")


class TestServerView(SuperuserRequiredMixin, View):
    """连接测试：只探测、不改启用状态。

    两种用法：
    - 传 server_id：测已保存的主机（列表里的“测试连接”图标）
    - 不传 server_id：用表单里的 IP/端口/凭据临时探测（添加弹窗里的“测试连接”按钮）
      这样用户可以先确认机器真的能连上，再决定保存。
    """

    def post(self, request):
        server_id = request.POST.get('server_id', '')
        if server_id:
            try:
                BkServer.objects.get(id=server_id)
            except Exception:
                logger.exception("服务器信息[id:%s]不存在", server_id)
                return FailJsonResponse("服务器信息不存在,请重新添加")
            ok, message, data = test_host(server_id)
        else:
            payload = {
                "server_ip": request.POST.get('server_ip', ''),
                "host_type": request.POST.get('host_type', HOST_TYPE_AGENT),
                "server_cate": request.POST.get('server_cate', 'tapp'),
                "server_port": request.POST.get('server_port', ''),
                "app_port": request.POST.get('app_port', ''),
                "ssh_port": request.POST.get('ssh_port', '') or 22,
                "ssh_user": request.POST.get('ssh_user', ''),
                "auth_type": request.POST.get('auth_type', 'password'),
                "credential": request.POST.get('credential', ''),
                "data_root": request.POST.get('data_root', ''),
                "k8s_api": request.POST.get('k8s_api', ''),
                "k8s_namespace": request.POST.get('k8s_namespace', ''),
                "kubeconfig": request.POST.get('kubeconfig', ''),
            }
            ok, message, data = test_host_inline(payload)

        if not ok:
            return FailJsonResponse("连接测试未通过: {}".format(message), data=data or {})
        return OKJsonResponse(message or "连接测试通过", data=data or {})


class ServerMetaView(SuperuserRequiredMixin, View):
    """页面用的能力开关，异步拉取，避免 appengine 不可达时把页面卡住"""

    def get(self, request):
        return OKJsonResponse("ok", data=get_engine_meta())


class ExternalServerView(SuperuserRequiredMixin, MakoTemplateView):
    """第三方信息页面
    """
    template_name = 'engine/external_server.html'

    def get_context_data(self, **kwargs):
        context = super(ExternalServerView, self).get_context_data(**kwargs)
        servers = ThirdServer.objects.all()

        context.update({'servers': servers, 'third_cates': THIRD_SERVER_CATEGORY_CHOICES,
                        'local_ip': self._local_ip()})
        return context

    @staticmethod
    def _local_ip():
        """部署主机的地址，用来预填「本机 Redis / RabbitMQ」。

        必须用内网 IP 而不是 127.0.0.1：appengine 跑在 bridge 网络的容器里，
        容器内的 127.0.0.1 指向容器自己，连不到宿主机的 Redis。
        ENGINE_HOST 指向的就是宿主机，从它取主机名最省事。
        """
        from urllib.parse import urlparse
        try:
            return urlparse(getattr(settings, "ENGINE_HOST", "") or "").hostname or ""
        except Exception:
            return ""

    def post(self, request):
        """添加/编辑第三方服务信息
        """
        form = ExternalServerForm(request.POST)
        if not form.is_valid():
            message = first_error_message(form)
            raise BadRequestException(message)

        server_id = form.cleaned_data["server_id"]
        server_ip = form.cleaned_data["server_ip"]
        server_port = form.cleaned_data["server_port"]
        server_cate = form.cleaned_data["server_cate"]
        username = form.cleaned_data["username"]
        password = form.cleaned_data["password"]

        if ThirdServer.objects.is_server_exists(server_id, server_ip, server_port):
            message = "IP为[{ip}], 端口为 [{port}] 的服务器已经存在".format(ip=server_ip, port=server_port)
            return FailJsonResponse(message)

        try:
            data = ThirdServer.objects.update_or_create_server(server_id, server_ip, server_port,
                                                               username, password, server_cate)
            return OKJsonResponse("保存成功", data=data)
        except Exception as e:
            logger.exception("保存服务信息异常:%s", e)
            return FailJsonResponse("保存出错", data={})


class ExternalServerDetailView(SuperuserRequiredMixin, View):
    def delete(self, request, server_id):
        """删除第三方服务
        """
        if not server_id:
            raise BadRequestException('请选择要删除的服务')

        try:
            ThirdServer.objects.filter(id=server_id).delete()
        except Exception:
            logger.exception("删除服务[id:%s]失败", server_id)
            return FailJsonResponse("删除服务失败")
        return OKJsonResponse("删除成功")


class ActivateExternalServerView(SuperuserRequiredMixin, View):
    """激活第三方服务
    """
    def post(self, request):
        server_id = request.POST.get('server_id', '')
        try:
            server = ThirdServer.objects.get(id=server_id)
        except Exception:
            logger.exception("服务信息[id:%s]不存在", server_id)
            return FailJsonResponse("服务信息不存在,请重新添加")

        if server.is_active:
            return FailJsonResponse("服务已激活")

        # V1 版本 判断只能激活一台服务器
        active_server = ThirdServer.objects.category_has_active_server(server.category, server_id)
        if active_server:
            message = "已经有一台 {} 服务被激活<br><br>不能再激活其他 {} 服务".format(
                active_server.get_category_display(), active_server.get_category_display()
            )
            return FailJsonResponse(message)

        ok, message = activate_service(server.category, server_id)
        if not ok:
            return FailJsonResponse("服务激活失败: {}".format(message))

        return OKJsonResponse("服务已激活")


class RefreshExternalServerView(SuperuserRequiredMixin, View):
    """刷新agent服务器状态
    """
    def post(self, request):
        server_id = request.POST.get('server_id', '')
        try:
            server = ThirdServer.objects.get(id=server_id)
        except Exception:
            logger.exception("服务器信息[id:%s]不存在", server_id)
            return FailJsonResponse("服务器信息不存在,请重新添加")

        ok, message = activate_service(server.category, server_id)
        if not ok:
            return FailJsonResponse("服务刷新失败: {}".format(message))

        return OKJsonResponse("服务刷新成功")
