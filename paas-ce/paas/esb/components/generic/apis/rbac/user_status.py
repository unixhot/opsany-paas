# -*- coding: utf-8 -*-
from django import forms

from common.forms import BaseComponentForm
from components.component import Component
from .toolkit import configs


class UserStatus(Component):
    """
    apiMethod GET

    apiLabel {{ _("获取账号状态") }}

    ### 功能描述

    按用户名返回账号是否存在、是否启用。**供登录服务在签发 token 前校验**。

    为什么单独开这个接口：`get_all_user` 对已禁用用户会返回
    `{"api_code": 40100, "message": "token认证失败"}`，语义完全错位，
    调用方既分不清「账号被禁用」和「鉴权故障」，也没法给出正确提示。

    ### 请求参数

    | 参数名 | 类型 | 必填 | 说明 |
    | --- | --- | --- | --- |
    | username | string | 是 | 待校验的用户名 |

    ### 返回结果示例

    ```json
    {
        "result": true,
        "code": 200,
        "apicode": 20000,
        "message": "success",
        "data": {"exists": true, "is_activate": false}
    }
    ```

    ### 调用示例

    ```bash
    curl -s 'http://<网关地址>/c/compapi/rbac/user_status/?bk_app_code=xxx&bk_app_secret=xxx&bk_username=admin&username=test_dev'
    ```

    """

    # 组件所属系统的系统名
    sys_name = configs.SYSTEM_NAME

    # Form处理参数校验
    class Form(BaseComponentForm):
        username = forms.CharField(required=True)

        # clean方法返回的数据可通过组件的form_data属性获取
        def clean(self):
            return self.get_cleaned_data_when_exist(keys=["username"])

    # 组件处理入口
    def handle(self):
        # 获取Form clean处理后的数据
        params = self.form_data

        # 设置当前操作者
        params['operator'] = self.current_user.username

        # 请求系统接口（rbac 侧是 GET user-status/）
        response = self.outgoing.http_client.get(
            host=configs.host,
            path=configs.base_api_url + 'user-status/',
            params=params,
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
