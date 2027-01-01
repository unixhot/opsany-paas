# -*- coding: utf-8 -*-
"""校验 ESB 系统清单三处定义完全一致（SQL 种子 / esb conf.py / paas 兜底配置）。

背景：
  * 全新安装走 SQL 种子（install/init/esb-init/esb_component_system.sql，
    另外 install/init/opsany-paas.sql 里也有一份同类数据）；
  * 升级走 `manage.py sync_system_and_channel_data`，读的是
    paas-ce/paas/esb/common/constants.py 的 BK_SYSTEMS +
    components/generic/apis/conf.py 的 SYSTEMS；
  * PaaS 自身页面还会用自己的 paas-ce/paas/paas/esb/configs/default.py。

三处任何一处漂移，都会导致「新装和升级看到的系统标签不一样」，
所以用本脚本做机器校验（幂等、只读）。

用法：
    python scripts/check_esb_system_parity.py
    python scripts/check_esb_system_parity.py --verbose
"""

import argparse
import ast
import io
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

SQL_SEED = os.path.join(ROOT, 'install/init/esb-init/esb_component_system.sql')
SQL_FULL = os.path.join(ROOT, 'install/init/opsany-paas.sql')
ESB_CONST = os.path.join(ROOT, 'paas-ce/paas/esb/common/constants.py')
ESB_APIS_CONF = os.path.join(ROOT, 'paas-ce/paas/esb/components/generic/apis/conf.py')
PAAS_DEFAULT = os.path.join(ROOT, 'paas-ce/paas/paas/esb/configs/default.py')

GETTEXT_CALL = re.compile(r"(?:_|gettext|gettext_lazy)\(\s*'([^']*)'\s*\)")


def read_text(path):
    with io.open(path, 'r', encoding='utf-8') as fp:
        return fp.read()


def eval_assignment(path, var_name):
    """把 `_('x')` / `gettext('x')` 还原成字面量后，用 ast 取某个赋值语句的值。"""
    text = read_text(path)
    text = GETTEXT_CALL.sub(lambda m: "'%s'" % m.group(1), text)
    tree = ast.parse(text)
    for node in tree.body:
        if not isinstance(node, ast.Assign):
            continue
        for target in node.targets:
            if isinstance(target, ast.Name) and target.id == var_name:
                return ast.literal_eval(node.value)
    raise RuntimeError('%s 中找不到 %s' % (path, var_name))


def parse_sql_systems(path):
    """解析 `esb_component_system` 的 INSERT，返回 name -> {label, remark, ...}。"""
    text = read_text(path)
    marker = 'INSERT INTO `esb_component_system` VALUES'
    idx = text.find(marker)
    if idx < 0:
        raise RuntimeError('%s 中找不到 esb_component_system 的 INSERT' % path)
    body = text[idx + len(marker):]
    body = body[:body.find(';')]

    # 逐字符扫描元组：引号内的逗号不切分
    records, fields, token = [], [], []
    depth, in_quote, i = 0, False, 0
    while i < len(body):
        ch = body[i]
        if in_quote:
            if ch == '\\':
                token.append(ch)
                if i + 1 < len(body):
                    token.append(body[i + 1])
                    i += 1
            elif ch == "'":
                in_quote = False
                token.append(ch)
            else:
                token.append(ch)
        else:
            if ch == "'":
                in_quote = True
                token.append(ch)
            elif ch == '(':
                depth += 1
                if depth == 1:
                    fields, token = [], []
                else:
                    token.append(ch)
            elif ch == ')':
                depth -= 1
                if depth == 0:
                    fields.append(''.join(token).strip())
                    records.append(fields)
                    token = []
                else:
                    token.append(ch)
            elif ch == ',' and depth == 1:
                fields.append(''.join(token).strip())
                token = []
            elif depth >= 1:
                token.append(ch)
        i += 1

    systems = {}
    for rec in records:
        if len(rec) < 8:
            continue
        name = rec[1].strip("'")
        systems[name] = {
            'id': rec[0],
            'label': rec[2].strip("'"),
            'remark': rec[7].strip("'"),
            'interface_admin': rec[4].strip("'"),
            'doc_category_id': rec[10] if len(rec) > 10 else 'NULL',
        }
    return systems


def build_conf_systems():
    """合并 BK_SYSTEMS（蓝鲸标准系统）与 conf.py 的 SYSTEMS（OpsAny 自有系统）。"""
    systems = {}
    for name, item in eval_assignment(ESB_CONST, 'BK_SYSTEMS').items():
        systems[name] = {'label': item['label'], 'remark': item['remark']}
    for item in eval_assignment(ESB_APIS_CONF, 'SYSTEMS'):
        systems[item['name']] = {'label': item['label'], 'remark': item['remark']}
    return systems


