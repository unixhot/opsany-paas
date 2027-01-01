# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class GetHostInfoForDevelop(Component):
    """
    apiMethod GET

    apiLabel {{ _("通过应用唯一标识获取主机监控信息") }}

    ### 功能描述

    获取主机组下的主机（应用平台）

    ### 请求参数
    
    {{ common_args_desc }}
    
    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | page | int | 是    |  页码 |
    | pageSize | int | 是    |  页码 |
    | token_data | str | 是    |  token |
    | app_name_list | list or str | 是    |  应用唯一标识 |
    | filters | dict | 否    | 筛选 |
    | order_by | dict | 否    | 排序 |

        ### 请求参数示例

    ```text
    /c/compapi/control/get_host_info_for_develop/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&page=xxx&pageSize=xxx&token_data=xxx&app_name_list=xxx&filters=xxx&order_by=xxx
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
    curl -s 'http://<网关地址>/c/compapi/control/get_host_info_for_develop/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&page=xxx&pageSize=xxx&token_data=xxx&app_name_list=xxx&filters=xxx&order_by=xxx'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        page = forms.Field()
        pageSize = forms.Field()
        token_data = forms.Field(required=True)
        app_name_list = forms.Field(required=True)
        filters = forms.Field(required=False)
        order_by = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["app_name_list", "page", "pageSize", "filters", "token_data", "order_by"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username
        # 请求系统接口
        response = self.outgoing.http_client.post(
            host=configs.host,
            path='{}get-host-info-for-develop/'.format(base_api_url),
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
