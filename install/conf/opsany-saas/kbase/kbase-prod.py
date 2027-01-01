from urllib import parse
# -*- coding: utf-8 -*-
from config import RUN_VER

if RUN_VER == 'open':
    from blueapps.patch.settings_open_saas import *  # noqa
else:
    from blueapps.patch.settings_paas_services import *  # noqa
import mongoengine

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

# Django 3.2+ 的 DEFAULT_AUTO_FIELD：kbase 现有表主键都是 int 自增（迁移里 5 处 AutoField），
# 显式钉 AutoField 以消除 models.W042 警告。与 SaaS 仓库 config/default.py 保持一致。
# 🔴 不要改成 BigAutoField —— 那是改表结构，不是隐藏提示。
DEFAULT_AUTO_FIELD = 'django.db.models.AutoField'


# MySQL Config
DATABASES.update(
    {
        'default': {
            'ENGINE': 'django.db.backends.mysql',
            'NAME': APP_CODE,  # 数据库名
            'USER': APP_CODE,  # 数据库用户
            'PASSWORD': "MYSQL_OPSANY_KBASE_PASSWORD",  # 数据库密码
            'HOST': "MYSQL_SERVER_IP",  # 数据库主机
            'PORT': int("MYSQL_SERVER_PORT"),  # 数据库端口
            'OPTIONS': {
                "init_command": "SET default_storage_engine=INNODB;\
                                 SET sql_mode='STRICT_TRANS_TABLES';",
            }

        },
    }
)


# MongoDB Config
MONGO_CONN = mongoengine.connect(
    db=APP_CODE,  # 需要进行操作的数据库名称
    alias='default',  # 必须定义一个default数据库
    host="MONGO_SERVER_IP",
    port=int("MONGO_SERVER_PORT"),
    username=APP_CODE,
    password="MONGO_KBASE_PASSWORD",
    connect=False,
    authentication_source=APP_CODE,  # pymongo>=4 默认连 admin 库认证；OpsAny 的 Mongo 用户建在 APP_CODE 库
)

FILE_UPLOAD_ENDSWITH_LIST = [
    # 图片格式
    " bmp", "jpg", "png", "tif", "gif", "pcx", "tga", "exif", "fpx", "svg", "psd", "cdr", "pcd", "dxf", "ufo", "eps", "ai", "raw", "wmf", "webp", "avif", "apng",
    # 文件格式
    "doc","docx", "xls", "xlsx", "ppt", "pptx", "pot", "pps", "txt", "md", "xsl", "mind", "ps", "eps", "xmind", "xmmap", "mmap",
]

CORS_ORIGIN_WHITELIST = [
    'http://localhost:8000',
]

CORS_ALLOW_CREDENTIALS = True
# Elastic APM
ELASTIC_APM = {
  'ENABLED': 'false',
  'SERVICE_NAME': 'opsany-saas-kbase',
  'SECRET_TOKEN': 'APM_SECRET_TOKEN',
  'SERVER_URL': 'https://APM_SERVER_HOST:8200',
  'VERIFY_SERVER_CERT': 'false',
  'ENVIRONMENT': 'prod',
}

# Elastic frontend APM
FRONTEND_ELASTIC_APM = {
    'FRONTEND_SERVICE_NAME': 'opsany-saas-kbase-frontend',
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

# ---------------------------------------------------------------- Redis 缓存
# 按钮鉴权中间件需要跨 worker 的缓存（存每个用户的按钮码，TTL 10 秒）。
# db 10 是本平台专用，不要和其他 SaaS 共用（占用清单见同目录其他 *-prod.py）。
REDIS_HOST = "REDIS_SERVER_IP"
REDIS_PORT = "REDIS_SERVER_PORT"
REDIS_USERNAME = parse.quote("REDIS_SERVER_USER")
REDIS_PASSWORD = parse.quote("REDIS_SERVER_PASSWORD")

CACHES.update(
    {
        "default": {
            "BACKEND": "django_redis.cache.RedisCache",
            "LOCATION": "redis://{}:{}@{}:{}/10".format(
                REDIS_USERNAME, REDIS_PASSWORD, REDIS_HOST, REDIS_PORT),
            "OPTIONS": {
                "CLIENT_CLASS": "django_redis.client.DefaultClient",
            },
        },
    }
)
