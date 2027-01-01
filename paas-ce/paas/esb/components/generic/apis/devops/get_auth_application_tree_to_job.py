# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class GetAuthApplicationTreeToJob(Component):
    """
    apiMethod GET

    apiLabel {{ _("获取授权过的应用树") }}

    ### 功能描述

    获取业务树，过滤权限，作业平台通过应用维度选择主机

    ### 请求参数
    {{ common_args_desc }}


    | 参数名 | 类型 | 必填 | 说明 |
    | --- | --- | --- | --- |
    | token_data | string | 是 | - |
    | data_type | string | 否 | - |
    | tree_depth | string | 否 | - |
    | search_type | string | 否 | - |
    | search_data | string | 否 | - |

        ### 请求参数示例

    ```text
    /c/compapi/devops/get_auth_application_tree_to_job/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&token_data=xxx&data_type=xxx&tree_depth=xxx&search_type=xxx&search_data=xxx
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
    curl -s 'http://<网关地址>/c/compapi/devops/get_auth_application_tree_to_job/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&token_data=xxx&data_type=xxx&tree_depth=xxx&search_type=xxx&search_data=xxx'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        token_data = forms.Field(required=True)
        data_type = forms.Field(required=False)
        tree_depth = forms.Field(required=False)
        search_type = forms.Field(required=False)
        search_data = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["token_data", "data_type", "tree_depth", "search_type", "search_data"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}get-auth-application-tree/'.format(base_api_url),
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
