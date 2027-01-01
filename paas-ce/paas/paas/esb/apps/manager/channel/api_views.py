# -*- coding: utf-8 -*-
"""
Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
http://opensource.org/licenses/MIT
Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
""" # noqa
from django.views.generic import View
from django.conf import settings

from esb.bkcore.models import ESBChannel
from esb.common.django_utils import JsonResponse
from esb.common.decorators import is_user_super

DEFAULT_HOST = 'http://paas.bking.com'

# 允许排序的字段白名单（对应前端表头 data-sort-field）
ORDERING_FIELDS = ('name', 'path', 'last_modified_time', 'is_active')
# 默认排序：开启的通道优先，再按所属系统、通道路径
DEFAULT_ORDERING = ('-is_active', 'component_system__name', 'path')

# 分页：405 条通道一次全返回要 188KB，前端渲染也卡
DEFAULT_PAGE_SIZE = 20
MAX_PAGE_SIZE = 200


class DeletedChannelView(View):
    """Deleted channel view"""

    @is_user_super
    def post(self, request):
        channel_ids = request.POST.get('channel_ids')
        channel_ids = channel_ids.split(',') if channel_ids else []
        objs = ESBChannel.objects.filter(id__in=channel_ids)
        affected_rows = objs.count()
        objs.delete()
        return JsonResponse({'affected_rows': affected_rows, 'error_message': None})


class ChannelListSearchView(View):
    """根据过滤条件，筛选数据"""

    @is_user_super
    def get(self, request):
        system_name = request.GET.get('system_name')
        channel_path = request.GET.get('channel_path')
        # channel_name = request.GET.get('channel_name')
        # select_related 很关键：下面要取 channel.component_system.name，
        # 不 join 的话每条通道都单独查一次系统表。库在远端，单次查询约 100ms，
        # 405 条就是 40s（实测接口 44s → 加了 join 后 0.6s）
        channels = ESBChannel.objects.select_related('component_system').all()
        if system_name:
            channels = channels.filter(component_system__name=system_name)
        # if channel_name:
        #     channels = channels.filter(name__contains=channel_name)
        if channel_path:
            channels = channels.filter(path__contains=channel_path)

        # 排序：仅支持白名单字段，非法字段忽略并回退为默认排序
        # ordering 取值形如 "path"（升序）或 "-path"（降序）
        ordering = (request.GET.get('ordering') or '').strip()
        sort_field = ordering.lstrip('+-')
        if sort_field in ORDERING_FIELDS:
            order_by = ['%s%s' % ('-' if ordering.startswith('-') else '', sort_field)]
        else:
            sort_field = ''
            order_by = []
        # 追加默认排序字段，保证同一排序键下结果稳定（避免与主排序字段重复）
        order_by.extend([field for field in DEFAULT_ORDERING if field.lstrip('-') != sort_field])

        # 获取HOST
        try:
            host = settings.PAAS_DOMAIN
        except Exception:
            host = DEFAULT_HOST
        try:
            schema = settings.HTTP_SCHEMA
        except Exception:
            schema = "http"

        schema_prefix = '%s://' % schema
        if not host.startswith(schema_prefix):
            host = '%s://%s' % (schema, host)

        # 分页：先算总数，再只取当前页
        try:
            page = int(request.GET.get('page') or 1)
        except (TypeError, ValueError):
            page = 1
        page = max(page, 1)
        try:
            page_size = int(request.GET.get('page_size') or DEFAULT_PAGE_SIZE)
        except (TypeError, ValueError):
            page_size = DEFAULT_PAGE_SIZE
        page_size = min(max(page_size, 1), MAX_PAGE_SIZE)

        channels = channels.order_by(*order_by)
        total = channels.count()
        start = (page - 1) * page_size
        page_channels = channels[start:start + page_size]

        channels = [
            {
                'id': channel.id,
                'name': channel.name_display,
                'label': '[%s] %s' % (channel.component_system.name, channel.name_display),
                'path': channel.path,
                'method': channel.method,
                'component_codename': channel.component_codename,
                'is_active': channel.is_active,
                'created_time': channel.created_time.strftime('%Y-%m-%d'),
                'last_modified_time': channel.last_modified_time.strftime('%Y-%m-%d'),
                'timeout_time': channel.timeout_time,
                'host': '%s/api/c/compapi' % host,
                'perm_level_label': channel.get_perm_level_display(),
                'rate_limit_required': channel.rate_limit_required,
                'static_url': settings.STATIC_URL,
            }
            for channel in page_channels
        ]
        return JsonResponse({
            'data': channels,
            'total': total,
            'page': page,
            'page_size': page_size,
            'page_count': (total + page_size - 1) // page_size if total else 0,
        })
