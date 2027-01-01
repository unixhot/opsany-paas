# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class GetIpManagerSubnet(Component):
    """
    apiMethod GET

    apiLabel {{ _("获取IP地址管理子网列表 / 子网详情") }}

    ### 功能描述

    获取IP地址管理子网列表 / 子网详情

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | id | int | 否  | 子网ID，传入则返回该子网详情 |
    | ip_manager_group | int | 否  | 分组ID，返回该分组及子分组下的子网 |
    | controller | int | 否  | 控制器ID |
    | scan_status | str | 否  | 扫描状态：not_scan / scanning / scanned / scan_fail |
    | search_type | str | 否  | 筛选字段，默认 name，可选 name、subnet_addr、description、vlan_name、location |
    | search_data | str | 否  | 筛选数据，与 search_type 配合使用 |
    | current | int | 否  | 页码，默认 1 |
    | pageSize | int | 否  | 每页条数，默认 10，最大 1000 |

    ### 请求参数示例

    ```python
    {
        "bk_app_code": "esb-test-app",
        "bk_app_secret": "xxx",
        "bk_token": "xxx-xxx-xxx-xxx-xxx",
        "search_type": "name",
        "search_data": "办公网",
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
                    "name": "办公网",
                    "subnet_addr": "192.168.1.0",
                    "subnet_mask": "255.255.255.0",
                    "scan_status": "scanned"
                }
            ]
        }
    }
    ```

    ### 调用示例

    ```bash
    curl -s 'http://<网关地址>/c/compapi/control/get_ip_manager_subnet/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&id=xxx&ip_manager_group=xxx&controller=xxx&scan_status=xxx&search_type=xxx&search_data=xxx&current=xxx&pageSize=xxx'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        id = forms.Field(required=False)
        ip_manager_group = forms.Field(required=False)
        controller = forms.Field(required=False)
        scan_status = forms.Field(required=False)
        search_type = forms.Field(required=False)
        search_data = forms.Field(required=False)
        current = forms.Field(required=False)
        pageSize = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(
                keys=["id", "ip_manager_group", "controller", "scan_status",
                      "search_type", "search_data", "current", "pageSize"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}ip-manager-subnet/'.format(base_api_url),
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
