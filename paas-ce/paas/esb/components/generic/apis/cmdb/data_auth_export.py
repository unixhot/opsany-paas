# -*- coding: utf-8 -*-
"""数据权限迁移导出（cmdb → rbac）。

供 `rbac` 的 `import_data_auth_from_cmdb` 管理命令使用：
    GET /c/compapi/cmdb/data_auth_export/?page=1&per_page=100&include_models=1
    GET /c/compapi/cmdb/data_auth_export/?unique=xxx

返回 cmdb 侧权限策略的全量结构（含模型/范围/条件规则/绑定用户与用户组），
只需应用鉴权（bk_app_code / bk_app_secret），不需要管理员会话，
因此可以放在升级脚本里自动执行。
"""
from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class DataAuthExport(Component):
    """
    apiMethod GET

    apiLabel {{ _("导出数据权限策略（迁移用）") }}

    ### 功能描述

    导出 cmdb 权限策略（数据权限迁移到 rbac 使用）

    ### 请求参数
    {{ common_args_desc }}

    page          页码（默认 1）
    per_page      每页条数（默认 100，最大 100）
    unique        指定策略唯一标识（传了就只返回该条）
    include_models 传 1 时额外返回全部模型清单（code / name）
    
    | 参数名 | 类型 | 必填 | 说明 |
    | --- | --- | --- | --- |
    | page | string | 否 | - |
    | per_page | string | 否 | - |
    | unique | string | 否 | - |
    | include_models | string | 否 | - |
    | operator | string | 否 | - |

    ### 请求参数示例

    ```text
    /c/compapi/cmdb/data_auth_export/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&page=xxx&per_page=xxx&unique=xxx&include_models=xxx&operator=xxx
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
    curl -s 'http://<网关地址>/c/compapi/cmdb/data_auth_export/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&page=xxx&per_page=xxx&unique=xxx&include_models=xxx&operator=xxx'
    ```

    """

    sys_name = configs.SYSTEM_NAME

    class Form(BaseComponentForm):
        page = forms.Field(required=False)
        per_page = forms.Field(required=False)
        unique = forms.Field(required=False)
        include_models = forms.Field(required=False)
        # cmdb 的 bk_token 中间件在应用级调用时会用 operator 查 UserInfo，
        # 取不到就报「用户 None 不存在！」。跳用户认证的服务调用必须显式带上。
        operator = forms.Field(required=False)

        def clean(self):
            return self.get_cleaned_data_when_exist(
                keys=['page', 'per_page', 'unique', 'include_models', 'operator'])

    def handle(self):
        params = self.form_data
        params['operator'] = params.get('operator') or getattr(self.current_user, 'username', '') or 'admin'
        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}data-auth-export/'.format(base_api_url),
            params=params,
            data=None,
            # 这个 cookie 是 cmdb 侧 @api_from_esb 的判断依据，必须透传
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
