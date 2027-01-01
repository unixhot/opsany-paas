# -*- coding: utf-8 -*-
"""清理已下线的 ESB 系统，并统一系统接口负责人（升级路径专用，幂等）。

背景：`sync_system_and_channel_data` 只做 upsert，不会删除「配置里已经没有」的
系统 —— 所以 log / DASHBOARD / AUTO 这些下线系统会一直留在老环境的库里，
ESB 的「系统管理」页面继续展示。另外该系统命令只同步 label / remark /
interface_admin 三个字段，而 conf.py 里没有 interface_admin，负责人在升级路径
上永远是历史值（huxingqi / xiongqianyuan 等）。

本命令做两件事：
  1. 删除已下线系统（连同它的通道；esb_channel.component_system_id 只是整数列，
     没有外键级联，必须手工删，否则留下孤儿通道）；
  2. 把所有系统的 interface_admin 统一为 admin。

用法：
    python manage.py prune_esb_systems --dry-run   # 只看会删什么
    python manage.py prune_esb_systems             # 实际执行
"""

from django.core.management.base import BaseCommand

from esb.bkcore.models import ComponentSystem, ESBChannel

# 已下线的系统（name 大小写不敏感匹配）
LEGACY_SYSTEMS = ('AUTO', 'DASHBOARD', 'log')

# 统一的系统接口负责人
UNIFIED_ADMIN = 'admin'


class Command(BaseCommand):
    help = '删除已下线的 ESB 系统（连同通道），并把系统接口负责人统一为 admin'

    def add_arguments(self, parser):
        parser.add_argument('--dry-run', action='store_true', help='只打印将要执行的动作，不落库')

    def handle(self, *args, **options):
        dry_run = options.get('dry_run', False)

        for name in LEGACY_SYSTEMS:
            system = ComponentSystem.objects.filter(name__iexact=name).first()
            if not system:
                self.stdout.write('跳过 %s：库里不存在' % name)
                continue
            channels = ESBChannel.objects.filter(component_system_id=system.id)
            channel_count = channels.count()
            if dry_run:
                self.stdout.write('[dry-run] 将删除系统 %s(id=%s)，连带通道 %d 条'
                                  % (name, system.id, channel_count))
                continue
            system_id = system.id
            channels.delete()
            system.delete()
            self.stdout.write('已删除系统 %s(id=%s)，连带通道 %d 条'
                              % (name, system_id, channel_count))

        # 系统名统一大写：sync_system_and_channel_data 只同步 label/remark/interface_admin，
        # 不会改 name，所以历史库里的 rbac/log 这类小写名会一直留着
        for system in ComponentSystem.objects.all():
            upper = system.name.upper()
            if system.name == upper:
                continue
            if ComponentSystem.objects.filter(name__iexact=upper).exclude(id=system.id).exists():
                self.stdout.write('跳过改名 %s：已存在 %s' % (system.name, upper))
                continue
            if dry_run:
                self.stdout.write('[dry-run] 系统名大写：%s -> %s' % (system.name, upper))
                continue
            old = system.name
            system.name = upper
            system.save(update_fields=['name'])
            self.stdout.write('系统名大写：%s -> %s' % (old, upper))

        pending = ComponentSystem.objects.exclude(interface_admin=UNIFIED_ADMIN)
        pending_count = pending.count()
        if dry_run:
            self.stdout.write('[dry-run] 负责人待统一为 %s：%d 个系统' % (UNIFIED_ADMIN, pending_count))
            return
        pending.update(interface_admin=UNIFIED_ADMIN)
        self.stdout.write('负责人统一为 %s：更新 %d 个系统' % (UNIFIED_ADMIN, pending_count))
