# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class GetMessageInfo(Component):
    """
    apiMethod GET

    apiLabel {{ _("获取用户收取的站内信息") }}

    ### 功能描述

    获取用户收取的信息

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | current | string | 否  | 页数 |
    | pageSize | string | 否  | 每页条数 |

    ```

        ### 请求参数示例

    ```text
    /c/compapi/workbench/get_message_info/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&msg_class=xxx&current=xxx&pageSize=xxx
    ```

### 返回结果示例

    ```python
    {
        "code": 200,
        "apicode": 20005,
        "result": true,
        "request_id": xxxxxxxxxxxxxxxxxxxxxxxx,
        "message": "相关信息获取成功",
        "data": [
            {
				...
            }
        ]
    }
    ```

    ### 调用示例

    ```bash
    curl -s 'http://<网关地址>/c/compapi/workbench/get_message_info/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&msg_class=xxx&current=xxx&pageSize=xxx'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        msg_class = forms.Field(required=False)
        current = forms.Field(required=False)
        pageSize = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["msg_class", "current", "pageSize"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}get-user-message/'.format(base_api_url),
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
                'message': response['message'],
                'response': response,
                'data': response.get("data", None)
            }

        # 设置组件返回结果，payload为组件实际返回结果
        self.response.payload = result
