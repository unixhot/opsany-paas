# -*- coding: utf-8 -*-
"""
Tencent is pleased to support the open source community by making 蓝鲸智云PaaS平台社区版 (BlueKing PaaS Community Edition) available.
Copyright (C) 2017-2018 THL A29 Limited, a Tencent company. All rights reserved.
Licensed under the MIT License (the "License"); you may not use this file except in compliance with the License. You may obtain a copy of the License at
http://opensource.org/licenses/MIT
Unless required by applicable law or agreed to in writing, software distributed under the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the License for the specific language governing permissions and limitations under the License.
""" # noqa
from esb.bkcore.constants import DEFAULT_DOC_CATEGORY
from esb.bkcore.models import ESBChannel, ComponentSystem, SystemDocCategory


def get_system_category():
    """获取文档分类

    原来逐条访问 system.has_display_doc / system.doc_category 两个 model 属性，
    而它们各自是一次查询：23 个系统 → 23 次 exists() + 23 次 get()
    （doc_category_id 为空或指向已删分类的系统还会再 get_or_create 一次），
    实测 77 条 SQL、6.9s。改成两次批量查询 + 内存分组。

    默认分类仍然按需创建，但只创建一次，不再每个系统各一次。
    """
    systems = list(ComponentSystem.objects.all())

    # 一次查出「有可见文档的系统」，替代每个系统一次 exists()
    system_ids_with_doc = set(
        ESBChannel.objects
        .filter(is_active=True, is_hidden=False)
        .values_list('component_system_id', flat=True)
        .distinct()
    )

    # 一次查出所有分类，替代每个系统一次 get()
    categories = {category.id: category for category in SystemDocCategory.objects.all()}
    default_category = None

    doc_category = {}
    for system in systems:
        if system.id not in system_ids_with_doc:
            continue

        category = categories.get(system.doc_category_id)
        if category is None:
            if default_category is None:
                default_category = SystemDocCategory.objects.get_or_create(name=DEFAULT_DOC_CATEGORY)[0]
                categories[default_category.id] = default_category
            category = default_category

        doc_category.setdefault(category.id, {
            'name': category.name_display,
            'label': category.name_display,
            'priority': category.priority,
            'systems': [],
        })
        doc_category[category.id]['systems'].append({
            'name': system.name,
            'label': system.label_display,
            'desc': system.remark_display,
        })

    doc_category = list(doc_category.values())
    doc_category.sort(key=lambda x: x['priority'])
    for category in doc_category:
        category['systems'].sort(key=lambda x: x['name'])
    return doc_category
