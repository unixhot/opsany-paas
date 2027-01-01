# -*- coding: utf-8 -*-
from django.apps import AppConfig

from bastion.utils.paramiko_patch import apply_paramiko_patch
from bastion.utils.channels_redis_patch import apply_channels_redis_patch


class BastionConfig(AppConfig):
    name = 'bastion'

    def ready(self):
        # 启动时给 paramiko 打补丁，适配老机器（替代手工修改 site-packages/transport.py）
        apply_paramiko_patch()
        # 启动时给 channels-redis 打补丁，兼容 Redis < 5.0（云缓存 4.0.14 无 BZPOPMIN/ZPOPMIN）
        apply_channels_redis_patch()
