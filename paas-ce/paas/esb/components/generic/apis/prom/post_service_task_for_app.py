# -*- coding: utf-8 -*-
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs


class PostServiceTaskForApp(Component):
    """
    apiMethod POST

    apiLabel {{ _("获取应用监控关联的服务拨测") }}

    ### 功能描述

    通过app唯一标识获取应用监控关联的服务拨测

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | app_name_list | list or str | 是    |  应用唯一标识 |
    | output | list or str | 否   | 输出字段 |
    | filters | dict | 否    | 筛选 |
    | search_type | string | 否    | 查询字段 |
    | search_data | string | 否    | 查询内容 |
    | current | string | 否    | 当前页 |
    | pageSize | string | 否    | 每页数据条数 |
    | order_by | string | 否 | 排序 |

        ### 请求参数示例

    ```json
    {
        "bk_app_code": "xxx",
        "bk_app_secret": "xxx",
        "bk_username": "admin",
        "app_name_list": "xxx",
        "output": "xxx",
        "filters": "xxx",
        "search_type": "xxx",
        "search_data": "xxx",
        "current": "xxx",
        "pageSize": "xxx",
        "order_by": "xxx"
    }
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
    curl -s -X POST 'http://<网关地址>/c/compapi/prom/post_service_task_for_app/' \
      -H 'Content-Type: application/json' \
      -d '{"bk_app_code": "xxx", "bk_app_secret": "xxx", "bk_username": "admin", "app_name_list": "xxx", "output": "xxx", "filters": "xxx", "search_type": "xxx", "search_data": "xxx", "current": "xxx", "pageSize": "xxx", "order_by": "xxx"}'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        app_name_list = forms.Field(required=True)
        output = forms.Field(required=False)
        filters = forms.Field(required=False)
        search_type = forms.Field(required=False)
        search_data = forms.Field(required=False)
        current = forms.Field(required=False)
        pageSize = forms.Field(required=False)
        order_by = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["app_name_list", "output", "filters", "search_type", "search_data", "current", "pageSize", "order_by"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username
        # 请求系统接口
        response = self.outgoing.http_client.post(
            host=configs.host,
            path='{}get-service-task-for-app/'.format(configs.base_api_url),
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
                'message': response['message']
            }

        # 设置组件返回结果，payload为组件实际返回结果
        self.response.payload = result
