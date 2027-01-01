# -*- coding: utf-8 -*-
from __future__ import absolute_import

__all__ = ['celery_app', 'RUN_VER', 'APP_CODE', 'SECRET_KEY', 'BK_URL', 'PAAS_ESB_URL', 'PAAS_LOGIN_URL', 'BASE_DIR', 'ENVIRONMENT', 'UPLOAD_PATH']

import os

# This will make sure the app is always imported when
# Django starts so that shared_task will use this app.
from blueapps.core.celery import celery_app

# app 基本信息

# SaaS运行版本，如非必要请勿修改
RUN_VER = 'open'
# SaaS应用ID
APP_CODE = 'job'
# SaaS安全密钥，注意请勿泄露该密钥
SECRET_KEY = "JOB_SECRET_KEY"
# 开发中心URL
BK_URL = "https://DOMAIN_NAME"
PAAS_ESB_URL = "http://LOCAL_IP:8002"
PAAS_LOGIN_URL = "http://LOCAL_IP:8003"
# Upload目录
UPLOAD_PATH = "/opt/opsany"
# Salt配置
FILE_ROOT = "/srv/salt/"
# Salt配置
PILLAR_ROOT = "/srv/pillar/"
# Ansible配置
PLAYBOOK_ROOT = "/srv/playbook/"
# Ansible配置
INVSCRIPT_FILE = "/opt/opsany/uploads/invscript.py"

# 默认头像
DEFAULT_USER_ICON = "uploads/workbench/user_icon/edfb99ee-08d6-41b8-ac5f-117fb86b0912.png"

# Build paths inside the project like this: os.path.join(BASE_DIR, ...)
BASE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(
    __file__)))


DEFAULT_LANGUAGE = "chinese_simplified"
DEFAULT_THEME = "theme-default"


# ---------------------------------------------------------------------------
# celery 5 + django-celery-beat 定时作业的三个补丁（挂载到容器 config/__init__.py）
#
# 注：本文件是挂载到容器 config/__init__.py 的，改仓库 config/__init__.py 不生效。
#
# ⚠️ 所有信号连接都必须 weak=False + dispatch_uid：
#    Django 的 Signal.connect 默认 weak=True，receiver 用弱引用保存。config 模块
#    在 settings 加载期被 import、后续又被按包名再取一次时，前一个模块对象会被回收，
#    receiver 变成 dead weakref —— 信号照常 send，补丁却静默不执行。
#    实测 `connection_created.receivers` 里就是 `<weakref; dead>`。
#
# 补丁一：ModelEntry._default_now 用本地 naive
#   USE_TZ=False 时 dcb 默认返回 aware datetime，写库报
#   "MySQL backend does not support timezone-aware datetimes"；
#   但也不能用 utcnow()——TZ=Asia/Shanghai 下早 8 小时会让 is_due 恒真、beat 忙循环。
#
# 补丁二：ModelEntry.is_due 按本地时区折算 last_run_at
#   dcb 2.8 的 is_due 用 maybe_make_aware(last_run_at)，naive 默认当 UTC，
#   再 astimezone(本地) 等于整体 +8 小时：cron `* * * * *` 变成每 8 小时才跑一次，
#   执行时刻还逐次漂移 1 分钟（实测 remaining_estimate = 5:24:25）。
#
# 补丁三：CrontabSchedule.save 兜底时区
#   dcb 的 timezone 字段默认值取自
#     getattr(settings, "%s_TIMEZONE" % current_app.namespace)
#   blueapps 建 celery app 时没设 namespace（实测 None），拼出 "None_TIMEZONE"，
#   getattr 抛 AttributeError 后兜底返回 'UTC'。界面新建定时作业走
#   `CrontabSchedule.objects.update_or_create(minute=..., hour=...)` 不传 timezone，
#   新行落成 UTC 后 cron 被按 UTC 解释（`* * * * *` 要等 7 小时 36 分才到期）。
#   该字段是 timezone_field.TimeZoneField，重写了 get_default，改 field.default 无效，
#   所以在 save() 上兜底：时区为空或为 UTC 时改写成本地时区。
#   ⚠️ 存量 UTC 行不会被自动改写，升级后需执行一次：
#     UPDATE django_celery_beat_crontabschedule SET timezone='Asia/Shanghai'
#       WHERE timezone='UTC';
# ---------------------------------------------------------------------------

try:
    from datetime import datetime as _opsany_datetime  # noqa: E402

    from celery.signals import beat_init as _opsany_beat_init  # noqa: E402
    from celery.signals import worker_init as _opsany_worker_init  # noqa: E402
