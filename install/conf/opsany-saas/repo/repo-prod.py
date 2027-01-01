# -*- coding: utf-8 -*-
from urllib import parse
from config import RUN_VER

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
            'PASSWORD': "MYSQL_OPSANY_REPO_PASSWORD",  # 数据库密码
            'HOST': "MYSQL_SERVER_IP",  # 数据库主机
            'PORT': int("MYSQL_SERVER_PORT"),  # 数据库端口
            'OPTIONS': {
                "init_command": "SET default_storage_engine=INNODB;\
                                 SET sql_mode='STRICT_TRANS_TABLES';",
            }

        },
    }
)

import mongoengine

MONGO_CONN = mongoengine.connect(
    db=DEVOPS_NAME,  # 需要进行操作的数据库名称
    alias='default',  # 必须定义一个default数据库
    host="MONGO_SERVER_IP",
    port=int("MONGO_SERVER_PORT"),
    username='devops',
    password="MONGO_DEVOPS_PASSWORD",
    connect=False,
    authentication_source=DEVOPS_NAME,   # 🔴 pymongo4 默认连 admin 库认证 → 必须显式指定（否则 code 18）
)

# Redis Config
REDIS_HOST = "REDIS_SERVER_IP"
REDIS_PORT = "REDIS_SERVER_PORT"
REDIS_USERNAME = parse.quote("REDIS_SERVER_USER")
REDIS_PASSWORD = parse.quote("REDIS_SERVER_PASSWORD")

# Redis Celery AMQP
# 🔴 repo 不使用 Celery（无 task、无 worker、无 beat，依赖也已移除），
#    这里保留注释供对照，不要再启用 —— 它会让 celery app 误连 db17，
#    而 db17 是 pipeline 的 broker 库。
# BROKER_URL = 'redis://{REDIS_USERNAME}:{REDIS_PASSWORD}@{REDIS_HOST}:{REDIS_PORT}/17'.format(REDIS_USERNAME=REDIS_USERNAME, REDIS_PASSWORD=REDIS_PASSWORD, REDIS_HOST=REDIS_HOST, REDIS_PORT=REDIS_PORT)

# Redis Cache（2026-11-30 统一补齐）
# 用途：按钮级鉴权等「必须跨 uwsgi worker 共享」的小数据。
#   原先这些平台只配了 BROKER_URL、没配 CACHES，于是
#   settings.CACHES['default'] 落到 blueapps 默认的 DummyCache（什么都不存）：
#     · 按钮鉴权只能退到 MySQL 的 django_cache 表；
#     · 更要紧的是业务代码里 `cache.add()` 形式的分布式锁**完全失效**
#       （DummyCache 的 add 永远返回 True），定时任务会重复执行。
# ⚠️ db17 同时是 **pipeline 的 Celery broker 库**（repo 自身已不用 celery），
#    所有 cache key 必须带平台前缀，**禁止 cache.clear()**。
CACHES = {
    "default": {
        "BACKEND": "django_redis.cache.RedisCache",
        "LOCATION": "redis://{REDIS_USERNAME}:{REDIS_PASSWORD}@{REDIS_HOST}:{REDIS_PORT}/17".format(
            REDIS_USERNAME=REDIS_USERNAME, REDIS_PASSWORD=REDIS_PASSWORD,
            REDIS_HOST=REDIS_HOST, REDIS_PORT=REDIS_PORT),
        "TIMEOUT": 1800,
        "OPTIONS": {
            "CLIENT_CLASS": "django_redis.client.DefaultClient",
            "CONNECTION_POOL_KWARGS": {"max_connections": 100},
        },
    }
}



HARBOR_URL = "REPO_HARBOR_URL"
HARBOR_USERNAME = "REPO_HARBOR_USERNAME"
HARBOR_PASSWORD = "REPO_HARBOR_PASSWORD"


CORS_ORIGIN_WHITELIST = [
    'http://localhost:8000',
]

CORS_ALLOW_CREDENTIALS = True

# Elastic APM
ELASTIC_APM = {
  'ENABLED': 'false',
  'SERVICE_NAME': 'opsany-saas-repo',
  'SECRET_TOKEN': 'APM_SECRET_TOKEN',
  'SERVER_URL': 'https://APM_SERVER_HOST:8200',
  'VERIFY_SERVER_CERT': 'false',
  'ENVIRONMENT': 'prod',
}

# Elastic frontend APM
FRONTEND_ELASTIC_APM = {
    'FRONTEND_SERVICE_NAME': 'opsany-saas-repo-frontend',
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
