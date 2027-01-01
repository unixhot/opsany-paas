from urllib import parse
# -*- coding: utf-8 -*-
from config import RUN_VER

if RUN_VER == 'open':
    from blueapps.patch.settings_open_saas import *  # noqa
else:
    from blueapps.patch.settings_paas_services import *  # noqa

# 正式环境
RUN_MODE = 'PRODUCT'

# 只对正式环境日志级别进行配置，可以在这里修改
LOG_LEVEL = 'ERROR'
DEBUG = False

UPLOAD_PATH = "/opt/opsany/"

# MySQL Config（itam 只用 MySQL，不依赖 Mongo / Redis）
DATABASES.update(
    {
        'default': {
            'ENGINE': 'django.db.backends.mysql',
            'NAME': APP_CODE,  # 数据库名
            'USER': APP_CODE,  # 数据库用户
            'PASSWORD': "MYSQL_OPSANY_ITAM_PASSWORD",  # 数据库密码
            'HOST': "MYSQL_SERVER_IP",  # 数据库主机
            'PORT': int("MYSQL_SERVER_PORT"),  # 数据库端口
            'OPTIONS': {
                "init_command": "SET default_storage_engine=INNODB;\
                                 SET sql_mode='STRICT_TRANS_TABLES';",
            }
        },
    }
)

# 模型主键类型：所有表首个迁移都是 AutoField（int 自增），显式声明即可消除
# Django 3.2+ 的 models.W042 警告；改成 BigAutoField 会变更主键类型，不要动。
# 注：settings.py 里也有同一项，这里再写一份是为了「只重启容器、不重建镜像」也能生效
#     （settings.py 会把这个模块里的大写变量复制进 settings）。
DEFAULT_AUTO_FIELD = "django.db.models.AutoField"

# ---------------------------------------------------------------- Redis 缓存
# 按钮鉴权中间件需要跨 worker 的缓存（存每个用户的按钮码，TTL 10 秒）。
# db 16 是本平台专用，不要和其他 SaaS 共用（占用清单见同目录其他 *-prod.py）。
REDIS_HOST = "REDIS_SERVER_IP"
REDIS_PORT = "REDIS_SERVER_PORT"
REDIS_USERNAME = parse.quote("REDIS_SERVER_USER")
REDIS_PASSWORD = parse.quote("REDIS_SERVER_PASSWORD")

CACHES.update(
    {
        "default": {
            "BACKEND": "django_redis.cache.RedisCache",
            "LOCATION": "redis://{}:{}@{}:{}/16".format(
                REDIS_USERNAME, REDIS_PASSWORD, REDIS_HOST, REDIS_PORT),
            "OPTIONS": {
                "CLIENT_CLASS": "django_redis.client.DefaultClient",
            },
        },
    }
)
