# -*- coding: utf-8 -*-
"""
Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
http://opensource.org/licenses/MIT
Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
""" # noqa



import re

from django import forms

from app.models import App, AppTags
from app.utils import validate_app_name
from common.constants import (APP_CODE_CHECK_MSG, APP_CODE_CHECK_PATTERN,
                              GIT_URL_CHECK_PATTERN, SVN_URL_CHENK_PATTREN)
from app.constants import VCS_TYPE_CHOICES, VCSTypeEnum


class CheckAppCodeForm(forms.Form):
    app_code = forms.CharField(max_length=16, min_length=3, error_messages={"required": '应用ID不能为空',
                                                                            "max_length": "应用ID长度不能超过16个字符",
                                                                            'min_length': "应用ID长度不能少于3个字符",
                                                                            }
                               )

    def clean_app_code(self):
        app_code = self.cleaned_data["app_code"]

        if not APP_CODE_CHECK_PATTERN.match(app_code):
            self.add_error('app_code', APP_CODE_CHECK_MSG)

        is_exists = App.objects.filter(code=app_code).exists()
        if is_exists:
            self.add_error('app_code', "应用 ID[{}]已存在".format(app_code))

        return app_code


class BaseInfoForm(forms.Form):
    name = forms.CharField(max_length=20)
    app_tags = forms.CharField(required=False)
    developer = forms.CharField(required=False)

    def clean_name(self):
        name = self.cleaned_data["name"]
        return name.replace('&nbsp;', ' ').strip()

    def clean_developer(self):
        developer = self.cleaned_data["developer"]
        if not developer:
            self.add_error('developer', "负责人不能为空")
        return developer

    def clean_app_tags(self):
        app_tags = self.cleaned_data["app_tags"]
        if app_tags:
            tag = AppTags.objects.filter(code=app_tags)
            if not tag:
                self.add_error('app_tags', "标签不存在")
            return tag[0]
        return None


class DBInfoForm(forms.Form):
    db_host = forms.CharField(error_messages={"required": "数据库信息不能为空"})
    db_username = forms.CharField(error_messages={"required": "数据库信息不能为空"})
    db_port = forms.IntegerField(error_messages={"required": "数据库信息不能为空", "invalid": "数据库端口必须为整数"})
    db_password = forms.CharField()


def vcs_protocol(url):
    """仓库地址属于哪种协议。

    只有两种形态需要区分：
      - http(s)://host/group/repo.git      —— 账号密码 / 访问令牌
      - git@host:group/repo.git            —— SSH，私钥
        ssh://git@host:端口/group/repo.git

    git:// 是 Git 自己的匿名协议（9418），既不是 HTTP 也不是 SSH，
    这里单独识别出来，仅用于兼容与提示。
    """
    url = (url or "").strip()
    if not url:
        return ""
    if url.lower().startswith("ssh://") or re.match(r"^[\w.+-]+@[\w.-]+:", url):
        return "ssh"
    if re.match(r"^https?://", url, re.IGNORECASE):
        return "http"
    if url.lower().startswith("git://"):
        return "git"
    return ""


def resolve_vcs_auth_type(url, auth_type):
    """认证方式由地址决定：HTTP(S) → 账号密码；SSH → 私钥。

    前端会在输入地址时自动切换，这里再兜一次，避免直接调接口时
    「SSH 地址 + 账号密码」这种自相矛盾的组合落库。
    """
    protocol = vcs_protocol(url)
    if protocol == "ssh":
        return "key"
    if protocol in ("http", "git"):
        return "password"
    return auth_type if auth_type in ("password", "key") else "password"


def is_ssh_git_url(url):
    """是不是 SSH 形式的 Git 地址。

    两种写法都要认：
      - scp 风格：git@github.com:group/repo.git
      - URL 风格：ssh://git@host:7021/group/repo.git
    """
    url = (url or "").strip()
    if url.startswith("ssh://"):
        return True
    return bool(re.match(r"^[\w.+-]+@[\w.-]+:.+", url))


