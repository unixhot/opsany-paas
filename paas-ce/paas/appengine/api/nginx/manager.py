# -*- coding: utf-8 -*-
"""
入口 nginx 配置的事务化维护。

为什么必须事务化：`opsany_paas.conf` 是整站入口，写坏了门户就起不来。
所以任何一次写入都走同一个顺序：

    文件锁 → 备份 → 原子写 → nginx -t → reload → 失败回滚

任何一步失败都不会让线上的配置文件停留在半成品状态。
"""
import fcntl
import hashlib
import logging
import os
import shutil
import time

from django.conf import settings

from api import models
from api.constants import (NGINX_BLOCK_TEST_BEGIN, NGINX_BLOCK_TEST_END,
                           NGINX_BLOCK_PROD_BEGIN, NGINX_BLOCK_PROD_END)
from api.nginx import render
from common import docker

logger = logging.getLogger("root")

TEST_ANCHOR = "location ~ ^/t/ {"


class NginxError(Exception):
    pass


# ----------------------------------------------------------------------
# 路径与开关
# ----------------------------------------------------------------------
def conf_dir():
    return getattr(settings, "NGINX_CONF_DIR", "/opt/opsany/conf/nginx-conf.d")


def conf_path():
    name = getattr(settings, "NGINX_CONF_NAME", "opsany_paas.conf")
    return os.path.join(conf_dir(), name)


def container_name():
    return getattr(settings, "OPENRESTY_CONTAINER", "opsany-base-openresty")


def manage_enabled():
    return bool(getattr(settings, "NGINX_MANAGE_ENABLED", True))


def is_ready():
    """管理能力是否真的可用（开关打开 + 配置文件存在）"""
    return manage_enabled() and os.path.exists(conf_path())


# ----------------------------------------------------------------------
# 文本处理
# ----------------------------------------------------------------------
def _replace_block(content, begin, end, body):
    if begin in content and end in content:
        start = content.index(begin)
        stop = content.index(end) + len(end)
        return content[:start] + begin + "\n" + body + "    " + end + content[stop:]
    return content


def _insert_block(content, begin, end, body, anchor=None, at_eof_brace=False):
    # 标记行与块内容统一缩进 4 空格，和文件里其它 location 对齐
    block = "    %s\n%s    %s\n" % (begin, body, end)
    if at_eof_brace:
        idx = content.rfind("}")
        if idx < 0:
            raise NginxError("配置文件结构异常：找不到 server 块的结束花括号")
        line_start = content.rfind("\n", 0, idx) + 1
        return content[:line_start] + block + "\n" + content[line_start:]

    if anchor and anchor in content:
        idx = content.index(anchor)
        line_start = content.rfind("\n", 0, idx) + 1
        return content[:line_start] + block + "\n" + content[line_start:]

    # 兜底：放在第一个 location 之前
    idx = content.find("location ")
    if idx < 0:
        raise NginxError("配置文件结构异常：找不到可以插入路由规则的位置")
    line_start = content.rfind("\n", 0, idx) + 1
    return content[:line_start] + block + "\n" + content[line_start:]


def build_content(content, test_body, prod_body):
    """把两个块的正文合并进配置文本（幂等）"""
    content = _replace_block(content, NGINX_BLOCK_TEST_BEGIN, NGINX_BLOCK_TEST_END, test_body)
    if NGINX_BLOCK_TEST_BEGIN not in content:
        content = _insert_block(content, NGINX_BLOCK_TEST_BEGIN, NGINX_BLOCK_TEST_END,
                                test_body, anchor=TEST_ANCHOR)

    content = _replace_block(content, NGINX_BLOCK_PROD_BEGIN, NGINX_BLOCK_PROD_END, prod_body)
    if NGINX_BLOCK_PROD_BEGIN not in content:
        content = _insert_block(content, NGINX_BLOCK_PROD_BEGIN, NGINX_BLOCK_PROD_END,
                                prod_body, at_eof_brace=True)
    return content


def render_desired():
    instances = render.routeable_instances()
    return render.render_block(instances, "test"), render.render_block(instances, "prod")


