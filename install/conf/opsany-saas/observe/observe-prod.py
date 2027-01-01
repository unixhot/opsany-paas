# -*- coding: utf-8 -*-
from config import RUN_VER
if RUN_VER == 'open':
    from blueapps.patch.settings_open_saas import *  # noqa
else:
    from blueapps.patch.settings_paas_services import *  # noqa
from urllib import parse

# 正式环境
RUN_MODE = 'PRODUCT'

# 只对正式环境日志级别进行配置，可以在这里修改
LOG_LEVEL = 'ERROR'

UPLOAD_PATH = "/opt/opsany/"


# MySQL Config
DATABASES.update(
    {
        'default': {
            'ENGINE': 'django.db.backends.mysql',
            'NAME': APP_CODE,  # 数据库名
            'USER': APP_CODE,  # 数据库用户
            'PASSWORD': "MYSQL_OPSANY_OBSERVE_PASSWORD",  # 数据库密码
            'HOST': "MYSQL_SERVER_IP",  # 数据库主机
            'PORT': int("MYSQL_SERVER_PORT"),  # 数据库端口
            'OPTIONS': {
                "init_command": "SET default_storage_engine=INNODB;\
                                 SET sql_mode='STRICT_TRANS_TABLES';",
            }
        },
    }
)

CORS_ALLOW_CREDENTIALS = True

# 单位秒
HOME_PAGE_LAST_TIME = 60 * 15

# Redis Config（cache 使用独立 db=22，不与其它平台共享，避免键名相互串扰。
# 一期没有 celery worker —— saas-ee-init 里 ObserveData.queue 已置 None，
# 镜像 supervisord 也只起 uwsgi；BROKER_URL 保留是为了后续开异步任务时直接用）
REDIS_HOST = "REDIS_SERVER_IP"
REDIS_PORT = "REDIS_SERVER_PORT"
REDIS_USERNAME = parse.quote("REDIS_SERVER_USER")
REDIS_PASSWORD = parse.quote("REDIS_SERVER_PASSWORD")

# Redis Celery AMQP
BROKER_URL = 'redis://{REDIS_USERNAME}:{REDIS_PASSWORD}@{REDIS_HOST}:{REDIS_PORT}/22'.format(REDIS_USERNAME=REDIS_USERNAME, REDIS_PASSWORD=REDIS_PASSWORD, REDIS_HOST=REDIS_HOST, REDIS_PORT=REDIS_PORT)
# base/celery_app.py 读的是 CELERY_BROKER_URL（仓库 config/prod.py 里有、模板里原来漏了）。
# observe 一期没有异步任务（app.yml is_use_celery: False），但仍要定义：
# 缺这一项时 settings 取值抛 AttributeError，而 base 在 INSTALLED_APPS 里会被
# 启动时导入，结果整个 SaaS 起不来。两处都写，避免再依赖单点。
CELERY_BROKER_URL = BROKER_URL
CELERY_RESULT_BACKEND = BROKER_URL

# Redis Cache
CACHES.update(
    {
        "default": {
            "BACKEND": "django_redis.cache.RedisCache",
            "LOCATION": "redis://{}:{}@{}:{}/22".format(REDIS_USERNAME, REDIS_PASSWORD, REDIS_HOST, REDIS_PORT),
             # 'TIMEOUT': 86400,  # 1天
            "OPTIONS": {
                "CLIENT_CLASS": "django_redis.client.DefaultClient",
            }
        }
    },
)