class VCSInfoForm(forms.Form):
    vcs_type = forms.ChoiceField(choices=VCS_TYPE_CHOICES,
                                 error_messages={"required": "代码仓库类型不能为空",
                                                 "invalid_choice": "代码仓库类型不合法, 目前只支持svn 或 git"})
    # vcs_url = forms.CharField(error_messages={"required": "代码仓库地址不能为空"})
    # vcs_username = forms.CharField(error_messages={"required": "用户名不能为空"})
    # vcs_password = forms.CharField(error_messages={"required": "密码不能为空"})
    vcs_url = forms.CharField(required=False)
    vcs_username = forms.CharField(required=False)
    vcs_password = forms.CharField(required=False)
    # SSH 协议的仓库（git@host:repo / ssh://git@host/repo）用私钥认证
    vcs_auth_type = forms.CharField(required=False)
    vcs_private_key = forms.CharField(required=False, widget=forms.Textarea)

    def clean_vcs_auth_type(self):
        value = (self.cleaned_data.get("vcs_auth_type") or "password").strip().lower()
        return value if value in ("password", "key") else "password"

    def clean(self):
        cleaned = super(VCSInfoForm, self).clean()
        # 地址是协议的唯一依据：用户手选的认证方式若与地址矛盾，以地址为准
        cleaned["vcs_auth_type"] = resolve_vcs_auth_type(
            cleaned.get("vcs_url") or "", cleaned.get("vcs_auth_type") or "password")
        return cleaned

    def clean_vcs_private_key(self):
        """还原被 XSS 中间件转义过的私钥。

        中间件会把空格换成了 &nbsp;、& 换成 &amp; ……，
        私钥头 `-----BEGIN OPENSSH PRIVATE KEY-----` 里的空格因此被破坏，
        直接落库会导致 ssh 报 "Permission denied"。
        """
        value = self.cleaned_data.get("vcs_private_key") or ""
        value = (value.replace("&nbsp;", " ")
                      .replace("&lt;", "<")
                      .replace("&gt;", ">")
                      .replace("&quot;", '"')
                      .replace("&#39;", "'")
                      .replace("&amp;", "&"))
        value = value.strip()
        return (value + chr(10)) if value else ""

    def clean_vcs_url(self):
        vcs_url = self.cleaned_data.get("vcs_url")
        if vcs_url:
            vcs_url = vcs_url.replace('&nbsp;', ' ').strip()

            vcs_type = self.cleaned_data["vcs_type"]

            if vcs_type == str(VCSTypeEnum.GIT.value) and is_ssh_git_url(vcs_url):
                # git@host:path 与 ssh://git@host/path 都是合法 Git 地址
                pass
            else:
                pattern = (GIT_URL_CHECK_PATTERN if vcs_type == str(VCSTypeEnum.GIT.value)
                           else SVN_URL_CHENK_PATTREN)
                if not pattern.match(vcs_url):
                    self.add_error("vcs_url", "请填写正确的仓库地址！")

        return vcs_url

    def clean_vcs_username(self):
        vcs_username = self.cleaned_data.get("vcs_username") or ""
        return vcs_username.replace('&nbsp;', ' ').strip()

    def clean_vcs_password(self):
        vcs_password = self.cleaned_data.get("vcs_password") or ""
        return vcs_password.replace('&nbsp;', ' ').strip()


class AppQueryForm(forms.Form):
    keyword = forms.CharField(required=False)
    hide_offline = forms.CharField(initial="0")
    page = forms.IntegerField(required=False, initial=1)
    page_size = forms.IntegerField(required=False)

    def clean_keyword(self):
        keyword = self.cleaned_data["keyword"]
        return keyword.replace('&nbsp;', ' ').strip()

    def clean_hide_offline(self):
        try:
            hide_offline = int(self.cleaned_data["hide_offline"])
            return hide_offline
        except Exception:
            return 0

    def clean_page_size(self):
        page_size = self.cleaned_data["page_size"]
        if not page_size:
            return 8
        return page_size


class AppCreateForm(VCSInfoForm):
    code = forms.CharField(max_length=16, min_length=3, error_messages={"required": '应用ID不能为空',
                                                                        "max_length": "应用ID长度不能超过16个字符",
                                                                        'min_length': "应用ID长度不能少于3个字符",
                                                                        }
                           )
    name = forms.CharField(max_length=20)
    introduction = forms.CharField()
    app_tags = forms.CharField(required=False)
    language = forms.CharField(required=False)
    deploy_token = forms.CharField(required=False)
    developer = forms.CharField(required=False)

    def clean_code(self):
        code = self.cleaned_data["code"]
        code = code.replace('&nbsp;', ' ').strip()

        if not APP_CODE_CHECK_PATTERN.match(code):
            self.add_error('code', APP_CODE_CHECK_MSG)

        is_exists = App.objects.filter(code=code).exists()
        if is_exists:
            self.add_error('code', "应用 ID[{}]已存在".format(code))

        return code

    def clean_name(self):
        name = self.cleaned_data["name"]
        name = name.replace('&nbsp;', ' ').strip()
        # for create, the old_name is ''
        valid, message = validate_app_name(name, '')
        if not valid:
            self.add_error('name', message)

        return name

    def clean_introduction(self):
        introduction = self.cleaned_data["introduction"]
        return introduction.replace('&nbsp;', ' ').strip()

    def clean_app_tags(self):
        app_tags = self.cleaned_data["app_tags"]
        if app_tags:
            tag = AppTags.objects.filter(code=app_tags)
            if not tag:
                self.add_error('app_tags', "标签不存在")
            return tag[0]
        return None

    def clean_deploy_token(self):
        deploy_token = self.cleaned_data["deploy_token"]
        return deploy_token.replace('&nbsp;', ' ').strip()

    def clean_vcs_username(self):
        vcs_username = self.cleaned_data["vcs_username"]
        return vcs_username.replace('&nbsp;', ' ').strip()

    def clean_vcs_password(self):
        vcs_password = self.cleaned_data["vcs_password"]
        return vcs_password.replace('&nbsp;', ' ').strip()
