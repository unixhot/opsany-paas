# -*- coding: utf-8 -*-
from __future__ import absolute_import

__all__ = ['celery_app', 'RUN_VER', 'APP_CODE', 'SECRET_KEY', 'BK_URL', 'PAAS_ESB_URL', 'PAAS_LOGIN_URL', 'BASE_DIR']

import os

# This will make sure the app is always imported when
# Django starts so that shared_task will use this app.
from blueapps.core.celery import celery_app

# app 基本信息

# SaaS运行版本，如非必要请勿修改
RUN_VER = 'open'
# SaaS应用ID
APP_CODE = 'itam'
# SaaS安全密钥，注意请勿泄露该密钥
# 🔴 与 APP_CODE 必须成对（都在平台开发中心注册时下发），不成对会 ESB 401，
#    表现是「主题色 / 背景水印 / AI 助手图标同时消失」
SECRET_KEY = "ITAM_SECRET_KEY"
# PAAS平台URL
BK_URL = "https://DOMAIN_NAME"
# 内网 ESB / 登录地址
PAAS_ESB_URL = "http://LOCAL_IP:8002"
PAAS_LOGIN_URL = 'http://LOCAL_IP:8003'
# 默认头像
DEFAULT_USER_ICON = "uploads/workbench/user_icon/edfb99ee-08d6-41b8-ac5f-117fb86b0912.png"
# Upload目录
UPLOAD_PATH = "/opt/opsany/"

# Build paths inside the project like this: os.path.join(BASE_DIR, ...)
BASE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

DEFAULT_LANGUAGE = "chinese_simplified"
DEFAULT_THEME = "theme-default"
