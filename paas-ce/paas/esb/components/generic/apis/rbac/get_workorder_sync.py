# -*- coding: utf-8 -*-
"""
"""
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs


class GetWorkorderSync(Component):
    """
    apiMethod GET

    apiLabel {{ _("获取统一权限部门信息和用户信息") }}

    ### 功能描述

    获取所有的用户

    ### 请求参数

    #### 接口参数

    | 参数名 | 类型 | 必填 | 说明 |
    | --- | --- | --- | --- |
    | data_type | string | 否 | 传 domain_dep_user 时按登录域返回（旧结构），大数据量环境慎用 |
    | paginated | string | 否 | 传 1 开启分页；**大用户量环境必须开启**，否则全量序列化会把 rbac 进程内存打爆 |
    | page | int | 否 | 用户分页页码，默认 1 |
    | per_page | int | 否 | 每页用户数，默认 2000，最大 5000 |
    | dep_page | int | 否 | 部门分页页码，默认 1 |
    | dep_per_page | int | 否 | 每页部门数，默认同 per_page |
    | include_dept | string | 否 | 传 0 时本页不返回部门（翻用户页时用，减少响应体积） |
    | include_user | string | 否 | 传 0 时本页不返回用户（翻部门页时用） |

    ### 请求参数示例

    ```text
    /c/compapi/rbac/get_workorder_sync/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&paginated=1&page=1&per_page=2000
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
    curl -s 'http://<网关地址>/c/compapi/rbac/get_workorder_sync/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        # 分页参数：大用户量环境必须分页，否则 rbac 全量序列化会 OOM
        paginated = forms.CharField(required=False)
        page = forms.IntegerField(required=False)
        per_page = forms.IntegerField(required=False)
        dep_page = forms.IntegerField(required=False)
        dep_per_page = forms.IntegerField(required=False)
        include_dept = forms.CharField(required=False)
        include_user = forms.CharField(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        # 🔴 必须显式列出 keys：留空会把查询参数全部丢掉，
        #    分页参数到不了 rbac，接口永远返回全量（就是 OOM 的根因之一）。
        def clean(self):
            return self.get_cleaned_data_when_exist(
                keys=["paginated", "page", "per_page", "dep_page", "dep_per_page",
                      "include_dept", "include_user"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.get(
            host=configs.host,
            path=configs.base_api_url + 'get_workorder_sync/',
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
