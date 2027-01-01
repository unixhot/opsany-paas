# -*- coding: utf-8 -*-
"""
Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
http://opensource.org/licenses/MIT
Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
""" # noqa
from api import models
from common import http


def get_server_category(mode):
    return 'tapp' if mode == 'test' else 'app'


# 环境 -> 主机角色字段名。判定主机能否承载某环境，一律看角色字段，
# category 只保留给旧接口做默认值。
MODE_HOST_FLAG = {"test": "is_test_host", "prod": "is_prod_host"}


def mode_host_flag(mode):
    return MODE_HOST_FLAG.get(mode, "is_test_host")


def servers_for_mode(mode, active_only=True):
    """能承载该环境的主机查询集。"""
    qs = models.BkServer.objects.filter(**{mode_host_flag(mode): True})
    if active_only:
        qs = qs.filter(is_active=True)
    return qs


def has_active_server(category):
    """兼容旧调用：category 仍然是 tapp / app，转换成对应角色。"""
    mode = "test" if category == "tapp" else "prod"
    return has_active_server_for_mode(mode)


def has_active_server_for_mode(mode):
    return servers_for_mode(mode, active_only=True).exists()


def server_roles_from_payload(data, default_category="tapp"):
    """从请求体里取主机角色。

    - 新前端传 is_test_host / is_prod_host；
    - 老调用方只传 category，按类别推导（同升级前的语义）。
    """
    def _as_bool(value):
        return str(value).strip().lower() in ("1", "true", "yes", "on")

    if "is_test_host" in data or "is_prod_host" in data:
        return _as_bool(data.get("is_test_host")), _as_bool(data.get("is_prod_host"))

    category = (data.get("category") or default_category or "tapp").strip()
    if category == "app":
        return False, True
    return True, False


def conflicting_server(ip_address, host_type, roles, exclude_id=None):
    """同 IP + 同主机类型下、角色有重叠的另一条主机记录。

    一台机器只应有一条记录，角色用勾选表达。历史数据里可能存在
    「同 IP 两条记录（tapp / app）」，它们的角色不重叠，因此编辑时不会被误判；
    一旦有人想把其中一条改成双角色，就会命中这里并提示先合并。
    """
    qs = models.BkServer.objects.filter(ip_address=ip_address, host_type=host_type)
    if exclude_id:
        qs = qs.exclude(id=exclude_id)
    for server in qs:
        if server.roles() & set(roles):
            return server
    return None


def active_role_conflict(server):
    """激活前的唯一性检查：返回 (角色, 已占用的主机) 或 (None, None)。

    语义从「同一类别只能激活一台」改成「同一角色只能激活一台」：
    一台机器勾了两个角色时，两个角色都必须空闲才允许激活。
    """
    for role in sorted(server.roles()):
        other = (models.BkServer.objects
                 .filter(**{mode_host_flag(role): True}, is_active=True)
                 .exclude(id=server.id).first())
        if other:
            return role, other
    return None, None


def has_active_thirdserver(category):
    if models.ThirdServer.objects.filter(category=category, is_active=True):
        return True
    return False


def agent_header(sid, token):
    return {
        "Content-Type": "application/json",
        "X-ID": str(sid),
        "X-TOKEN": str(token)
    }


def check_agent_health(bk_server):
    resp = http.http_request(
        method="GET",
        url="http://%s:%s/v1/app/healthz" % (bk_server.ip_address, bk_server.ip_port),
        headers=agent_header(bk_server.s_id, bk_server.token)
    )
    if resp.get("error") != 0:
        raise Exception("%s agent return not zero" % bk_server.ip_address)
    return resp
