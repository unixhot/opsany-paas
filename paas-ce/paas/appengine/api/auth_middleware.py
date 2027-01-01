# -*- coding: utf-8 -*-
"""appengine /v1/ 部署引擎 API 统一鉴权。

所有 /v1/ 请求需携带 X-ENGINE-TOKEN，与平台侧共享的 ENGINE_API_TOKEN
比对；未配置 token 时安全失败（全部拒绝）。
例外：/v1/healthz/ 根路径保留匿名探活（供监控/负载均衡使用），
对应视图不回显内部连接错误。
"""
from django.conf import settings
from django.http import JsonResponse


class EngineApiAuthMiddleware(object):

    def __init__(self, get_response=None):
        self.get_response = get_response

    def __call__(self, request):
        # 本地开发（DEBUG=True）保持免配置可用；生产强制鉴权且
        # ENGINE_API_TOKEN 未配置时安全失败（拒绝全部 /v1/ 请求）。
        is_production = not getattr(settings, "DEBUG", False)
        if (is_production and request.path.startswith("/v1/")
                and request.path != "/v1/healthz/"):
            expected = getattr(settings, "ENGINE_API_TOKEN", "")
            provided = request.headers.get("X-ENGINE-TOKEN", "")
            if not expected or provided != expected:
                return JsonResponse(
                    {"result": False, "message": "engine api token required"},
                    status=403,
                )
        return self.get_response(request)
