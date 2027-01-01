# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class PutIpManagerSubnet(Component):
    """
    apiMethod PUT

    apiLabel {{ _("修改IP地址管理子网（仅支持 C 类网段掩码 /24 ~ /31）") }}

    ### 功能描述

    修改IP地址管理子网（仅支持 C 类网段掩码 /24 ~ /31）

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | id | int | 是  | 子网ID |
    | name | str | 是  | 子网名称，全局唯一 |
    | subnet_addr | str | 是  | 子网地址，支持 192.168.1.0 、192.168.1.0/24 、"192.168.1.0 255.255.255.0" 三种写法，须为网络地址（主机位为0）。地址中的掩码位仅支持 C 类（24~31） |
    | ip_manager_group | int | 是  | 分组ID |
    | controller | int | 是  | 控制器ID |
    | subnet_mask | str | 否  | 子网掩码，仅支持 C 类网段（掩码位 24~31，即 255.255.255.0 ~ 255.255.255.254），支持 255.255.255.0 或 24 两种写法，默认 255.255.255.0。B 类掩码（16~23）单网段地址数最多 65534 个，扫描耗时长，已不支持 |
    | description | str | 否  | 描述 |
    | vlan_name | str | 否  | VLAN名称 |
    | location | str | 否  | 位置 |
    | add_type | str | 否  | 添加方式：custom（自定义添加）/ csv（Excel导入），默认 custom |
    | timeout | int | 否  | 扫描超时时间(秒)，1~86400，默认 300 |

    ### 请求参数示例

    ```python
    {
        "bk_app_code": "esb-test-app",
        "bk_app_secret": "xxx",
        "bk_token": "xxx-xxx-xxx-xxx-xxx",
        "id": 1,
        "name": "办公网",
        "subnet_addr": "192.168.1.0",
        "ip_manager_group": 1,
        "controller": 1
    }
    ```

    ### 返回结果示例

    ```python
    {
        "code": 200,
        "apicode": 20000,
        "result": true,
        "request_id": xxxxxxxxxxxxxxxxxxxxxxxx,
        "message": "相关信息更新成功",
        "data": {
            "id": 1,
            "name": "办公网"
        }
    }
    ```

    ### 调用示例

    ```bash
    curl -s -X POST 'http://<网关地址>/c/compapi/control/put_ip_manager_subnet/' \
      -H 'Content-Type: application/json' \
      -d '{"bk_app_code": "xxx", "bk_app_secret": "xxx", "bk_username": "admin", "id": "xxx", "name": "xxx", "subnet_addr": "xxx", "ip_manager_group": "xxx", "controller": "xxx", "subnet_mask": "xxx", "description": "xxx", "vlan_name": "xxx", "location": "xxx", "add_type": "xxx", "timeout": "xxx"}'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        id = forms.Field(required=True)
        name = forms.Field(required=True)
        subnet_addr = forms.Field(required=True)
        ip_manager_group = forms.Field(required=True)
        controller = forms.Field(required=True)
        subnet_mask = forms.Field(required=False)
        description = forms.Field(required=False)
        vlan_name = forms.Field(required=False)
        location = forms.Field(required=False)
        add_type = forms.Field(required=False)
        timeout = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(
                keys=["id", "name", "subnet_addr", "ip_manager_group", "controller", "subnet_mask",
                      "description", "vlan_name", "location", "add_type", "timeout"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.put(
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
