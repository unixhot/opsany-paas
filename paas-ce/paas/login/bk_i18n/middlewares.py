# -*- coding: utf-8 -*-
"""
Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
http://opensource.org/licenses/MIT
Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
""" # noqa


import pytz
from django.utils import timezone
from django.conf import settings
from django.utils import translation
from django.utils.translation import trans_real as trans
from django.utils.deprecation import MiddlewareMixin

from bkaccount.constants import LOGIN_API_URL_SUFFIX_LIST
from bk_i18n.constants import (COOKIE_KEY_TO_DJANGO_LANG, LANGUAGE_COOKIE_KEY,
                               LANGUAGE_HEADER_KEY)


class TimezoneMiddleware(MiddlewareMixin):
    def process_request(self, request):
        tzname = request.session.get(settings.TIMEZONE_SESSION_KEY)
        if tzname:
            try:
                timezone.activate(pytz.timezone(tzname))
            except pytz.exceptions.UnknownTimeZoneError:
                timezone.deactivate()
        else:
            timezone.deactivate()


class LanguageMiddleware(MiddlewareMixin):
    """语言优先级：cookie `opsany_language` > session > 默认中文。

    语言由用户在 login / workbench 主动选择并写入 cookie，其它平台只读。
    这里**绝不能回落到 Accept-Language**：前端从来不写 Django 的
    `LANGUAGE_COOKIE_NAME`（blueking_language），若照搬 Django 原生
    LocaleMiddleware 的顺序（cookie → Accept-Language），英文浏览器的
    存量用户升级后会突然看到英文界面。

    session 只在 cookie 不存在时兜底（兼容升级前就登录、且从没切过语言的登录态）。
    """

    def process_request(self, request):
        language = COOKIE_KEY_TO_DJANGO_LANG.get(
            request.COOKIES.get(LANGUAGE_COOKIE_KEY))
        if not language:
            language = request.session.get(settings.LANGUAGE_SESSION_KEY)
        if language:
            try:
                language = trans.get_supported_language_variant(language)
            except Exception:
                language = None
        translation.activate(language or settings.LANGUAGE_CODE)
        request.LANGUAGE_CODE = translation.get_language()


class ApiLanguageMiddleware(MiddlewareMixin):
    def process_request(self, request):
        # check api url
        full_path = request.get_full_path()
        is_api_url = False
        for i in LOGIN_API_URL_SUFFIX_LIST:
            if (full_path.startswith(settings.SITE_URL + 'api/v2/' + i + '/')
                    or full_path.startswith(settings.SITE_URL + "accounts/" + i + '/')):
                is_api_url = True
                break
        # only api url do
        if is_api_url:
            # 没传头就沿用 LanguageMiddleware 已激活的语言（原来是强制 en，
            # 会把会话里的中文覆盖成英文，SaaS 后端不传头时就是错的）
            raw = request.headers.get(LANGUAGE_HEADER_KEY)
            if not raw:
                return
            try:
                language = trans.get_supported_language_variant(raw)
            except Exception:
                return
            translation.activate(language)
            request.LANGUAGE_CODE = translation.get_language()
