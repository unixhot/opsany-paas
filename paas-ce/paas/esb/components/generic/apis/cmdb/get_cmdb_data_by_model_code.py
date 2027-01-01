# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class GetCmdbDataByModelCode(Component):
    """
    apiMethod GET

    apiLabel {{ _("根据模型CODE获取CMDB的数据") }}

    ### 功能描述

    根据模型code获取CMDB的数据

    ### 请求参数
    {{ common_args_desc }}


    | 参数名 | 类型 | 必填 | 说明 |
    | --- | --- | --- | --- |
    | model_code | string | 是 | - |
    | field_list | string | 否 | - |
    | is_link | string | 否 | - |
    | auth_username | string | 否 | - |

        ### 请求参数示例

    ```text
    /c/compapi/cmdb/get_cmdb_data_by_model_code/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&model_code=xxx&field_list=xxx&is_link=xxx&auth_username=xxx
    ```

### 返回结果示例

    ```python
    {
        "code": 200,
        "apicode": 20012,
        "result": true,
        "request_id": xxxxxxxxxxxxxxxxxxxxxxxx,
        "message": "获取相关信息成功"
    }
    ```

    ### 调用示例

    ```bash
    curl -s 'http://<网关地址>/c/compapi/cmdb/get_cmdb_data_by_model_code/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&model_code=xxx&field_list=xxx&is_link=xxx&auth_username=xxx'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        model_code = forms.Field()
        field_list = forms.Field(required=False)
        is_link = forms.Field(required=False)
        auth_username = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=['model_code', 'field_list', 'is_link', 'auth_username'])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}get-data-by-model-code/'.format(base_api_url),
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