def build_paas_systems():
    return {name: {'label': item['label'], 'remark': item['remark']}
            for name, item in eval_assignment(PAAS_DEFAULT, 'BK_SYSTEMS').items()}


def parse_sql_doc_categories(path):
    """解析 esb_system_doc_category 的种子，返回 id -> name（新装页面分类列依赖它）。"""
    text = read_text(path)
    marker = 'INSERT INTO `esb_system_doc_category` VALUES'
    idx = text.find(marker)
    if idx < 0:
        return {}
    body = text[idx + len(marker):]
    body = body[:body.rfind(';')]
    result = {}
    for m in re.finditer(r"\((\d+),'([^']+)',(\d+),", body):
        result[int(m.group(1))] = m.group(2)
    return result


def diff(label, left, right):
    """比较两个 name->dict 映射，返回差异描述列表。"""
    problems = []
    for name in sorted(set(left) - set(right)):
        problems.append('%s：%s 有，%s 没有' % (label, name, '对方'))
    for name in sorted(set(right) - set(left)):
        problems.append('%s：%s 对方有，本侧没有' % (label, name))
    for name in sorted(set(left) & set(right)):
        for key in ('label', 'remark'):
            lv, rv = left[name].get(key), right[name].get(key)
            if lv != rv:
                problems.append('%s：%s.%s 不一致\n    左: %r\n    右: %r' % (label, name, key, lv, rv))
    return problems


def main():
    parser = argparse.ArgumentParser(description='校验 ESB 系统清单三处定义一致')
    parser.add_argument('--verbose', action='store_true')
    args = parser.parse_args()

    sql_seed = parse_sql_systems(SQL_SEED)
    sql_full = parse_sql_systems(SQL_FULL)
    conf = build_conf_systems()
    paas = build_paas_systems()

    problems = []
    # SQL 与 conf.py：name 集合与 label/remark 必须完全一致
    conf_for_cmp = {k: v for k, v in conf.items()}
    sql_for_cmp = {k: {'label': v['label'], 'remark': v['remark']} for k, v in sql_seed.items()}
    problems += diff('SQL(esb-init) vs conf.py', sql_for_cmp, conf_for_cmp)

    # 两份 SQL 之间必须完全一致
    problems += diff('SQL(esb-init) vs SQL(opsany-paas.sql)',
                     {k: {'label': v['label'], 'remark': v['remark']} for k, v in sql_seed.items()},
                     {k: {'label': v['label'], 'remark': v['remark']} for k, v in sql_full.items()})

    # PaaS 兜底配置只覆盖蓝鲸标准系统，逐条比对 label/remark
    for name, item in paas.items():
        if name not in conf:
            problems.append('paas vs conf.py：%s 在 paas 有、conf.py 没有' % name)
            continue
        for key in ('label', 'remark'):
            if item[key] != conf[name][key]:
                problems.append('paas vs conf.py：%s.%s 不一致\n    paas: %r\n    conf: %r'
                                % (name, key, item[key], conf[name][key]))

    # 文档分类：系统引用的 doc_category_id 必须能在分类种子里找到，否则新装页面分类为空
    categories = parse_sql_doc_categories(SQL_FULL)
    if not categories:
        problems.append('SQL(opsany-paas)：缺少 esb_system_doc_category 种子，'
                        '全新安装后系统分类为空')
    for name, item in sorted(sql_seed.items()):
        cat = str(item['doc_category_id']).strip()
        if cat in ('NULL', '', 'None'):
            continue
        if int(cat) not in categories:
            problems.append('SQL doc_category_id 悬空：%s -> %s（分类种子只有 %s）'
                            % (name, cat, sorted(categories)))

    print('SQL(esb-init)：%d 个系统；SQL(opsany-paas)：%d 个；conf.py：%d 个；paas：%d 个；分类：%d 个'
          % (len(sql_seed), len(sql_full), len(conf), len(paas), len(categories)))
    if args.verbose:
        for name in sorted(conf):
            print('  %-10s %s' % (name, conf[name]['label']))

    if problems:
        print('\n发现 %d 处不一致：' % len(problems))
        for p in problems:
            print('  - %s' % p)
        return 1

    print('✓ 三处定义一致')
    return 0


if __name__ == '__main__':
    sys.exit(main())
