# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class GetZabbixMetric(Component):
    """
    apiMethod GET

    apiLabel {{ _("获取Zabbix资源监控项") }}

    ### 功能描述

    获取Zabbix资源监控项

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数
    | 字段   | 类型   | 必选   | 描述  |
    | ----- | ----- | ----- | ----- |
    | unique | string | 是 | 资源唯一标识 |
    | search_data_type | string | 是 | 资源类型 |

        ### 请求参数示例

    ```text
    /c/compapi/control/get_zabbix_metric/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&unique=xxx&search_data_type=xxx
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
    curl -s 'http://<网关地址>/c/compapi/control/get_zabbix_metric/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&unique=xxx&search_data_type=xxx'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        unique = forms.Field(required=True)
        search_data_type = forms.Field(required=True)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["unique", "search_data_type"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}get-zabbix-metric/'.format(base_api_url),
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
