# -*- coding: utf-8 -*-
from urllib import parse
from config import RUN_VER, UPLOAD_PATH
if RUN_VER == 'open':
    from blueapps.patch.settings_open_saas import *  # noqa
else:
    from blueapps.patch.settings_paas_services import *  # noqa

# 正式环境
RUN_MODE = 'PRODUCT'

# 只对正式环境日志级别进行配置，可以在这里修改
LOG_LEVEL = 'ERROR'

# V2
# import logging
# logging.getLogger('root').setLevel('INFO')
# V3
# import logging
# logging.getLogger('app').setLevel('INFO')


LOGIN_LOGO_CACHE_DIR = os.path.join(UPLOAD_PATH, "uploads/rbac/cache_icon/")

if not os.path.exists(LOGIN_LOGO_CACHE_DIR):
    os.makedirs(LOGIN_LOGO_CACHE_DIR)

DATABASES.update(
    {
        'default': {
            'ENGINE': 'django.db.backends.mysql',
            'NAME': APP_CODE,  # 数据库名
            'USER': APP_CODE,  # 数据库用户
            'PASSWORD': "MYSQL_OPSANY_RBAC_PASSWORD",  # 数据库密码
            'HOST': "MYSQL_SERVER_IP",  # 数据库主机
            'PORT': int("MYSQL_SERVER_PORT"),  # 数据库端口
            # 'ATOMIC_REQUESTS': True,
            'OPTIONS': {
                "init_command": "SET default_storage_engine=INNODB;\
                                 SET sql_mode='STRICT_TRANS_TABLES';",
            }
        },
    }
)

# Redis Config
REDIS_HOST = "REDIS_SERVER_IP"
REDIS_PORT = "REDIS_SERVER_PORT"
REDIS_USERNAME = "REDIS_SERVER_USER"
REDIS_PASSWORD = "REDIS_SERVER_PASSWORD"

# Redis Celery AMQP
BROKER_URL = 'redis://{REDIS_USERNAME}:{REDIS_PASSWORD}@{REDIS_HOST}:{REDIS_PORT}/1'.format(REDIS_USERNAME=REDIS_USERNAME, REDIS_PASSWORD=REDIS_PASSWORD, REDIS_HOST=REDIS_HOST, REDIS_PORT=REDIS_PORT)

# Redis Cache
CACHES.update(
    {
        "default": {
            "BACKEND": "django_redis.cache.RedisCache",
            "LOCATION": "redis://{}:{}@{}:{}/1".format(REDIS_USERNAME, REDIS_PASSWORD, REDIS_HOST, REDIS_PORT),
            'TIMEOUT': 1800,
            "OPTIONS": {
                "CLIENT_CLASS": "django_redis.client.DefaultClient",
                "CONNECTION_POOL_KWARGS": {"max_connections": 1000},
            }
        }
    }
)

# Elastic APM
ELASTIC_APM = {
  'ENABLED': 'false',
  'SERVICE_NAME': 'opsany-saas-rbac',
  'SECRET_TOKEN': 'APM_SECRET_TOKEN',
  'SERVER_URL': 'https://APM_SERVER_HOST:8200',
  'VERIFY_SERVER_CERT': 'false',
  'ENVIRONMENT': 'prod',
}

# Elastic frontend APM
FRONTEND_ELASTIC_APM = {
    "FRONTEND_ENABLED": 'false',
    'FRONTEND_SERVICE_NAME': 'opsany-saas-rbac-frontend',
    # 相对路径 /rum 由 nginx 反代到 APM Server；也可填 http(s)://APM_SERVER_HOST:8200 直连
    'FRONTEND_SERVER_URL': '/rum',
    'FRONTEND_ENVIRONMENT': 'prod',
}

# 增加新的saas需要将新平台的组件系统和同步用户组件名录入该配置才可以实现用户的新平台本地同步
# 1: 平台中文名称
# 2: 平台code
# 3: 系统名称（API网关-系统管理-系统名称）
# 4: 通道名称（API网关-通道管理-组件代号-组件文件名）
SYNC_USER_INFO_LIST = [
    # ("演示平台", "demo", "demo", "sync_user_info"),
]


# ---- CORS 收紧：生产同源部署，禁止任意源携带凭据（缺陷 D-01）----
CORS_ALLOW_ALL_ORIGINS = False
CORS_ORIGIN_ALLOW_ALL = False      # 旧名兼容：django-cors-headers 4.7 仍会读取该别名
CORS_ALLOWED_ORIGINS = ()
CORS_ORIGIN_WHITELIST = ()
CORS_ALLOW_CREDENTIALS = False
