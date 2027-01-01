# -*- coding: utf-8 -*-
import json
import os

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_execution_api_url

# 从受管主机拉文件是「一个请求搬完整个文件」，ESB 默认出站超时 30s（REQUEST_TIMEOUT_SECS）
# 对大文件必然 ReadTimeout（实测 50MB 的包 30s 拉不完）。文件类接口单独放宽，
# 默认 30 分钟，可用环境变量 ESB_FILE_TIMEOUT_SECS 覆盖。
FILE_TRANSFER_TIMEOUT = int(os.getenv("ESB_FILE_TIMEOUT_SECS", "1800"))


class GetMinionFile(Component):
    """
    apiMethod POST

    apiLabel {{ _("获取Agent主机文件") }}

    ### 功能描述

    获取Agent主机文件

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | host_name | list | 是  | 主机唯一标识 |
    | file_path | string | 是  | 文件绝对路径 |

    ### 请求参数示例

    ```python
    {
        "bk_app_code": "esb-test-app",
        "bk_app_secret": "xxx",
        "bk_token": "xxx-xxx-xxx-xxx-xxx",
        "host_name":  "unique value1",
        "file_path": "/opt/uploads/xxx/xxx/xxx.py",
    }
    ```

    ### 返回结果示例

    ```python
    file
    or
    {
        "code": 200,
        "apicode": 20003,
        "result": true,
        "request_id": xxxxxxxxxxxxxxxxxxxxxxxx,
        "message": "操作成功",
        "data": "xxxxxxx"
    }
    ```

    ### 调用示例

    ```bash
    curl -s -X POST 'http://<网关地址>/c/compapi/control/get_minion_file/' \
      -H 'Content-Type: application/json' \
      -d '{"bk_app_code": "xxx", "bk_app_secret": "xxx", "bk_username": "admin", "host_name": "xxx", "file_path": "xxx"}'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        host_name = forms.Field(required=True)
        file_path = forms.Field(required=True)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["host_name", "file_path"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username
        # 请求系统接口
        response = self.outgoing.http_client.post(
            host=configs.host,
            path='{}get-minion-file/'.format(base_execution_api_url),
            data=json.dumps(params),
            cookies=self.request.wsgi_request.COOKIES,
            timeout=FILE_TRANSFER_TIMEOUT,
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
                'api_code': response.get("errcode"),
                'result': False,
                'message': response.get("message"),
                'errors': response.get("errors"),
                'request_data': params
            }

        # 设置组件返回结果，payload为组件实际返回结果
        self.response.payload = result
