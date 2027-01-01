# -*- coding: utf-8 -*-
"""
Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
http://opensource.org/licenses/MIT
Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
""" # noqa



import hashlib

from django.conf import settings
from django.contrib.auth import get_user_model
from django.contrib.auth.backends import ModelBackend
from django.core.cache import cache

from common.constants import RoleCodeEnum
from common.log import logger
from components.login import get_user_info


class BkBackend(ModelBackend):
    """自定义认证方法
    """

    def authenticate(self, request):
        try:
            # is_bk_token_valid 直接返回用户对象，不必再用 username 查一次库
            # （原来每个请求多一次 bkuser 查询，远端库一次约 0.28s）
            is_login, user = is_bk_token_valid(request)
        except Exception:
            logger.exception("is_bk_token_valid raise exception")
            return None

        if not is_login:
            return None

        return user


def _token_cache_key(bk_token):
    # token 可能很长，用 md5 做 key；加前缀避免和别的缓存撞
    return 'paas:bk_token:%s' % hashlib.md5(bk_token.encode('utf-8')).hexdigest()


def is_bk_token_valid(request):
    """验证用户登录态.

    每个请求都要校验一次，校验要走 login 服务。原来是两次 HTTP：
      is_login  拿 username
      get_user  拿 chname / phone / email / role
    但 get_user 内部同样是 validate_bk_token（token 不合法会直接返回失败），
    并且返回体里就带 username —— 所以 is_login 是多余的，
    去掉它之后冷启动的跨服务调用从 2 次降到 1 次（实测 2.5s → 1.3s）。

    另外把「token -> username」缓存一小段时间（默认 60s）：
    - 命中时只查一次本地用户表，不再跨服务
    - 代价是用户信息（中文名/手机/邮箱/角色）最多延迟 60s 才更新，
      以及 token 失效后最多还有 60s 能用
    - 想关掉把 settings.BK_TOKEN_CACHE_TTL 设成 0

    返回值：(是否通过, 用户对象 or None)。第二个值直接给 authenticate() 用，
    省掉「拿到 username 再查一次库」这一步。
    """
    bk_token = request.COOKIES.get(settings.BK_COOKIE_NAME, None)

    if not bk_token:
        return False, None

    ttl = getattr(settings, 'BK_TOKEN_CACHE_TTL', 60)
    cache_key = _token_cache_key(bk_token)
    if ttl:
        cached_username = cache.get(cache_key)
        if cached_username:
            UserModel = get_user_model()
            try:
                return True, UserModel._default_manager.get_by_natural_key(cached_username)
            except UserModel.DoesNotExist:
                # 缓存里的用户被删了，走完整流程重新校验
                pass

    # 一次调用同时拿到「token 是否有效」和用户信息。
    # 注意：这里不能用 verify_bk_login（is_login）—— 它只回 username，
    # 之后还得再调一次 get_user 补信息，白白多一次跨服务请求。
    ok, data = get_user_info(bk_token)
    if not ok or not data.get('username'):
        # bk_token 无效
        return False, None

    # 检查用户是否存在用户表中
    username = data.get('username', '')
    UserModel = get_user_model()
    try:
        user = UserModel._default_manager.get_by_natural_key(username)
    except UserModel.DoesNotExist:
        user = UserModel.objects.create_user(username)

    # update user info（data 已经在上面拿到了，不用再请求一次）
    try:
        user.chname = data.get('chname', '')
        user.company = data.get('company', '')
        user.phone = data.get('phone', '')
        user.email = data.get('email', '')
        role = data.get('role', '')
        # 用户权限更新
        is_superuser = str(role) == str(RoleCodeEnum.SUPERUSER.value)
        user.is_superuser = is_superuser
        user.is_staff = is_superuser
        user.role = role
        user.save()
    except Exception as e:
        logger.exception("获取记录用户信息失败：%s", e)

    if ttl:
        cache.set(cache_key, user.username, ttl)

    return True, user
