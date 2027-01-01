# -*- coding: utf-8 -*-
from __future__ import absolute_import

__all__ = ['celery_app', 'RUN_VER', 'APP_CODE', 'SECRET_KEY', 'BK_URL', 'PAAS_ESB_URL', 'PAAS_LOGIN_URL', 'BASE_DIR', 'UPLOAD_PATH', 'ENV_URL']

import os

# This will make sure the app is always imported when
# Django starts so that shared_task will use this app.
from blueapps.core.celery import celery_app

# app 基本信息

# SaaS运行版本，如非必要请勿修改
RUN_VER = 'open'
# SaaS应用ID
APP_CODE = 'workbench'
# SaaS安全密钥，注意请勿泄露该密钥
SECRET_KEY = "WORKBENCH_SECRET_KEY"
# SaaS平台URL
BK_URL = "https://DOMAIN_NAME"
PAAS_ESB_URL = "http://LOCAL_IP:8002"
PAAS_LOGIN_URL = 'http://LOCAL_IP:8003'
# Upload路径
UPLOAD_PATH = "/opt/opsany/"
# 运行环境URL
url = {"development": "", "production": "o", "testing": "t"}
ENV_URL = url.get(os.getenv("BK_ENV", "testing"))
# COOKIE有效时间需要和Login保持一致
BK_COOKIE_AGE = 60 * 60 * 24

# Build paths inside the project like this: os.path.join(BASE_DIR, ...)
BASE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(
    __file__)))

DEFAULT_LANGUAGE = "chinese_simplified"
DEFAULT_THEME = "theme-default"

# ---------------------------------------------------------------------------
# celery beat 时区补丁（USE_TZ=False 专用）
# 🔴 django-celery-beat 的 ModelEntry._default_now() 默认返回
#    `datetime.now(app.timezone)`（**aware**），而本项目 USE_TZ=False，
#    MySQL 后端拒绝写入 aware datetime：
#      "MySQL backend does not support timezone-aware datetimes when USE_TZ is False"
#    改回 `datetime.now()`（**本地** naive；本项目 CELERY_ENABLE_UTC=False，写库是 naive；dcb 的 is_due 用
#    maybe_make_aware 时把 naive 当 UTC，再 astimezone(TIME_ZONE)，
#    与 TzAwareCrontab(Asia/Shanghai) 配合，任务仍按本地时间执行。
#    ⚠️ 不要改成打开 USE_TZ：库里时间字段全是 naive，改了所有时间会偏 8 小时。
#    ⚠️ 也不要设 DJANGO_CELERY_BEAT_TZ_AWARE=False：crontab 会丢时区语义，任务偏移 8 小时。
#    放在 beat_init 信号里，避免 settings 加载阶段触发 app registry。
# ---------------------------------------------------------------------------

try:
    from datetime import datetime as _datetime  # noqa: E402

    from celery.signals import beat_init as _beat_init  # noqa: E402
except ImportError:  # pragma: no cover - 无 celery 的平台
    _beat_init = None

if _beat_init is not None:

    @_beat_init.connect
    def _patch_beat_naive_datetime(**_kwargs):
        """把 ModelEntry 的默认当前时间改成 naive，避免 USE_TZ=False 下写库报错。"""
        try:
            from django_celery_beat.schedulers import ModelEntry
        except Exception:  # pragma: no cover - 未装 dcb 或 dcb 未注册进 INSTALLED_APPS
            return

        # 🔴 必须是本地时间：写 utcnow 会早 8 小时 -> is_due 永远 True -> beat 忙循环。
        ModelEntry._default_now = lambda self: _datetime.now()
