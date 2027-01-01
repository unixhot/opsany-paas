# -*- coding: utf-8 -*-
"""
Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
http://opensource.org/licenses/MIT
Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
""" # noqa


from bkaccount.constants import LanguageEnum


DJANGO_LANG_TO_BK_LANG = {
    'zh-hans': LanguageEnum.ZH_CN,
    'zh-hant': LanguageEnum.ZH_TW,
    'en': LanguageEnum.EN
}

BK_LANG_TO_DJANGO_LANG = {v: k for k, v in DJANGO_LANG_TO_BK_LANG.items()}

# ============================================================
# 前端语言 cookie
#
# 权威来源是前端写的 cookie `opsany_language`，它的值不是 locale code，
# 而是下面三个 key（login 的 useI18nCookie.js 与 workbench 写入，
# 其它平台只读不写）。
#
# 注意：不要用 Django 原生的 LocaleMiddleware —— 它的判定顺序是
# cookie → Accept-Language，而前端从来不写 `blueking_language`，
# 结果会回落到浏览器语言，导致英文浏览器的老用户升级后界面突然变英文。
# ============================================================
LANGUAGE_COOKIE_KEY = 'opsany_language'

COOKIE_KEY_TO_DJANGO_LANG = {
    'chinese_simplified': 'zh-hans',
    'chinese_traditional': 'zh-hant',
    'english': 'en',
}

# API 场景（server-to-server，没有浏览器 cookie）用请求头传语言
LANGUAGE_HEADER_KEY = 'blueking-language'
