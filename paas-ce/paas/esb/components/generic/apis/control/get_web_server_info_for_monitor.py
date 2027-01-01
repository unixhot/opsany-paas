# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class GetWebServerInfoForMonitor(Component):
    """
    apiMethod POST

    ### 功能描述

    获取组件（Web 服务器 / Nginx）列表，供监控平台「组件监控」页使用。

    组件口径：除主机、数据库、中间件之外的运维对象都算组件。

    ### 请求参数
    {{ common_args_desc }}

    | 参数名 | 类型 | 必填 | 说明 |
    | --- | --- | --- | --- |
    | page | string | 否 | - |
    | pageSize | string | 否 | - |
    | token_data | string | 否 | - |

        ### 请求参数示例

    ```json
    {
        "bk_app_code": "xxx",
        "bk_app_secret": "xxx",
        "bk_username": "admin",
        "page": "xxx",
        "pageSize": "xxx",
        "token_data": "xxx"
    }
    ```

### 返回结果示例

    ```python
    {
        "code": 200,
        "apicode": 20005,
        "result": true,
        "request_id": xxxxxxxxxxxxxxxxxxxxxxxx,
        "message": "获取相关信息成功"
    }
    ```
    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        page = forms.Field(required=False)
        pageSize = forms.Field(required=False)
        token_data = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["page", "pageSize", "token_data"])

    # 组件处理入口
    def handle(self):
        params = self.form_data
        params['operator'] = self.current_user.username
        response = self.outgoing.http_client.post(
            host=configs.host,
            path='{}get-web-server-info-for-monitor/'.format(base_api_url),
            data=json.dumps(params),
            cookies=self.request.wsgi_request.COOKIES,
        )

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
                'api_code': response.get('errcode'),
                'result': False,
                'message': response['message']
            }

        self.response.payload = result
