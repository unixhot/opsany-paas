# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class PromServerCheckCreateOrUpdate(Component):
    """
    apiMethod POST

    apiLabel {{ _("更新服务拨测yml文件") }}

    ### 功能描述

    更新服务拨测yml文件

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | proxy_id | int | 是  | Prom实例 |
    | yml_str | string | 是  | 规则 |
    | file_name | string | 否  | 文件名 |
    | params | string | 否  | 参数 |

    ### 请求参数示例

    ```python
    {
        "bk_app_code": "esb-test-app",
        "bk_app_secret": "xxx",
        "bk_token": "xxx-xxx-xxx-xxx-xxx",
        "proxy_id": 1,
        "yml_str": "group ...",
        "file_name": "xxx-rules.yml",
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
        "data":  {
            'file_name': '1f34a5bf0ec24d0db8e4efbddecfe703-rules.yml',
            'file_url': '/opt/opsany/uploads/prometheus-config/rules/1f34a5bf0ec24d0db8e4efbddecfe703-rules.yml'}
    }
    }
    ```

    ### 调用示例

    ```bash
    curl -s -X POST 'http://<网关地址>/c/compapi/control/prom_server_check_create_or_update/' \
      -H 'Content-Type: application/json' \
      -d '{"bk_app_code": "xxx", "bk_app_secret": "xxx", "bk_username": "admin", "proxy_id": "xxx", "yml_str": "xxx", "file_name": "xxx", "params": "xxx"}'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        proxy_id = forms.Field()
        yml_str = forms.Field()
        file_name = forms.Field(required=False)
        params = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["proxy_id", "yml_str", "file_name", "params"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username
        # 请求系统接口
        response = self.outgoing.http_client.post(
            host=configs.host,
            path='{}prom-server-check-create-or-update/'.format(base_api_url),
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
                'data': response['data'],
            }
        else:
            result = {
                'api_code': response['errcode'],
                'result': False,
                'message': response['message'],
                'errors': response.get('errors', ""),
                'request_data': params
            }

        # 设置组件返回结果，payload为组件实际返回结果
        self.response.payload = result