# ---------------------------------------------------------------------------
# ClickHouse 遥测数据存储（只读查询账号，写入走网关 Collector）
#
# 🔴 变量名必须是 CLICKHOUSE_*（没有 OBSERVE_ 前缀）：
#    apm/clickhouse.py 读的是 settings.CLICKHOUSE_HOST / _HTTP_PORT / _USER /
#    _PASSWORD / _DATABASE。早期这里写成 OBSERVE_CLICKHOUSE_*，代码一处都没读，
#    生产环境于是回退到 config/default.py 的 127.0.0.1:8123 + 空密码 ——
#    SaaS 容器里没有 ClickHouse，所有链路 / 日志 / 指标查询全部失败。
# 由 saas-ee-install.sh / opsany-ee-update.sh 等安装时 sed 替换
# ---------------------------------------------------------------------------
CLICKHOUSE_HOST = "OBSERVE_CLICKHOUSE_HOST_VALUE"
CLICKHOUSE_HTTP_PORT = "OBSERVE_CLICKHOUSE_HTTP_PORT_VALUE"
CLICKHOUSE_USER = "observe_reader"
CLICKHOUSE_PASSWORD = "OBSERVE_READER_PASSWORD"
CLICKHOUSE_DATABASE = "observe"
# DDL 专用账号：数据保留策略要执行 ALTER TABLE ... MODIFY TTL，只读账号没有权限。
# observe_admin 由 conf/clickhouse/users.xml 定义（readonly=0 / allow_ddl=1 /
# GRANT ALTER ON observe.*）。留空则回退只读账号，此时保存保留策略会返回
# ClickHouse 权限错误（代码会把 CH 原始报错透出，不会静默失败）。
CLICKHOUSE_ADMIN_USER = "observe_admin"
CLICKHOUSE_ADMIN_PASSWORD = "OBSERVE_ADMIN_PASSWORD"

# ---------------------------------------------------------------------------
# Kubernetes 采集器接入
# 平台不直连客户集群，只生成 YAML 交给用户 apply，因此必须告诉平台
# 「客户集群该往哪个地址推数据」以及「用哪个镜像拉采集器」。
#   INGEST_ENDPOINT：nginx 暴露的 OTLP/HTTP 入口，客户集群必须网络可达，
#                    不能写 127.0.0.1（容器内回环）也不能写 localhost。
#   AGENT_IMAGE   ：默认取 OpsAny 私有仓库（客户内网拉不到 docker.io）。
# 由 saas-ee-install.sh / opsany-ee-k8s-install.sh 安装时 sed 替换。
# ---------------------------------------------------------------------------
OBSERVE_INGEST_ENDPOINT = "OBSERVE_INGEST_ENDPOINT_VALUE"
OBSERVE_AGENT_IMAGE = "OBSERVE_AGENT_IMAGE_VALUE"
OBSERVE_K8S_NAMESPACE = "observe-system"

# ---------------------------------------------------------------------------
# 平台自监控
# 可观测平台自身也是 Django 应用，把链路与错误日志推给自己的网关，形成闭环：
#   「应用监控 → 应用列表」能看到 opsany-saas-observe（环境 production）
#   「日志中心」能按服务名检索平台自身的 ERROR 日志
# ENDPOINT 由安装/升级脚本 sed 成 http://<平台IP>:4318（容器内不能用 127.0.0.1）；
# 置空则完全关闭自监控，不影响业务。
# ---------------------------------------------------------------------------
OBSERVE_OTEL_ENDPOINT = "OBSERVE_OTEL_ENDPOINT_VALUE"
OBSERVE_OTEL_SERVICE_NAME = "opsany-saas-observe"
OBSERVE_OTEL_ENV = "production"
OBSERVE_OTEL_SAMPLE_RATIO = "1.0"
OBSERVE_OTEL_LOGS = True
OBSERVE_OTEL_LOG_LEVEL = "ERROR"

# ---------------------------------------------------------------------------
# 拨测：采集器到 blackbox-exporter 的地址
# Docker 部署默认 127.0.0.1:19115（宿主机映射端口）；Kubernetes 部署填
# opsany-observe-blackbox-exporter:9115。由安装/升级脚本 sed 替换。
# ---------------------------------------------------------------------------
OBSERVE_BLACKBOX_ADDR = "OBSERVE_BLACKBOX_ADDR_VALUE"

# ---- CORS 收紧：生产同源部署，禁止任意源携带凭据（缺陷 D-01）----
CORS_ALLOW_ALL_ORIGINS = False
CORS_ORIGIN_ALLOW_ALL = False      # 旧名兼容：django-cors-headers 4.7 仍会读取该别名
CORS_ALLOWED_ORIGINS = ()
CORS_ORIGIN_WHITELIST = ()
CORS_ALLOW_CREDENTIALS = False
