# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs


class PostCloudVendorResourceParameters(Component):
    """
    apiMethod GET

    apiLabel {{ _("获取要申请资源所需的参数") }}

    ### 功能描述

    获取要申请资源所需的参数

    ### 请求参数
    {{ common_args_desc }}

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | data | string | 是  | 要申请资源相关参数 |


        ### 请求参数示例

    ```text
    /c/compapi/cmp/post_cloud_vendor_resource_parameters/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&cloud_type=xxx&access_type=xxx&access_id=xxx&resource_type=xxx
    ```

### 返回结果示例

    ```python
    {
        "code": 200,
        "apicode": 20012,
        "result": true,
        "request_id": xxxxxxxxxxxxxxxxxxxxxxxx,
        "message": "相关信息更新成功"
    }
    ```

    ### 调用示例

    ```bash
    curl -s 'http://<网关地址>/c/compapi/cmp/post_cloud_vendor_resource_parameters/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&cloud_type=xxx&access_type=xxx&access_id=xxx&resource_type=xxx'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        cloud_type = forms.CharField(required=True)
        access_type = forms.CharField(required=True)
        access_id = forms.CharField(required=True)
        resource_type = forms.CharField(required=True)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["cloud_type", "access_type", "access_id", "resource_type"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.post(
            host=configs.host,
            path='{}cloud-vendor-resource-parameters/'.format(configs.base_api_url),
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
                'data': response['data'],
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
