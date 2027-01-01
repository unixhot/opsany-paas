# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class GetApplications(Component):
    """
    apiMethod GET

    apiLabel {{ _("获取全部应用") }}

    ### 功能描述

    获取应用平台全部应用

    ### 请求参数
    {{ common_args_desc }}


    本接口无业务参数，仅需公共参数 bk_app_code / bk_app_secret / bk_username。

    ### 返回结果示例

    ```python
    {
        "code": 200,
        "successcode": 20002,
        "message": "信息获取成功",
        "data": [
            {
                "app_visible_name": "XXXXX",
                "app_name": "XXX",
                "app_id": null
            },
            {
                "app_visible_name": "XXXXXX",
                "app_name": "XXX",
                "app_id": "123"
            },
            {
                "app_visible_name": "XXXXX",
                "app_name": "XXX",
                "app_id": "yy18738587338"
            },
            {
                "app_visible_name": "XXXXX",
                "app_name": "test",
                "app_id": null
            },
            {
                "app_visible_name": "测试应用",
                "app_name": "test",
                "app_id": "2024513"
            }
        ]
    }
    ```

    ### 调用示例

    ```bash
    curl -s 'http://<网关地址>/c/compapi/devops/get_applications/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        pass

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=[])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}applications/'.format(base_api_url),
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
