# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class DeleteIpManagerSubnet(Component):
    """
    apiMethod DELETE

    apiLabel {{ _("删除IP地址管理子网（支持批量删除，子网下的IP地址会一并删除）") }}

    ### 功能描述

    删除IP地址管理子网（支持批量删除，子网下的IP地址会一并删除）

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | id | int/list/str | 是  | 子网ID，支持单个 id（1）、列表（[1,2]）、逗号分隔字符串（"1,2"） |

    ### 请求参数示例

    ```python
    {
        "bk_app_code": "esb-test-app",
        "bk_app_secret": "xxx",
        "bk_token": "xxx-xxx-xxx-xxx-xxx",
        "id": [1, 2]
    }
    ```

    ### 返回结果示例

    ```python
    {
        "code": 200,
        "apicode": 20004,
        "result": true,
        "request_id": xxxxxxxxxxxxxxxxxxxxxxxx,
        "message": "删除成功",
        "data": {
            "deleted_id_list": [1, 2],
            "not_exists_id_list": [],
            "deleted_ip_count": 512
        }
    }
    ```

    ### 调用示例

    ```bash
    curl -s -X POST 'http://<网关地址>/c/compapi/control/delete_ip_manager_subnet/' \
      -H 'Content-Type: application/json' \
      -d '{"bk_app_code": "xxx", "bk_app_secret": "xxx", "bk_username": "admin", "id": "xxx", "ids": "xxx"}'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        id = forms.Field(required=False)
        ids = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            data = self.get_cleaned_data_when_exist(keys=["id", "ids"])
            # 兼容只传 id 或只传 ids 两种调用方式
            if not (data.get("id") or data.get("ids")):
                raise forms.ValidationError("参数 id 不能为空，支持单个 id 或 id 列表")
            return data

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.delete(
            host=configs.host,
            path='{}ip-manager-subnet/'.format(base_api_url),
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
                'message': response['message'],
                'request_data': params
            }

        # 设置组件返回结果，payload为组件实际返回结果
        self.response.payload = result
