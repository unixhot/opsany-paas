# -*- coding: utf-8 -*-
"""
Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
http://opensource.org/licenses/MIT
Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
""" # noqa



from datetime import timedelta

from django.db.models import Q
from django.utils import timezone
from django.views.generic import View
from django.http import HttpResponseRedirect
from common.responses import OKJsonResponse
from common.views.mako import MakoTemplateView
from home.models import UserSettings


class IndexView(MakoTemplateView):
    """开发中心首页：概览

    打开开发中心默认进这一页。数据都取自 paas 侧的模型（App / BkServer /
    BkAppEvent），不跨项目去查 appengine 的实例表。

    权限口径：超管看全量 + 主机与部署动态；普通用户只看自己参与的应用，
    主机相关卡片和部署动态不展示（他们本来也没有主机管理菜单）。
    """
    template_name = 'home/overview.html'

    def get_context_data(self, **kwargs):
        context = super(IndexView, self).get_context_data(**kwargs)
        request = self.request
        user = request.user
        is_admin = bool(user.is_staff and user.is_superuser)

        from django.db.models import Count

        from app.models import App
        from engine.models import BkAppEvent, BkServer
        from engine.constants import HOST_TYPE_AGENT, HOST_TYPE_SSH

        apps = App.objects.all()
        if not is_admin:
            apps = apps.filter(
                Q(creater=user.username) | Q(developer__username=user.username)
            ).distinct()

        # 四个数字用一次聚合算完（原来 count() 四次 = 四次 COUNT 查询）。
        # 库在远端时每次 COUNT 约 50~250ms，一页 4 张卡片就白花了 1s。
        app_stats = apps.aggregate(
            total=Count('id'),
            builtin=Count('id', filter=Q(is_saas=True)),
            custom=Count('id', filter=Q(is_saas=False)),
            online=Count('id', filter=Q(is_already_online=True)),
        )

        host_stats = None
        deploy_week = 0
        recent_events = []
        if is_admin:
            since = timezone.now() - timedelta(days=7)
            # 主机三个数字同样一次聚合；近 7 天部署次数也并进同一次查询
            host_stats = BkServer.objects.aggregate(
                total=Count('id'),
                agent=Count('id', filter=Q(host_type=HOST_TYPE_AGENT)),
                ssh=Count('id', filter=Q(host_type=HOST_TYPE_SSH)),
            )
            recent_events = list(
                BkAppEvent.objects.filter(created_at__gte=since)
                .select_related('bk_app').order_by('-created_at')[:5]
            )
            deploy_week = BkAppEvent.objects.filter(created_at__gte=since).count()

        context.update({
            'username': user.username,
            'is_admin': is_admin,
            'app_stats': app_stats,
            'host_stats': host_stats,
            'deploy_week': deploy_week,
            'recent_apps': apps.order_by('-created_date')[:5],
            'recent_events': recent_events,
        })
        return context


class UpdateUserAppView(View):
    """更新用户的应用列表位置
    """
    http_method_names = ['post']

    def post(self, request):
        username = request.user.username
        apps = request.POST.get('apps')
        if apps:
            UserSettings.objects.filter(username=username).update(apps=apps)
        return OKJsonResponse("排序成功")
