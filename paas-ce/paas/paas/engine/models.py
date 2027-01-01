# -*- coding: utf-8 -*-
"""
Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
http://opensource.org/licenses/MIT
Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
""" # noqa



import json
import uuid

from django.db import models

from common.log import logger
from engine.constants import (SERVER_CATEGORY_CHOICES,
                              THIRD_SERVER_CATEGORY_CHOICES,
                              HOST_TYPE_CHOICES, HOST_TYPE_AGENT,
                              HOST_STATUS_CHOICES, AUTH_TYPE_CHOICES, AUTH_TYPE_PASSWORD,
                              ServerCategoryEnum, ExternalServerCategoryEnum)
from engine.manager import BkServerManager, ExternalServerManager


class BkCluster(models.Model):

    name = models.CharField(max_length=20)
    is_active = models.BooleanField(default=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    def __unicode__(self):
        return self.name

    class Meta:
        db_table = "engine_clusters"
        verbose_name = "cluster info"
        ordering = ('created_at',)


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

    def __unicode__(self):
        return self.app_code

    class Meta:
        db_table = "engine_apps"
        verbose_name = "app info"
        ordering = ('created_at',)


class BkAppToken(models.Model):

    bk_app = models.ForeignKey(BkApp, on_delete=models.CASCADE)
    key = models.UUIDField(default=uuid.uuid4, editable=False)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    def __unicode__(self):
        return self.key

    class Meta:
        db_table = "engine_app_tokens"
        verbose_name = "app token"
        ordering = ('created_at',)


class BkServer(models.Model):
    name = models.CharField('名称', max_length=20)
    s_id = models.UUIDField('服务ID', default=uuid.uuid4, editable=False)
    token = models.UUIDField(default=uuid.uuid4, editable=False)
    ip_address = models.CharField('IP地址', max_length=36)
    ip_port = models.CharField('Agent端口', max_length=36, default='4245')
    app_port = models.CharField('App端口', max_length=36, default='8085')
    category = models.CharField('分类', max_length=36, choices=SERVER_CATEGORY_CHOICES,
                                default=ServerCategoryEnum.TEST.value)
    info = models.CharField('备注', max_length=200)
    is_active = models.BooleanField('启用', default=False)
    apps = models.ManyToManyField(BkApp, blank=True, through='BkHostingShip')
    mac = models.CharField('MAC地址', max_length=36, default='')
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    # ==================== 4.1 容器化改造 ====================
    # 这些列由 appengine 的 Django 迁移创建（两边是同一张表 engine_servers），
    # paas 侧只在模型层认识它们，用于页面展示与编辑，不再单独维护迁移。
    # 老数据 host_type 默认 agent，升级后行为与改造前完全一致。
    host_type = models.CharField('主机类型', max_length=16, choices=HOST_TYPE_CHOICES,
                                 default=HOST_TYPE_AGENT)
    ssh_port = models.IntegerField('SSH端口', default=22)
    ssh_user = models.CharField('SSH用户', max_length=64, default='', blank=True)
    auth_type = models.CharField('认证方式', max_length=16, choices=AUTH_TYPE_CHOICES,
                                 default=AUTH_TYPE_PASSWORD)
    credential_enc = models.TextField('加密凭据', null=True, blank=True)
    data_root = models.CharField('数据目录', max_length=255, default='/opt/opsany/apps')
    k8s_api = models.CharField('K8s API地址', max_length=255, default='', blank=True)
    k8s_namespace = models.CharField('K8s命名空间', max_length=64, default='default')
    kubeconfig_enc = models.TextField('加密kubeconfig', null=True, blank=True)
    route_mode = models.CharField('路由方式', max_length=16, default='nodeport')
    status = models.CharField('状态', max_length=16, choices=HOST_STATUS_CHOICES,
                              default='unknown')
    last_check_at = models.DateTimeField('最后检测时间', null=True, blank=True)
    last_error = models.CharField('最后错误', max_length=500, default='', blank=True)

    # ==================== 4.1.1 主机角色 ====================
    # 一台机器可以同时承载测试与正式两套环境；category 仅作旧接口兼容。
    # 这两列同样由 appengine 的迁移创建，paas 侧只认字段、不维护迁移。
    is_test_host = models.BooleanField('可作为测试环境', default=False)
    is_prod_host = models.BooleanField('可作为生产环境', default=False)

    objects = BkServerManager()

    def roles(self):
        result = set()
        if self.is_test_host:
            result.add("test")
        if self.is_prod_host:
            result.add("prod")
        return result

    def apply_category_roles(self):
        """老调用方只给 category 时按类别推导角色（只在两个标记都没设时生效）。"""
        if not self.is_test_host and not self.is_prod_host:
            self.is_test_host = self.category != ServerCategoryEnum.PROD.value
            self.is_prod_host = self.category != ServerCategoryEnum.TEST.value

    def save(self, *args, **kwargs):
        self.apply_category_roles()
        super(BkServer, self).save(*args, **kwargs)

    class Meta:
        db_table = "engine_servers"
        verbose_name = "服务器信息"
        verbose_name_plural = "服务器信息"
        ordering = ('created_at',)


class ThirdServer(models.Model):
    category = models.CharField('分类', max_length=36, choices=THIRD_SERVER_CATEGORY_CHOICES,
                                default=ExternalServerCategoryEnum.MQ.value)
    server_info = models.TextField("服务器信息")
    info = models.CharField('备注', max_length=200)
    is_active = models.BooleanField('启用', default=False)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    objects = ExternalServerManager()

    @property
    def server_data(self):
        try:
            return json.loads(self.server_info)
        except Exception:
            logger.exception("获取服务器信息异常: server_info=%s", self.server_info)
            return {}

    @property
    def ip_address(self):
        try:
            server_info = json.loads(self.server_info)
            return server_info.get('ip_address', '')
        except Exception:
            logger.exception("获取服务器IP信息异常: server_info=%s", self.server_info)
            return ''

    @property
    def ip_port(self):
        try:
            server_info = json.loads(self.server_info)
            return server_info.get('ip_port', '')
        except Exception:
            logger.exception("获取服务器端口信息异常: server_info=%s", self.server_info)
            return ''

    class Meta:
        db_table = "engine_third_servers"
        verbose_name = "第三方服务器信息"
        verbose_name_plural = "第三方服务器信息"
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
        return logs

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
