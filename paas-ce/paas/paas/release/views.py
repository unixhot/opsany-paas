# -*- coding: utf-8 -*-
"""
Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
http://opensource.org/licenses/MIT
Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
""" # noqa



import datetime
import json
import re

from django.conf import settings
from django.http import JsonResponse
from django.views.generic import View

from app.models import App, DesktopSettings, SecureInfo
from app_env.models import AppEnvVar
from app.constants import AppStateEnum
from common.constants import ModeEnum, ModeNameDict
from common.exceptions import BadRequestException
from common.log import logger
from common.mixins.base import AppDeveloperRequiredMixin
from common.responses import FailJsonResponse, OKJsonResponse
from common.views.mako import JsonView, MakoTemplateView
from components.engine import delete_app, get_event_log, list_repo_branches
from engine.deploy import (app_to_offline_task, app_to_online_task,
                           app_to_test_task)
from engine.models import BkServer, ThirdServer
from release.constants import (APP_DID_OPERATE_ID_LIST, OPERATE_CODE_LIST, EventStatusEnum,
                               OperateIDEnum, UserOperateTypeEnum, DeployPageTypeEnum,
                               BUILTIN_APP_LOCK_MESSAGE)
from release.models import Record, Version
from release.utils import get_event_status, get_release_home_page_data, sync_app_state
from release.utils import get_deploy_meta, get_host_type
from release.utils import is_builtin_app
from release.utils import record_user_release_operate as _r


def _extract_deploy_options(form_data):
    """从部署表单里取出容器化相关参数（构建方式 / 镜像 / tar 路径）。

    PaaSAgent 主机不会传这些字段，因此返回空字典，
    后续链路（deploy.py -> appengine）走的还是原来那套参数，行为完全不变。
    """
    if not isinstance(form_data, dict):
        return {}
    options = {}
    for key in ("build_mode", "image", "image_tar"):
        value = form_data.get(key)
        if isinstance(value, str):
            value = value.strip()
        if value:
            options[key] = value

    # 分支只在「平台构建镜像」时才有意义：从该分支拉代码再 docker build
    branch = form_data.get("branch")
    if isinstance(branch, str):
        branch = branch.strip()
    if branch:
        if not re.match(r"^[A-Za-z0-9._/-]+$", branch) or ".." in branch:
            raise BadRequestException("分支名不合法：%s" % branch)
        options["branch"] = branch
    return options


class HomeView(AppDeveloperRequiredMixin, MakoTemplateView):
    """发布部署 - 首页
    """
    template_name = 'release/home.html'

    def get_context_data(self, **kwargs):
        context = super(HomeView, self).get_context_data(**kwargs)
        request = self.request

        app_code = self.kwargs["app_code"]
        username = request.user.username
        data = get_release_home_page_data(app_code, username)
        context.update(data)

        return context


class RecordPageView(AppDeveloperRequiredMixin, MakoTemplateView):
    """发布记录
    """
    template_name = 'release/record.html'

    def get_context_data(self, **kwargs):
        context = super(RecordPageView, self).get_context_data(**kwargs)
        app_code = self.kwargs["app_code"]
        context.update({"app_code": app_code, "tab": "record"})

        return context


class AppRecordView(AppDeveloperRequiredMixin, MakoTemplateView):
    """获取发布记录页面
    operate_id: 操作对应ID, 0: 全部， 1：提测，  2：上线，3：下架
    """
    template_name = 'release/record_list.part'

    def get_context_data(self, **kwargs):
        context = super(AppRecordView, self).get_context_data(**kwargs)

        app_code = self.kwargs["app_code"]
        operate_code = self.kwargs["operate_code"]
        if operate_code not in OPERATE_CODE_LIST:
            raise BadRequestException("operate_code is invalid")

        query = Record.objects.query_records(app_code, operate_code, size=100)
        record_list = []
        for _record in query:
            # 提测展示信息
            extra_data = _record.get_extra_data()

            if not extra_data:
                task_detail = ''
                extra_msg = '--'
            else:
                task_detail = extra_data.get("task_detail", "")
                if _record.operate_id in [OperateIDEnum.IN_OFFLINE.value, OperateIDEnum.TO_OFFLINE.value]:
                    _extra_data_mode = extra_data.get("mode", ModeEnum.ALL.value)

                    _env = ModeNameDict.get(_extra_data_mode, "--")
                    extra_msg = "选择下架环境：{}".format(_env)
                else:
                    extra_msg = "--"

            is_done = _record.operate_id in APP_DID_OPERATE_ID_LIST

            record_list.append({
                "operate_type": _record.get_operate_id_display(),
                "operate_user": _record.operate_user,
                "is_success": _record.is_success,
                "is_done": is_done,
                "operate_time": _record.operate_time_display,
                "extra_data": extra_msg,
                "detail": _record.message.replace('\n', '<br/>') if _record.message else "没有返回信息！",
                "task_detail": task_detail
            })

        context.update({
            "record_list": record_list,
            "app_code": app_code,
        })
        return context


