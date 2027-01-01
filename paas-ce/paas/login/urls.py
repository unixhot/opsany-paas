# -*- coding: utf-8 -*-
"""
Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
http://opensource.org/licenses/MIT
Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.

paas URL Configuration

The `urlpatterns` list routes URLs to views. For more information please see:
    https://docs.djangoproject.com/en/1.8/topics/http/urls/
Examples:
Function views
    1. Add an import:  from my_app import views
    2. Add a URL to urlpatterns:  url(r'^$', views.home, name='home')
Class-based views
    1. Add an import:  from other_app.views import Home
    2. Add a URL to urlpatterns:  url(r'^$', Home.as_view(), name='home')
Including another URLconf
    1. Add an import:  from blog import urls as blog_urls
    2. Add a URL to urlpatterns:  url(r'^blog/', include(blog_urls))
""" # noqa



from bkaccount import views, views_api_v2
from login import login_views

from django.urls import include, path, re_path
from django.http import HttpResponse
from django.views.i18n import JavaScriptCatalog
from django.views import i18n as django_i18n_views
from rest_framework_simplejwt.views import (
            TokenObtainPairView,
                TokenRefreshView,
                )


base_urlpatterns = [
    # 登录页面
    # path('', views.LoginView.as_view()),
    path('', login_views.LoginIndexView.as_view()),
    path('auth/<str:auth_name>/<str:domain_name>/', login_views.LoginIndexView.as_view()),
    path('logout/', views.LogoutView.as_view()),
    path('logout/<str:mobile>/', views.LogoutView.as_view()),
    # 用户管理
    path('accounts/', include("bkaccount.urls")),

    # 登陆模块 API，V2
    path('api/v2/is_login/', views_api_v2.CheckLoginView.as_view()),
    path('api/v2/get_user/', views_api_v2.UserView.as_view()),
    path('api/v2/get_batch_users/', views_api_v2.BatchUsersView.as_view()),
    re_path(r'^api/login-register/', views_api_v2.LoginRegisterView.as_view()),
    re_path(r'^api/login/', views_api_v2.LoginApiView.as_view()),
    path('api/v2/get_all_users/', views_api_v2.AllUsersView.as_view()),
    
    # login v3 api
    path('api/v3/login/', login_views.LoginV3View.as_view()),
    path('api/v3/captcha/', login_views.CaptchaView.as_view()),
    path('api/v3/check-password/', login_views.CheckPasswordView.as_view()),
    path('api/v3/auth-config/', login_views.AuthConfigView.as_view()),
    path('api/v3/user-login-unlock/', login_views.UserLoginUnlockView.as_view()),
    path('api/v3/api-token/', login_views.APITokenView.as_view()),
    # auth_name: qw oauth sso idaas iam ad_by_oauth ...
    # domain: 登录域
    path('api/v3/<str:auth_name>/login/<str:domain>/', login_views.UserExternalLoginView.as_view()),
]

urlpatterns = [
    path('', include(base_urlpatterns)),
    # 支持本地开发
    path('login/', include(base_urlpatterns)),
    # 检查统一登录是否正常运行
    path('healthz/', include("healthz.urls")),
    # 反搜索
    re_path(r'^robots\.txt$', lambda r: HttpResponse('User-agent: *\nDisallow: /', content_type='text/plain')),

    # 无登录态下切换语言
    path('i18n/setlang/', django_i18n_views.set_language, name='set_language'),
    # 处理JS翻译
    #re_path(r'^jsi18n/(?P<packages>\S+?)/$', JavaScriptCatalog.as_view(), name='javascript-catalog'),
    path('jsi18n/i18n/', JavaScriptCatalog.as_view(), name='javascript-catalog'),
    
    # 增加JWT验证
    path('api/token/', TokenObtainPairView.as_view(), name='token_obtain_pair'),
    path('api/token/refresh/', TokenRefreshView.as_view(), name='token_refresh'),
]

from django.contrib.staticfiles.urls import staticfiles_urlpatterns  # noqa
urlpatterns += staticfiles_urlpatterns()


# ---------------------------------------------------------------------------
# 本地开发：/uploads/ 在生产由 nginx 直接读数据卷，本地没有这个目录，
# 页面上的 logo / 上传图会 404（表现为「登录页只有文字、没有 logo」）。
# 这里在 DEBUG 下用 <BASE_DIR>/.local_uploads 兜底（BASE_DIR 是 paas-ce/paas），目录不存在就当 404；
# 生产（DEBUG=False）不会加载这段，nginx 行为完全不变。
# 需要真实图片时：scp demo 上的 /data/opsany/uploads/... 进来即可。
# ---------------------------------------------------------------------------
import os  # noqa: E402

from django.conf import settings  # noqa: E402
from django.views.static import serve as _static_serve  # noqa: E402

if settings.DEBUG:
    from bkaccount.decorators import login_exempt  # noqa: E402

    _local_uploads_root = os.environ.get("OPSANY_LOCAL_UPLOADS") or os.path.join(settings.BASE_DIR, ".local_uploads")
    urlpatterns += [
        # 🔴 必须 login_exempt：登录中间件会把未登录的 /uploads/ 302 到登录页，
        #    图片在登录页上就成了「永远 404」，而登录页本身恰恰是没登录态的场景
        re_path(r"^uploads/(?P<path>.*)$", login_exempt(_static_serve), {"document_root": _local_uploads_root}),
    ]
