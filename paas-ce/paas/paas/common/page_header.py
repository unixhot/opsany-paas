# -*- coding: utf-8 -*-
"""开发中心右侧页面头部的面包屑信息（标题 / 上级导航 / 页面简介）

每个页面原来只在内容卡片里写一行菜单名（例如「我的应用」），既看不出自己在
导航树里的位置，也没有一句简介。这里按 URL 统一给出：

    title  —— 页面标题（黑体加粗、22px）
    group  —— 上级导航（左侧菜单的分组或父菜单）
    desc   —— 一句话页面简介

模板侧（base_center.html / base_app.html）统一渲染，页面模板只需要把右上角的
按钮放进 `page_head_actions` 块里。

规则按顺序匹配，先写的优先；detail 类页面（app/<code>/...）要写在列表页前面。
"""

import re

from django.utils.translation import gettext as _gt


# (正则, 分组, 标题, 简介)
# 正文里的文案都走 gettext，语言切换时才跟着变
PAGE_HEAD_RULES = [
    # ---------------- 应用中心 ----------------
    (r'^overview/?$', '应用中心', '概览',
     '应用、主机与最近部署的整体情况'),
    (r'^app/list/?$', '应用中心', '我的应用',
     '创建并管理你开发的应用，查看应用状态与访问地址'),
    (r'^app/?$', '我的应用', '创建应用',
     '填写应用基本信息、代码仓库与数据库配置'),
    (r'^saas/list/?$', '应用中心', '内置应用',
     '平台内置的官方 SaaS，可查看状态、部署与下架'),

    # 应用详情（左侧二级菜单）
    (r'^app/[^/]+/info/?$', '我的应用', '基本信息',
     '应用的注册信息、访问地址与源码仓库配置'),
    (r'^app/[^/]+/env/?$', '我的应用', '环境变量',
     '为应用配置运行时环境变量，提测/正式部署时生效'),
    (r'^release/[^/]+/offline/?$', '我的应用', '下架',
     '把应用从正式环境下架，下架后访问地址失效'),
    (r'^release/[^/]+/record/?$', '我的应用', '发布历史',
     '查看历史发布记录与对应版本'),
    (r'^release/[^/]+/version/?$', '我的应用', '发布历史',
     '查看历史发布记录与对应版本'),
    (r'^release/[^/]+/?$', '我的应用', '发布部署',
     '提测、正式部署，并查看运行状态与访问入口'),

    # 内置应用详情
    (r'^saas/[^/]+/release/record/?$', '内置应用', '发布记录',
     '查看内置应用的历史发布记录'),
    (r'^saas/[^/]+/release/offline/?$', '内置应用', '下架应用',
     '把内置应用从正式环境下架'),
    (r'^saas/[^/]+/release/?$', '内置应用', '部署应用',
     '上传版本包并部署内置应用'),
    (r'^saas/[^/]+/info/?$', '内置应用', '基本信息',
     '内置应用的注册信息、访问地址与版本'),

    # ---------------- 平台设置 ----------------
    (r'^engine/server/?$', '平台设置', '主机管理',
     '管理应用部署使用的主机（PaaSAgent / SSH），支持测试与启用'),
    (r'^engine/external_server/?$', '平台设置', '第三方服务',
     '维护应用依赖的第三方服务地址与凭据'),
    (r'^guide/newbie/?$', '平台设置', '新手指南',
     '从创建应用、提测到正式上线的完整指引'),

    # ---------------- 个人 ----------------
    (r'^accounts/profile/?$', '个人设置', '个人信息',
     '账号信息与界面语言设置'),

    # ---------------- API网关 ----------------
    (r'^esb/embed/intro/?$', 'API网关', '简介',
     '了解 API 网关的能力与接入方式'),
    (r'^esb/embed/system/?$', 'API网关', '系统管理',
     '管理接入的系统与组件'),
    (r'^esb/embed/channel/?$', 'API网关', '通道管理',
     '查看并维护各系统提供的组件通道'),
    (r'^esb/embed/buffet/?$', 'API网关', '自助接入',
     '自助登记组件通道，测试通过后即可对外提供接口'),
    (r'^esb/embed/guide/?$', 'API网关', '使用指南',
     '组件接入与接口调试说明'),
    (r'^esb/embed/api_docs/?$', 'API网关', 'API文档',
     '查询各系统对外提供的接口'),
]


# 兜底：没匹配上的页面，用左侧菜单的分组 + 一个占位标题，至少不会空着
DEFAULT_HEAD = ('应用中心', '', '')


def get_page_head(path):
    """按 URL 取页面头部信息，返回 dict（title/group/desc）

    path 传 request.path（以 / 开头），这里统一去掉前导斜杠再匹配。
    """
    normalized = (path or '/').split('?', 1)[0].lstrip('/')
    for pattern, group, title, desc in PAGE_HEAD_RULES:
        if re.match(pattern, normalized):
            return {
                'group': _gt(group),
                'title': _gt(title),
                'desc': _gt(desc),
            }
    return {
        'group': _gt(DEFAULT_HEAD[0]),
        'title': DEFAULT_HEAD[1],
        'desc': DEFAULT_HEAD[2],
    }