class ReleaseVersion(AppDeveloperRequiredMixin, MakoTemplateView):
    """版本信息
    app发布历史版本
    """
    template_name = 'release/version.html'

    def get_context_data(self, **kwargs):
        context = super(ReleaseVersion, self).get_context_data(**kwargs)

        app_code = self.kwargs["app_code"]

        app = App.objects.get(code=app_code)
        version_list = Version.objects.get_version_list(app)
        context.update({"app_code": app_code, "version_list": version_list, "tab": "version"})
        return context


class DeployPageView(AppDeveloperRequiredMixin, MakoTemplateView):
    """获取部署页面信息
    """
    def get_template_names(self):
        page_type = self.kwargs["page_type"]

        tpl = "release/{}.part".format(page_type)

        return [tpl]

    def get_context_data(self, **kwargs):
        context = super(DeployPageView, self).get_context_data(**kwargs)

        app_code = self.kwargs["app_code"]
        page_type = self.kwargs["page_type"]

        app = App.objects.get(code=app_code)
        vcs_info = SecureInfo.objects.get_vcs_info(app_code)
        vcs_url = vcs_info.get("VCS_PATH") if vcs_info else '--'
        data = {"app": app,
                "vcs_url": vcs_url,
                "app_code": app_code,
                "is_builtin": is_builtin_app(app),
                }

        # 4.1：只有主机是 SSH / Kubernetes 时才需要用户选构建方式；
        # PaaSAgent 场景返回空，模板不渲染这一块，页面与升级前完全一致。
        mode = "prod" if page_type == DeployPageTypeEnum.ONLINE.value else "test"
        data["deploy_meta"] = get_deploy_meta(mode)
        # celery broker：PaaSAgent 老链路只支持 RabbitMQ；SSH/K8s 容器链路支持 Redis / RabbitMQ 任一。
        is_rabbit_active = ThirdServer.objects.is_rabbitmq_active()
        is_redis_active = ThirdServer.objects.is_redis_active()
        host_type = get_host_type(mode)
        data.update({
            "is_service_rabbitmq_active": is_rabbit_active,
            "is_service_redis_active": is_redis_active,
            "is_service_celery_broker_active": is_rabbit_active or (
                is_redis_active and host_type != "agent"),
        })

        context.update(data)
        return context


