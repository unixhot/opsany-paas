# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class GetBusinessTree(Component):
    """
    apiMethod GET

    apiLabel {{ _("获取指定格式业务数据") }}

    ### 功能描述

    获取指定格式业务数据

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | data_type | str | 否   | BUSINESS,APPLICATION,SERVICE |
    | params | dict | 否   | 其他参数 |

        ### 请求参数示例

    ```text
    /c/compapi/cmdb/get_business_tree/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&data_type=xxx&params=xxx
    ```

### 返回结果示例

    
    ```json
    {
        "result": true,
        "code": 200,
        "apicode": 20000,
        "message": "success",
        "request_id": "xxxxxxxxxxxxxxxxxxxxxxxx",
        "data": {}
    }
    ```
    
    > `data` 的具体结构由各接口决定，调用方请以上述字段为准、`data` 按接口文档说明使用。

    ### 调用示例

    ```bash
    curl -s 'http://<网关地址>/c/compapi/cmdb/get_business_tree/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&data_type=xxx&params=xxx'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        data_type = forms.Field(required=False)
        params = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=['data_type', 'params'])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}get-all-yw-tree/'.format(base_api_url),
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
                'data': response['data'],
            }
        else:
            result = {
                'api_code': response['errcode'],
                'result': False,
                'message': response['message']
            }

        # 设置组件返回结果，payload为组件实际返回结果
        self.response.payload = result
