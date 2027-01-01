# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class GetController(Component):
    """
    apiMethod GET

    apiLabel {{ _("通过控制器的name获取控制器信息") }}

    ### 功能描述

    通过控制器的name获取控制器信息

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | name | string | 否  | 控制器name |
    | id | string | 否  | 控制器id |


        ### 请求参数示例

    ```text
    /c/compapi/control/get_controller/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&name=xxx&id=xxx&data_type=xxx&uploads_url=xxx&page=xxx&per_page=xxx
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
    curl -s 'http://<网关地址>/c/compapi/control/get_controller/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&name=xxx&id=xxx&data_type=xxx&uploads_url=xxx&page=xxx&per_page=xxx'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        name = forms.Field(required=False)
        id = forms.Field(required=False)
        # 透传参数（control 的 controller/ 接口本来就支持，只是组件以前没往外开）：
        #   data_type=all      不分页，返回全部控制器
        #   uploads_url=true   顺带把 proxy_uploads_url 合并进每条记录
        #                      （形如 http://<controller>:8011，proxy 上的文件服务地址）
        # deploy 的文件分发要用它拼「producer 侧 uploads 的 HTTP 地址」，多控制器时必须
        # 拿到全部记录，所以这两个参数是必需的而不是可选的锦上添花。
        data_type = forms.Field(required=False)
        uploads_url = forms.Field(required=False)
        page = forms.Field(required=False)
        per_page = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(
                keys=["name", "id", "data_type", "uploads_url", "page", "per_page"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}controller/'.format(base_api_url),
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
