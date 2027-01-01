# -*- coding: utf-8 -*-
"""数据权限策略快照（rbac → cmdb 执行 SDK 用，V2）。

背景：
    数据权限迁移到 rbac 后，cmdb 的判定需要按 rbac 的策略执行。cmdb 不能在每次
    请求里拉全量策略，所以 rbac 提供一个带版本号（内容哈希）的快照接口：
    cmdb 携带上次的 version，未变化时只返回 `unchanged`，命中本地缓存即可。

接口：
    GET /c/compapi/rbac/data_policy_snapshot/?app=cmdb&version=<etag>

返回（首次/变化时）：
    {version, generated_at, app_code, resources: [...], strategies: [...], strategy_count}
返回（未变化时）：
    {version, unchanged: true}
"""
from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs


class DataPolicySnapshot(Component):
    """
    apiMethod GET

    apiLabel {{ _("拉取数据权限策略快照") }}

    ### 功能描述

    拉取某个应用的数据权限策略快照（cmdb 执行 SDK 使用，带版本号增量）

    ### 请求参数
    {{ common_args_desc }}

    app      应用编码，默认 cmdb
    version  上次拿到的版本号（内容哈希）；与当前一致时只返回 unchanged
    
    | 参数名 | 类型 | 必填 | 说明 |
    | --- | --- | --- | --- |
    | app | string | 否 | - |
    | version | string | 否 | - |
    | operator | string | 否 | - |

    ### 请求参数示例

    ```text
    /c/compapi/rbac/data_policy_snapshot/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&app=xxx&version=xxx&operator=xxx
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
    curl -s 'http://<网关地址>/c/compapi/rbac/data_policy_snapshot/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&app=xxx&version=xxx&operator=xxx'
    ```

    """

    sys_name = configs.SYSTEM_NAME

    class Form(BaseComponentForm):
        app = forms.CharField(required=False)
        version = forms.CharField(required=False)
        # 应用级调用的用户身份（rbac 侧中间件会用到）
        operator = forms.CharField(required=False)

        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["app", "version", "operator"])

    def handle(self):
        params = self.form_data
        params.setdefault("app", "cmdb")
        params["operator"] = params.get("operator") or getattr(self.current_user, 'username', '') or 'admin'

        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}data-policy/'.format(configs.base_api_url),
            params=params,
            data=None,
            cookies=self.request.wsgi_request.COOKIES,
        )

        code = response['code']
        if code == 200:
            result = {
                'result': True,
                'data': response['data'],
                'message': response['message'],
            }
        else:
            result = {
                'result': False,
                'message': response['message'],
            }
        self.response.payload = result
