# -*- coding: utf-8 -*-
from __future__ import absolute_import

__all__ = ['celery_app', 'RUN_VER', 'APP_CODE', 'SECRET_KEY', 'BK_URL', 'BASE_DIR', 'UPLOAD_PATH', 'DEFAULT_USER_ICON', 'PAAS_ESB_URL', 'PAAS_LOGIN_URL']

import os

# This will make sure the app is always imported when
# Django starts so that shared_task will use this app.
from blueapps.core.celery import celery_app

# app 基本信息

# SaaS运行版本，如非必要请勿修改
RUN_VER = 'open'
# SaaS应用ID
APP_CODE = 'prom'
# SaaS安全密钥，注意请勿泄露该密钥
SECRET_KEY = "PROM_SECRET_KEY"
# SaaS平台URL
BK_URL = "https://DOMAIN_NAME"
PAAS_ESB_URL = "http://LOCAL_IP:8002"
PAAS_LOGIN_URL = "http://LOCAL_IP:8003"

if 'BKPAAS_ENVIRONMENT' in os.environ:
    ENVIRONMENT = os.getenv('BKPAAS_ENVIRONMENT', 'dev')
# V2判断环境的环境变量为BK_ENV
else:
    PAAS_V2_ENVIRONMENT = os.environ.get('BK_ENV', 'development')
    ENVIRONMENT = {
        'development': 'dev',
        'testing': 'stag',
        'production': 'prod',
    }.get(PAAS_V2_ENVIRONMENT)

# 附件根路径（prom 的 heartbeat 目录、alert rules 都落在 UPLOAD_PATH 下）
# 🔴 SaaS 侧 config/default.py 是 `from config import UPLOAD_PATH`，模板缺这一项时
#    挂载覆盖后直接 ImportError: cannot import name 'UPLOAD_PATH' from 'config'
UPLOAD_PATH = "/opt/opsany/"

# 工作台首页默认用户图标路径
DEFAULT_USER_ICON = "uploads/workbench/user_icon/edfb99ee-08d6-41b8-ac5f-117fb86b0912.png"

# Build paths inside the project like this: os.path.join(BASE_DIR, ...)
BASE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(
    __file__)))

DEFAULT_LANGUAGE = "chinese_simplified"
DEFAULT_THEME = "theme-default"


# ---------------------------------------------------------------------------
# celery beat 时区补丁（USE_TZ=False 专用，celery 3 -> 5 升级后必须）
#
# 🔴 django-celery-beat 的 ModelEntry._default_now() 默认返回
#    `datetime.now(self.app.timezone)`（**aware**），而本项目 USE_TZ=False，
#    MySQL 后端拒收 aware datetime：
#      "MySQL backend does not support timezone-aware datetimes when USE_TZ is False"
#    后果：beat 每派发一次任务、写 last_run_at 就抛异常 -> 进程退出 ->
#    supervisor 拉起 -> 再崩，形成崩溃循环；last_run_at 永远 NULL、
#    total_run_count 永远 0，周期任务实际从未执行过。
#
# 🔴 必须写**本地 naive**（datetime.now()），不能写 utcnow()：
#    CELERY_ENABLE_UTC=False 时 celery 的 maybe_make_aware() 对 naive 按本地解释，
#    写 utcnow 会早 8 小时 -> is_due 永远 True -> beat 忙循环、CPU 爆表（cmdb 实测）。
#
#    ⚠️ 不要打开 USE_TZ（库里时间字段全是 naive，改了所有时间会偏 8 小时）；
#    ⚠️ 也不要设 DJANGO_CELERY_BEAT_TZ_AWARE=False（crontab 会丢时区语义）。
#    放在 beat_init 信号里，避免 settings 加载阶段触发 app registry。
#
# ⚠️ 这里用 try/except 包住 import：bastion / kbase 明确不装 celery（无 worker、
#    无 beat），log 有 celery 但不装 django-celery-beat。裸 import 会让这些平台的
#    uwsgi 在加载 settings 时直接 ImportError 起不来。缺依赖时静默跳过，
#    没装 beat 就永远走不到补丁逻辑，对启动零影响。
# ---------------------------------------------------------------------------
try:
    from datetime import datetime as _datetime

    from celery.signals import beat_init as _beat_init
except ImportError:  # pragma: no cover - 无 celery 的平台（bastion / kbase）
    _beat_init = None

if _beat_init is not None:

    @_beat_init.connect
    def _patch_beat_naive_datetime(**_kwargs):
        """把 ModelEntry 的默认当前时间改成 naive，避免 USE_TZ=False 下写库报错。"""
        try:
            from django_celery_beat.schedulers import ModelEntry
        except Exception:  # pragma: no cover - 未装 dcb（log）或 dcb 未注册进 INSTALLED_APPS（repo）
            return

        # 🔴 必须是本地时间：写 utcnow 会早 8 小时 -> is_due 永远 True -> beat 忙循环。
        ModelEntry._default_now = lambda self: _datetime.now()
