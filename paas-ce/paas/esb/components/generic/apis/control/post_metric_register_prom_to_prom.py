# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class PostMetricRegisterPromToProm(Component):
    """
    apiMethod POST

    apiLabel {{ _("注册指标采集实例到Prometheus") }}

    ### 功能描述

    注册主机安装的插件到Prometheus

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述   |
    | ----- | ------ | ---- | -------- |
    | prom_id | dict | 是    |Prometheus ID|
    | metric_plugin_code | dict | 是    | 指标插件唯一标识 |
    | consul_type | str | 是    | 注册还是注销 register or deregister |
    | host_list | dict | 是  | 主机列表或分组列表 |

        ### 请求参数示例

    ```json
    {
        "bk_app_code": "xxx",
        "bk_app_secret": "xxx",
        "bk_username": "admin",
        "prom_id": "xxx",
        "metric_plugin_code": "xxx",
        "host_list": "xxx",
        "consul_type": "xxx"
    }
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
    curl -s -X POST 'http://<网关地址>/c/compapi/control/post_metric_register_prom_to_prom/' \
      -H 'Content-Type: application/json' \
      -d '{"bk_app_code": "xxx", "bk_app_secret": "xxx", "bk_username": "admin", "prom_id": "xxx", "metric_plugin_code": "xxx", "host_list": "xxx", "consul_type": "xxx"}'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        prom_id = forms.Field(required=True)
        metric_plugin_code = forms.CharField(required=True)
        host_list = forms.Field(required=True)
        consul_type = forms.CharField(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["prom_id", "metric_plugin_code", "host_list", "consul_type"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username
        # 请求系统接口
        response = self.outgoing.http_client.post(
            host=configs.host,
            path='{}register-prom-to-prom/'.format(base_api_url),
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
                'message': response['message']
            }

        # 设置组件返回结果，payload为组件实际返回结果
        self.response.payload = result
