# -*- coding: utf-8 -*-
"""
Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
http://opensource.org/licenses/MIT
Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.

context_processor for common(setting)
** 除setting外的其他context_processor内容，均采用组件的方式(string)
""" # noqa



import datetime

from django.conf import settings
from django.utils import translation
from django.utils.translation import gettext as _gt
from django.utils.translation import ngettext as _ngt


# ---------------------------------------------------------------- i18n
# Mako 没有 {% trans %} 标签，模板里统一用 ${_('保存成功')} 的形式。
# 这里把 gettext 注入到每个 Mako 上下文中，模板不需要逐个 import。
LANG_DISPLAY_NAMES = {
    'zh-hans': '简体中文',
    'zh-hant': '繁體中文',
    'en': 'English',
}


def i18n(request):
    """把 gettext 系列函数注入模板上下文。

    除了 `_` 之外还提供 `current_language` / `language_dir`，
    方便模板里按语言做差异化排版（英文文案通常更长）。
    """
    lang = translation.get_language() or settings.LANGUAGE_CODE
    return {
        '_': _gt,
        'gettext': _gt,
        'ngettext': _ngt,
        'current_language': lang,
        'current_language_name': LANG_DISPLAY_NAMES.get(lang, lang),
    }


def page_head(request):
    """右侧页面头部的标题 / 上级导航 / 简介（按 URL 匹配，见 common/page_header.py）

    base_center.html 和 base_app.html 用它渲染面包屑导航，页面模板不用各自维护标题。
    """
    from common.page_header import get_page_head

    return {'page_head': get_page_head(request.path)}


def site_settings(request):
    return {
        'LOGIN_URL': settings.LOGIN_URL,
        'LOGOUT_URL': settings.LOGOUT_URL,
        'STATIC_URL': settings.STATIC_URL,
        'SITE_URL': settings.SITE_URL,
        'STATIC_VERSION': settings.STATIC_VERSION,

        # 右上角「工作台」入口的地址。SaaS 的正式访问地址形如
        # {HTTP_SCHEMA}://{PAAS_DOMAIN}/o/{app_code}/，统一由 APP_PROD_URL 拼，
        # 不要在模板里写死域名（https 部署时会被写成 http）
        'WORKBENCH_URL': settings.APP_PROD_URL.format(app_code='workbench'),

        'APP_PATH': request.get_full_path(),
        'NOW': datetime.datetime.now(),

        # 本地 js 后缀名
        'JS_SUFFIX': settings.JS_SUFFIX,
        # 本地 css 后缀名
        'CSS_SUFFIX': settings.CSS_SUFFIX
    }
