# -*- coding: utf-8 -*-
"""
"""
import json

from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs


class GetAllDepartmentUserTree(Component):
    """
    apiMethod GET

    apiLabel {{ _("获取全部部门信息") }}

    ### 功能描述

    获取全部部门人员树(包括第三方用户体系)

    ### 请求参数

    #### 接口参数

    | 参数名 | 类型 | 必填 | 说明 |
    | --- | --- | --- | --- |
    | cache_type | string | 否 | - |
    | user_type | string | 否 | - |

    ### 请求参数示例

    ```text
    /c/compapi/rbac/get_all_department_user_tree/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&cache_type=xxx&user_type=xxx
    ```

    ### 返回结果示例

    ```python
    {
        "status_code": 0,
        "status_info": "错误信息",
        "data": {
            "dep_name":"xxx",
            "id":1, 
            "user_list":[
                {
                    "username":"user1",
                    "chname":"user1",
                    "phone":"11111111111",
                    "email":"user1@opsany.com",
                    "description":"user1",
                    "bk_role":0
                },
            ],
            children:[
                {
                    "dep_name":"xxx",
                    "id": 2, 
                    "user_list":[
                        {
                            "username":"user2",
                            "chname":"user2",
                            "phone":"11111111112",
                            "email":"user2@opsany.com",
                            "description":"user2",
                            "bk_role":0
                        },
                    ],
                    children:[ ]
                }
            ]
        }
    }
    ```

    ### 调用示例

    ```bash
    curl -s 'http://<网关地址>/c/compapi/rbac/get_all_department_user_tree/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&cache_type=xxx&user_type=xxx'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        cache_type = forms.Field(required=False)
        user_type = forms.Field(required=False)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["cache_type", "user_type"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params["operator"] = self.current_user.username

        # 请求系统接口
        response = self.outgoing.http_client.get(
            host=configs.host,
            path=configs.base_api_url + "auth/all_department_user_tree/",
            params=params,
            data=None,
            cookies=self.request.wsgi_request.COOKIES,
        )

        # 对结果进行解析
        code = response["status_code"]
        if code == 0:
            result = {
                "status_code": 0,
                "data": response["data"],
            }
        else:
            result = {
                "status_code": 1,
                "status_info": response["status_info"]
            }

        # 设置组件返回结果，payload为组件实际返回结果
        self.response.payload = result
