# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm, TypeCheckField, ListField
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class UpdateDevopsAuthToCmdb(Component):
    """
    apiMethod POST

    apiLabel {{ _("同步应用权限策略到资源平台资源授权") }}

    ### 功能描述

    同步应用权限策略到资源平台资源授权

    ### 请求参数
      {{ common_args_desc }}
  
    #### 接口参数
 
  	| 字段    | 类型     | 必选   | 描述       |
	| ----- | ------ | ---- | -------- |
	| devops_auth_list | array | 是    | 应用授权列表 |
	| data_type | str | 是    | 数据类型 |
	| params | dict | 是    | 其他参数 |


        ### 请求参数示例

    ```json
    {
        "bk_app_code": "xxx",
        "bk_app_secret": "xxx",
        "bk_username": "admin",
        "devops_auth_list": "xxx",
        "data_type": "xxx",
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
        "message": "相关信息更新成功"
    }
    ```

    ### 调用示例

    ```bash
    curl -s -X POST 'http://<网关地址>/c/compapi/cmdb/update_devops_auth_to_cmdb/' \
      -H 'Content-Type: application/json' \
      -d '{"bk_app_code": "xxx", "bk_app_secret": "xxx", "bk_username": "admin", "devops_auth_list": "xxx", "data_type": "xxx", "params": "xxx"}'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        devops_auth_list = forms.Field()
        data_type = forms.Field(required=False)
        params = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["devops_auth_list", "data_type", "params"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        data = self.request.wsgi_request.body
        # 设置当前操作者
        params = {"operator": self.current_user.username}
        # 请求系统接口
        response = self.outgoing.http_client.post(
            host=configs.host,
            path="{}update-devops-auth/".format(base_api_url),
            params=params,
            data=data,
            # cookies=self.request.wsgi_request.COOKIES,
            headers=self.request.wsgi_request.g.headers if hasattr(self.request.wsgi_request, "g") else self.request.wsgi_request.headers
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
