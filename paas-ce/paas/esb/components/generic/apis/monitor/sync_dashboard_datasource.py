# -*- coding: utf-8 -*-
"""管控平台采控管理 → 监控面板数据源同步（替代已下线的 Grafana 数据源）。

管控平台新增/修改/删除 Zabbix Server 时，通过本组件把连接信息同步成监控平台
自研监控面板的数据源（monitor_dashboard_datasource）。走 ESB 而不是让 control
直连 monitor：ESB 会用 monitor 应用的密钥签发 X-APP-CODE / X-APP-TOKEN，
control 无需持有其它 SaaS 的凭据。
"""
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs


class SyncDashboardDatasource(Component):
    """
    apiMethod POST

    apiLabel {{ _("同步监控面板数据源") }}

    ### 功能描述

    把管控平台采控管理里的 Zabbix / Prometheus 连接信息幂等同步为监控面板数据源。
    action=sync（默认）创建或更新内置数据源；action=delete 删除同名内置数据源。
    本接口只在集群内网经 ESB 调用，不对外暴露。

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段 | 类型 | 必选 | 描述 |
    | --- | --- | --- | --- |
    | action | string | 否 | sync（默认）/ delete |
    | ds_type | string | 是 | zabbix / prometheus |
    | name | string | 否 | 数据源名称，一般用采控里的服务名 |
    | url | string | 否 | 数据源地址 |
    | username | string | 否 | 账号 |
    | password | string | 否 | 口令 |
    | basic_auth | bool | 否 | 是否启用认证 |
    | verify_ssl | bool | 否 | 是否校验 SSL 证书 |
    | description | string | 否 | 说明 |

    ### 返回结果示例

    ```python
    {
        "code": 200,
        "apicode": 20012,
        "result": true,
        "message": "更新信息成功",
        "data": {"id": 1, "ds_type": "zabbix", "url": "http://127.0.0.1:8080"}
    }
    ```
    """

    sys_name = configs.SYSTEM_NAME

    class Form(BaseComponentForm):
        action = forms.Field(required=False)
        ds_type = forms.Field(required=True)
        name = forms.Field(required=False)
        url = forms.Field(required=False)
        username = forms.Field(required=False)
        password = forms.Field(required=False)
        basic_auth = forms.Field(required=False)
        verify_ssl = forms.Field(required=False)
        description = forms.Field(required=False)

        def clean(self):
            return self.get_cleaned_data_when_exist(keys=[
                "action", "ds_type", "name", "url", "username", "password",
                "basic_auth", "verify_ssl", "description",
            ])

    def handle(self):
        params = self.form_data
        params['operator'] = self.current_user.username

        response = self.outgoing.http_client.post(
            host=configs.host,
            path='{}dashboard-datasource-sync/'.format(configs.base_api_url),
            params=None,
            data=json.dumps(params),
            cookies=self.request.wsgi_request.COOKIES,
        )

        code = response['code']
        if code == 200:
            result = {
                'code': response['code'],
                'api_code': response['successcode'],
                'message': response['message'],
                'result': True,
                'data': response.get('data') or {},
            }
        else:
            result = {
                'api_code': response['errcode'],
                'result': False,
                'message': response['message'],
            }

        self.response.payload = result
