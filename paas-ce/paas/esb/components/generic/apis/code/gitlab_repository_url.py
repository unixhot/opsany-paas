# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs


class GitlabRepositoryUrl(Component):
    """
    apiMethod GET

    apiLabel {{ _("获取自己参与的项目且成员角色大于开发者的项目地址列表") }}

    ### 功能描述

    获取自己参与的项目且成员角色大于开发者的项目地址列表

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |


    ### 返回结果示例

    ```python
    {
        "code": 200,
        "successcode": 20002,
        "message": "信息获取成功",
        "data": [
            {
                "project_id": "xxx",
                "project_name": "xxx",
                "describe": "xxxxxxx",
                "ssh_clone": "xxxxxxxxxxx",
                "http_clone": "xxxxxxxxxxxx"
            },
            {
                "project_id": "xxx",
                "project_name": "xxx",
                "describe": "xxxxx",
                "ssh_clone": "xxxxxxx",
                "http_clone": "xxxxxxxx"
            }
        ]
    }
    ```

    ### 调用示例

    ```bash
    curl -s 'http://<网关地址>/c/compapi/code/gitlab_repository_url/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        pass

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=[])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}gitlab-repository-url/'.format(configs.base_api_url),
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