except ImportError:  # pragma: no cover - 无 celery 的平台
    _opsany_beat_init = None
    _opsany_worker_init = None


def _opsany_patch_default_now():
    """把 ModelEntry 的默认当前时间改成本地 naive（幂等）。"""
    try:
        from django_celery_beat.schedulers import ModelEntry
    except Exception:  # pragma: no cover - 未装 dcb 或 dcb 未注册进 INSTALLED_APPS
        return

    # 🔴 必须是本地时间：写 utcnow 会早 8 小时 -> is_due 永远 True -> beat 忙循环。
    ModelEntry._default_now = lambda self: _opsany_datetime.now()


def _opsany_patch_is_due():
    """patch ModelEntry.is_due：naive 一律按 settings.TIME_ZONE aware 化。"""
    import math

    from celery import schedules as _schedules
    from celery.utils.time import is_naive as _is_naive
    from django.utils import timezone as _dj_timezone

    try:
        from django_celery_beat.schedulers import NEVER_CHECK_TIMEOUT as _never
        from django_celery_beat.schedulers import ModelEntry
    except Exception:  # pragma: no cover
        return

    def _localize(dt):
        if dt is None:
            return None
        if _is_naive(dt):
            return _dj_timezone.make_aware(dt, _dj_timezone.get_current_timezone())
        return dt

    def _is_due(self):
        if not self.model.enabled:
            return _schedules.schedstate(False, 5.0)

        if self.model.start_time is not None:
            now = _localize(self._default_now())
            start_time = _localize(self.model.start_time)
            if now < start_time:
                delay = int(math.ceil((start_time - now).total_seconds()))
                return _schedules.schedstate(False, delay)

        if self.model.expires is not None:
            now = self._default_now()
            expires = self.model.expires
            if _is_naive(now) and not _is_naive(expires):
                expires = _dj_timezone.make_naive(expires, _dj_timezone.get_current_timezone())
            elif _is_naive(expires) and not _is_naive(now):
                now = _localize(now)
            if now >= expires:
                self._disable(self.model)
                return _schedules.schedstate(False, _never)

        if (self.model.one_off and self.model.enabled
                and self.model.total_run_count > 0):
            self.model.enabled = False
            self.model.total_run_count = 0
            self.model.no_changes = False
            self.model.save()
            return _schedules.schedstate(False, _never)

        return self.schedule.is_due(_localize(self.last_run_at))

    ModelEntry.is_due = _is_due


def _opsany_patch_crontab_tz(*_args, **_kwargs):
    """CrontabSchedule 落库时把空/UTC 时区改写成本地时区（幂等）。

    注意签名必须收 `**_kwargs`：celery 的 Signal.connect 会校验
    「receiver must accept keyword arguments」，无参函数直接抛 ValueError。
    """
    try:
        from django.conf import settings
        from django_celery_beat.models import CrontabSchedule

        if getattr(CrontabSchedule, "_opsany_tz_patched", False):
            return

        tz_name = getattr(settings, "TIME_ZONE", None) or "Asia/Shanghai"
        _orig_save = CrontabSchedule.save

        def _save(self, *args, **kwargs):
            try:
                current = str(self.timezone or "")
            except Exception:
                current = ""
            if current in ("", "UTC"):
                self.timezone = tz_name
            return _orig_save(self, *args, **kwargs)

        CrontabSchedule.save = _save
        CrontabSchedule._opsany_tz_patched = True
    except Exception:  # settings 未就绪 / dcb 未注册时下次再试
        pass


def _opsany_apply_beat_fix(*_args, **_kwargs):
    _opsany_patch_default_now()
    _opsany_patch_is_due()
    _opsany_patch_crontab_tz()


if _opsany_beat_init is not None:
    _opsany_beat_init.connect(_opsany_apply_beat_fix, weak=False,
                              dispatch_uid="opsany_beat_fix")

if _opsany_worker_init is not None:
    # worker 不参与调度，但 crontab 时区兜底要一致
    _opsany_worker_init.connect(_opsany_patch_crontab_tz, weak=False,
                                dispatch_uid="opsany_worker_crontab_tz")

# uwsgi 不发 beat_init / worker_init：用第一次建 DB 连接触发（一定早于写 crontab 行）
try:
    from django.db.backends.signals import connection_created as _opsany_conn_created
except ImportError:  # pragma: no cover
    _opsany_conn_created = None

if _opsany_conn_created is not None:
    _opsany_conn_created.connect(_opsany_patch_crontab_tz, weak=False,
                                 dispatch_uid="opsany_conn_crontab_tz")
