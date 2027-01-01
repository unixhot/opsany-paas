# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm, TypeCheckField, ListField
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class GetLinkInst(Component):
    """
    apiMethod POST

    apiLabel {{ _("获取关联模型数据") }}

    ### 功能描述

    获取模型实例关联模型实例数据

    ### 请求参数
      {{ common_args_desc }}
  
    #### 接口参数
 
    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | model_code | str | 否   | 模型code |
    | model_code_name | str | 是 | 模型名称 |
    | code | int | 是 | 数据code |
    | field_code | str | 是    | 模型字段 |
    | search | str | 是   | 搜索 |
    | current | int | 否    | 当前页 |
    | pageSize | int | 否    | 每页数量 |
    | search_type | str | 否   | 筛选字段 |
    | search_data | str | 否   | 筛选数据 |

        ### 请求参数示例

    ```json
    {
        "bk_app_code": "xxx",
        "bk_app_secret": "xxx",
        "bk_username": "admin",
        "model_code_name": "xxx",
        "model_code": "xxx",
        "code": "xxx",
        "field_code": "xxx",
        "search": "xxx",
        "current": "xxx",
        "pageSize": "xxx",
        "search_type": "xxx",
        "search_data": "xxx"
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
    curl -s -X POST 'http://<网关地址>/c/compapi/cmdb/get_link_inst/' \
      -H 'Content-Type: application/json' \
      -d '{"bk_app_code": "xxx", "bk_app_secret": "xxx", "bk_username": "admin", "model_code_name": "xxx", "model_code": "xxx", "code": "xxx", "field_code": "xxx", "search": "xxx", "current": "xxx", "pageSize": "xxx", "search_type": "xxx", "search_data": "xxx"}'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        model_code_name = forms.Field(required=False)
        model_code = forms.Field(required=False)
        code = forms.Field(required=False)
        field_code = forms.Field()
        search = forms.Field(required=False)
        current = forms.Field(required=False)
        pageSize = forms.Field(required=False)
        search_type = forms.Field(required=False)
        search_data = forms.Field(required=False)
        # pass
        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["model_code_name", "model_code", "code", "field_code", "search", "current", "pageSize", "search_type", "search_data"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username
        
        # print("esb_params", params)

       # 请求系统接口
        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}get-link-inst/'.format(base_api_url),
            params=params,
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
