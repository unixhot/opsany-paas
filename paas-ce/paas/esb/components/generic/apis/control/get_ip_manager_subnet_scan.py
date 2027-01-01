# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class GetIpManagerSubnetScan(Component):
    """
    apiMethod GET

    apiLabel {{ _("拉取IP地址管理子网扫描状态与扫描结果统计") }}

    ### 功能描述

    拉取IP地址管理子网扫描状态与扫描结果统计

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | id | int | 否  | 子网ID，与 cache_key 至少传一个；传入后返回该子网的扫描状态与统计 |
    | cache_key | str | 否  | 扫描缓存key（发起扫描接口返回），可用于轮询任务状态 |

    ### 请求参数示例

    ```python
    {
        "bk_app_code": "esb-test-app",
        "bk_app_secret": "xxx",
        "bk_token": "xxx-xxx-xxx-xxx-xxx",
        "id": 1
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
            "id": 1,
            "name": "办公网",
            "scan_status": "scanned",
            "scan_message": "扫描完成!",
            "ip_total_count": 254,
            "ip_used_count": 30,
            "ip_available_count": 224,
            "cache_key": "ip_subnet_scan_1",
            "run_state": null,
            "is_running": false
        }
    }
    ```

    ### 调用示例

    ```bash
    curl -s 'http://<网关地址>/c/compapi/control/get_ip_manager_subnet_scan/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&id=xxx&cache_key=xxx'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        id = forms.Field(required=False)
        cache_key = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["id", "cache_key"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}ip-manager-subnet-scan/'.format(base_api_url),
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
