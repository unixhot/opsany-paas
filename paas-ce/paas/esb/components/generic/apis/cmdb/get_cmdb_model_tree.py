# -*- coding: utf-8 -*-
"""
Copyright © 2012-2017 Tencent BlueKing. All Rights Reserved. 蓝鲸智云 版权所有
"""
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs
from .toolkit.tools import base_api_url


class GetCmdbModelTree(Component):
    """
    apiMethod GET

    apiLabel {{ _("获取资源平台模型树") }}

    ### 功能描述

    获取资源平台模型树 模型大类-模型中组-模型

    ### 请求参数
    {{ common_args_desc }}

    #### 接口参数

    | 字段    | 类型     | 必选   | 描述       |
    | ----- | ------ | ---- | -------- |
    | model_type    | string | 否 | field_count：字段总数 resource_count：资源总数 |
    | resource_type    | string | 否    | 资源类型 zc：资产模型 zz：组织模型 yw：业务模型 gl：其他|
    | tree   | dict | 否    | 数据结构 1：一层 模型 2：二层 组-模型 3 三层 模型类型-模型组-模型 |

        ### 请求参数示例

    ```text
    /c/compapi/cmdb/get_cmdb_model_tree/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&model_type=xxx&resource_type=xxx&tree=xxx
    ```

### 返回结果示例

    ```python
    {
        "code": 200,
        "apicode": 20007,
        "result": true,
        "request_id": xxxxxxxxxxxxxxxxxxxxxxxx,
        "message": "相关信息获取成功",
        "data": {
            ...
        }
    }
    ```

    ### data 节点字段说明

    | 字段 | 描述 |
    | --- | --- |
    | key | 节点唯一标识。**模型节点为模型 code；分组节点为 `group_<分组 code>`**（见下方说明） |
    | code | 分组节点新增：真实分组 code（模型节点无此字段） |
    | value | 节点显示名称 |
    | children | 子节点列表（分组节点才有） |

    > 分组 key 加 `group_` 前缀的原因：模型 code 与分组 code 可能同名
    > （如分组 BUSINESS/应用信息 与模型 BUSINESS/应用分组、分组 IDC/数据中心 与模型 IDC/机房），
    > 直接用 code 当 key 会让同一棵树出现重复 key，前端按 key 渲染时会复用节点导致选项重复。
    > 需要真实分组 code 时请取 `code` 字段（老版本无该字段时可回退用 key）。

    ### 调用示例

    ```bash
    curl -s 'http://<网关地址>/c/compapi/cmdb/get_cmdb_model_tree/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&model_type=xxx&resource_type=xxx&tree=xxx'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        model_type = forms.Field(required=False)
        resource_type = forms.Field(required=False)
        tree = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["model_type", "resource_type", "tree"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        data = self.form_data

        # 设置当前操作者
        data['operator'] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.get(
            host=configs.host,
            path='{}cmdb-model-tree/'.format(base_api_url),
            params=data,
            headers=self.request.wsgi_request.g.headers if hasattr(self.request.wsgi_request, "g") else self.request.wsgi_request.headers
        )
        # 对结果进行解析
        code = response['code']
        if code == 200:
            result = {
                'code': response['code'],
                'api_code': response['successcode'],
                'message': response['message'],
                'result': True,
                'data': response['data'],       # 在这里处理返回的数据，可以处理让用户不想看到的内容
            }
        else:
            result = {
                'api_code': response['errcode'],
                'result': False,
                'message': response['message']
            }

        # 设置组件返回结果，payload为组件实际返回结果
        self.response.payload = result
