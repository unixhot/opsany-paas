# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class PostMetricExprGetValue(Component):
    """
    apiMethod POST

    apiLabel {{ _("根据指标表达式获取相关数据") }}

    ### 功能描述

    根据指标表达式获取相关数据

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | expr_list | list |  是  | 表达式列表(包含model_code,unique,expr)  |
    | zabbix_expr_list | list |  否  | zabbix表达式列表  |
    | prom_expr_list | list | 否   | prometheus表达式列表 |
    | data_ype | str |  否 | 数据类型 |
    | params | dict |  否 | 参数 |

        ### 请求参数示例

    ```json
    {
        "bk_app_code": "xxx",
        "bk_app_secret": "xxx",
        "bk_username": "admin",
        "expr_list": "xxx",
        "zabbix_expr_list": "xxx",
        "prom_expr_list": "xxx",
        "data_ype": "xxx",
        "params": "xxx"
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
    curl -s -X POST 'http://<网关地址>/c/compapi/control/post_metric_expr_get_value/' \
      -H 'Content-Type: application/json' \
      -d '{"bk_app_code": "xxx", "bk_app_secret": "xxx", "bk_username": "admin", "expr_list": "xxx", "zabbix_expr_list": "xxx", "prom_expr_list": "xxx", "data_ype": "xxx", "params": "xxx"}'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        expr_list = forms.Field(required=False)
        zabbix_expr_list = forms.Field(required=False)
        prom_expr_list = forms.Field(required=False)
        data_ype = forms.Field(required=False)
        params = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["expr_list", "zabbix_expr_list", "prom_expr_list", "data_ype", "params"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username
        # 请求系统接口
        response = self.outgoing.http_client.post(
            host=configs.host,
            path='{}metric-expr-get-value/'.format(base_api_url),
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
