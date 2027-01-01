# -*- coding: utf-8 -*-

from conf.default import LOGGING

# Debug
DEBUG = False

# Log settings
LOG_LEVEL = 'ERROR'

LOGGING.update(**{
    'loggers': {
        'django': {
            'handlers': ['null'],
            'level': LOG_LEVEL,
            'propagate': True,
        },
        'django.request': {
            'handlers': ['console'],
            'level': LOG_LEVEL,
            'propagate': True,
        },
        'root': {
            'handlers': ['root'],
            'level': LOG_LEVEL,
            'propagate': True,
        },
        'django.db.backends': {
            'handlers': ['wb_mysql'],
            'level': LOG_LEVEL,
            'propagate': True,
        },
    },
})

# use the static root 'static' in production envs
if not DEBUG:
    STATIC_ROOT = 'static'

# For Nginx
SITE_URL = "/login/"
STATIC_URL = "/static/"

# Database
DATABASES = {
    'default': {
        'ENGINE': 'django.db.backends.mysql',   # 默认用mysql
        'NAME': 'opsany_paas',
        'USER': 'opsany',
        'PASSWORD': 'MYSQL_OPSANY_PASSWORD',
        'HOST': 'MYSQL_SERVER_IP',
        'PORT': 'MYSQL_SERVER_PORT',
    }
}

# Init User
USERNAME = 'admin'
PASSWORD = 'admin'

# Inner domain
PAAS_INNER_DOMAIN = 'LOCAL_IP'
HTTP_SCHEMA = 'https'

# Cookie
BK_COOKIE_DOMAIN = ''
# 🔴 必须为 False。login 前端 static/js/csrftoken.js 同样是从 document.cookie
#    读 bk_csrftoken 再写进 X-CSRFToken 头的；开启 HttpOnly 后 JS 读不到该 cookie，
#    login 页面里的所有 AJAX POST 都会被 CSRF 中间件拒绝（403）。
#    与 paas 的 settings_production.py.paas 保持一致。
CSRF_COOKIE_HTTPONLY = False
CSRF_TRUSTED_ORIGINS = [
    'https://DOMAIN_NAME',
    'https://LOCAL_IP',
    'http://DOMAIN_NAME',
    'http://LOCAL_IP',
]

# Secret Key（安装脚本强制替换为随机值；保留占位符时生产启动会拒绝）
SECRET_KEY = '__REPLACE_AT_INSTALL_LOGIN_SECRET_KEY__'

# ESB Token（安装脚本强制替换为随机值；保留占位符时生产启动会拒绝）
ESB_TOKEN = '__REPLACE_AT_INSTALL_ESB_TOKEN__'
RBAC_APP_SECRET = "RBAC_SECRET_KEY"