class ReleaseTestView(AppDeveloperRequiredMixin, View):
    """app提测
    """
    def post(self, request, *args, **kwargs):
        app_code = self.kwargs["app_code"]
        username = request.user.username

        logger.info("[app:%s] 开始进行[测试部署]...", app_code)

        app = App.objects.get(code=app_code)

        # 内置应用（脚本注册的官方 SaaS）禁止在界面上部署/下架
        if is_builtin_app(app):
            message = BUILTIN_APP_LOCK_MESSAGE
            logger.info("[app:%s] %s", app_code, message)
            return FailJsonResponse(message)

        # 状态以前只靠前端轮询推进，接口/脚本调用不会触发，于是上一次部署其实
        # 已经结束、状态却还停在「正在提测」，下一次操作直接被门禁挡掉。
        # 提交前先同步一次，把已完成的事件落地。
        sync_app_state(app_code)
        app.refresh_from_db()

        # 检测测试服务器是否激活
        is_test_app_deployable = BkServer.objects.check_test_app_deployable()
        if not is_test_app_deployable:
            message = "当前没有可用的[测试服务器], 无法进行提测操作. 请到<a href='/engine/server/'> [开发者中心-服务器信息] </a> 注册并激活服务器"
            logger.info("[app:%s] %s", app_code, message)
            return FailJsonResponse(message)

        # 只有[下架/开发/测试/上线]状态可操作
        can_be_test, message = app.can_be_test()
        if not can_be_test:
            logger.info("[app:%s] %s", app_code, message)
            return FailJsonResponse(message)

        # 启用服务
        form_data = request.POST.get("form_data", None)
        deploy_options = {}
        if form_data:
            try:
                form_data = json.loads(request.POST.get("form_data"))
            except Exception as e:
                message = "参数错误！"
                logger.exception("[app:%s] %s error=%s", app_code, message, str(e))
                return BadRequestException(message)

            is_use_celery = (form_data.get("is_use_celery") == "checked")
            is_use_celery_beat = (form_data.get("is_use_celery_beat") == "checked")

            try:
                app.trigger_celery(is_use_celery, is_use_celery_beat)
                logger.info("update app info [is_use_celery=%s, is_use_celery_beat=%s]",
                            app.is_use_celery, app.is_use_celery_beat)
            except Exception:
                logger.exception("Update is_use_celery/is_use_celery_beat fail!")

            # 4.1：容器类型主机上的“构建方式”。PaaSAgent 时前端不传，这里保持空，行为不变。
            deploy_options = _extract_deploy_options(form_data)

        # 提测
        ok, event_id, message = app_to_test_task(app_code, app, username, deploy_options=deploy_options)

        # 记录操作流水日志
        extra_data = {"username": username, "is_success": ok, "event_id": event_id}
        _r(app_code, username, UserOperateTypeEnum.RELEASE_TEST.value, extra_data)

        if ok:
            message = "测试部署事件提交成功！"
            logger.info("[app:%s] %s event_id: %s", app_code, message, event_id)
            return OKJsonResponse(message, event_id=event_id)

        logger.info("[app:%s] %s event_id: %s", app_code, message, event_id)
        return FailJsonResponse(message, event_id=event_id)


