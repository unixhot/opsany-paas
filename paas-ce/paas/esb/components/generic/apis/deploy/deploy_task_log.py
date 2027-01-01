# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class DeployTaskLog(Component):
    """
    apiMethod GET

    apiLabel {{ _("获取部署任务日志") }}

    ### 功能描述

    获取部署任务日志

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | application | int | 否  | 应用code |
    | task_code | str | 否  | 任务code |
    | task_log_code | int | 否  | 日志code |
    | all_data | bool | 否  | 全部数据 |
    | current | int | 否  | 页码 |
    | pageSize | int | 否  | 页数 |
    | search_type | str | 否  | 搜索字段 |
    | search_data | str | 否  | 搜索数据 |


        ### 请求参数示例

    ```text
    /c/compapi/deploy/deploy_task_log/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&application=xxx&task_code=xxx&task_log_code=1&all_data=true&current=1&pageSize=1&search_type=xxx&search_data=xxx
    ```

### 返回结果示例

    ```python
    {
        "code": 200,
        "apicode": 20012,
        "result": true,
        "request_id": xxxxxxxxxxxxxxxxxxxxxxxx,
        "message": "获取相关信息成功"
    }
    ```

    ### 调用示例

    ```bash
    curl -s 'http://<网关地址>/c/compapi/deploy/deploy_task_log/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&application=xxx&task_code=xxx&task_log_code=1&all_data=xxx&current=1&pageSize=1&search_type=xxx&search_data=xxx'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        application = forms.Field(required=False)
        task_code = forms.Field(required=True)
        task_log_code = forms.IntegerField(required=False)
        all_data = forms.BooleanField(required=False)
        current = forms.IntegerField(required=False)
        pageSize = forms.IntegerField(required=False)
        search_type = forms.Field(required=False)
        search_data = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["application", "task_code", "task_log_code", "all_data", "current", "pageSize", "search_type", "search_data"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}deploy-task-log/'.format(base_api_url),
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
                'message': response['message']
            }

        # 设置组件返回结果，payload为组件实际返回结果
        self.response.payload = result
