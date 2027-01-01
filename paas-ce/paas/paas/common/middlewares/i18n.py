# -*- coding: utf-8 -*-
"""
多语言：语言来源解析中间件。

为什么不用 Django 自带的 LocaleMiddleware
----------------------------------------
Django 原生顺序是 `LANGUAGE_COOKIE_NAME` → `Accept-Language`，而本平台的语言
cookie 是前端写的 **`opsany_language`**（值是 `english` / `chinese_traditional` /
`chinese_simplified`，不是 locale code）。原生中间件认不到这个 cookie，就会落到
`Accept-Language`——结果是**从没切过语言的英文浏览器用户，升级后界面突然变英文**。
对社区版上万个存量装机来说这是必然的大面积投诉，所以这里自己实现。

优先级
------
1. 请求头 `blueking-language`：server-to-server 调用（SaaS 后端 → ESB/paas），
   没有浏览器 cookie，只能靠头；值是标准 locale code。
2. cookie `opsany_language`：浏览器请求，用户在 login / workbench 选择的。
3. session `_language`：兼容升级前就登录、且从没切过语言的老登录态。
4. 最后固定回落 `settings.LANGUAGE_CODE`（zh-hans），**绝不看 Accept-Language**。
"""
from django.conf import settings
from django.utils import translation
from django.utils.deprecation import MiddlewareMixin
from django.utils.translation import trans_real as trans

# 前端语言 cookie 的 key（与 login/bk_i18n/constants.py 保持一致）
LANGUAGE_COOKIE_KEY = 'opsany_language'
LANGUAGE_HEADER_KEY = 'blueking-language'

# 前端 cookie 的值 → Django locale code
COOKIE_KEY_TO_DJANGO_LANG = {
    'chinese_simplified': 'zh-hans',
    'chinese_traditional': 'zh-hant',
    'english': 'en',
}


def _normalize(value):
    """把任意写法归一到受支持的 locale code，不支持则返回 None"""
    if not value:
        return None
    value = str(value).strip()
    if not value:
        return None
    # 允许直接传前端的 key（chinese_simplified 之类）
    value = COOKIE_KEY_TO_DJANGO_LANG.get(value, value)
    # zh-CN / zh_TW / en-US 这类也归一
    value = value.replace('_', '-')
    try:
        return trans.get_supported_language_variant(value)
    except Exception:
        lowered = value.lower()
        if lowered.startswith('zh-hant') or lowered in ('zh-tw', 'zh-hk', 'zh-mo'):
            return 'zh-hant'
        if lowered.startswith('zh'):
            return 'zh-hans'
        if lowered.startswith('en'):
            return 'en'
    return None


def resolve_language(request):
    """按优先级解析出本次请求应该使用的语言，解析不出返回 None"""
    # ① 请求头
    header = request.META.get('HTTP_' + LANGUAGE_HEADER_KEY.upper().replace('-', '_'), '')
    lang = _normalize(header)
    if lang:
        return lang

    # ② 前端 cookie
    lang = COOKIE_KEY_TO_DJANGO_LANG.get(request.COOKIES.get(LANGUAGE_COOKIE_KEY))
    if lang:
        return lang

    # ③ session 兜底
    try:
        lang = _normalize(request.session.get(getattr(settings, 'LANGUAGE_SESSION_KEY', '_language')))
    except Exception:
        lang = None
    return lang


class OpsAnyLanguageMiddleware(MiddlewareMixin):
    """激活本次请求的语言。任何异常都不能影响请求本身。"""

    def process_request(self, request):
        try:
            language = resolve_language(request) or settings.LANGUAGE_CODE
        except Exception:
            # 语言解析失败绝不能 500，直接回落默认语言
            language = settings.LANGUAGE_CODE
        translation.activate(language)
        request.LANGUAGE_CODE = translation.get_language()
