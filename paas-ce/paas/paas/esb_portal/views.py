# -*- coding: utf-8 -*-
"""开发中心里的「API网关」外壳页面。

为什么要这层外壳
----------------
ESB 是一套独立的 Django 界面：自带 `mainsite/base.html`（头部横向导航、
自己的 jQuery 1.10 / Backbone / 样式），和开发中心的 Mako 版式完全两套。
要把它改造成继承 `base_center.html`，等于把 6 个页面模块重写一遍，成本高、
以后跟上游 BlueKing 同步也难。所以这里做一层中间页：左侧菜单仍然由开发中心
提供，右侧内容区用 iframe 加载对应的 ESB 页面。

ESB 侧配合的地方只有一处：`mainsite/base.html` 里判断 `window.self !==
window.top`，在 iframe 里时给 `<html>` 加 `in-embed` class，隐藏自己的头部和
页脚。这样在 iframe 内继续跳转（比如从系统列表点进系统详情）也不会冒出重复的
头部，而单独开标签页访问 ESB 时仍然是完整界面。
"""
from django.conf import settings
from django.http import Http404, HttpResponseRedirect

from common.views.mako import MakoTemplateView


# key -> (ESB 页面路径, 是否仅超管可见)
# 顺序和左侧菜单、esb/configs/default.py: menu_items 保持一致
ESB_PAGES = {
    'intro': ('esb/manager/index/', False),
    'system': ('esb/manager/system/list/', True),
    'channel': ('esb/manager/channel/list/', True),
    'buffet': ('esb/manager/buffet_comp/list/', True),
    'guide': ('esb/guide/page/index/', True),
    'api_docs': ('esb/api_docs/system/', False),
}


class EsbEmbedView(MakoTemplateView):
    """在开发中心的右侧内容区展示 ESB 页面"""
    template_name = 'esb_portal/embed.html'

    def get(self, request, *args, **kwargs):
        key = self.kwargs.get('page_key')
        if key not in ESB_PAGES:
            raise Http404('未知的 API网关 页面: {}'.format(key))

        path, superuser_only = ESB_PAGES[key]
        is_superuser = request.user.is_staff and request.user.is_superuser
        # 菜单里本来就不给普通用户看这几项，直接输 URL 的话退回「简介」
        if superuser_only and not is_superuser:
            return HttpResponseRedirect('{}esb/embed/intro/'.format(settings.SITE_URL))

        return super().get(request, *args, **kwargs)

    def get_context_data(self, **kwargs):
        context = super(EsbEmbedView, self).get_context_data(**kwargs)
        key = self.kwargs.get('page_key')
        path, _ = ESB_PAGES[key]
        context.update({
            'page_key': key,
            # iframe 里加载的就是 ESB 原本的地址，同源，不需要额外参数
            'iframe_src': '{}{}'.format(settings.SITE_URL, path),
        })
        return context
