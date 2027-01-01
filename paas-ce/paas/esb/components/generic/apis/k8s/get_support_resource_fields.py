# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs


class GetSupportResourceFields(Component):
    """
    apiMethod GET

    apiLabel {{ _("获取资源的字段或相关依赖字段") }}

    ### 功能描述

    获取资源的字段或相关依赖字段

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | resource_tree | list | 是  | 要获取字段的资源树 |
    | dependent_fields | dict | 是  | 要获取依赖字段数据 |

    ```

        ### 请求参数示例

    ```text
    /c/compapi/k8s/get_support_resource_fields/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&resource_tree=xxx&dependent_fields=xxx
    ```

### 返回结果示例

    ```python
    {
        "code": 200,
        "apicode": 20005,
        "result": true,
        "request_id": xxxxxxxxxxxxxxxxxxxxxxxx,
        "message": "相关信息获取成功",
        "data": [
            {
              ...
            }
        ]
    }
    ```

    ### 调用示例

    ```bash
    curl -s 'http://<网关地址>/c/compapi/k8s/get_support_resource_fields/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&resource_tree=xxx&dependent_fields=xxx'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        resource_tree = forms.Field(required=True)
        dependent_fields = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["resource_tree", "dependent_fields"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.post(
            host=configs.host,
            path='{}get-k8s-support-resource-fields/'.format(configs.base_api_url),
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
                'response': response,
                'data': response.get("data", None),
            }

        # 设置组件返回结果，payload为组件实际返回结果
        self.response.payload = result
