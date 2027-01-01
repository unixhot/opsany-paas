# -*- coding: utf-8 -*-
"""渲染入口 nginx 的 per-app 路由片段。

设计要点：
- 不新增文件、不新增目录：直接写进 `opsany_paas.conf` 里两个带标记的块，
  因此不需要给 openresty 容器加任何挂载；
- 块放在固定位置：测试块在老的 `location ~ ^/t/ {` **之前**（否则被它先匹配），
  正式块在 17 条官方 `/o/<code>/` **之后**（正则先匹配先赢，官方 SaaS 不受影响）；
- 没有被 per-app 规则覆盖的请求仍然落到老的 agent 兜底，三类型因此可以共存。
"""
import logging

logger = logging.getLogger("root")

_PROXY_TPL = """    # {app_code} / {mode}  主机 {host_ip}  实例端口 {port}
    location ~ ^{prefix}(/|$) {{
        proxy_pass http://{host_ip}:{port};
        proxy_pass_header Server;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Scheme $scheme;
        # 容器内只能看到 http，靠它才知道对外是 https
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_set_header Host $http_host;
        # 前缀透传：Python 的 blueapps 读 X-Script-Name，Go 应用读同一个头
        proxy_set_header X-Script-Name {prefix};
        proxy_set_header X-Forwarded-Prefix {prefix};
        proxy_redirect off;
        proxy_read_timeout 600;
        proxy_send_timeout 600;
    }}
"""


def _prefix(app_code, mode):
    return "/t/%s" % app_code if mode == "test" else "/o/%s" % app_code


def render_block(instances, mode):
    """把某个环境下的所有容器实例渲染成一个 nginx 片段（不含 BEGIN/END 标记）"""
    lines = []
    for inst in instances:
        if inst.mode != mode:
            continue
        if not inst.port:
            logger.info("skip route for %s/%s: no port", inst.app_code, inst.mode)
            continue
        host_ip = getattr(inst.host, "ip_address", "") or ""
        if not host_ip:
            logger.info("skip route for %s/%s: host ip missing", inst.app_code, inst.mode)
            continue
        lines.append(_PROXY_TPL.format(
            app_code=inst.app_code,
            mode=inst.mode,
            host_ip=host_ip,
            port=inst.port,
            prefix=_prefix(inst.app_code, inst.mode),
        ))
    if not lines:
        return "    # （当前没有需要由 appengine 托管的应用）\n"
    return "".join(lines)


def routeable_instances():
    """只有 SSH / K8s 类型的实例才由 appengine 写路由。

    agent 类型的老应用不生成任何规则，自动落到 `location ~ ^/t/` 和官方 `/o/` 兜底，
    升级后行为与今天完全一致。
    """
    from api import models
    from api.constants import HOST_TYPE_AGENT

    qs = (models.BkAppInstance.objects
          .select_related("host")
          .exclude(host__host_type=HOST_TYPE_AGENT)
          .order_by("mode", "app_code"))
    return [i for i in qs if i.port]
