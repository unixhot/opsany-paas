# -*- coding: utf-8 -*-
"""
Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
http://opensource.org/licenses/MIT
Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
""" # noqa


import os
from conf.default import *  # noqa
"""
You can load different configurations depending on yourcurrent environment.

 This can be the following values:

      development
      testing
      production
"""

ENVIRONMENT = os.environ.get("BK_ENV", "development")
# Inherit from environment specifics
conf_module = "conf.settings_%s" % ENVIRONMENT

try:
    module = __import__(conf_module, globals(), locals(), ['*'])
except ImportError as e:
    raise ImportError("Could not import conf '%s' (Is it on sys.path?): %s" % (conf_module, e))

for setting in dir(module):
    if setting == setting.upper():
        locals()[setting] = getattr(module, setting)


# 生产环境禁止使用默认/占位 SECRET_KEY / ESB_TOKEN
if not DEBUG:
    _INSECURE_LOGIN_KEYS = {
        'jO149njrTj4kEx6ZbUH8Zc53bfQJctINWaEzTWIsOoxSDNwK2I',
        '__REPLACE_AT_INSTALL_LOGIN_SECRET_KEY__',
    }
    _INSECURE_ESB_TOKENS = {
        '41f076b7-afce-46eb-9e85-dab245eb0931',
        '__REPLACE_AT_INSTALL_ESB_TOKEN__',
    }
    if SECRET_KEY in _INSECURE_LOGIN_KEYS or ESB_TOKEN in _INSECURE_ESB_TOKENS:
        raise RuntimeError(
            'login SECRET_KEY / ESB_TOKEN is still a default/placeholder value. '
            'Run the official installer or the security rotate tool before production startup.'
        )
