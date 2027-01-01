# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class GetMonitorResourceInfo(Component):
    """
    apiMethod GET

    apiLabel {{ _("获取已经监控纳管的主机等实例（云管平台）") }}

    ### 功能描述

    获取已经监控纳管的主机等实例（云管平台）

    ### 请求参数
    {{ common_args_desc }}

    | 参数名 | 类型 | 必填 | 说明 |
    | --- | --- | --- | --- |
    | resource_type | string | 否 | - |
    | monitor_type | string | 否 | - |
    | data_type | string | 否 | - |
    | load_info | string | 否 | - |
    | params | string | 否 | - |
    | filter | string | 否 | - |

        ### 请求参数示例

    ```text
    /c/compapi/control/get_monitor_resource_info/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&resource_type=xxx&monitor_type=xxx&data_type=xxx&load_info=xxx&params=xxx&filter=xxx
    ```

### 返回结果示例

    ```python
    {
        "code": 200,
        "apicode": 20012,
        "result": true,
        "request_id": xxxxxxxxxxxxxxxxxxxxxxxx,
        "message": "获取相关信息成功"
    }
    ```

    ### 调用示例

    ```bash
    curl -s 'http://<网关地址>/c/compapi/control/get_monitor_resource_info/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&resource_type=xxx&monitor_type=xxx&data_type=xxx&load_info=xxx&params=xxx&filter=xxx'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        resource_type = forms.Field(required=False)
        monitor_type = forms.Field(required=False)
        data_type = forms.Field(required=False)
        load_info = forms.Field(required=False)
        params = forms.Field(required=False)
        filter = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["resource_type", "monitor_type", "data_type", "load_info", "params", "filter"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}get-monitor-resource-info/'.format(base_api_url),
            params=params,
            data=None,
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
