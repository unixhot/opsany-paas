# -*- coding: utf-8 -*-
"""
Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
http://opensource.org/licenses/MIT
Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
""" # noqa
import json
import socket
from abc import ABCMeta, abstractmethod
from urllib.parse import quote, urlparse

from requests.status_codes import codes

from api import models
from common import http


def update_or_create_service_server(category, **kwargs):
    """注册/更新第三方服务。

    `ip_port` 是该服务的「配置/管理端口」：RabbitMQ 用 15672（管理 API），
    Redis 就是 6379 本身。老调用方不传 server_port，按类型取默认值。
    """
    default_port = "15672" if category == models.THIRD_SERVER_CATEGORY_MQ else "6379"
    server_info = {
        "ip_address": kwargs.get("server_ip"),
        "ip_port": str(kwargs.get("server_port") or default_port),
        "username": kwargs.get("username"),
        "password": kwargs.get("password")
    }

    defaults = {
        'server_info': json.dumps(server_info),
        'is_active': False
    }
    return models.ThirdServer.objects.update_or_create(category=category, defaults=defaults)


def update_or_create_rabbitmq_server(**kwargs):
    """保留旧签名，给还在用老注册接口的 PaaSAgent 调用。"""
    return update_or_create_service_server(models.THIRD_SERVER_CATEGORY_MQ, **kwargs)


def ServiceManagerFactory(service_name):
    if service_name == "rabbitmq":
        return RabbitmqManager()
    if service_name == "redis":
        return RedisManager()
    raise NotImplementedError("%s not supported" % service_name)


class ThirdServiceManager(object, metaclass=ABCMeta):
    @abstractmethod
    def apply(self, bk_app, mode, triggers):
        pass

    @abstractmethod
    def health_check(self, server_id):
        pass


class RabbitmqManager(ThirdServiceManager):

    def apply(self, bk_app, mode, triggers):
        self.bk_app, self.mode, self.triggers = bk_app, mode, triggers

        server_data = models.ThirdServer.objects.get(category=models.THIRD_SERVER_CATEGORY_MQ,
                                                     is_active=True).server_data

        app_code = self.bk_app.app_code
        mq_pwd = str(self.bk_app.token)[:8]
        admin_account = {
            "name": server_data.get("username"),
            "password": server_data.get("password")
        }
        user_account = {
            "name": self.bk_app.app_code,
            "password": mq_pwd
        }
        server_url = "http://%s:%s" % (server_data.get("ip_address"), server_data.get("ip_port"))
        vhost = 'test_%s' % app_code if self.mode == 'test' else 'prod_%s' % app_code
        self._apply_mq_res(server_url, admin_account, user_account, vhost)
        broker_url = "amqp://%s:%s@%s:5672/%s" % (app_code, mq_pwd,
                                                  server_data.get('ip_address'), vhost)
        return {
            # BK_BROKER_URL 是老 SaaS 的约定名，CELERY_BROKER_URL 是 celery 原生名。
            # 两个都给，应用按自己的写法取，容器模式下也是同一份地址。
            "BK_BROKER_URL": broker_url,
            "CELERY_BROKER_URL": broker_url,
            "IS_USE_CELERY": "true",
            "IS_USE_CELERY_BEAT": "true" if self.triggers.get("is_use_celery_beat") else "false"
        }

    def _apply_mq_res(self, server_url, admin_account, user_account, vhost):
        app_code = self.bk_app.app_code
        headers = {'content-type': 'application/json'}
        auth = (admin_account['name'], admin_account['password'])

        try:
            # 创建vhost
            http.http_request(
                method="PUT",
                url='%s/api/vhosts/%s' % (server_url, vhost),
                desired_code=codes.no_content,
                headers=headers,
                auth=auth
            )
        except Exception as e:
            raise Exception("create vhost failed: %s" % e)

        try:
            # 创建账户
            http.http_request(
                method="PUT",
                url="%s/api/users/%s" % (server_url, app_code),
                desired_code=codes.no_content,
                headers=headers,
                auth=auth,
                json={"password": user_account['password'], "tags": "management"}
            )
        except Exception as e:
            raise Exception("create account failed: %s" % e)

        try:
            http.http_request(
                method="PUT",
                url="%s/api/permissions/%s/%s" % (server_url, vhost, app_code),
                desired_code=codes.no_content,
                headers=headers,
                auth=auth,
                json={"configure": ".*", "write": ".*", "read": ".*"}
            )
        except Exception as e:
            raise Exception("vhost authorization failed: %s" % e)

    def health_check(self, server_id):
        try:
            server_data = models.ThirdServer.objects.get(id=server_id,
                                                         category=models.THIRD_SERVER_CATEGORY_MQ).server_data
        except models.ThirdServer.DoesNotExist:
            raise Exception("no rabbitmq server is active")

        try:
            http.http_request(
                method="GET",
                url="http://%s:%s/api/overview" % (server_data.get('ip_address'), server_data.get('ip_port')),
                auth=(server_data.get("username"), server_data.get("password"))
            )
        except Exception as e:
            raise Exception("administrator account information error or rabbitmq service exception: %s" % e)


