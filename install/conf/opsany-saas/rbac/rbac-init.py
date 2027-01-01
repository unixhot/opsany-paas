# -*- coding: utf-8 -*-
from __future__ import absolute_import

__all__ = ['celery_app', 'RUN_VER', 'APP_CODE', 'SECRET_KEY', 'BK_URL', 'PAAS_ESB_URL', 'PAAS_LOGIN_URL', 'BASE_DIR', 'ESB_BASE_URL']

import os

# This will make sure the app is always imported when
# Django starts so that shared_task will use this app.
from blueapps.core.celery import celery_app

# SaaS运行版本，如非必要请勿修改
RUN_VER = 'open'
# SaaS应用ID
APP_CODE = 'rbac'
# SaaS安全密钥，注意请勿泄露该密钥
SECRET_KEY = "RBAC_SECRET_KEY"
# SaaS平台URL
BK_URL = "https://DOMAIN_NAME"
PAAS_ESB_URL = "http://LOCAL_IP:8002"
PAAS_LOGIN_URL = 'http://LOCAL_IP:8003'
BK_PAAS_URL = BK_URL
ESB_BASE_URL = BK_URL
UPLOAD_PATH = "/opt/opsany/"
# 工作台首页默认用户图标路径
DEFAULT_USER_ICON = "uploads/workbench/user_icon/edfb99ee-08d6-41b8-ac5f-117fb86b0912.png"

# 默认语言和默认主题
DEFAULT_LANGUAGE = "chinese_simplified"
DEFAULT_THEME = "theme-default"

# Build paths inside the project like this: os.path.join(BASE_DIR, ...)
BASE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(
    __file__)))

# ---------------------------------------------------------------------------
# celery beat 时区补丁（USE_TZ=False 专用）
# 🔴 celery 5 的 `app.now()` 返回 **aware** datetime，而 django-celery-beat 的
#    ModelEntry._default_now() 直接用它 → USE_TZ=False 的 MySQL 拒收：
#      "MySQL backend does not support timezone-aware datetimes when USE_TZ is False"
#    → beat 每次写 last_run_at 就抛异常、进程退出（rbac 2026-10-19 实测：
#      每 3 分 02 秒 `exited (exit status 1)` 一次，3 分钟 ≈ DatabaseScheduler
#      的 sync_every=180s —— 第二次 sync 后写库时崩，last_run 永远停在旧值，
#      定时任务全部静默失效）。
#
# 🔴 必须写 **本地 naive（datetime.now()）**，不能写 utcnow()：
#    本项目 CELERY_ENABLE_UTC = False，celery 的 maybe_make_aware() 对 naive
#    按**本地时区**解释；写 utcnow 会早 8 小时 → is_due 永远 True → beat 忙循环、
#    CPU 爆表（cmdb 实测日志 2 分钟写满 10MB）。
#      · 无补丁（aware）→ 写库报错 → 崩（rbac / cmp）
#      · utcnow → 能写库但早 8h → 忙循环（cmdb 早期）
#      · now() → 正确（cmdb / workbench / cmp 现网验证）
#    ⚠️ 本地环境测不出来（maybe_make_aware 分支不同），验证必须进容器。
#    ⚠️ 不要打开 USE_TZ；也不要用 DJANGO_CELERY_BEAT_TZ_AWARE=False。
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
