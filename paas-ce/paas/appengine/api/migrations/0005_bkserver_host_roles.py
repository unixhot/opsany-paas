# -*- coding: utf-8 -*-
"""主机角色：一台机器可以同时承载测试与正式环境。

改造前「类别」是单值（tapp / app），一台机器要跑两套就得注册两条记录。
这里加两个布尔标记，并把历史数据按原 category 回填，行为保持不变。
"""
from django.db import migrations, models


def backfill_roles(apps, schema_editor):
    BkServer = apps.get_model("api", "BkServer")
    BkServer.objects.filter(category="app").update(is_test_host=False, is_prod_host=True)
    BkServer.objects.exclude(category="app").update(is_test_host=True, is_prod_host=False)


def noop(apps, schema_editor):
    pass


class Migration(migrations.Migration):

    dependencies = [
        ("api", "0004_alter_thirdserver_category"),
    ]

    operations = [
        migrations.AddField(
            model_name="bkserver",
            name="is_test_host",
            field=models.BooleanField(default=False, verbose_name="可作为测试环境"),
        ),
        migrations.AddField(
            model_name="bkserver",
            name="is_prod_host",
            field=models.BooleanField(default=False, verbose_name="可作为生产环境"),
        ),
        migrations.RunPython(backfill_roles, noop),
    ]
