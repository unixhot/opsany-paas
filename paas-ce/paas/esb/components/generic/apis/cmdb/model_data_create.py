# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class ModelDataCreate(Component):
    """
    apiMethod POST

    apiLabel {{ _("资源仓库新建数据") }}

    ### 功能描述

    资源仓库新建数据

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | model_code  | string | 是    | 模型唯一标识 |
    | parent_inst   | string | 否    | 从属关系实例ID |
    | import_type   | str | 否    | 数据来源 |
    | data        | dict | 否    | 新建的数据 |


    ### 请求参数示例

    ```python
    {
        "bk_app_code": "esb-test-app",
        "bk_app_secret": "xxx",
        "bk_token": "xxx-xxx-xxx-xxx-xxx",
        "model_code": "xxxxxxxxxxxxxxxx",
        "username": "huxingqi",
        "data": {
            "SERVER_name": "xxxxxxxxx",
            "SERVER_VISIBLE_NAME": "xxxxxxxxx",
            ....
        },
    }
    ```

    ### 返回结果示例

    ```python
    {
        "code": 200,
        "apicode": 20002,
        "result": true,
        "request_id": xxxxxxxxxxxxxxxxxxxxxxxx,
        "message": "相关信息创建成功",
        "data": {
            ...
        }
    }
    ```

    ### 调用示例

    ```bash
    curl -s -X POST 'http://<网关地址>/c/compapi/cmdb/model_data_create/' \
      -H 'Content-Type: application/json' \
      -d '{"bk_app_code": "xxx", "bk_app_secret": "xxx", "bk_username": "admin", "model_code": "xxx", "parent_inst": "xxx", "import_type": "xxx", "data": "xxx", "data_list": "xxx"}'
    ```

    """
    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        model_code = forms.Field()
        parent_inst = forms.Field(required=False)
        import_type = forms.Field(required=False)
        data = forms.Field(required=False)
        data_list = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["model_code", "parent_inst", "import_type","data", "data_list"])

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
            path="{}model-data-operation/".format(base_api_url),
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