class ReleaseProductionView(AppDeveloperRequiredMixin, View):
    """app上线
    """
    def post(self, request, *args, **kwargs):
        app_code = self.kwargs["app_code"]
        username = request.user.username

        logger.info("[app:%s] 开始进行[正式部署]...", app_code)

        app = App.objects.get(code=app_code)

        # 内置应用（脚本注册的官方 SaaS）禁止在界面上部署/下架
        if is_builtin_app(app):
            message = BUILTIN_APP_LOCK_MESSAGE
            logger.info("[app:%s] %s", app_code, message)
            return FailJsonResponse(message)

        try:
            form_data = json.loads(request.POST.get("form_data", '{}'))
        except Exception as e:
            message = "参数错误！"
            logger.exception("[app:%s] %s error=%s", app_code, message, e)
            return BadRequestException(message)

        is_prod_app_deployable = BkServer.objects.check_prod_app_deployable()
        if not is_prod_app_deployable:
            message = "当前没有可用的[正式服务器], 无法进行提测操作. 请到<a href='/engine/server/'> [开发者中心-服务器信息] </a> 注册并激活服务器"
            logger.info("[app:%s] %s", app_code, message)
            return FailJsonResponse(message)

        # 同上：先同步已完成事件，避免被「正在提测/上线」误挡
        sync_app_state(app_code)
        app.refresh_from_db()

        # 前端变量不要一直向后, 限制
        is_tips = form_data.get("is_tips", 0)
        features = form_data.get("features", "")
        bugs = form_data.get("bugs", "")

        # 「仅生产」表单也提供启用服务（celery / 周期性任务）选择；
        # 「测试+生产」链路的第二步没有这两个字段，不能误把测试阶段保存的触发器清掉。
        if "is_use_celery" in form_data or "is_use_celery_beat" in form_data:
            is_use_celery = (form_data.get("is_use_celery") == "checked")
            is_use_celery_beat = (form_data.get("is_use_celery_beat") == "checked")
            try:
                app.trigger_celery(is_use_celery, is_use_celery_beat)
                logger.info("[app:%s] update app info [is_use_celery=%s, is_use_celery_beat=%s]",
                            app_code, app.is_use_celery, app.is_use_celery_beat)
            except Exception:
                logger.exception("[app:%s] Update is_use_celery/is_use_celery_beat fail!", app_code)

        # 用户显式选择「仅生产」时，允许跳过「必须先提测」的门禁，直接（重新）部署生产环境。
        #
        # 为什么要有这个开关：单机小客户的测试和生产跑在同一台主机上，
        # 沿用「先提测、后上线」等于强制他在生产机器上先起一套测试实例；
        # 而「只改生产、不碰测试」在现实里是常态。
        # 显式选择必须带 confirm_prod 标记（前端二次确认弹窗写入），
        # 防止误点把未验证的版本直接发到生产。
        explicit_prod = str(form_data.get("env", "")).strip().lower() == "prod"
        if explicit_prod:
            if app.state in (AppStateEnum.IN_TEST.value,
                             AppStateEnum.IN_ONLINE.value,
                             AppStateEnum.IN_OFFLINE.value):
                message = "应用正在执行其他操作（{}），请等待结束后再部署生产环境！".format(
                    app.get_state_display())
                logger.info("[app:%s] %s", app_code, message)
                return FailJsonResponse(message)
            if str(form_data.get("confirm_prod", "")) not in ("1", "true", "yes"):
                message = "直接部署到生产环境需要二次确认，请刷新页面后重试。"
                logger.info("[app:%s] %s", app_code, message)
                return FailJsonResponse(message)
        else:
            can_be_online, message = app.can_be_online()
            if not can_be_online:
                logger.info("[app:%s] %s", app_code, message)
                return FailJsonResponse(message)

        # 上线操作
        deploy_options = _extract_deploy_options(form_data)
        ok, event_id, message = app_to_online_task(app_code, app, username, is_tips, features, bugs,
                                                   deploy_options=deploy_options)

        # 操作流水日志
        extra_data = {"username": username, "form_data": form_data}
        _r(app_code, username, UserOperateTypeEnum.RELEASE_ONLINE.value, extra_data)

        if not ok:
            logger.info("[app:%s] %s event_id: %s", app_code, message, event_id)
            return FailJsonResponse(message, event_id=event_id)

        message = "正式部署事件提交成功！"
        logger.info("[app:%s] %s event_id: %s", app_code, message, event_id)
        return OKJsonResponse(message, event_id=event_id)


class ReleaseOfflineView(AppDeveloperRequiredMixin, MakoTemplateView):
    """app下架
    发布部署 - 下架首页
    发布部署 - 执行下架
    """
    template_name = 'release/home.html'

    def get_context_data(self, **kwargs):
        context = super(ReleaseOfflineView, self).get_context_data(**kwargs)
        request = self.request

        app_code = self.kwargs["app_code"]
        username = request.user.username

        data = get_release_home_page_data(app_code, username, page="unrelease")
        context.update(data)

        return context

    def post(self, request, *args, **kwargs):
        app_code = self.kwargs["app_code"]
        username = request.user.username

        logger.info("[app:%s] 开始进行[下架]...", app_code)

        try:
            form_data = json.loads(request.POST.get("form_data", '{}'))
        except Exception:
            message = "参数错误！"
            logger.exception("[app:%s] %s", app_code, message)
            return BadRequestException(message)

        # NOTE: 下架不加检查服务器, 因为此时已经提测/上线的, 所以默认可以下架成功
        # 获取应用基本信息
        app = App.objects.get(code=app_code)

        # 内置应用（脚本注册的官方 SaaS）禁止在界面上部署/下架
        if is_builtin_app(app):
            message = BUILTIN_APP_LOCK_MESSAGE
            logger.info("[app:%s] %s", app_code, message)
            return FailJsonResponse(message)

        # 同上：先同步已完成事件，避免状态还停在「正在部署」导致下架被挡
        sync_app_state(app_code)
        app.refresh_from_db()

        # 状态判定
        mode = form_data.get("mode", "all")
        can_be_offline, message = app.can_be_offline(mode)
        if not can_be_offline:
            logger.info("[app:%s] %s", app_code, message)
            return FailJsonResponse(message)

        # 执行下架
        app_old_state = app.state
        auth_token = app.auth_token
        ok, event_id, fail_reason = app_to_offline_task(app_code, auth_token, username, mode, app_old_state)

        # 操作流水日志
        extra_data = {"username": username, "form_data": form_data}
        _r(app_code, username, UserOperateTypeEnum.RELEASE_OFFLINE.value, extra_data)

        if ok:
            message = "下架事件提交成功！"
            logger.info("[app:%s] %s event_id: %s", app_code, message, event_id)
            return OKJsonResponse(message, event_id=event_id)

        # 把 appengine 的真实原因带出来：原先固定写「下架事件提交失败！」，
        # 用户只看到一句空话，实际原因（比如「该环境没有部署实例」）全丢了。
        message = fail_reason or "下架事件提交失败！"
        logger.info("[app:%s] %s event_id: %s", app_code, message, event_id)
        return FailJsonResponse(message, event_id=event_id)


