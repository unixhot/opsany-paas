# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class ResourceAuthUpdate(Component):
    """
    apiMethod POST

    apiLabel {{ _("修改资源授权") }}

    ### 功能描述

    修改资源授权

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | name   | string | 否    | 授权名称 |
    | describe   | string | 否    | 描述 |
    | models        | List | 否    | 模型授权 |

    ### 请求参数示例

    ```json
    {
        "bk_app_code": "xxx",
        "bk_app_secret": "xxx",
        "bk_username": "admin",
        "unique": "xxx",
        "name": "xxx",
        "describe": "xxx",
        "models": "xxx"
    }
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
    curl -s -X POST 'http://<网关地址>/c/compapi/cmdb/resource_auth_update/' \
      -H 'Content-Type: application/json' \
      -d '{"bk_app_code": "xxx", "bk_app_secret": "xxx", "bk_username": "admin", "unique": "xxx", "name": "xxx", "describe": "xxx", "models": "xxx"}'
    ```

    """
    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        unique = forms.Field()
        name = forms.Field(required=False)
        describe = forms.Field(required=False)
        models = forms.Field()

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["unique", "name", "describe", "models"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        data = self.request.wsgi_request.body
        # 设置当前操作者
        params = {"operator": self.current_user.username}
        # 请求系统接口
        response = self.outgoing.http_client.put(
            host=configs.host,
            path="{}resource-auth/".format(base_api_url),
            params=params,
            data=data,
            # cookies=self.request.wsgi_request.COOKIES,
            headers=self.request.wsgi_request.g.headers if hasattr(self.request.wsgi_request, "g") else self.request.wsgi_request.headers
        )

        # 对结果进行解析
        code = response["code"]
        if code == 200:
            result = {
                "code": response["code"],
                "api_code": response["successcode"],
                "message": response["message"],
                "result": True,
                "data": response["data"],
            }
        else:
            result = {
                "api_code": response["errcode"],
                "result": False,
                "message": response["message"]
            }

        # 设置组件返回结果，payload为组件实际返回结果
        self.response.payload = result
