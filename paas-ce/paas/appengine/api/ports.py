# -*- coding: utf-8 -*-
"""
宿主机端口池。

为什么需要单独一层：
- 容器端口要绑到宿主机的内网 IP 上（`-p <ip>:<port>:<cport>`），端口必须在**主机内**唯一；
- 一个应用在同一台主机上重部署时要复用同一个端口，否则 nginx 路由每次都得改；
- 同一时刻两次部署不能拿到同一个端口，靠 `select_for_update` + 唯一约束兜底。
"""
import logging

from django.db import transaction

from api import models
from api.constants import (PORT_RANGE_START, PORT_RANGE_END, PORT_RANGE_TEST_END,
                           MODE_TEST)

logger = logging.getLogger("root")


class PortExhausted(Exception):
    pass


def _range_for(mode):
    if mode == MODE_TEST:
        return PORT_RANGE_START, PORT_RANGE_TEST_END
    return PORT_RANGE_TEST_END + 1, PORT_RANGE_END


def allocate(host, app_code, mode):
    """为 (主机, 应用, 环境) 分配宿主机端口。

    优先复用该应用在该主机上已经用过的端口；否则从对应环境的段里找第一个空位。
    """
    with transaction.atomic():
        # 锁住这台主机上所有实例记录，避免并发部署抢同一个端口
        used = set(
            models.BkAppInstance.objects
            .select_for_update()
            .filter(host=host)
            .values_list("port", flat=True)
        )

        existing = (models.BkAppInstance.objects
                    .filter(host=host, app_code=app_code, mode=mode)
                    .first())
        if existing and existing.port:
            return existing.port

        start, end = _range_for(mode)
        for port in range(start, end + 1):
            if port in used:
                continue
            if _port_taken_outside_pool(port):
                continue
            return port

    raise PortExhausted(
        "%s 主机上 %s-%s 端口段已用尽，请在“主机管理”里扩容或清理不再使用的应用"
        % (host.ip_address, start, end))


def _port_taken_outside_pool(port):
    """别的应用（含另一台主机上的记录）已经占了这个端口就跳过。

    端口是按主机隔离的，但为了排障方便，跨主机的重复也一并避开，
    免得同一份配置换机器时踩到。
    """
    return models.BkAppInstance.objects.filter(port=port).exists()


def release(host, app_code, mode):
    """下架后释放端口：把实例记录里的 port 清成 0，让后来者可以用。

    注意：这里不删实例记录本身，因为 nginx 路由和审计还要用它，
    真正删除只在“删除应用”流程里做。
    """
    models.BkAppInstance.objects.filter(host=host, app_code=app_code, mode=mode).update(port=0)


def used_ports(host):
    return sorted(
        p for p in models.BkAppInstance.objects.filter(host=host).values_list("port", flat=True) if p
    )
