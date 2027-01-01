# -*- coding: utf-8 -*-
"""
"""
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs


class GetAuthConfig(Component):
    """
    apiMethod GET

    apiLabel {{ _("获取认证配置信息") }}

    ### 功能描述

    获取认证配置信息

    ### 请求参数

    #### 接口参数

    | 字段           | 类型   | 必选 | 描述       |
    | -----          | ------ | ---- | --------   |
    | auth_type | string |  是  | 数据类型   |
    | domain  | string |  否  | 登录域  |
    | username  | string |  否  | 用户名  |

    ### 请求参数示例

    ```text
    /c/compapi/rbac/get_auth_config/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&auth_type=xxx&domain=xxx&username=xxx&language=xxx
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
    curl -s 'http://<网关地址>/c/compapi/rbac/get_auth_config/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&auth_type=xxx&domain=xxx&username=xxx&language=xxx'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        auth_type = forms.CharField(required=False)
        domain = forms.CharField(required=False)
        username = forms.CharField(required=False)
        # 🔴 language 必须进白名单，否则请求体里的 language 会被 Form 丢掉，
        #    rbac 只能按简中返回（登录页切英文后标题/页签仍是中文）。
        language = forms.CharField(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["domain", "auth_type", "username", "language"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.get(
            host=configs.host,
            path=configs.base_api_url + 'auth-config/',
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
