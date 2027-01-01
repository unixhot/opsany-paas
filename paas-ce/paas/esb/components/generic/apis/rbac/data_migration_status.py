# -*- coding: utf-8 -*-
"""数据权限迁移状态（rbac → cmdb 旧入口提示用）。

背景：
    数据权限从 cmdb 迁移到 rbac 后，cmdb 的「资源授权」页面要显示三态提示
    （未迁移可编辑 / 执行中禁用 / 已完成只读）。状态由 rbac 侧落库记录，
    cmdb 通过本组件查询（应用级鉴权，非管理员也能读）。

接口：
    GET /c/compapi/rbac/data_migration_status/?source_app=cmdb
"""
from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs


class DataMigrationStatus(Component):
    """
    apiMethod GET

    apiLabel {{ _("查询数据权限迁移状态") }}

    ### 功能描述

    查询数据权限迁移状态（cmdb 旧「资源授权」页面的提示条使用）

    ### 请求参数
    {{ common_args_desc }}

    source_app   来源平台，默认 cmdb
    
    | 参数名 | 类型 | 必填 | 说明 |
    | --- | --- | --- | --- |
    | source_app | string | 否 | - |
    | operator | string | 否 | - |

    ### 请求参数示例

    ```text
    /c/compapi/rbac/data_migration_status/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&source_app=xxx&operator=xxx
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
    curl -s 'http://<网关地址>/c/compapi/rbac/data_migration_status/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&source_app=xxx&operator=xxx'
    ```

    """

    sys_name = configs.SYSTEM_NAME

    class Form(BaseComponentForm):
        source_app = forms.CharField(required=False)
        # 同 cmdb：应用调用的用户身份（rbac 侧中间件也会用）
        operator = forms.CharField(required=False)

        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["source_app", "operator"])

    def handle(self):
        params = self.form_data
        params.setdefault("source_app", "cmdb")
        params["operator"] = params.get("operator") or getattr(self.current_user, 'username', '') or 'admin'

        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}data-migration/'.format(configs.base_api_url),
            params=params,
            data=None,
            cookies=self.request.wsgi_request.COOKIES,
        )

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
                'api_code': response.get('errcode'),
                'result': False,
                'message': response['message'],
            }

        self.response.payload = result
