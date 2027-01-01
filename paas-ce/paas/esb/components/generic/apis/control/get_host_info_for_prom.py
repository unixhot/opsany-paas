# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class GetHostInfoForProm(Component):
    """
    apiMethod GET

    apiLabel {{ _("获取分组下的节点(应用监控)") }}

    ### 功能描述

    获取主机组下的主机（应用监控）

    ### 请求参数
    {{ common_args_desc }}

    | 参数名 | 类型 | 必填 | 说明 |
    | --- | --- | --- | --- |
    | page | string | 是 | - |
    | pageSize | string | 是 | - |
    | token_data | string | 是 | - |
    | filter | string | 否 | - |
    | filter_dict | string | 否 | - |

        ### 请求参数示例

    ```text
    /c/compapi/control/get_host_info_for_prom/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&page=xxx&pageSize=xxx&token_data=xxx&filter=xxx&filter_dict=xxx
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
    curl -s 'http://<网关地址>/c/compapi/control/get_host_info_for_prom/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&page=xxx&pageSize=xxx&token_data=xxx&filter=xxx&filter_dict=xxx'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        page = forms.Field()
        pageSize = forms.Field()
        token_data = forms.Field(required=True)
        filter = forms.Field(required=False)
        filter_dict = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["page", "pageSize", "filter", "token_data", "filter_dict"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username
        # 请求系统接口
        response = self.outgoing.http_client.post(
            host=configs.host,
            path='{}get-host-info-for-prom/'.format(base_api_url),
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
