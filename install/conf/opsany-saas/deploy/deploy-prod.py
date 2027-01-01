# -*- coding: utf-8 -*-
from config import RUN_VER
from urllib import parse

if RUN_VER == 'open':
    from blueapps.patch.settings_open_saas import *  # noqa
else:
    from blueapps.patch.settings_paas_services import *  # noqa

# 正式环境
RUN_MODE = 'PRODUCT'

# 只对正式环境日志级别进行配置，可以在这里修改
LOG_LEVEL = 'ERROR'

UPLOAD_PATH = "/opt/opsany/"
# V2
# import logging
# logging.getLogger('root').setLevel('INFO')
# V3
# import logging
# logging.getLogger('app').setLevel('INFO')


# 正式环境数据库可以在这里配置

DATABASES.update(
    {
        'default': {
            'ENGINE': 'django.db.backends.mysql',
            'NAME': APP_CODE,  # 数据库名
            'USER': APP_CODE,  # 数据库用户
            'PASSWORD': "MYSQL_OPSANY_DEPLOY_PASSWORD",  # 数据库密码
            'HOST': "MYSQL_SERVER_IP",  # 数据库主机
            'PORT': int("MYSQL_SERVER_PORT"),  # 数据库端口
            'OPTIONS': {
                "init_command": "SET default_storage_engine=INNODB;\
                                 SET sql_mode='STRICT_TRANS_TABLES';",
            },
            # 性能：复用数据库连接
            'CONN_MAX_AGE': 60,
            'CONN_HEALTH_CHECKS': True,

        },
    }
)

import mongoengine

MONGO_CONN = mongoengine.connect(
    db="devops",  # 需要进行操作的数据库名称
    alias='default',  # 必须定义一个default数据库
    host="MONGO_SERVER_IP",
    port=int("MONGO_SERVER_PORT"),
    username="devops",
    password="MONGO_DEVOPS_PASSWORD",
    connect=False,
    # 🔴 必填：pymongo 4（mongoengine 0.29）默认按 admin 库认证，而平台账号建在业务库
    #    （本仓库 db/user 都是 devops）→ 不指定会报 AuthenticationFailed (code 18)
    authentication_source="devops",
)

CORS_ALLOWED_ORIGINS = [
    'http://localhost:8000',
]

CORS_ALLOW_CREDENTIALS = True

# Redis Config
REDIS_HOST = "REDIS_SERVER_IP"
REDIS_PORT = "REDIS_SERVER_PORT"
REDIS_USERNAME = parse.quote("REDIS_SERVER_USER")
REDIS_PASSWORD = parse.quote("REDIS_SERVER_PASSWORD")

# Redis Celery AMQP
BROKER_URL = 'redis://{REDIS_USERNAME}:{REDIS_PASSWORD}@{REDIS_HOST}:{REDIS_PORT}/18'.format(REDIS_USERNAME=REDIS_USERNAME,REDIS_PASSWORD=REDIS_PASSWORD, REDIS_HOST=REDIS_HOST, REDIS_PORT=REDIS_PORT)

# Redis Cache（2026-11-30 新增）
# 用途：按钮级鉴权等「必须跨 uwsgi worker 共享」的小数据。
#   原先 deploy 只配了 BROKER_URL（celery 用），没配 CACHES，
#   于是 settings.CACHES['default'] 落到 blueapps 默认的 DummyCache（什么都不存），
#   deploy/utils/button_auth.py 只能退到 MySQL 的 django_cache 表。
# db 号与 BROKER_URL 保持一致（18）——这与其它平台口径相同
#   （cmdb=3 / job=5 / k8s=14 / rbac=9 / workbench=10，缓存与队列同 db）。
# ⚠️ 与 celery 共用 db18，所以所有 cache key 必须带业务前缀（button_auth:codes:*），
#    并禁止调用 cache.clear()（会连 celery 的队列 key 一起清掉）。
CACHES = {
    "default": {
        "BACKEND": "django_redis.cache.RedisCache",
        "LOCATION": "redis://{REDIS_USERNAME}:{REDIS_PASSWORD}@{REDIS_HOST}:{REDIS_PORT}/18".format(
            REDIS_USERNAME=REDIS_USERNAME, REDIS_PASSWORD=REDIS_PASSWORD,
            REDIS_HOST=REDIS_HOST, REDIS_PORT=REDIS_PORT),
        "TIMEOUT": 1800,
        "OPTIONS": {
            "CLIENT_CLASS": "django_redis.client.DefaultClient",
            "CONNECTION_POOL_KWARGS": {"max_connections": 100},
        },
    }
}

# Elastic APM
ELASTIC_APM = {
  'ENABLED': 'false',
  'SERVICE_NAME': 'opsany-saas-deploy',
  'SECRET_TOKEN': 'APM_SECRET_TOKEN',
  'SERVER_URL': 'https://APM_SERVER_HOST:8200',
  'VERIFY_SERVER_CERT': 'false',
  'ENVIRONMENT': 'prod',
}

# Elastic frontend APM
FRONTEND_ELASTIC_APM = {
    'FRONTEND_SERVICE_NAME': 'opsany-saas-deploy-frontend',
    'FRONTEND_SERVER_URL': 'https://APM_SERVER_HOST:8200',
    "FRONTEND_ENABLED": 'false',
    'FRONTEND_ENVIRONMENT': 'prod',
}

# ---- CORS 收紧：生产同源部署，禁止任意源携带凭据（缺陷 D-01）----
CORS_ALLOW_ALL_ORIGINS = False
CORS_ORIGIN_ALLOW_ALL = False      # 旧名兼容：django-cors-headers 4.7 仍会读取该别名
CORS_ALLOWED_ORIGINS = ()
CORS_ORIGIN_WHITELIST = ()
CORS_ALLOW_CREDENTIALS = False
