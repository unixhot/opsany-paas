# -*- coding: utf-8 -*-
from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class GetZabbixServerListSecret(Component):
    """
    apiMethod GET

    apiLabel {{ _("获取Zabbix Server实例列表(含凭据)") }}

    ### 功能描述

    获取 Zabbix Server 实例列表（含连接凭据），供监控平台同步面板数据源使用。

    为什么不复用 get_zabbix_server_list：
      那个接口给前端下拉用，返回 to_monitor_safe_dict（脱敏，无 url/密码）；
      监控面板的 ZabbixAdapter 是直连 JSON-RPC，需要 url / 账号 / 密码 / version，
      因此单独开一个含凭据的接口，只在集群内网经 ESB 调用。

    ### 请求参数
    {{ common_args_desc }}

    | 参数名 | 类型 | 必填 | 说明 |
    | --- | --- | --- | --- |
    | params | string | 否 | - |

    ### 返回结果示例

    ```python
    {
        "code": 200,
        "apicode": 20012,
        "result": true,
        "message": "获取相关信息成功",
        "data": [
            {"id": 1, "name": "默认Zabbix", "zabbix_url": "http://10.0.0.9:8080",
             "zabbix_username": "Admin", "zabbix_password": "xxx",
             "version": "6.0", "default": true, "zabbix_state": true}
        ]
    }
    ```
    """

    sys_name = configs.SYSTEM_NAME

    class Form(BaseComponentForm):
        params = forms.Field(required=False)

        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["params"])

    def handle(self):
        params = self.form_data
        params['operator'] = self.current_user.username

        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}get-zabbix-server-list-secret/'.format(base_api_url),
            params=params,
            data=None,
            cookies=self.request.wsgi_request.COOKIES,
        )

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

        self.response.payload = result
