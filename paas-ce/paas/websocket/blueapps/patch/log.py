# -*- coding: utf-8 -*-
import os
import sys

from blueapps.conf.default_settings import BASE_DIR, APP_CODE


def _is_celery_process():
    """
    判断当前进程是 celery worker 还是 celery beat。

    celery 5 的启动方式是 ``python3 -m celery --app config worker|beat``
    （见 supervisor 里的 <app>_celery / <app>_beat），也兼容老式
    ``manage.py celery worker``。billiard fork 出的子进程会继承 sys.argv，
    因此任务代码里调用本函数同样成立。

    这两个进程的日志由 supervisor 的 stdout_logfile + redirect_stderr 统一
    收进 celery.log / celery-beat.log，所以不需要、也不应该再往 <app>.log
    写一份：否则同一个任务的输出会在两个文件里各出现一次，而 worker 与 web
    两个进程同时写同一个轮转文件，轮转时还容易丢日志。
    """
    argv = [arg.lower() for arg in sys.argv]
    # 老式 django-celery 的命令名，整词命中即是 celery 进程
    if 'celeryd' in argv or 'celerybeat' in argv:
        return True
    if not any('celery' in arg for arg in argv):
        return False
    # 必须整词匹配：`manage.py migrate django_celery_beat --check` 这类参数
    # 里也含 celery / beat 字样，用子串匹配会把它误判成 beat 进程
    return 'worker' in argv or 'beat' in argv


def get_paas_v2_logging_config_dict(is_local, bk_log_dir, log_level):
    """
    日志V2对外版设置
    """

    app_code = os.environ.get('APP_ID', APP_CODE)

    # 设置日志文件夹路径
    if is_local:
        log_dir = os.path.join(os.path.dirname(BASE_DIR), 'logs', app_code)
    else:
        log_dir = os.path.join(os.path.join(bk_log_dir, app_code))

    # 如果日志文件夹不存在则创建,日志文件存在则延用
    if not os.path.exists(log_dir):
        os.makedirs(log_dir, exist_ok=True)

    # celery worker / beat 里，应用日志只走 stderr（supervisor 收进 celery.log
    # / celery-beat.log），格式不变；不再重复落 <app>.log。
    # uwsgi 等 web 进程不受影响，仍旧写 <app>.log。
    app_handlers = ['console_verbose'] if _is_celery_process() else ['root']

    return {
        'version': 1,
        'disable_existing_loggers': False,
        'formatters': {
            'simple': {
                'format': '%(levelname)s %(message)s \n',
            },
            'verbose': {
                'format': '%(levelname)s [%(asctime)s] %(pathname)s '
                          '%(lineno)d %(funcName)s %(process)d %(thread)d '
                          '\n \t %(message)s \n',
                'datefmt': '%Y-%m-%d %H:%M:%S',
            },
        },
        'handlers': {
            'component': {
                'class': 'logging.handlers.RotatingFileHandler',
                'formatter': 'verbose',
                'filename': os.path.join(log_dir, 'component.log'),
                'maxBytes': 1024 * 1024 * 10,
                'backupCount': 5
            },
            'console': {
                'level': 'DEBUG',
                'class': 'logging.StreamHandler',
                'formatter': 'simple'
            },
            # 仅 celery worker / beat 使用：格式与文件 handler 完全一致，
            # 只是输出到 stderr，由 supervisor 收进 celery.log。
            'console_verbose': {
                'level': 'DEBUG',
                'class': 'logging.StreamHandler',
                'formatter': 'verbose'
            },
            'null': {
                'level': 'DEBUG',
                'class': 'logging.NullHandler',
            },
            'root': {
                'class': 'logging.handlers.RotatingFileHandler',
                'formatter': 'verbose',
                'filename': os.path.join(log_dir, '%s.log' % app_code),
                'maxBytes': 1024 * 1024 * 10,
                'backupCount': 5
            },
            'wb_mysql': {
                'class': 'logging.handlers.RotatingFileHandler',
                'formatter': 'verbose',
                'filename': os.path.join(log_dir, 'wb_mysql.log'),
                'maxBytes': 1024 * 1024 * 4,
                'backupCount': 5
            },
        },
        'loggers': {
            # V2旧版开发框架使用的logger
            'component': {
                'handlers': ['component'],
                'level': 'WARNING',
                'propagate': True,
            },
            'django': {
                'handlers': ['null'],
                'level': 'INFO',
                'propagate': True,
            },
            'django.server': {
                'handlers': ['console'],
                'level': log_level,
                'propagate': True,
            },
            'django.request': {
                'handlers': ['console'],
                'level': 'ERROR',
                'propagate': True,
            },
            'django.db.backends': {
                'handlers': ['wb_mysql'],
                'level': log_level,
                'propagate': True,
            },
            'root': {
                'handlers': app_handlers,
                'level': log_level,
                'propagate': True,
            },

            # V3新版使用的日志
            # 🔴 celery 的日志必须交给 celery 自己的 logging（supervisor 用
            #    stdout_logfile + redirect_stderr 收进 celery.log / celery-beat.log）。
            #    这里**不能**再挂 Django 的文件 handler：celery.worker / celery.beat
            #    会沿 logger 层级冒泡到 'celery'，一旦挂上 'root' 就把 worker/beat 日志
            #    写进 <app>.log（cmdb.log 之类），supervisor 指定的 celery 日志反而缺内容。
            'celery': {
                'handlers': ['console'],
                'level': log_level,
                # 必须 False：console 已把日志打到 stderr（supervisor 收走），
                # 再冒泡到 root 会与 <app>.log 重复一遍。
                'propagate': False,
            },
            'blueapps': {
                'handlers': app_handlers,
                'level': log_level,
                'propagate': True,
            },
            'app': {
                'handlers': app_handlers,
                'level': log_level,
                'propagate': True,
            }
        }
    }
