# -*- coding: utf-8 -*-
import sys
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

# ---------------------------------------------------------------------------
# celery worker / beat 日志走 supervisor（celery.log / celery-beat.log）
# 🔴 背景：blueapps 默认 `loggers['celery'] = {'handlers': ['root']}`，celery.*
#    的日志会冒泡到 'root' 文件 handler，全写进 control.log；supervisor 用
#    stdout_logfile + redirect_stderr 指定的 celery.log / celery-beat.log
#    只剩启动 banner —— 表现就是「正式环境没有日志输出」。
#    工作台 / cmdb / 作业 / 堡垒机等平台的修法：celery logger 只挂 console
#    （stderr）并 propagate=False；应用 logger 在 celery 进程里也改走 stderr。
# 🔴 本文件是部署时挂载进容器的（control-prod.py → config/prod.py），
#    放这里兜底，镜像里的 blueapps 即使是旧版本也能生效，不必重建镜像。
# ---------------------------------------------------------------------------
_argv = [arg.lower() for arg in sys.argv]
_is_celery_proc = any('celery' in arg for arg in _argv) and (
        'worker' in _argv or 'beat' in _argv or 'celeryd' in _argv or 'celerybeat' in _argv)

if _is_celery_proc:
    # celery5 不认 blueapps 里的 CELERYD_HIJACK_ROOT_LOGGER（这是 celery3 的名字），
    # 默认会 hijack root logger：清空 celery / root 上已有的 handler，
    # 把上面配的 console handler 一并清掉 → celery.* 日志直接丢弃，
    # celery.log 只剩启动 banner。必须用 celery5 的新配置名显式关掉。
    CELERY_WORKER_HIJACK_ROOT_LOGGER = False

    LOGGING['formatters'].setdefault('verbose', {
        'format': ('%(levelname)s [%(asctime)s] %(pathname)s %(lineno)d '
                   '%(funcName)s %(process)d %(thread)d \n \t %(message)s \n'),
        'datefmt': '%Y-%m-%d %H:%M:%S',
    })
    LOGGING['handlers']['console_verbose'] = {
        'level': 'DEBUG',
        'class': 'logging.StreamHandler',
        'formatter': 'verbose',
    }
    # 应用日志：celery 进程里不再落 control.log，统一走 stderr 交给 supervisor。
    # propagate=False：真实 root 上也有 celery 的 stderr handler，再冒泡会让
    # 同一条日志在 celery.log 里出现两遍。
    for _logger in ('root', 'app', 'blueapps'):
        LOGGING['loggers'].setdefault(_logger, {})
        LOGGING['loggers'][_logger].update(
            {'handlers': ['console_verbose'], 'level': 'INFO', 'propagate': False}
        )
    # celery 自身日志：只走 console（stderr），不能再冒泡回文件 handler
    LOGGING['loggers']['celery'] = {
        'handlers': ['console'],
        'level': 'INFO',
        'propagate': False,
    }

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
            'PASSWORD': "MYSQL_OPSANY_CONTROL_PASSWORD",  # 数据库密码
            'HOST': "MYSQL_SERVER_IP",  # 数据库主机
            'PORT': int("MYSQL_SERVER_PORT"),  # 数据库端口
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
REDIS_USERNAME = parse.quote("REDIS_SERVER_USER")
REDIS_PASSWORD = parse.quote("REDIS_SERVER_PASSWORD")

# Redis Celery AMQP
BROKER_URL = 'redis://{REDIS_USERNAME}:{REDIS_PASSWORD}@{REDIS_HOST}:{REDIS_PORT}/4'.format(REDIS_USERNAME=REDIS_USERNAME, REDIS_PASSWORD=REDIS_PASSWORD, REDIS_HOST=REDIS_HOST, REDIS_PORT=REDIS_PORT)

