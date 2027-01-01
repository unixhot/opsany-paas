# -*- coding: utf-8 -*-
"""
Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
http://opensource.org/licenses/MIT
Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
""" # noqa
import uuid
import json
import logging

from django.db import models

from api.constants import (SERVER_CATEGORY_CHOICES, HOST_TYPE_CHOICES, HOST_TYPE_AGENT,
                           HOST_STATUS_CHOICES, HOST_STATUS_UNKNOWN,
                           INSTANCE_STATUS_CHOICES, AUTH_TYPE_CHOICES, AUTH_TYPE_PASSWORD,
                           DEFAULT_DATA_ROOT)

logger = logging.getLogger("root")

THIRD_SERVER_CATEGORY_MQ = 'rabbitmq'
THIRD_SERVER_CATEGORY_REDIS = 'redis'
THIRD_SERVER_CATEGORY_CHOICES = [
    (THIRD_SERVER_CATEGORY_MQ, "RabbitMQ服务"),
    (THIRD_SERVER_CATEGORY_REDIS, "Redis服务"),
]


class BkApp(models.Model):
    name = models.CharField(max_length=20)
    logo = models.CharField(max_length=100)
    app_code = models.CharField(max_length=100, unique=True)
    app_lang = models.CharField(max_length=100)
    app_type = models.CharField(max_length=100)
    is_active = models.BooleanField(default=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    @property
    def token(self):
        return self.bkapptoken_set.first().key

    @property
    def app_envs(self):
        app_envs = {"test": {}, "prod": {}}
        for app_env in self.bkappenv_set.all():
            mode, key, value = app_env.mode, app_env.key, app_env.value
            app_envs[mode][key] = value
        return app_envs

    def serializer_data(self):
        return {
            "id": self.id,
            "app_code": self.app_code,
            "name": self.name,
            "app_lang": self.app_lang,
            "app_type": self.app_type,
            "is_active": self.is_active,
            "token": self.token,
            "app_envs": self.app_envs
        }

    class Meta:
        db_table = "engine_apps"
        verbose_name = "app info"
        ordering = ('created_at',)


class BkAppToken(models.Model):
    bk_app = models.ForeignKey(BkApp, on_delete=models.CASCADE)
    key = models.UUIDField(default=uuid.uuid4, editable=False)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        db_table = "engine_app_tokens"
        verbose_name = "app token"
        ordering = ('created_at',)


class BkServer(models.Model):
    name = models.CharField('名称', max_length=20)
    s_id = models.UUIDField('服务ID', default=uuid.uuid4, editable=False)
    token = models.UUIDField(default=uuid.uuid4, editable=False)
    ip_address = models.CharField('IP地址', max_length=36)
    ip_port = models.CharField('agent端口', max_length=36)
    app_port = models.CharField('app端口', max_length=36)
    category = models.CharField('分类', max_length=36, choices=SERVER_CATEGORY_CHOICES, default='tapp')
    # 主机角色（4.1.1）：一台机器可以同时承载测试和正式两套环境。
    # category 仅作为旧接口的兼容字段保留，判定一律看下面两个标记。
    is_test_host = models.BooleanField('可作为测试环境', default=False)
    is_prod_host = models.BooleanField('可作为生产环境', default=False)
    info = models.CharField('备注', max_length=200)
    is_active = models.BooleanField('启用', default=True)
    apps = models.ManyToManyField(BkApp, blank=True, through='BkHostingShip')
    mac = models.CharField('MAC地址', max_length=36, default='')
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    # ==================== 容器化改造（4.1）新增字段 ====================
    # 老数据 host_type 默认 agent，行为与改造前完全一致
    host_type = models.CharField('主机类型', max_length=16, choices=HOST_TYPE_CHOICES,
                                 default=HOST_TYPE_AGENT)
    ssh_port = models.IntegerField('SSH端口', default=22)
    ssh_user = models.CharField('SSH用户', max_length=64, default='', blank=True)
    auth_type = models.CharField('认证方式', max_length=16, choices=AUTH_TYPE_CHOICES,
                                 default=AUTH_TYPE_PASSWORD)
    credential_enc = models.TextField('加密凭据', null=True, blank=True)
    data_root = models.CharField('数据目录', max_length=255, default=DEFAULT_DATA_ROOT)
    k8s_api = models.CharField('K8s API地址', max_length=255, default='', blank=True)
    k8s_namespace = models.CharField('K8s命名空间', max_length=64, default='default')
    kubeconfig_enc = models.TextField('加密kubeconfig', null=True, blank=True)
    route_mode = models.CharField('路由方式', max_length=16, default='nodeport')
    status = models.CharField('状态', max_length=16, choices=HOST_STATUS_CHOICES,
                              default=HOST_STATUS_UNKNOWN)
    last_check_at = models.DateTimeField('最后检测时间', null=True, blank=True)
    last_error = models.CharField('最后错误', max_length=500, default='', blank=True)

    # ------------------------------------------------------------------
    # 主机角色
    # ------------------------------------------------------------------
    def roles(self):
        """返回该主机可承载的环境集合，如 {'test', 'prod'}。"""
        result = set()
        if self.is_test_host:
            result.add("test")
        if self.is_prod_host:
            result.add("prod")
        return result

    def apply_category_roles(self):
        """老调用方只给 category 时的兼容：按类别推导角色。

        只有「两个标记都没设」时才推导，避免把用户显式勾选的多角色覆盖掉。
        """
        if not self.is_test_host and not self.is_prod_host:
            self.is_test_host = self.category != "app"
            self.is_prod_host = self.category != "tapp"

    def save(self, *args, **kwargs):
        self.apply_category_roles()
        super(BkServer, self).save(*args, **kwargs)

    class Meta:
        db_table = "engine_servers"
        verbose_name = "服务器信息"
        verbose_name_plural = "服务器信息"
        ordering = ('created_at',)


class BkHostingShip(models.Model):
    bk_app = models.ForeignKey(BkApp, on_delete=models.CASCADE)
    bk_server = models.ForeignKey(BkServer, on_delete=models.CASCADE)
    is_active = models.BooleanField(default=True)
    is_master = models.BooleanField(default=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        db_table = "engine_hosting_ships"
        verbose_name = "router map"
        ordering = ('created_at',)

    def __str__(self):
        return "{0}-{1}-{2}".format(self.bk_server.ip_address, self.bk_server.ip_port, self.bk_server.is_active)


class BkAppEnv(models.Model):
    bk_app = models.ForeignKey(BkApp, on_delete=models.CASCADE)
    mode = models.CharField(max_length=200)
    key = models.CharField(max_length=200)
    value = models.CharField(max_length=200)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        db_table = "engine_app_envs"
        verbose_name = "app env"
        ordering = ('created_at',)


class BkAppEvent(models.Model):
    id = models.UUIDField(default=uuid.uuid4, editable=False, primary_key=True)
    bk_app = models.ForeignKey(BkApp, on_delete=models.CASCADE)
    event_type = models.CharField(max_length=200)
    status = models.CharField(max_length=200)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    @property
    def logs(self):
        logs = ""
        for event_log in self.bkappeventlog_set.all():
            logs += event_log.log
            logs += "\n"
        return logs

    def serializer_data(self):
        return {
            "status": self.status,
            "logs": self.logs,
            "event_type": self.event_type,
            "app_code": self.bk_app.app_code
        }

    class Meta:
        db_table = "engine_app_events"
        verbose_name = "app event"
        ordering = ('created_at',)


class BkAppEventLog(models.Model):
    bk_app_event = models.ForeignKey(BkAppEvent, on_delete=models.CASCADE)
    log = models.TextField()

    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        db_table = "engine_app_event_logs"
        verbose_name = "app event log"
        # 同一秒内会写入多条日志，只用 created_at 排序会导致部署日志顺序错乱，
        # 加上自增 id 作为第二排序键才是稳定的先后顺序。
        ordering = ('created_at', 'id')

    def __str__(self):
        return "{0}-{1}".format(self.id, self.log)


class ThirdServer(models.Model):
    category = models.CharField('分类', max_length=36, choices=THIRD_SERVER_CATEGORY_CHOICES,
                                default=THIRD_SERVER_CATEGORY_MQ)
    server_info = models.TextField("服务器信息")
    info = models.CharField('备注', max_length=200)
    is_active = models.BooleanField('启用', default=False)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    @property
    def server_data(self):
        try:
            return json.loads(self.server_info)
        except Exception:
            return {}

    class Meta:
        db_table = "engine_third_servers"
        verbose_name = "第三方服务器信息"
        verbose_name_plural = "第三方服务器信息"
        ordering = ('created_at',)


class BkAppInstance(models.Model):
    """应用实例（4.1 起）

    一个应用在一个环境（test/prod）下只允许有一个实例，
    该表是 nginx 路由与端口分配的事实来源。
    """

    app_code = models.CharField('App编码', max_length=64)
    mode = models.CharField('环境', max_length=8)  # test / prod
    host = models.ForeignKey(BkServer, on_delete=models.CASCADE, verbose_name='主机')
    runtime_ref = models.CharField('运行对象', max_length=128)  # 容器名 / Deployment 名
    port = models.IntegerField('宿主端口', default=0)
    image = models.CharField('镜像', max_length=255)
    prev_image = models.CharField('上一版本镜像', max_length=255, default='', blank=True)
    status = models.CharField('状态', max_length=16, choices=INSTANCE_STATUS_CHOICES,
                              default='deploying')
    health = models.CharField('健康状态', max_length=16, default='unknown')
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        db_table = "engine_app_instances"
        verbose_name = "应用实例"
        verbose_name_plural = "应用实例"
        unique_together = (('app_code', 'mode'),)
        ordering = ('created_at',)

    def __str__(self):
        return "{0}-{1}-{2}".format(self.app_code, self.mode, self.port)


class BkAppNginxConf(models.Model):
    """入口 nginx 配置变更留痕，便于回滚与排查"""

    scope = models.CharField('范围', max_length=16, default='paas')
    target = models.CharField('文件名', max_length=128)
    content_sha = models.CharField('内容摘要', max_length=64)
    version = models.IntegerField('版本号', default=0)
    applied_at = models.DateTimeField('生效时间', auto_now_add=True)
    operator = models.CharField('操作人', max_length=64, default='', blank=True)

    class Meta:
        db_table = "engine_nginx_conf"
        verbose_name = "nginx配置记录"
        verbose_name_plural = "nginx配置记录"
        ordering = ('-applied_at',)


class BkAppService(models.Model):
    """应用占用的外部服务资源（Redis db index / RabbitMQ vhost 等）"""

    app_code = models.CharField('App编码', max_length=64)
    category = models.CharField('服务类型', max_length=32)  # redis / rabbitmq
    resource = models.CharField('资源标识', max_length=64)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        db_table = "engine_app_services"
        verbose_name = "应用外部服务"
        verbose_name_plural = "应用外部服务"
        unique_together = (('app_code', 'category'),)
        ordering = ('created_at',)

    def __str__(self):
        return "{0}-{1}-{2}".format(self.app_code, self.category, self.resource)
