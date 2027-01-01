# -*- coding: utf-8 -*-
"""
Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
http://opensource.org/licenses/MIT
Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
""" # noqa



import json
from collections import defaultdict

from django.db import models

from engine.constants import ServerCategoryEnum, ExternalServerCategoryEnum


class BkServerManager(models.Manager):
    def check_test_app_deployable(self):
        # 判定口径是「这台机器能不能承载测试环境」，不是它登记时选的类别：
        # 一台机器可以同时勾选测试与生产。
        return self.filter(is_test_host=True, is_active=True).exists()

    def check_prod_app_deployable(self):
        return self.filter(is_prod_host=True, is_active=True).exists()

    def check_saas_app_deployable(self):
        return self.filter(is_prod_host=True, is_active=True).exists()

    def update_or_create_server(self, server_id, server_ip, server_port,
                                app_port, category, is_test_host=None,
                                is_prod_host=None):
        if is_test_host is None and is_prod_host is None:
            is_test_host = category != ServerCategoryEnum.PROD.value
            is_prod_host = category != ServerCategoryEnum.TEST.value
        if server_id:
            self.filter(id=server_id).update(ip_address=server_ip,
                                             ip_port=server_port,
                                             app_port=app_port,
                                             category=category,
                                             is_test_host=is_test_host,
                                             is_prod_host=is_prod_host)
            return {}
        server = self.create(
            ip_address=server_ip,
            ip_port=server_port,
            app_port=app_port,
            category=category,
            is_test_host=is_test_host,
            is_prod_host=is_prod_host,
            is_active=False)

        return {
            'server_id': server.id,
            's_id': str(server.s_id),
            'token': str(server.token)
        }

    def is_server_exists(self, server_id, server_ip, server_port, host_type=None,
                         roles=None):
        """判重口径为「IP + 端口 + 主机类型 + 角色重叠」。

        一台机器只应有一条记录，能承载哪些环境用角色勾选表达，
        所以判重不再看 category，而是看「角色是否重叠」：

        - 同 IP 同端口，一个只能测试、一个只能生产 → 不冲突（历史数据就是这样）；
        - 两个都想承载测试 → 冲突，应该去编辑已有的那条。

        roles 不传时退化为「IP + 端口 + 主机类型」判重（老行为）。
        """
        if server_id:
            query = self.exclude(id=server_id)
        else:
            query = self.all()
        query = query.filter(ip_address=server_ip, ip_port=server_port)
        if host_type:
            query = query.filter(host_type=host_type)
        if not roles:
            return query.exists()
        roles = set(roles)
        for server in query:
            if server.roles() & roles:
                return True
        return False

    def role_conflict(self, server):
        """激活前检查：返回 (角色, 已占用的主机)，没有冲突则 (None, None)。

        语义从「同一类别只能激活一台」改成「同一角色只能激活一台」。
        """
        for role, flag in (("test", "is_test_host"), ("prod", "is_prod_host")):
            if not getattr(server, flag):
                continue
            other = self.exclude(id=server.id).filter(**{flag: True}, is_active=True).first()
            if other:
                return role, other
        return None, None

    def get_active_server_ips(self):
        """获取已激活机器的ip列表
        """
        active_servers = self.filter(is_active=True)
        active_server_ips = active_servers.values_list('ip_address', flat=True)
        return list(set(active_server_ips))

    def category_has_active_server(self, category, server_id):
        active_servers = self.exclude(id=server_id).filter(category=category, is_active=True)
        if active_servers.exists():
            return active_servers[0]
        return None


class ExternalServerManager(models.Manager):
    def is_server_exists(self,  server_id, server_ip, server_port):
        if server_id:
            query = self.exclude(id=server_id)
        else:
            query = self.all()
        # IP、端口不能重复
        for _s in query:
            if _s.ip_address == server_ip and _s.ip_port == server_port:
                return True
        return False

    def update_or_create_server(self, server_id, server_ip, server_port,
                                username, password, category):
        # 服务器基本信息以json串的形式存储
        server_info = {
            'ip_address': server_ip,
            'ip_port': server_port,
            'username': username,
            'password': password,
        }
        server_info = json.dumps(server_info)
        # 编辑信息
        if server_id:
            self.filter(id=server_id).update(server_info=server_info, category=category)
            return {}

        server = self.create(server_info=server_info, category=category, is_active=False)
        return {'server_id': server.id}

    def is_rabbitmq_active(self):
        """判断rabbitmq是否注册激活
        """
        return self.filter(category=ExternalServerCategoryEnum.MQ.value, is_active=True).exists()

    def is_redis_active(self):
        """判断 redis 是否注册激活"""
        return self.filter(category=ExternalServerCategoryEnum.REDIS.value, is_active=True).exists()

    def is_celery_broker_active(self):
        """是否已有可用的 celery broker（Redis 或 RabbitMQ）"""
        return self.is_rabbitmq_active() or self.is_redis_active()

    def category_has_active_server(self, category, server_id):
        active_servers = self.exclude(id=server_id).filter(category=category, is_active=True)
        if active_servers.exists():
            return active_servers[0]
        return None

    def get_external_services(self):
        """获取所有注册的服务

        currently, only MQ
        """
        services = defaultdict(list)
        third_server_list = self.filter(category=ExternalServerCategoryEnum.MQ.value, is_active=True).all()
        for server in third_server_list:
            services[server.category].append(server.id)
        return services
