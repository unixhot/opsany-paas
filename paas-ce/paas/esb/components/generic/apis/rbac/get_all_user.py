# -*- coding: utf-8 -*-
"""
"""
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs


class GetAllUser(Component):
    """
    apiMethod GET

    apiLabel {{ _("获取统一权限全部用户") }}

    ### 功能描述

    获取所有的用户

    ### 请求参数

    #### 接口参数

    | 参数名 | 类型 | 必填 | 说明 |
    | --- | --- | --- | --- |
    | extend | string | 否 | - |
    | username | string | 否 | - |
    | chname | string | 否 | - |
    | search_username | string | 否 | - |
    | search_chname | string | 否 | - |
    | search_username_or_chname | string | 否 | - |
    | bk_role | string | 否 | - |
    | order_by | string | 否 | - |
    | search | string | 否 | - |

    ### 请求参数示例

    ```text
    /c/compapi/rbac/get_all_user/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&extend=xxx&username=xxx&chname=xxx&search_username=xxx&search_chname=xxx&search_username_or_chname=xxx&bk_role=xxx&order_by=xxx&search=xxx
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
    curl -s 'http://<网关地址>/c/compapi/rbac/get_all_user/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&extend=xxx&username=xxx&chname=xxx&search_username=xxx&search_chname=xxx&search_username_or_chname=xxx&bk_role=xxx&order_by=xxx&search=xxx'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        extend = forms.CharField(required=False)
        username = forms.CharField(required=False)
        chname = forms.CharField(required=False)
        search_username = forms.CharField(required=False)
        search_chname = forms.CharField(required=False)
        search_username_or_chname = forms.CharField(required=False)
        bk_role = forms.CharField(required=False)
        order_by = forms.CharField(required=False)
        search = forms.CharField(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=[
                "extend", "username", "chname", "search_username", "search_chname",
                "search_username_or_chname", "bk_role", "order_by", "search"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.get(
            host=configs.host,
            path=configs.base_api_url + 'get-all-user/',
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
                'data': response['data'],
            }
        else:
            result = {
                'api_code': response['errcode'],
                'result': False,
                'message': response['message']
            }

        # 设置组件返回结果，payload为组件实际返回结果
        self.response.payload = result
