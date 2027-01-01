# -*- coding: utf-8 -*-
"""
"""
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs


class PostCreateUser(Component):
    """
    apiMethod POST

    apiLabel {{ _("批量创建用户") }}

    ### 功能描述

    批量创建本地用户

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段           | 类型   | 必选 | 描述       |
    | -----          | ------ | ---- | --------   |
    | user_info_list | list |  是  | 批量创建用户   |
    | user_info_list.username  | string |  是  | 用户名  |
    | user_info_list.chname  | string |  是  | 用户中文名  |
    | user_info_list.password  | string |  是  | 用户密码  |
    | user_info_list.phone  | string |  否  | 用户手机号  |
    | user_info_list.email  | string |  否  | 用户邮箱  |
    | user_info_list.position  | string |  否  | 用户职务  |
    | user_info_list.description  | string |  否  | 用户描述  |


    ### 请求参数示例

    ```python
    {
        "bk_app_code": "xxxx",
        "bk_app_secret": "xxx",
        "bk_token": "xxx-xxx-xxx-xxx-xxx",
        "user_info_list": [
        {
            "username": "hu27",
            "chname": "hu27",
            "password": "123456.coM",
            "phone": "1833930xxxx",
            "email": "hu54xx@163.com",
            "position": "研发经理",
            "description": "API创建"
        },,
    }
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
    curl -s -X POST 'http://<网关地址>/c/compapi/rbac/post_create_user/' \
      -H 'Content-Type: application/json' \
      -d '{"bk_app_code": "xxx", "bk_app_secret": "xxx", "bk_username": "admin", "user_info_list": "xxx"}'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        user_info_list = forms.Field(required=False)


        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["user_info_list"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        data = self.form_data
        # 设置当前操作者
        params = {"operator": self.current_user.username}
        data.update(params)
        # 请求系统接口
        response = self.outgoing.http_client.post(
            host=configs.host,
            path=configs.base_api_url + 'create-user/',
            data = json.dumps(data),
            params = params,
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
                'code': response.get('code'),
                'api_code': response.get('errcode') or response.get('code'),
                'result': False,
                'message': response['message']
            }

        # 设置组件返回结果，payload为组件实际返回结果
        self.response.payload = result
