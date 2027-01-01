# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs


class GetAlert(Component):
    """
    apiMethod GET

    apiLabel {{ _("获取应用监控告警") }}

    ### 功能描述

    获取应用监控告警

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | page_size | string | 否  | 每页数量 |
    | alert_type | string | 否  | 告警类型 node：主机组件告警 blackbox：服务拨测告警 all：全部告警 |
    | severity | string | 否  | 告警级别 |
    | params | string | 否  | 额外参数 |

        ### 请求参数示例

    ```text
    /c/compapi/prom/get_alert/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&page=xxx&page_size=xxx&alert_type=xxx&severity=xxx&params=xxx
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
    curl -s 'http://<网关地址>/c/compapi/prom/get_alert/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&page=xxx&page_size=xxx&alert_type=xxx&severity=xxx&params=xxx'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        page = forms.Field(required=False)
        page_size = forms.Field(required=False)
        alert_type = forms.Field(required=False)
        severity = forms.Field(required=False)
        params = forms.Field(required=False)


        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["page", "page_size", "alert_type", "severity", "params"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}get-alert/'.format(configs.base_api_url),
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
