# -*- coding: utf-8 -*-
"""SecureInfo 增加 VCS 认证方式与 SSH 私钥。

SSH 协议的仓库地址没有账号密码可填，只能给私钥。之前表单只有
「账号/密码」，填 git@host:repo 时凭据为空，克隆必然失败。
"""
from django.db import migrations, models


class Migration(migrations.Migration):

    dependencies = [
        ("app", "0008_auto_20190124_1708"),
    ]

    operations = [
        migrations.AddField(
            model_name="secureinfo",
            name="vcs_auth_type",
            field=models.CharField(
                choices=[("password", "账号密码"), ("key", "SSH 私钥")],
                default="password", max_length=16, verbose_name="版本库认证方式"),
        ),
        migrations.AddField(
            model_name="secureinfo",
            name="vcs_private_key",
            field=models.TextField(blank=True, null=True, verbose_name="版本库私钥"),
        ),
    ]