# Reis Cache
CACHES.update(
    {
        "default": {
            "BACKEND": "django_redis.cache.RedisCache",
             "LOCATION": "redis://{}:{}@{}:{}/4".format(REDIS_USERNAME, REDIS_PASSWORD, REDIS_HOST, REDIS_PORT),
            # 'TIMEOUT': 86400,  # 1天
            "OPTIONS": {
                "CLIENT_CLASS": "django_redis.client.DefaultClient",
                # "CONNECTION_POOL_KWARGS": {"max_connections": 1000},
                "PASSWORD": REDIS_PASSWORD,
            }
        },
        "salt": {
            "BACKEND": "django_redis.cache.RedisCache",
            "LOCATION": "redis://{}:{}@{}:{}/4".format(REDIS_USERNAME, REDIS_PASSWORD, REDIS_HOST, REDIS_PORT),
            # 'TIMEOUT': 3600,  # 1天
            "OPTIONS": {
                "CLIENT_CLASS": "django_redis.client.DefaultClient",
                # "CONNECTION_POOL_KWARGS": {"max_connections": 1000},
                "PASSWORD": REDIS_PASSWORD,
            }
        }
    }
)

CHANNEL_LAYERS = {
    'default': {
        # 'BACKEND': 'asgi_redis.RedisChannelLayer',
        'BACKEND': 'channels_redis.core.RedisChannelLayer',
        'CONFIG': {
            'hosts': ["redis://{}:{}@{}:{}/9".format(REDIS_USERNAME, REDIS_PASSWORD, REDIS_HOST, REDIS_PORT)],
            "symmetric_encryption_keys": [SECRET_KEY],
        },
        # 'ROUTING': 'shell.routing.channel_routing',
    }
}

ASGI_APPLICATION = 'terminal.routing.application'

CORS_ORIGIN_WHITELIST = [
    'http://localhost:8000',
]

# BROKER_URL = 'amqp://opsany:123456.coM@127.0.0.1:5672//'
# BROKER_URL = 'redis://:{REDIS_PASSWORD}@{REDIS_HOST}:{REDIS_PORT}/2'.format(REDIS_PASSWORD=REDIS_PASSWORD, REDIS_HOST=REDIS_HOST, REDIS_PORT=REDIS_PORT)

# BROKER_URL = 'redis://localhost:6379/2'
# CELERY_RESULT_BACKEND = 'redis://127.0.0.1:6379/2'
# CELERY_ACCEPT_CONTENT = ['json']
# CELERY_TASK_SERIALIZER = 'json'
# CELERY_RESULT_SERIALIZER = 'json'

CORS_ALLOW_CREDENTIALS = True

GUACD_HOST = '127.0.0.1'
GUACD_PORT = '4822'
# paas服务器本地路径，
ORI_GUACD_PATH = "/opt/opsany/uploads/guacamole/"
# 对应guacd的路径如下
GUACD_PATH = "/srv/guacamole"
# 堡垒机超时时间，单位:秒
TERMINAL_TIMEOUT = 1800
TERMINAL_PATH = "/opt/opsany/uploads/terminal"
MEDIA_URL = ''
UPLOAD_PATH = "/opt/opsany/"
METRIC_PACKAGE_PATH = "uploads/agent/prom-exporter/"
METRIC_LOGO_PATH = "uploads/control/metric/logo/"
MINION_CACHE_FILE = "uploads/control/minion_cache_file/"
COLLECT_SCRIPT_PATH = "uploads/control/collect/script/"

# Elastic APM
ELASTIC_APM = {
  'ENABLED': 'false',
  'SERVICE_NAME': 'opsany-saas-control',
  'SECRET_TOKEN': 'APM_SECRET_TOKEN',
  'SERVER_URL': 'https://APM_SERVER_HOST:8200',
  'VERIFY_SERVER_CERT': 'false',
  'ENVIRONMENT': 'prod',
}

# Elastic frontend APM
FRONTEND_ELASTIC_APM = {
    'FRONTEND_SERVICE_NAME': 'opsany-saas-control-frontend',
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
