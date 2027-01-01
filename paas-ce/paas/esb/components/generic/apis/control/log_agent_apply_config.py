# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class LogAgentApplyConfig(Component):
    """
    apiMethod POST

    apiLabel {{ _("日志平台-下发/移除Filebeat配置") }}

    ### 功能描述

    插件配置下发/移除（日志平台插件中心编排；file_role=global|task|pipeline，package_code=filebeat|logstash）

    ### 请求参数
    {{ common_args_desc }}

    | 参数名 | 类型 | 必填 | 说明 |
    | --- | --- | --- | --- |
    | host_names | string | 否 | - |
    | config_name | string | 否 | - |
    | config_content | string | 否 | - |
    | file_role | string | 否 | - |
    | action | string | 否 | - |
    | restart | string | 否 | - |
    | config_dir | string | 否 | - |
    | install_type | string | 否 | - |
    | operator | string | 否 | - |
    | package_code | string | 否 | - |

        ### 请求参数示例

    ```json
    {
        "bk_app_code": "xxx",
        "bk_app_secret": "xxx",
        "bk_username": "admin",
        "host_names": "xxx",
        "config_name": "xxx",
        "config_content": "xxx",
        "file_role": "xxx",
        "action": "xxx",
        "restart": "xxx",
        "config_dir": "xxx",
        "install_type": "xxx",
        "operator": "xxx",
        "package_code": "xxx"
    }
    ```

### 返回结果示例

    ```python
    {
        "code": 200,
        "apicode": 20000,
        "result": true,
        "request_id": "xxxxxxxx",
        "message": "信息获取成功"
    }
    ```

    ### 调用示例

    ```bash
    curl -s -X POST 'http://<网关地址>/c/compapi/control/log-agent-apply-config/' \
      -H 'Content-Type: application/json' \
      -d '{"bk_app_code": "xxx", "bk_app_secret": "xxx", "bk_username": "admin", "host_names": "xxx", "config_name": "xxx", "config_content": "xxx", "file_role": "xxx", "action": "xxx", "restart": "xxx", "config_dir": "xxx", "install_type": "xxx", "operator": "xxx", "package_code": "xxx"}'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        host_names = forms.Field(required=False)
        config_name = forms.Field(required=False)
        config_content = forms.Field(required=False)
        file_role = forms.Field(required=False)
        action = forms.Field(required=False)
        restart = forms.Field(required=False)
        config_dir = forms.Field(required=False)
        install_type = forms.Field(required=False)
        operator = forms.Field(required=False)
        package_code = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=['host_names', 'config_name', 'config_content', 'file_role', 'action', 'restart', 'config_dir', 'install_type', 'operator', 'package_code'])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 请求系统接口
        response = self.outgoing.http_client.post(
            host=configs.host,
            path='{}log-agent-apply-config/'.format(base_api_url),
            params=params if False else None,
            data=None if False else json.dumps(params),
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
