# -*- coding: utf-8 -*-
"""
Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
http://opensource.org/licenses/MIT
Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
""" # noqa




from django import forms

from engine.constants import (SERVER_CATEGORY_CHOICES, HOST_TYPE_CHOICES, HOST_TYPE_AGENT,
                              HOST_TYPE_SSH, HOST_TYPE_K8S, AUTH_TYPE_CHOICES,
                              ExternalServerCategoryEnum)
from engine.models import THIRD_SERVER_CATEGORY_CHOICES


class ServerForm(forms.Form):
    """主机表单：按 host_type 分三种字段组合。

    关键兼容点：PaaSAgent 类型的字段与校验规则与改造前**完全一致**，
    因此老用户升级后按原来的习惯填写不会遇到任何新提示。
    """

    server_id = forms.IntegerField(required=False)
    host_type = forms.ChoiceField(choices=HOST_TYPE_CHOICES, required=False)
    name = forms.CharField(required=False, max_length=20)

    server_ip = forms.GenericIPAddressField(required=True,
                                            error_messages={
                                                "required": "服务器 IP 地址不能为空",
                                                "invalid": "服务器IP格式不正确"
                                            })
    # 类别只作兼容：新表单用下面两个勾选表达「这台机器能承载哪些环境」
    server_cate = forms.ChoiceField(choices=SERVER_CATEGORY_CHOICES, required=False,
                                    error_messages={
                                        "invalid_choice": "服务器类别不正确"
                                    })
    is_test_host = forms.CharField(required=False)
    is_prod_host = forms.CharField(required=False)

    # ---- PaaSAgent ----
    server_port = forms.IntegerField(required=False)
    app_port = forms.IntegerField(required=False)

    # ---- SSH ----
    ssh_port = forms.IntegerField(required=False)
    ssh_user = forms.CharField(required=False, max_length=64)
    auth_type = forms.ChoiceField(choices=AUTH_TYPE_CHOICES, required=False)
    credential = forms.CharField(required=False, widget=forms.Textarea)
    data_root = forms.CharField(required=False, max_length=255)

    # ---- Kubernetes ----
    k8s_api = forms.CharField(required=False, max_length=255)
    k8s_namespace = forms.CharField(required=False, max_length=64)
    kubeconfig = forms.CharField(required=False, widget=forms.Textarea)

    info = forms.CharField(required=False, max_length=200)

    def clean(self):
        cleaned = super(ServerForm, self).clean()
        host_type = cleaned.get("host_type") or HOST_TYPE_AGENT
        cleaned["host_type"] = host_type

        # 主机角色：新表单两个勾选都提交；老调用方只有 server_cate，按类别推导。
        def _as_bool(value):
            return str(value).strip().lower() in ("1", "true", "yes", "on")

        if "is_test_host" in self.data or "is_prod_host" in self.data:
            is_test_host = _as_bool(self.data.get("is_test_host"))
            is_prod_host = _as_bool(self.data.get("is_prod_host"))
            cleaned["is_test_host"] = is_test_host
            cleaned["is_prod_host"] = is_prod_host
            if not (is_test_host or is_prod_host):
                self.add_error("is_test_host", "请至少勾选一个可用环境（测试 / 生产）")
        else:
            server_cate = cleaned.get("server_cate") or "tapp"
            cleaned["is_test_host"] = server_cate != "app"
            cleaned["is_prod_host"] = server_cate != "tapp"
            if not server_cate:
                cleaned["server_cate"] = "tapp"

        if host_type == HOST_TYPE_AGENT:
            for field, label in (("server_port", "Agent端口"), ("app_port", "App服务端口")):
                value = cleaned.get(field)
                if value in (None, ""):
                    self.add_error(field, "%s不能为空" % label)
                else:
                    try:
                        value = int(value)
                    except (TypeError, ValueError):
                        self.add_error(field, "%s必须为整数" % label)
                        continue
                    if value < 1 or value > 65535:
                        self.add_error(field, "%s必须是 1-65535 之间的整数" % label)

        elif host_type == HOST_TYPE_SSH:
            # SSH 主机的这 5 项全部必填：IP / SSH 端口 / SSH 用户 / 数据目录 / 凭据
            ssh_port = cleaned.get("ssh_port")
            if ssh_port in (None, ""):
                self.add_error("ssh_port", "SSH 端口不能为空")
            else:
                try:
                    ssh_port = int(ssh_port)
                    cleaned["ssh_port"] = ssh_port
                    if ssh_port < 1 or ssh_port > 65535:
                        self.add_error("ssh_port", "SSH 端口必须是 1-65535 之间的整数")
                except (TypeError, ValueError):
                    self.add_error("ssh_port", "SSH 端口必须为整数")

            if not (cleaned.get("ssh_user") or "").strip():
                self.add_error("ssh_user", "SSH 用户名不能为空")

            if not (cleaned.get("data_root") or "").strip():
                self.add_error("data_root", "数据目录不能为空")

            # 编辑时允许留空表示“不修改已有凭据”，新增时必须填
            if not cleaned.get("server_id") and not (cleaned.get("credential") or "").strip():
                self.add_error("credential", "首次添加 SSH 主机时，密码或私钥不能为空")

        elif host_type == HOST_TYPE_K8S:
            if not cleaned.get("server_id") and not (cleaned.get("kubeconfig") or "").strip():
                self.add_error("kubeconfig", "首次添加 Kubernetes 主机时，kubeconfig 不能为空")

        return cleaned


class ExternalServerForm(forms.Form):
    server_id = forms.IntegerField(required=False)
    server_ip = forms.GenericIPAddressField(required=True,
                                            error_messages={
                                                "required": "服务器 IP 地址不能为空",
                                                "invalid": "服务器IP格式不正确"
                                            })
    server_port = forms.IntegerField(min_value=1, error_messages={"required": "端口不能为空", "invalid": "端口必须为整数"})
    server_cate = forms.ChoiceField(choices=THIRD_SERVER_CATEGORY_CHOICES,
                                    error_messages={
                                        "required": "服务器类别不能为空",
                                        "invalid_choice": ""
                                    })
    # 用户名选填：未启用 ACL 的 Redis 没有用户名，留空按默认用户归一
    username = forms.CharField(required=False)
    password = forms.CharField(error_messages={"required": "密码不能为空"})

    def clean(self):
        cleaned = super(ExternalServerForm, self).clean()
        category = cleaned.get("server_cate")
        username = (cleaned.get("username") or "").strip()
        if not username:
            if category == ExternalServerCategoryEnum.REDIS.value:
                # 归一到 Redis 默认用户，连接串与 AUTH 命令才能正确拼装
                username = "default"
            elif category:
                self.add_error("username", "用户名不能为空")
                return cleaned
        cleaned["username"] = username
        return cleaned
