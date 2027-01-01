# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class GetIpManagerAddress(Component):
    """
    apiMethod GET

    apiLabel {{ _("获取IP地址管理的IP地址列表 / IP地址详情") }}

    ### 功能描述

    获取IP地址管理的IP地址列表 / IP地址详情

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | id | int | 否  | IP地址ID，传入则返回该IP地址详情 |
    | ip_manager | int | 否  | 子网ID，查询列表时必传 |
    | state | str | 否  | IP状态筛选：Userd（已使用）/ Avacliable（可用）/ Notcsan（未扫描） |
    | ip_address | str | 否  | IP地址模糊筛选 |
    | current | int | 否  | 页码，默认 1 |
    | pageSize | int | 否  | 每页条数，默认 10，最大 1000 |

    ### 请求参数示例

    ```python
    {
        "bk_app_code": "esb-test-app",
        "bk_app_secret": "xxx",
        "bk_token": "xxx-xxx-xxx-xxx-xxx",
        "ip_manager": 1,
        "state": "Userd",
        "current": 1,
        "pageSize": 10
    }
    ```

    ### 返回结果示例

    ```python
    {
        "code": 200,
        "apicode": 20012,
        "result": true,
        "request_id": xxxxxxxxxxxxxxxxxxxxxxxx,
        "message": "获取相关信息成功",
        "data": {
            "current": 1,
            "pageSize": 10,
            "total": 1,
            "data": [
                {
                    "id": 1,
                    "ip_address": "192.168.1.10",
                    "state": "Userd"
                }
            ]
        }
    }
    ```

    ### 调用示例

    ```bash
    curl -s 'http://<网关地址>/c/compapi/control/get_ip_manager_address/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&id=xxx&ip_manager=xxx&state=xxx&ip_address=xxx&current=xxx&pageSize=xxx'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        id = forms.Field(required=False)
        ip_manager = forms.Field(required=False)
        state = forms.Field(required=False)
        ip_address = forms.Field(required=False)
        current = forms.Field(required=False)
        pageSize = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(
                keys=["id", "ip_manager", "state", "ip_address", "current", "pageSize"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}ip-manager-address/'.format(base_api_url),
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
