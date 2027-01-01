# -*- coding: utf-8 -*-
"""
Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
http://opensource.org/licenses/MIT
Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
""" # noqa



from django.conf import settings
from django.contrib.auth import logout
from django.http import HttpResponseForbidden, HttpResponseRedirect
from django.utils.decorators import method_decorator
from django.utils.translation import gettext as _
from django.views.decorators.csrf import csrf_exempt
from django.views.generic import View

from account.decorators import login_exempt
from account.forms import PasswordChangeForm
from account.utils import _redirect_login
from common.exceptions import BadRequestException
from common.middlewares.i18n import COOKIE_KEY_TO_DJANGO_LANG, LANGUAGE_COOKIE_KEY
from common.mymako import render_mako_tostring_context
from common.responses import FailJsonResponse, OKJsonResponse
from common.utils import first_error_message
from common.views.mako import MakoTemplateView
from components.login import change_password, modify_user_info

# 界面语言下拉框的选项。
# value 是 cookie 的值（不是 locale code），与 login 前端
# login/frontend/src/hooks/useI18nCookie.js 里的 COOKIE_LANG_LIST 完全一致；
# 显示名用各自的母语，不参与翻译（这是通行做法：英文界面里也应该看到「简体中文」）。
LANGUAGE_OPTIONS = (
    ('chinese_simplified', '简体中文'),
    ('chinese_traditional', '繁體中文'),
    ('english', 'English'),
)

DJANGO_LANG_TO_COOKIE_KEY = {v: k for k, v in COOKIE_KEY_TO_DJANGO_LANG.items()}

# 语言偏好的 cookie 有效期。login 那边写的是 7 天，过期后界面会悄悄跳回中文，
# 这里给 1 年。没设置过的用户不受影响 —— 仍然跟随登录时选择的语言。
LANGUAGE_COOKIE_MAX_AGE = 60 * 60 * 24 * 365


def _wants_json(request):
    """AJAX / API 调用返回 JSON，普通表单提交走跳转"""
    if request.headers.get('X-Requested-With') == 'XMLHttpRequest':
        return True
    return 'application/json' in request.headers.get('Accept', '')


class ProfileView(MakoTemplateView):
    """个人信息页面
    """
    template_name = "account/profile.html"

    def get_context_data(self, **kwargs):
        context = super(ProfileView, self).get_context_data(**kwargs)
        request = self.request

        user = request.user
        # 当前语言：中间件已经按 cookie > session > 默认的优先级解析过，
        # 直接用它反查 cookie 的 key，作为下拉框的默认选项 ——
        # 也就是「登录时选择的语言」或者上一次在这里设置过的语言。
        language = getattr(request, 'LANGUAGE_CODE', '') or settings.LANGUAGE_CODE
        context.update({
            'username': user.username,
            'chname': user.chname or '--',
            'phone': user.phone or '--',
            'email': user.email or '--',
            'is_superuser': user.is_superuser,
            # 注意变量名不能叫 current_language：common/context_processors.i18n()
            # 已经用它注入了 locale code（zh-hans/en），同名会被覆盖
            'current_language_key': DJANGO_LANG_TO_COOKIE_KEY.get(language, 'chinese_simplified'),
            'language_options': LANGUAGE_OPTIONS,
        })
        return context


class LanguageSettingView(View):
    """保存界面语言偏好

    语言写在 cookie `opsany_language` 上，和 login 登录页写的是同一个 key、同一个 path，
    所以「登录时选择的语言」天然就是这里的默认值，两边也不会打架。

    不落库：语言属于「这台浏览器」的偏好。换浏览器 / 清 cookie 之后回到登录页的选择，
    也就是默认行为；这样也不会给存量装机增加任何数据迁移。

    paas 的 OpsAnyLanguageMiddleware 读这个 cookie，ESB 内嵌页也在同一域名下，
    因此改完之后整个开发中心（含 API网关）一起生效。
    """

    def post(self, request):
        lang_key = (request.POST.get('language') or '').strip()
        django_lang = COOKIE_KEY_TO_DJANGO_LANG.get(lang_key)
        profile_url = '{}accounts/profile/'.format(settings.SITE_URL)

        if not django_lang:
            if _wants_json(request):
                return FailJsonResponse(_("不支持的界面语言"))
            return HttpResponseRedirect(profile_url)

        # session 也写一份：中间件在 cookie 缺失时会回落到 session，
        # 这样同一次登录态里切换语言不会因为 cookie 被清而失效。
        try:
            request.session[getattr(settings, 'LANGUAGE_SESSION_KEY', '_language')] = django_lang
        except Exception:
            pass

        if _wants_json(request):
            resp = OKJsonResponse("success", data={'language': lang_key})
        else:
            resp = HttpResponseRedirect(profile_url)

        resp.set_cookie(
            LANGUAGE_COOKIE_KEY,
            lang_key,
            max_age=LANGUAGE_COOKIE_MAX_AGE,
            path='/',
            samesite='Lax',
        )
        return resp


class ModifyUserInfoView(MakoTemplateView):
    """修改用户基本信息
    """
    template_name = "account/profile_modify.html"

    def post(self, request):
        bk_token = request.COOKIES.get(settings.BK_COOKIE_NAME, None)
        data = {
            'chname': request.POST.get('chname').strip(),
            'phone': request.POST.get('phone').strip(),
            'email': request.POST.get('email').strip()
        }

        ok, message = modify_user_info(bk_token, data)
        if not ok:
            return FailJsonResponse(message or "个人信息修改失败")
        return OKJsonResponse("success")


class PasswordChangeView(View):
    """重置密码
    调用 login 系统 api 重置密码
    """
    @method_decorator(csrf_exempt)
    def dispatch(self, *args, **kwargs):
        return super(PasswordChangeView, self).dispatch(*args, **kwargs)

    @method_decorator(csrf_exempt)
    def post(self, request):
        form = PasswordChangeForm(request.POST)
        if not form.is_valid():
            message = first_error_message(form)
            raise BadRequestException(message)

        new_password1 = form.cleaned_data.get("new_password1")
        bk_token = request.COOKIES.get(settings.BK_COOKIE_NAME, None)
        data = {'new_password': new_password1}

        ok, message = change_password(bk_token, data)
        if not ok:
            return FailJsonResponse(message or "密码重置失败")
        return OKJsonResponse("success")


class LogoutView(View):
    """登出并重定向到登录页面.
    """
    @method_decorator(login_exempt)
    def dispatch(self, *args, **kwargs):
        return super(LogoutView, self).dispatch(*args, **kwargs)

    def get(self, request):
        logout(request)
        return _redirect_login(request, False)


def csrf_failure(request, reason=""):
    return HttpResponseForbidden(render_mako_tostring_context(request, 'csrf_failure.html'), content_type='text/html')
