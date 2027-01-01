# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class DeployTaskUpdate(Component):
    """
    apiMethod POST

    apiLabel {{ _("修改部署任务") }}

    ### 功能描述

    修改部署任务

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | application | string | 是  | 应用ID |
    | code | string | 是  | 描述 |
    | description | string | 是  | 描述 |
    | name | string | 是  | 任务名称 |
    | parameter_list | string | 是  | 参数数据 |
    | step_list | string | 是  | 步骤数据 |

    ### 请求参数示例

    ```python
    {
        "bk_app_code": "esb-test-app",
        "bk_app_secret": "xxx",
        "bk_token": "xxx-xxx-xxx-xxx-xxx",
        "url":  "http://st2_url.com",
        "api_key": "LPDMDMPVOMDOPVDVNDLKLD"
    }
    ```

    ### 返回结果示例

    ```python
    {
        "code": 200,
        "apicode": 20003,
        "result": true,
        "request_id": xxxxxxxxxxxxxxxxxxxxxxxx,
        "message": "操作成功",
        "data": "xxxxxxx"
    }
    ```

    ### 调用示例

    ```bash
    curl -s -X POST 'http://<网关地址>/c/compapi/deploy/deploy_task_update/' \
      -H 'Content-Type: application/json' \
      -d '{"bk_app_code": "xxx", "bk_app_secret": "xxx", "bk_username": "admin", "application": "xxx", "code": "xxx", "description": "xxx", "name": "xxx", "parameter_list": "xxx", "step_list": "xxx"}'
    ```

    """


    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        application = forms.Field(required=True)
        code = forms.Field(required=True)
        description = forms.Field(required=False)
        name = forms.Field(required=True)
        parameter_list = forms.Field(required=False)
        step_list = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["application", "code", "description", "name", "parameter_list", "step_list"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username
        # 请求系统接口
        response = self.outgoing.http_client.put(
            host=configs.host,
            path='{}deploy-task/'.format(base_api_url),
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
                'data': response.get("data"),
            }
        else:
            result = {
                'api_code': response['errcode'],
                'result': False,
                'message': response['message'],
                'request_data': params
            }

        # 设置组件返回结果，payload为组件实际返回结果
        self.response.payload = result
