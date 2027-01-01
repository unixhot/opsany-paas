# -*- coding: utf-8 -*-
"""
Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
http://opensource.org/licenses/MIT
Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
""" # noqa
import os
import time

try:
    import pymysql

    pymysql.install_as_MySQLdb()
except Exception:
    pass

BASE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# Quick-start development settings - unsuitable for production
# See https://docs.djangoproject.com/en/1.8/howto/deployment/checklist/

# SECURITY WARNING: keep the secret key used in production secret!
SECRET_KEY = 'hg@5x(5f!fn*gb!fdx=ca7l+w=b#g509p^sjxn47%6^5q=xwxu'

# SECURITY WARNING: don't run with debug turned on in production!
DEBUG = True

ALLOWED_HOSTS = ['*']

# Application definition

INSTALLED_APPS = (
    'django.contrib.admin',
    'django.contrib.auth',
    'django.contrib.contenttypes',
    'django.contrib.sessions',
    'django.contrib.messages',
    'django.contrib.staticfiles',
    'api',
)

MIDDLEWARE = (
    'django.contrib.sessions.middleware.SessionMiddleware',
    'django.middleware.common.CommonMiddleware',
    #'django.middleware.csrf.CsrfViewMiddleware',
    'django.contrib.auth.middleware.AuthenticationMiddleware',
    #'django.contrib.auth.middleware.SessionAuthenticationMiddleware',
    'django.contrib.messages.middleware.MessageMiddleware',
    'django.middleware.clickjacking.XFrameOptionsMiddleware',
    'django.middleware.security.SecurityMiddleware',
    # /v1/ 部署引擎 API 统一鉴权（在 view 执行前拦截）
    'api.auth_middleware.EngineApiAuthMiddleware',
)

# paas 与 appengine 共享的部署引擎 API token。
# 生产由安装脚本生成为随机值；未配置时中间件安全失败（拒绝全部 /v1/ 请求）。
ENGINE_API_TOKEN = ''

# 与既有表结构保持一致：engine_* 系列表的主键均为 int(11)，
# 这里显式声明 AutoField，避免新建表/外键使用 bigint 导致与老表 FK 类型不匹配。
DEFAULT_AUTO_FIELD = 'django.db.models.AutoField'

ROOT_URLCONF = 'controller.urls'

TEMPLATES = [
    {
        'BACKEND': 'django.template.backends.django.DjangoTemplates',
        'DIRS': [],
        'APP_DIRS': True,
        'OPTIONS': {
            'context_processors': [
                'django.template.context_processors.debug',
                'django.template.context_processors.request',
                'django.contrib.auth.context_processors.auth',
                'django.contrib.messages.context_processors.messages',
            ],
        },
    },
]

# WSGI_APPLICATION = 'controller.wsgi.application'
WSGI_APPLICATION = 'wsgi.application'

# Internationalization
# https://docs.djangoproject.com/en/1.8/topics/i18n/

LANGUAGE_CODE = 'zh-hans'

# TIME_ZONE = 'Asia/Shanghai'
TIME_ZONE = 'Etc/GMT%+d' % ((time.altzone if time.daylight else time.timezone) / 3600)

USE_I18N = True


#  USE_TZ = True

APP_URL_REGEX = '[a-z_0-9-]+'

# logging

LOGGER_LEVEL = 'INFO'

PROJECT_PATH = os.path.dirname(os.path.abspath(__file__))
PROJECT_ROOT, PROJECT_MODULE_NAME = os.path.split(PROJECT_PATH)
BASE_DIR = os.path.dirname(os.path.dirname(PROJECT_PATH))

LOGGING_DIR = os.environ.get('PAAS_LOGGING_DIR') or os.path.join(PROJECT_ROOT, 'logs')
if not os.path.exists(LOGGING_DIR):
    os.mkdir(LOGGING_DIR)

LOG_CLASS = 'logging.handlers.RotatingFileHandler'




