# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class GetIpManagerOptions(Component):
    """
    apiMethod GET

    apiLabel {{ _("获取IP地址管理创建/修改子网所需的基础数据（子网掩码、分组、枚举）") }}

    ### 功能描述

    获取IP地址管理创建/修改子网所需的基础数据（子网掩码、分组、枚举）
    仅返回 C 类网段掩码（255.255.255.0 ~ 255.255.255.254，掩码位 24~31）
    B 类网段扫描量为 255*255 级别，耗时长且不便于展示，故不再提供
    控制器列表请使用已有组件 get_controller_proxy（controller-proxy/）

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | ip_type | str | 否  | 子网掩码类型，仅支持 C（C 类网段），默认 C；传 B / all 等其他值会报错 |

    ### 请求参数示例

    ```python
    {
        "bk_app_code": "esb-test-app",
        "bk_app_secret": "xxx",
        "bk_token": "xxx-xxx-xxx-xxx-xxx",
        "ip_type": "C"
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
            "subnet_mask_list": [{"mask_count": 24, "subnet_mask": "255.255.255.0", "ip_type": "C"}],
            "default_subnet_mask": "255.255.255.0",
            "default_timeout": 300,
            "group_list": [],
            "scan_status_list": [],
            "ip_state_list": [],
            "add_type_list": []
        }
    }
    ```

    ### 调用示例

    ```bash
    curl -s 'http://<网关地址>/c/compapi/control/get_ip_manager_options/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&ip_type=xxx'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        ip_type = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["ip_type"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}ip-manager-options/'.format(base_api_url),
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