class ReleaseBranchesView(AppDeveloperRequiredMixin, View):
    """部署页用：读取仓库的分支列表，默认分支排在最前。

    采用「在哪台主机上构建，就在哪台主机上读分支」的口径，
    避免平台容器（没有 git、也未必能访问仓库）给出与实际构建不一致的列表。
    """

    def get(self, request, *args, **kwargs):
        app_code = self.kwargs["app_code"]
        mode = request.GET.get("mode") or "test"
        if mode not in ("test", "prod"):
            return OKJsonResponse(message="环境参数不正确", data={"branches": [],
                                                              "default_branch": ""})

        vcs_info = SecureInfo.objects.get_vcs_info(app_code)
        if not vcs_info.get("VCS_PATH"):
            return OKJsonResponse(message="应用还没有配置代码仓库",
                                  data={"branches": [], "default_branch": ""})

        app = App.objects.get(code=app_code)
        ok, message, data = list_repo_branches(app_code, app.auth_token, mode, vcs_info)
        if not ok:
            return OKJsonResponse(message=message, data={"branches": [], "default_branch": ""})
        return OKJsonResponse(message="success", data=data)


class ApplicationDeleteView(AppDeveloperRequiredMixin, View):
    """删除应用
    """
    def post(self, request, *args, **kwargs):
        app_code = self.kwargs["app_code"]
        logger.info("[app:%s] 开始进行[删除]...", app_code)

        username = request.user.username

        app = App.objects.get(code=app_code)

        # 同部署/下架：先同步已完成事件，否则刚下架完马上删除会被「正在下架」挡住
        sync_app_state(app_code)
        app.refresh_from_db()

        can_be_deleted, message = app.can_be_deleted(username)
        if not can_be_deleted:
            logger.info("[app:%s] %s", app_code, message)
            return FailJsonResponse(message)

        # 内置应用（脚本注册的官方 SaaS）由安装脚本管理，不允许在界面删除
        if is_builtin_app(app):
            logger.info("[app:%s] %s", app_code, BUILTIN_APP_LOCK_MESSAGE)
            return FailJsonResponse(BUILTIN_APP_LOCK_MESSAGE)

        # 1) 先清引擎侧：运行中的容器、实例、环境变量、入口路由。
        #    这一步失败就不动 paas 数据 —— 否则会出现「记录没了、容器还在跑」，
        #    端口继续被占，用户在界面上再也找不到入口去处理它。
        ok, engine_message = delete_app(app_code, app.auth_token)
        if not ok:
            # 从未部署过的应用在引擎侧没有记录，删不到属于正常（没东西可清）。
            if not app.first_test_time and not app.first_online_time:
                logger.info("[app:%s] 引擎侧无部署记录，跳过清理：%s", app_code, engine_message)
            else:
                message = "删除失败：{}".format(engine_message)
                logger.info("[app:%s] %s", app_code, message)
                return FailJsonResponse(message)

        # 2) 再清 paas 侧数据
        try:
            SecureInfo.objects.filter(app_code=app_code).delete()
            AppEnvVar.objects.filter(app_code=app_code).delete()
            DesktopSettings.objects.filter(app_code=app_code).delete()
            App.objects.filter(code=app_code).delete()
            # 发布记录保留审计，标记为 last，避免同名重建时显示旧记录
            Record.objects.filter(app_code=app_code).update(version='last')
        except Exception:
            message = "应用已从运行环境中清理，但删除平台数据失败，请重试"
            logger.exception("[app:%s] %s", app_code, message)
            return FailJsonResponse(message)

        # 操作流水日志
        extra_data = {"username": username}
        _r(app_code, username, UserOperateTypeEnum.APP_DELETE.value, extra_data)

        message = "删除成功！"
        logger.info("[app:%s] %s", app_code, message)
        return OKJsonResponse(message)


