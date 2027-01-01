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


class GetModelField(Component):
    """
    apiMethod GET

    apiLabel {{ _("获取模型字段") }}

    ### 功能描述

    获取模型字段

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | model_code | str | 否   | 模型code |
    | field_type | str | 否   | 字段类型 默认全部 0 普通字段 1 从属关系字段 2 连接关系字段 |


        ### 请求参数示例

    ```text
    /c/compapi/cmdb/get_model_field/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&model_code=xxx&field_type=xxx&field_list=xxx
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
            {
			    code: "APPLICATION_name",
				name: "名称",
				attribute: { },
				index: 1,
				not_null: true,
				built_in: null,
				is_unique: null,
				type_name: "str",
				model_code: "APPLICATION",
				field_group_code: "APPLICATION_default",
				is_relationship_field: "",
				is_display: true,
				describe: ""
				},
        }
    }
    ```

    ### 调用示例

    ```bash
    curl -s 'http://<网关地址>/c/compapi/cmdb/get_model_field/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&model_code=xxx&field_type=xxx&field_list=xxx'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        model_code = forms.Field(required=False)
        field_type = forms.Field(required=False)
        field_list = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["model_code", "field_type", "field_list"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        data = self.form_data

        # 设置当前操作者
        data['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}field/'.format(base_api_url),
            params=data,
            headers=self.request.wsgi_request.g.headers if hasattr(self.request.wsgi_request, "g") else self.request.wsgi_request.headers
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
