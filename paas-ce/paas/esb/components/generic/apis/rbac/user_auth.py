# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs


class UserAuth(Component):
    """
    apiMethod POST

    apiLabel {{ _("用户验证") }}

    ### 功能描述

    用户验证

    ### 请求参数
    {{ common_args_desc }}


    | 参数名 | 类型 | 必填 | 说明 |
    | --- | --- | --- | --- |
    | username | string | 否 | - |
    | password | string | 否 | - |
    | appid | string | 否 | - |
    | code | string | 否 | - |
    | domain | string | 否 | - |
    | ad_domain | string | 否 | - |
    | sso_code | string | 否 | - |
    | sso_sign | string | 否 | - |
    | auth_type | string | 否 | - |
    | params | string | 否 | - |

        ### 请求参数示例

    ```json
    {
        "bk_app_code": "xxx",
        "bk_app_secret": "xxx",
        "bk_username": "admin",
        "username": "xxx",
        "password": "xxx",
        "appid": "xxx",
        "code": "xxx",
        "domain": "xxx",
        "ad_domain": "xxx",
        "sso_code": "xxx",
        "sso_sign": "xxx",
        "auth_type": "xxx",
        "params": "xxx"
    }
    ```

### 返回结果示例

    ```python
    {
        "code": 200,
        "apicode": 20012,
        "result": true,
        "request_id": xxxxxxxxxxxxxxxxxxxxxxxx,
        "message": "相关信息获取成功"
    }
    ```

    ### 调用示例

    ```bash
    curl -s -X POST 'http://<网关地址>/c/compapi/rbac/user_auth/' \
      -H 'Content-Type: application/json' \
      -d '{"bk_app_code": "xxx", "bk_app_secret": "xxx", "bk_username": "admin", "username": "xxx", "password": "xxx", "appid": "xxx", "code": "xxx", "domain": "xxx", "ad_domain": "xxx", "sso_code": "xxx", "sso_sign": "xxx", "auth_type": "xxx", "params": "xxx"}'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        username = forms.CharField(required=False)
        password = forms.CharField(required=False)
        appid = forms.CharField(required=False)
        code = forms.CharField(required=False)
        domain = forms.CharField(required=False)
        ad_domain = forms.CharField(required=False)
        sso_code = forms.CharField(required=False)
        sso_sign = forms.CharField(required=False)
        auth_type = forms.CharField(required=False)
        params = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["username", "password", "appid", "code", "domain", "ad_domain", "sso_code", "sso_sign", "auth_type", "params"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.post(
            host=configs.host,
            path='{}user-auth/'.format(configs.base_api_url),
            data=json.dumps(params),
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

