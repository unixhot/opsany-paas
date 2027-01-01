# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class GetLanguageThemeConfig(Component):
    """
    apiMethod GET

    apiLabel {{ _("获取主题色和平台语言配置") }}

    ### 功能描述

    获取主题色和平台语言配置

    ### 请求参数
    {{ common_args_desc }}
    
        {
        "bk_app_code": "esb-test-app",
        "bk_app_secret": "xxx",
        "bk_token": "xxx-xxx-xxx-xxx-xxx",
        "username": "username",
    }

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | username | string | 是  | 用户名 |
    | user_token | string | 是  | token |

        ### 请求参数示例

    ```text
    /c/compapi/workbench/get_language_theme_config/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&username=xxx&user_token=xxx
    ```

### 返回结果示例

    ```
    {
        "code": 200,
        "successcode": 20014,
        "message": "操作成功",
        "data": {
            "language": "chinese_simplified",
            "language_name": "简体中文",
            "theme": "default",
            "theme_name": "默认主题",
            "username": "huxingqi"
        }
    }
    ```

    ### 调用示例

    ```bash
    curl -s 'http://<网关地址>/c/compapi/workbench/get_language_theme_config/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&username=xxx&user_token=xxx'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        username = forms.CharField(required=True)
        user_token = forms.CharField(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["username", "user_token"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}language-theme-config/'.format(base_api_url),
            params=params,
            data=None,
            cookies=self.request.wsgi_request.COOKIES,
        )

        # 对结果进行解析
        code = response['code']
        if code == 200:
            result = {
                'code': response['code'],
                'api_code': response['successcode'],
                'message': response['message'],
                'result': True,
                'data': response.get("data", None),
            }
        else:
            result = {
                'api_code': response['errcode'],
                'result': False,
                'message': response['message']
            }

        # 设置组件返回结果，payload为组件实际返回结果
        self.response.payload = result