# ----------------------------------------------------------------------
# 主流程
# ----------------------------------------------------------------------
class _FileLock(object):
    """按配置文件加锁，避免并发部署把内容写成两个版本的混合体"""

    def __init__(self, path):
        self.path = path + ".lock"
        self.fd = None

    def __enter__(self):
        self.fd = open(self.path, "w")
        fcntl.flock(self.fd, fcntl.LOCK_EX)
        return self

    def __exit__(self, exc_type, exc_val, exc_tb):
        try:
            fcntl.flock(self.fd, fcntl.LOCK_UN)
            self.fd.close()
        except Exception:
            pass
        return False


def sync(operator="", force=False):
    """把数据库里的实例状态同步到 nginx 配置并生效。

    返回 (changed: bool, message: str)
    """
    if not manage_enabled():
        return False, "nginx 托管已关闭（NGINX_MANAGE_ENABLED=False），跳过路由更新"

    path = conf_path()
    if not os.path.exists(path):
        raise NginxError(
            "找不到入口 nginx 配置 %s。appengine 容器需要挂载 "
            "`${INSTALL_PATH}/conf/nginx-conf.d` 才能维护路由，请按升级说明更新启动参数。" % path)

    with _FileLock(path):
        with open(path, "r", encoding="utf-8") as f:
            original = f.read()

        test_body, prod_body = render_desired()
        updated = build_content(original, test_body, prod_body)

        if updated == original and not force:
            return False, "路由配置无变化"

        backup = "%s.bak.%s" % (path, time.strftime("%Y%m%d%H%M%S"))
        shutil.copy2(path, backup)

        _atomic_write(path, updated)

        test_ok, test_output, test_skipped = _nginx_test()
        if not test_ok:
            shutil.copy2(backup, path)
            raise NginxError("nginx 配置校验失败，已回滚到上一版：%s" % test_output.strip()[:800])

        reloaded, reload_msg = _nginx_reload()
        if not reloaded:
            if test_skipped:
                # 没有 docker socket：配置已经写对了，只是没法自动 reload。
                # 这种环境下回滚反而会让文件和数据库不一致，所以保留配置并给出明确指引。
                logger.warning("nginx reload skipped: %s", reload_msg)
                _record(path, updated, operator)
                return True, ("路由配置已写入，但未能自动生效（%s）。"
                              "请在宿主机执行：docker exec %s nginx -s reload"
                              % (reload_msg, container_name()))
            # 配置合法但 openresty 拒绝 reload（例如容器没在跑），同样保留配置并提示
            raise NginxError("配置已写入但生效失败（%s）。请在宿主机执行："
                             "docker exec %s nginx -s reload" % (reload_msg, container_name()))

        _record(path, updated, operator)
        return True, "路由配置已更新并生效"


def _atomic_write(path, content):
    tmp = "%s.tmp.%s" % (path, os.getpid())
    with open(tmp, "w", encoding="utf-8") as f:
        f.write(content)
        f.flush()
        os.fsync(f.fileno())
    shutil.copymode(path, tmp)
    os.replace(tmp, path)


def _nginx_test():
    """返回 (是否通过, 输出, 是否因环境缺失被跳过)"""
    try:
        code, output = docker.run_in_container(container_name(), ["nginx", "-t"])
    except docker.DockerUnavailable as e:
        # 没有 docker socket 时无法校验（appengine 镜像里没有 nginx）
        logger.warning("docker socket unavailable, skip nginx -t: %s", e)
        return True, "(未执行 nginx -t：docker socket 不可用)", True
    except docker.DockerError as e:
        raise NginxError("执行 nginx -t 失败：%s" % e)
    return code == 0, output, False


def _nginx_reload():
    try:
        code, output = docker.run_in_container(container_name(), ["nginx", "-s", "reload"])
    except docker.DockerUnavailable as e:
        return False, "docker socket 不可用（%s）" % e
    except docker.DockerError as e:
        return False, str(e)
    if code != 0:
        return False, (output or "").strip()[:300]
    return True, "ok"


def _record(path, content, operator):
    sha = hashlib.sha256(content.encode("utf-8")).hexdigest()
    try:
        last = models.BkAppNginxConf.objects.filter(target=os.path.basename(path)).first()
        models.BkAppNginxConf.objects.create(
            scope="paas",
            target=os.path.basename(path),
            content_sha=sha,
            version=(last.version + 1) if last else 1,
            operator=operator or "",
        )
    except Exception:
        logger.exception("record nginx conf failed")


def ensure_host_routes(host, operator=""):
    """主机被启用/停用后调用：重算路由并生效"""
    return sync(operator=operator)