class EventStatusView(AppDeveloperRequiredMixin, View):
    """查询事件状态
    app 提测、上线、下架后台任务状态轮询
    @return: result：0：失败，1：成功，2：正在执行
    """
    def get(self, request, *args, **kwargs):
        app_code = self.kwargs["app_code"]

        event_id = request.GET.get("event_id", '')
        ok, message, data = get_event_status(event_id, app_code, request=request)
        result = {
            "result": ok,
            "message": message,
            "data": data
        }
        return JsonResponse(result)


class UnfinishedTaskView(AppDeveloperRequiredMixin, View):
    """到app engine检查并更新最近10条未完成的task的状态
    """
    def get(self, request, *args, **kwargs):
        app_code = self.kwargs["app_code"]

        app = App.objects.get(code=app_code)

        records = Record.objects.get_last_ongoing_records(app_code, size=10)
        for record in records:
            event_id = record.event_id
            event_ids = [event_id]
            if record.operate_id == OperateIDEnum.IN_OFFLINE.value:
                try:
                    event_ids = json.loads(record.extra_data).get("event_ids", [])
                except Exception:
                    event_ids = [event_id]

            ok, data = get_event_log(app_code=app_code, auth_token=app.auth_token, event_ids=event_ids)
            if not ok:
                continue

            status = data.get("status")
            # 判定操作时间, 超过了, 就判定是超时, 直接失败
            expire_seconds = (datetime.datetime.now() - record.operate_time).total_seconds()
            if (expire_seconds > settings.HISTORY_EVENT_STATE_EXPIRE_SECONDS
                    and status != EventStatusEnum.SUCCESS.value):
                message = "check_unfinished_task, 事件超时({}s), 设置为失败".format(settings.HISTORY_EVENT_STATE_EXPIRE_SECONDS) # noqa
                logger.info("[app:%s] %s, event_id:%s", app_code, message, event_id)
                record.message = message
                status = EventStatusEnum.FAILURE.value

            if status in (EventStatusEnum.SUCCESS.value, EventStatusEnum.FAILURE.value):
                record.is_success = (status == EventStatusEnum.SUCCESS.value)

                to_operate_id = {OperateIDEnum.IN_TEST.value: OperateIDEnum.TO_TEST.value,
                                 OperateIDEnum.IN_ONLINE.value: OperateIDEnum.TO_ONLINE.value,
                                 OperateIDEnum.IN_OFFLINE.value: OperateIDEnum.TO_OFFLINE.value
                                 }.get(record.operate_id, record.operate_id)
                record.operate_id = to_operate_id

                record.save()

        return OKJsonResponse("success")


class LastReleaseRecordView(AppDeveloperRequiredMixin, JsonView):
    """获取部署最新的一条记录，用于刷新页面后继续轮询部署状态
    """
    def get_context_data(self, **kwargs):
        context = super(LastReleaseRecordView, self).get_context_data(**kwargs)

        app_code = self.kwargs["app_code"]
        try:
            # 查询最近一条, 处于这几种状态的记录, 则是app的最新记录
            record = Record.objects.get_app_newest_record(app_code)
            context.update({
                "result": True,
                "message": "success",
                "data": {
                    "record_id": record.id,
                    "event_id": record.event_id
                }
            })
            return context
        except Exception:
            message = "[app:{}] {}".format(app_code, "get_last_release_record 查询错误！")
            logger.exception(message)
            context.update({
                "result": False,
                "message": message,
                "data": {}
            })
            return context
