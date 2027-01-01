# -*- coding: utf-8 -*-
"""
Copyright © 2012-2020 OpsAny. All Rights Reserved. 

需要配置和开发中心一致的SECRET_KEY，会记录在paas_app表中的auth_token字段。
"""


from __future__ import absolute_import

__all__ = ['celery_app', 'RUN_VER', 'APP_CODE', 'SECRET_KEY', 'BK_URL', 'PAAS_ESB_URL', 'PAAS_LOGIN_URL', 'BASE_DIR']

import os

# This will make sure the app is always imported when
# Django starts so that shared_task will use this app.
from blueapps.core.celery import celery_app

# app 基本信息

# SaaS运行版本，如非必要请勿修改
RUN_VER = 'open'
# SaaS应用ID
APP_CODE = 'cmdb'
# SaaS安全密钥，注意请勿泄露该密钥
SECRET_KEY = "CMDB_SECRET_KEY"
# 开发中心URL
BK_URL = "https://DOMAIN_NAME"
PAAS_ESB_URL = "http://LOCAL_IP:8002"
PAAS_LOGIN_URL = "http://LOCAL_IP:8003"
# Upload目录
UPLOAD_PATH = "/opt/opsany"
# 默认头像
DEFAULT_USER_ICON = "uploads/workbench/user_icon/edfb99ee-08d6-41b8-ac5f-117fb86b0912.png"

# Build paths inside the project like this: os.path.join(BASE_DIR, ...)
BASE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(
    __file__)))


DEFAULT_LANGUAGE = "chinese_simplified"
DEFAULT_THEME = "theme-default"

# ---------------------------------------------------------------------------
# celery beat 时区补丁（USE_TZ=False 专用）
# 🔴 django-celery-beat 的 ModelEntry._default_now() 默认返回 aware datetime，
#    而本项目 USE_TZ=False，MySQL 后端拒绝写入：
#      "MySQL backend does not support timezone-aware datetimes when USE_TZ is False"
#
# 🔴 必须写 **本地 naive（datetime.now()）**，绝不能写 utcnow()。
#    本项目 CELERY_ENABLE_UTC = False，celery 的 schedule.maybe_make_aware()
#    遇到 naive 时会**按本地时区解释**，于是：
#      · 存 utcnow 的 14:54 → 被当成 14:54+08:00 → 比真实时间早 8 小时
#        → remaining 恒为负 → is_due 永远 True → beat 不 sleep、疯狂派发，
#        worker 打满、CPU 爆表（cmdb 2026-10-19 实测：每秒数十次派发，
#        应用日志 2 分钟写满 10MB）。
#      · 存 now() 的 22:54 → 22:54+08:00 → 判定正常。
#    生产容器内实测（is_due 的入参 = last_run_at）：
#      now()-20s → due=False next=40 ｜ now()-90s → due=True ｜ utcnow()-20s → due=True ✗
#
#    ⚠️ 这个 bug 在本地环境测不出来：本地 CELERY_ENABLE_UTC 未初始化时
#        maybe_make_aware 走的是「naive 当 UTC」，结论正好相反。
#       **验证必须进容器**：docker exec -w /opt/opsany/<app> ... python -c "..."。
#    ⚠️ 不要打开 USE_TZ（库里时间字段全是 naive，改了全偏 8 小时）；
#    ⚠️ 也不要用 DJANGO_CELERY_BEAT_TZ_AWARE=False（会让 crontab 丢时区语义）。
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
