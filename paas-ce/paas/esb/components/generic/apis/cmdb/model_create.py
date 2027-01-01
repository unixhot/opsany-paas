# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class ModelCreate(Component):
    """
    apiMethod POST

    apiLabel {{ _("资源模型创建模型") }}

    ### 功能描述

    资源模型创建模型

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | code  | string | 是    | 模型唯一标识 |
    | model_type   | string | 是    | 模型类型 |
    | clone_model   | string | 否    | 克隆模型 |
    | model_group        | string | 否    | 模型分组 |
    | built_in        | string | 否    | 是否内置 |
    | name        | string | 否    | 模型名称 |

    ### 请求参数示例

    ```json
    {
        "bk_app_code": "xxx",
        "bk_app_secret": "xxx",
        "bk_username": "admin",
        "code": "xxx",
        "model_type": "xxx",
        "clone_model": "xxx",
        "model_group": "xxx",
        "built_in": true,
        "name": "xxx"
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
    curl -s -X POST 'http://<网关地址>/c/compapi/cmdb/model_create/' \
      -H 'Content-Type: application/json' \
      -d '{"bk_app_code": "xxx", "bk_app_secret": "xxx", "bk_username": "admin", "code": "xxx", "model_type": "xxx", "clone_model": "xxx", "model_group": "xxx", "built_in": "xxx", "name": "xxx"}'
    ```

    """
    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        code = forms.Field()
        model_type = forms.Field()
        clone_model = forms.Field(required=False)
        model_group = forms.Field()
        built_in = forms.BooleanField(required=False)
        name = forms.Field()

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["code", "model_type", "clone_model", "model_group", "built_in", "name"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params["operator"] = self.current_user.username
        # print(self.request.wsgi_request.COOKIES)
        # 请求系统接口
        response = self.outgoing.http_client.post(
            host=configs.host,
            path="{}model-operation/".format(base_api_url),
            # params=json.dumps(params),
            data=json.dumps(params),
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
