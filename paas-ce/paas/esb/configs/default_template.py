# -*- coding: utf-8 -*-
"""
Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
http://opensource.org/licenses/MIT
Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
""" # noqa

# Generic Django project settings
DEBUG = False

# Database
DATABASES = {
    'default': {
        'ENGINE': 'django.db.backends.mysql',
        'NAME': 'opsany_paas',
        'USER': 'opsany',
        'PASSWORD': '123456.coM',
        'HOST': '192.168.0.111',
        'PORT': '3306',
    }
}


# Log settings
LOG_LEVEL = 'INFO'

# esb app_token（仅本地开发占位；生产必须由安装脚本生成随机值）
ESB_TOKEN = 'DEV_ONLY_ESB_TOKEN_NOT_FOR_PRODUCTION'

# Third party system host

# paas host
PAAS_HOST = 'http://192.168.0.111:8001'

# Third party system host
# host for bk login
HOST_BK_LOGIN = 'http://192.168.0.111:8003'

# host for cc
HOST_CC = ''

# host for cc v3
HOST_CC_V3 = ''

# host for fta
HOST_FTA = ''

# Redis config
USE_SENTINEL = False
REDIS_HOST = ''
REDIS_PORT = 6379
REDIS_PASSWORD = ''
REDIS_MASTER_NAME = ''
