# -*- coding: utf-8 -*-
"""
Copyright © 2012-2017 Tencent BlueKing. All Rights Reserved. 蓝鲸智云 版权所有
"""
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class ModelGet(Component):
    """
    apiMethod GET

    apiLabel {{ _("资源模型获取模型列表") }}

    ### 功能描述

    资源模型获取模型列表

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | model_group  | string | 是    | 模型分组 |
    | model_type        | int | 否    | 模型类型 |
    | name    | int | 否    | 模型名称 |
    | model_code | string | 否    | 模型唯一标识 |
    | is_stop | string | 否    | 是否停用 |


        ### 请求参数示例

    ```text
    /c/compapi/cmdb/model_get/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&model_group=xxx&model_type=xxx&name=xxx&model_code=xxx&is_stop=xxx
    ```

### 返回结果示例

    ```python
    {
        "code": 200,
        "apicode": 20007,
        "result": true,
        "request_id": xxxxxxxxxxxxxxxxxxxxxxxx,
        "message": "相关信息获取成功",
        "data": {
        }
    }
    ```

    ### 调用示例

    ```bash
    curl -s 'http://<网关地址>/c/compapi/cmdb/model_get/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&model_group=xxx&model_type=xxx&name=xxx&model_code=xxx&is_stop=xxx'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        model_group = forms.Field(required=False)
        model_type = forms.Field(required=False)
        name = forms.Field(required=False)
        model_code = forms.Field(required=False)
        is_stop = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=['model_group', 'model_type', 'name', 'model_code', 'is_stop'])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}model-operation/'.format(base_api_url),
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
                'data': response['data'],       # 在这里处理返回的数据，可以处理让用户不想看到的内容
            }
        else:
            result = {
                'api_code': response['errcode'],
                'result': False,
                'message': response['message']
            }

        # 设置组件返回结果，payload为组件实际返回结果
        self.response.payload = result