class RedisManager(ThirdServiceManager):
    """Redis 作为 celery 的 broker / result backend。

    与 RabbitMQ 的差异：Redis 没有 vhost 概念，隔离靠 **db 号**。

    db 划分约定：**30 是分界线** —— OpsAny 内置应用（SaaS 的 CACHES 等）
    只用 30 以内的 db，自研应用的 celery broker 从 30 开始分配，两边不冲突。
    默认区间 30-63，再按目标 Redis 实际的 databases 数量收窄。

    只做「分配 db + 拼连接串」，不创建资源——Redis 没有账号体系，
    选中一个已激活的实例就等于可用。密码/用户名按 Redis 6 ACL 规则拼进 URL。
    """

    # 30 以内留给 OpsAny 内置应用，自研应用从 30 起
    DB_MIN = 30
    # 只是兜底上限，真正的上限按 Redis 的 databases 数量动态收窄
    DB_MAX = 63

    def apply(self, bk_app, mode, triggers):
        self.bk_app, self.mode, self.triggers = bk_app, mode, triggers

        server = models.ThirdServer.objects.filter(
            category=models.THIRD_SERVER_CATEGORY_REDIS, is_active=True).first()
        if not server:
            raise Exception("no redis server is active")

        data = server.server_data
        host = (data.get("ip_address") or "").strip()
        port = str(data.get("ip_port") or "6379").strip()
        username = (data.get("username") or "").strip()
        password = data.get("password") or ""
        if not host:
            raise Exception("redis server address is empty")

        # 先问清楚这个实例到底有几个 db，否则从 30 开始分配会直接越界
        total_db = self._query_databases(host, port, username, password)
        db = self._allocate_db(host, port, total_db)
        url = self._build_url(host, port, db, username, password)
        return {
            "CELERY_BROKER_URL": url,
            "CELERY_RESULT_BACKEND": url,
            # 与 RabbitMQ 分支保持一致：老 SaaS 代码读 BK_BROKER_URL
            "BK_BROKER_URL": url,
            "IS_USE_CELERY": "1",
            "IS_USE_CELERY_BEAT": "1" if triggers.get("is_use_celery_beat") else "0",
        }

    def _db_range(self, total_db=None):
        """可用 db 区间，默认 30 起。

        settings 的 REDIS_BROKER_DB_MIN / MAX 优先，其次按 Redis 实际的
        databases 数量收窄上限。给不出可用区间时直接报错——比让 worker
        在容器里反复连一个不存在的 db 好排查得多。
        """
        from django.conf import settings

        low = int(getattr(settings, "REDIS_BROKER_DB_MIN", 0) or self.DB_MIN)
        high = int(getattr(settings, "REDIS_BROKER_DB_MAX", 0) or 0)
        if not high:
            high = (total_db - 1) if total_db else self.DB_MAX
        if total_db:
            high = min(high, total_db - 1)
        if high < low:
            raise Exception(
                "目标 Redis 只有 %s 个 db（0-%s），而 celery broker 约定从 db %s 起分配"
                "（30 以内留给 OpsAny 内置应用）。请把 Redis 的 databases 调到 64，"
                "或在 settings 里用 REDIS_BROKER_DB_MIN / REDIS_BROKER_DB_MAX 指定区间"
                % (total_db or "?", (total_db - 1) if total_db else "?", low))
        return low, high

    def _query_databases(self, host, port, username, password):
        """读目标 Redis 的 databases 数量；托管实例禁用 CONFIG 时返回 None。"""
        try:
            conn = self._connect_and_auth(host, port, username, password)
            try:
                raw = self._call(conn, "CONFIG GET databases")
                nums = [p for p in raw.decode(errors="replace").split("\r\n")
                        if p.isdigit()]
                return int(nums[-1]) if nums else None
            finally:
                conn.close()
        except Exception:
            return None

    @staticmethod
    def _build_url(host, port, db, username, password):
        """密码里的 @ / : / 等字符必须转义，否则 URL 会被解析错位。"""
        auth = ""
        if password or username:
            auth = "%s:%s@" % (quote(username, safe=""), quote(password, safe=""))
        return "redis://%s%s:%s/%s" % (auth, host, port, db)

    def _allocate_db(self, host, port, total_db=None):
        """按已写入应用环境变量的 broker 地址反推占用情况，取可用 db。

        不额外建映射表：环境变量本身就是唯一事实来源，用户手工改过也以他填的为准。
        只统计指向同一 host:port 的记录，避免不同实例互相挤压 db 号。
        """
        # 本应用已经分配过就直接复用同一个 db。
        # 否则每次部署都会把「自己上次写的记录」当成「别人占用」，走向下一个 db，
        # 队列里的历史消息就和新 worker 对不上了。
        own = models.BkAppEnv.objects.filter(
            bk_app=self.bk_app, mode=self.mode, key="CELERY_BROKER_URL"
        ).values_list("value", flat=True).first()
        if own:
            own_db = self._parse_db(own, host, port)
            if own_db is not None:
                return own_db

        used = set()
        values = models.BkAppEnv.objects.filter(
            key="CELERY_BROKER_URL").values_list("value", flat=True)
        for value in values:
            db = self._parse_db(value, host, port)
            if db is not None:
                used.add(db)

        low, high = self._db_range(total_db)
        span = high - low + 1
        # 起始点用 app.id 打散：两个应用第一次部署时，库里都还没有它们的
        # CELERY_BROKER_URL，纯「取最小空闲」会让它们分到同一个 db，
        # 而同一个 db + 默认队列名 celery 会互相消费对方任务。
        # 打散后同时首部署撞车的概率降到 1/span，同一应用重复部署仍拿到稳定 db。
        seed = int(getattr(getattr(self, "bk_app", None), "id", 0) or 0)
        for offset in range(span):
            candidate = low + ((seed % span) + offset) % span
            if candidate not in used:
                return candidate
        raise Exception(
            "Redis 的 db %s-%s 已全部被占用，请扩容 Redis（修改 databases 配置）、"
            "调整 settings 的 REDIS_BROKER_DB_MIN / REDIS_BROKER_DB_MAX，"
            "或回到应用环境变量里手工指定 CELERY_BROKER_URL" % (low, high))

    @staticmethod
    def _parse_db(url, host, port):
        """从 redis URL 里取出 db 号；不是同一实例或解析失败时返回 None。"""
        try:
            parsed = urlparse(str(url))
            if parsed.scheme not in ("redis", "rediss"):
                return None
            if (parsed.hostname or "") != host:
                return None
            if str(parsed.port or 6379) != str(port):
                return None
            path = (parsed.path or "").strip("/")
            return int(path) if path.isdigit() else 0
        except Exception:
            return None

    @staticmethod
    def _call(conn, command):
        """发一条命令并读回应。命令与响应都很小，一次 recv 足够。"""
        conn.sendall((command + "\r\n").encode())
        return conn.recv(512)

    @staticmethod
    def _connect_and_auth(host, port, username, password):
        """建连并按需 AUTH。Redis 6 以下没有用户名，只发密码。"""
        try:
            conn = socket.create_connection((host, int(port)), timeout=5)
        except Exception as e:
            raise Exception("connect %s:%s failed: %s" % (host, port, e))

        if not password:
            return conn
        try:
            command = ("AUTH %s %s" % (username, password)) if username \
                else ("AUTH %s" % password)
            resp = RedisManager._call(conn, command)
            if not resp.startswith(b"+OK"):
                raise Exception("AUTH failed: %s" % resp[:80])
        except Exception:
            conn.close()
            raise
        return conn

    def health_check(self, server_id):
        """用原生 socket 发 PING，避免为一次健康检查引入 redis 客户端依赖。"""
        try:
            data = models.ThirdServer.objects.get(
                id=server_id, category=models.THIRD_SERVER_CATEGORY_REDIS).server_data
        except models.ThirdServer.DoesNotExist:
            raise Exception("no redis server is active")

        host = data.get("ip_address")
        port = data.get("ip_port") or 6379
        password = data.get("password") or ""
        username = data.get("username") or ""

        conn = self._connect_and_auth(host, port, username, password)
        try:
            resp = self._call(conn, "PING")
            if not resp.startswith(b"+PONG"):
                raise Exception("PING failed: %s" % resp[:80])

            # 顺便校验 db 数量：自研应用的 broker 从 db 30 起分配，
            # 实例只配了 16 个 db 时部署必失败。在激活这一步就拦住，
            # 用户看到的是「Redis 配置不够」而不是后面莫名其妙的连不上。
            raw = self._call(conn, "CONFIG GET databases")
            nums = [p for p in raw.decode(errors="replace").split("\r\n")
                    if p.isdigit()]
            total = int(nums[-1]) if nums else None
        finally:
            conn.close()

        if total and (total - 1) < self.DB_MIN:
            raise Exception(
                "该 Redis 只配置了 %s 个 db（0-%s），而自研应用的 celery broker 约定"
                "从 db %s 起分配（30 以内留给 OpsAny 内置应用）。"
                "请在 redis.conf 里把 databases 调整为 64 后重启 Redis，"
                "或在 settings 里用 REDIS_BROKER_DB_MIN / MAX 指定区间"
                % (total, total - 1, self.DB_MIN))

