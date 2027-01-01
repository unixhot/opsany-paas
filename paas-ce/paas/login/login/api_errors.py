# -*- coding: utf-8 -*-
"""
统一登录服务的 API 错误契约（回归 BUG-04）。

现象：`GET /login/api/v3/任何未注册路径/` 返回的是蓝鲸的 HTML 404 页
（`<title>页面找不到（404页）</title>`），而不是 JSON。对接方无法区分
「接口不存在」「方法不允许」与「服务异常」，监控探针也难判定。

处理：只在 `/api/` 前缀下把 404 / 405 的空响应或 HTML 页改写成业务统一的
`{result, code, message, data}` 结构；页面路由（`/login/`、`/login/healthz/` 等）
保持原来的 HTML 错误页不变，避免影响人和浏览器。
"""
from django.http import JsonResponse

# 与 SaaS 侧 blueapps 的错误码习惯保持一致
_CODE_NOT_FOUND = 40400
_CODE_METHOD_NOT_ALLOWED = 40500


def _is_api_path(path):
    return (path or "").startswith("/api/") or "/api/" in (path or "")


class ApiErrorJsonMiddleware:
    """把 /api/ 下的 404 / 405 响应统一成 JSON。

    只改写「HTML 或空 body」的响应：已经是 JSON 的响应（正常业务错误、
    登录中间件返回的 401 等）原样透传，不做二次处理。
    """

    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        response = self.get_response(request)
        try:
            if response.status_code not in (404, 405):
                return response
            if not _is_api_path(getattr(request, "path", "")):
                return response
            content_type = (response.get("Content-Type") or "").lower()
            if "json" in content_type:
                return response
            if response.status_code == 404:
                payload = {
                    "result": False,
                    "code": _CODE_NOT_FOUND,
                    "message": "接口不存在：%s" % request.path,
                    "data": None,
                }
            else:
                payload = {
                    "result": False,
                    "code": _CODE_METHOD_NOT_ALLOWED,
                    "message": "请求方法不被允许：%s %s" % (request.method, request.path),
                    "data": None,
                }
            json_response = JsonResponse(payload, status=response.status_code)
            allow = response.get("Allow")
            if allow:
                json_response["Allow"] = allow
            return json_response
        except Exception:
            # 中间件自身不允许影响正常响应
            return response
