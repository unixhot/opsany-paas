# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class ResourceAuthGet(Component):
    """
    apiMethod GET

    apiLabel {{ _("获取资源授权列表") }}

    ### 功能描述

    获取资源授权列表

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | unique   | string | 否    | 授权唯一标识 |
    | search_type | str | 否   | 筛选字段 |
    | search_data | str | 否   | 筛选数据 |
    | current | int | 否    | 第几页 |
    | pageSize | int | 否    | 每页数量 |
    | bind_user | str | 否   | 是否携带绑定用户信息 |
    | exclude_username | str | 否   | 排查某用户 |
    | exclude_rbac_group_id | str | 否   | 排查某组 |

    ### 请求参数示例

    ```text
    /c/compapi/cmdb/resource_auth_get/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&unique=xxx&bind_user=xxx&search_type=xxx&search_data=xxx&current=xxx&pageSize=xxx&exclude_username=xxx&exclude_rbac_group_id=xxx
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
    curl -s 'http://<网关地址>/c/compapi/cmdb/resource_auth_get/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&unique=xxx&bind_user=xxx&search_type=xxx&search_data=xxx&current=xxx&pageSize=xxx&exclude_username=xxx&exclude_rbac_group_id=xxx'
    ```

    """
    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        unique = forms.Field(required=False)
        bind_user = forms.Field(required=False)
        search_type = forms.Field(required=False)
        search_data = forms.Field(required=False)
        current = forms.Field(required=False)
        pageSize = forms.Field(required=False)
        exclude_username = forms.Field(required=False)
        exclude_rbac_group_id = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["unique", "bind_user", "search_type", "search_data", "current", "pageSize", "exclude_username", "exclude_rbac_group_id"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data
        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.get(
            host=configs.host,
            path="{}resource-auth/".format(base_api_url),
            params=params,
            data={},
            # cookies=self.request.wsgi_request.COOKIES,
            headers=self.request.wsgi_request.g.headers if hasattr(self.request.wsgi_request, "g") else self.request.wsgi_request.headers
        )

        # 对结果进行解析
        code = response["code"]
        if code == 200:
            result = {
                "code": response["code"],
                "api_code": response["successcode"],
                "message": response["message"],
                "result": True,
                "data": response["data"],
            }
        else:
            result = {
                "api_code": response["errcode"],
                "result": False,
                "message": response["message"]
            }

        # 设置组件返回结果，payload为组件实际返回结果
        self.response.payload = result
