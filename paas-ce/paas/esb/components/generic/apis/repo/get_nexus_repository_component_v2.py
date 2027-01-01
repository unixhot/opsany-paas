
# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class GetNexusRepositoryComponentV2(Component):
    """
    apiMethod GET

    apiLabel {{ _("获取资源（根据组）") }}

    ### 功能描述

    获取资源（根据组）

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | group_code | 是 | int | 组的id | 
    | repository_id | str | 是 | 制品库名称 |
    | search_type | str | 否 | 搜索的类型 |
    | search_data | str | 否 | 搜索的关键字 |
    | current | int | 否 | 当前页 |
    | sizePage | int | 否 | 每页要展示的数量 |
    ```

        ### 请求参数示例

    ```text
    /c/compapi/repo/get_nexus_repository_component_v2/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&group_code=1&repository_id=xxx&search_type=xxx&search_data=xxx&current=1&sizePage=1
    ```

### 返回结果示例

    ```json
    {
        "result": true,
        "code": 200,
        "apicode": 20000,
        "message": "success",
        "request_id": "xxxxxxxxxxxxxxxxxxxxxxxx",
        "data": {}
    }
    ```
    
    > `data` 的具体结构由各接口决定，调用方请以上述字段为准、`data` 按接口文档说明使用。

    ### 调用示例

    ```bash
    curl -s 'http://<网关地址>/c/compapi/repo/get_nexus_repository_component_v2/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&group_code=1&repository_id=xxx&search_type=xxx&search_data=xxx&current=1&sizePage=1'
    ```

    """  #

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        group_code = forms.IntegerField(required=True)
        repository_id = forms.CharField(required=True)
        search_type = forms.CharField(required=False)
        search_data = forms.CharField(required=False)
        current = forms.IntegerField(required=False)
        sizePage = forms.IntegerField(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["group_code", "repository_id", "search_type", "search_data",
                                                          "current", "sizePage"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}get-nexus-repository-component-v2/'.format(base_api_url),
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
                'message': response['message'],
                'response': response,
                'data': response.get("data", None),
            }

        # 设置组件返回结果，payload为组件实际返回结果
        self.response.payload = result