LOGGING = {
    'version': 1,
    'disable_existing_loggers': False,
    'formatters': {
        'verbose': {
            'format':
                '%(levelname)s [%(asctime)s] %(pathname)s %(lineno)d %(funcName)s %(process)d %(thread)d \n \t %(message)s \n', # noqa
            # noqa
            'datefmt': '%Y-%m-%d %H:%M:%S'
        },
        'simple': {
            'format': '%(levelname)s %(message)s \n'
        },
    },
    'handlers': {
        'null': {
            'level': 'DEBUG',
            'class': 'logging.NullHandler',
        },
        'mail_admins': {
            'level': 'ERROR', 'class': 'django.utils.log.AdminEmailHandler'
        },
        'console': {
            'level': 'DEBUG', 'class': 'logging.StreamHandler', 'formatter':
                'simple'
        },
        'root': {
            'class': LOG_CLASS, 'formatter': 'verbose', 'filename':
                os.path.join(LOGGING_DIR, 'appengine.log'), 'maxBytes': 1024 * 1024 * 10
        },
        'wb_mysql': {
            'class': LOG_CLASS, 'formatter': 'verbose', 'filename':
                os.path.join(LOGGING_DIR, 'appengine_mysql.log'), 'maxBytes': 1024 * 1024 * 10
        },
    },
    'loggers': {
        'django': {
            'handlers': ['null'],
            'level': 'DEBUG',
            'propagate': True,
        },
        'django.request': {
            'handlers': ['console'],
            'level': 'DEBUG',
            'propagate': True,
        },
        'root': {
            'handlers': ['root', 'console'],
            'level': LOGGER_LEVEL,
            'propagate': True,
        },
        # SQL 日志默认只记错误。
        # 2025-04（abe61d93 那次调试）把它从 ERROR 改成了 DEBUG，又因为
        # propagate=True，root logger 挂着 console handler，于是每条 SQL 都会
        # 打到 docker logs 里 —— 容器启动跑 migrate 时就是成片的
        # "DEBUG CREATE TABLE ..." / "DEBUG SELECT ..."。调 SQL 时把这里临时
        # 改成 DEBUG 即可（日志仍然只进 appengine_mysql.log）。
        'django.db.backends': {
            'handlers': ['wb_mysql'],
            'level': 'ERROR',
            'propagate': True,
        },
    }
}

HTTP_TIMEOUT = 5

# ============================================================
# 4.1 容器化改造开关
# ============================================================
# 是否在页面上开放 SSH / Kubernetes 两种新主机类型。
# 默认关闭：升级上来的老环境行为与升级前完全一致，确认要用了再打开。
ENABLE_NEW_HOST_TYPES = False
# Kubernetes 类型（代码已就绪，暂无集群可验证，默认不开放）
ENABLE_K8S_HOST_TYPE = False
# 紧急回退：True 时所有主机都按老的 PaaSAgent 路径下发，忽略 host_type
USE_LEGACY_DEPLOY_PATH = False

# 入口 nginx 托管：appengine 渲染 per-app 路由并 reload openresty
NGINX_MANAGE_ENABLED = True
NGINX_CONF_DIR = '/opt/opsany/conf/nginx-conf.d'
NGINX_CONF_NAME = 'opsany_paas.conf'
OPENRESTY_CONTAINER = 'opsany-base-openresty'

# 应用镜像仓库前缀，例如 registry.opsany.cn；留空表示使用本机 tag
APP_IMAGE_REGISTRY = ''

# 容器启动后等待健康检查的总时长（秒）
CONTAINER_HEALTH_TIMEOUT = 120
# 部署前是否执行数据库迁移（应用可在 app.yml 里用 migrate_cmd 覆盖）
CONTAINER_MIGRATE_ENABLED = True

# SSH 连接超时
SSH_CONNECT_TIMEOUT = 15
