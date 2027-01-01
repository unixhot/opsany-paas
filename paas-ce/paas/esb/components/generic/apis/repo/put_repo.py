
# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class PutRepo(Component):
    """
    apiMethod PUT

    apiLabel {{ _("修改制品库权限") }}

    ### 功能描述

    修改制品库权限

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | code | int | 是 | 应用id |
    | repository_id | str | 是 | 制品库id |
    | inner | bool | 否 | 是否是应用内 |
    | describe | str | 否 | 描述 |
    ```

        ### 请求参数示例

    ```json
    {
        "bk_app_code": "xxx",
        "bk_app_secret": "xxx",
        "bk_username": "admin",
        "code": 1,
        "repository_id": "xxx",
        "inner": true,
        "describe": "xxx"
    }
    ```

### 返回结果示例

    ```python
    {
        "code": 200,
        "successcode": 20004,
        "message": "信息更新成功",
    }
    ```

    ### 调用示例

    ```bash
    curl -s -X POST 'http://<网关地址>/c/compapi/repo/put_repo/' \
      -H 'Content-Type: application/json' \
      -d '{"bk_app_code": "xxx", "bk_app_secret": "xxx", "bk_username": "admin", "code": 1, "repository_id": "xxx", "inner": "xxx", "describe": "xxx"}'
    ```

    """  #

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        code = forms.IntegerField(required=True)
        repository_id = forms.CharField(required=True)
        inner = forms.BooleanField(required=False)
        describe = forms.CharField(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["code", "repository_id", "inner", "describe"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.put(
            host=configs.host,
            path='{}put-repo/'.format(base_api_url),
            params=None,
            data=json.dumps(params),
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
                'message': response['message'],
                'response': response,
                'data': response.get("data", None),
            }

        # 设置组件返回结果，payload为组件实际返回结果
        self.response.payload = result
