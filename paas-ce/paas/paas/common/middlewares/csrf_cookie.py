# -*- coding: utf-8 -*-
"""确保每个响应都下发 CSRF cookie。

背景
----
paas 前端用 static/js/csrftoken.js 从 document.cookie 读 bk_csrftoken，
再写进 X-CSRFToken 请求头。但 Django 只在两种情况下下发这个 cookie：
模板里渲染过 {% csrf_token %}，或视图显式加了 ensure_csrf_cookie。
paas 的页面是 Mako 模板、没有 {% csrf_token %}，所以页面加载后 cookie 里
根本没有 bk_csrftoken —— 前端 getCookie() 返回 null，把请求头设成字符串
"null"，服务端 CSRF 校验失败，所有 POST 一律 403。

表现就是「主机管理 → 添加主机 → 测试连接」返回 403，而前端提示写的是
「请求失败，请确认应用引擎服务正常」，完全指不到 CSRF 上。

做法
----
在每个请求进入时调用 get_token()，它会把 request.META 的
CSRF_COOKIE_NEEDS_UPDATE 置真，随后由 CsrfViewMiddleware.process_response
真正写入 Set-Cookie。因此本中间件必须排在 CsrfViewMiddleware 之前。
"""
from django.middleware.csrf import get_token


class EnsureCsrfCookieMiddleware(object):

    def __init__(self, get_response=None):
        self.get_response = get_response

    def __call__(self, request):
        try:
            get_token(request)
        except Exception:
            # 拿不到 token 不该影响请求本身；该校验的 CSRF 仍然会校验
            pass
        return self.get_response(request)
