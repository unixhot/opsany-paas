# -*- coding: utf-8 -*-
from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class GetPromServerList(Component):
    """
    apiMethod GET

    apiLabel {{ _("获取Prometheus Server实例列表") }}

    ### 功能描述

    获取 Prometheus Server 实例列表（监控平台同步面板数据源使用）。

    与 get_zabbix_server_list 的差异：Zabbix 由 control 代理查询，
    只返回 id/name 等元信息；Prometheus 由 monitor 直连，因此这里返回
    完整连接配置（含 prom_url / prom_username / prom_password），
    接口只在集群内网经 ESB 调用。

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
        "request_id": xxxxxxxxxxxxxxxxxxxxxxxx,
        "message": "获取相关信息成功",
        "data": [
            {"id": 1, "name": "内置Prometheus", "prom_url": "http://10.0.0.9:9090",
             "prom_username": "admin", "prom_password": "xxx",
             "basic_auth": true, "default": true, "prom_state": true}
        ]
    }
    ```

    ### 调用示例

    ```bash
    curl -s 'http://<网关地址>/c/compapi/control/get_prom_server_list/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin'
    ```
    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    class Form(BaseComponentForm):
        params = forms.Field(required=False)

        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["params"])

    def handle(self):
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}get-prom-server-list/'.format(base_api_url),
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
