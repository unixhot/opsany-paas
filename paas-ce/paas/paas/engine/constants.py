# -*- coding: utf-8 -*-
"""
Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
http://opensource.org/licenses/MIT
Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
""" # noqa



from enum import Enum


class ServerCategoryEnum(Enum):
    TEST = "tapp"
    PROD = "app"


SERVER_CATEGORY_CHOICES = [
    (ServerCategoryEnum.TEST.value, "测试服务器"),
    (ServerCategoryEnum.PROD.value, "正式服务器"),
]


class ExternalServerCategoryEnum(Enum):
    MQ = "rabbitmq"
    REDIS = "redis"


THIRD_SERVER_CATEGORY_CHOICES = [
    (ExternalServerCategoryEnum.MQ.value, "RabbitMQ服务"),
    (ExternalServerCategoryEnum.REDIS.value, "Redis服务"),
]


# ============================================================
# 4.1 主机类型
#   agent : 老的 PaaSAgent，存量默认值，行为不变
#   ssh   : Linux 主机，平台通过 SSH 执行 docker
#   k8s   : Kubernetes 集群（代码就绪，默认不开放）
# ============================================================
HOST_TYPE_AGENT = "agent"
HOST_TYPE_SSH = "ssh"
HOST_TYPE_K8S = "k8s"

HOST_TYPE_CHOICES = [
    (HOST_TYPE_AGENT, "PaaSAgent"),
    (HOST_TYPE_SSH, "SSH 主机"),
    (HOST_TYPE_K8S, "Kubernetes"),
]

HOST_STATUS_CHOICES = [
    ("unknown", "未检测"),
    ("ok", "可用"),
    ("error", "异常"),
]

AUTH_TYPE_PASSWORD = "password"
AUTH_TYPE_KEY = "key"
AUTH_TYPE_CHOICES = [
    (AUTH_TYPE_PASSWORD, "密码"),
    (AUTH_TYPE_KEY, "SSH 私钥"),
]
