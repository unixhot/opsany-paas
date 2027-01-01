#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""把 SQL 种子里的中文组件名回填成组件类的 `apiLabel`。

背景
====
ESB 的组件名（channel.name）在 `sync_system_and_channel_data` 里来自
`ChannelClient.get_info()['component_label']`，取值顺序：

    1. 组件类的 `label` 属性；
    2. 类 docstring 里的 `apiLabel ...` 行（按 Jinja2 渲染，支持 `{{ _("…") }}`）；
    3. 兜底用英文组件名（comp_codename 最后一段）。

历史组件的名字只存在 `esb_channel.sql` 的 `name` 列里，组件文件本身没有 apiLabel，
因此只用 conf.py 落库时名字会退化成英文组件名。本脚本把中文名写回组件 docstring，
形成「组件自描述」——以后新增组件在文件里写好 apiLabel 即可。

用法
====
    python scripts/inject_api_label.py --check   # 只报告缺哪些
    python scripts/inject_api_label.py --write   # 回填（保留原文件换行符）
"""

import argparse
import os
import re
import sys

SQL_CHANNEL = "install/init/esb-init/esb_channel.sql"
COMPONENT_BASE = "paas-ce/paas/esb/components/generic/apis"

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from gen_esb_channel_conf import load_channels  # noqa: E402

CRLF_BYTES = b"\x0d\x0a"


def codename_of(rel_path):
    """components/generic/apis/cmdb/foo.py -> generic.cmdb.foo"""
    parts = rel_path.replace("\\", "/").split("/")
    return "generic.%s.%s" % (parts[-2], parts[-1][:-3])


def find_docstring_span(text):
    """返回组件类 docstring 的 (起始行, 结束行, apiMethod 行)，找不到返回 None。"""
    lines = text.split("\n")
    class_idx = None
    for i, line in enumerate(lines):
        if re.match(r"^class\s+\w+\s*\(.*Component.*\)\s*:", line):
            class_idx = i
            break
    if class_idx is None:
        return None
    start = None
    for i in range(class_idx, min(class_idx + 8, len(lines))):
        if '"""' in lines[i]:
            start = i
            break
    if start is None:
        return None
    if lines[start].count('"""') >= 2:
        return None
    for i in range(start + 1, len(lines)):
        if '"""' in lines[i]:
            method_line = None
            for j in range(start, i):
                if re.search(r"apiMethod\s+", lines[j]):
                    method_line = j
                    break
            return start, i, method_line
    return None


def inject(text, label):
    """在 docstring 的 apiMethod 行后插入 apiLabel；没有 apiMethod 就插在开头。"""
    span = find_docstring_span(text)
    if not span:
        return None
    start, end, method_line = span
    lines = text.split("\n")
    new_line = '    apiLabel {{ _("%s") }}' % label.replace('"', '\\"')
    if method_line is not None:
        lines.insert(method_line + 1, "")
        lines.insert(method_line + 2, new_line)
    else:
        lines.insert(start + 1, new_line)
    out = "\n".join(lines)
    return out if text.endswith("\n") else out + "\n"


def read_preserving_eol(abs_path):
    raw = open(abs_path, "rb").read()
    use_crlf = raw.count(CRLF_BYTES) > 0
    text = raw.decode("utf-8").replace("\r\n", "\n")
    return text, use_crlf


def write_preserving_eol(abs_path, text, use_crlf):
    out = text.replace("\n", "\r\n") if use_crlf else text
    with open(abs_path, "wb") as fp:
        fp.write(out.encode("utf-8"))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args()
    if not (args.check or args.write):
        parser.error("需要 --check 或 --write")

    labels = {c["codename"]: c for c in load_channels(SQL_CHANNEL)
              if c["codename"].startswith("generic.")}
    total, missing, filled, no_channel = 0, [], 0, 0
    for root, _, files in os.walk(COMPONENT_BASE):
        for fn in files:
            if not fn.endswith(".py") or fn == "__init__.py" or "toolkit" in root:
                continue
            # 跳过 apis 根目录下的文件（如 conf.py），它们不是组件
            if os.path.abspath(root) == os.path.abspath(COMPONENT_BASE):
                continue
            abs_path = os.path.join(root, fn)
            rel = os.path.relpath(abs_path, COMPONENT_BASE)
            code = codename_of(rel)
            total += 1
            text, use_crlf = read_preserving_eol(abs_path)
            if "apiLabel" in text:
                filled += 1
                continue
            channel = labels.get(code)
            if not channel:
                no_channel += 1
                continue
            missing.append((rel, channel["path"], channel["name"]))
            if args.write:
                new_text = inject(text, channel["name"])
                if new_text is None:
                    print("  [无 docstring，跳过] %s" % rel)
                    continue
                write_preserving_eol(abs_path, new_text, use_crlf)
                filled += 1

    print("组件文件：%d；已有 apiLabel：%d；本次%s：%d；无对应通道：%d"
          % (total, filled, "回填" if args.write else "待回填", len(missing), no_channel))
    if args.check:
        for rel, path, name in missing[:15]:
            print("  缺 apiLabel: %s  ←  %s (%s)" % (rel, name, path))
        if len(missing) > 15:
            print("  ... 其余 %d 个" % (len(missing) - 15))
    return 0 if (args.write or not missing) else 1


if __name__ == "__main__":
    sys.exit(main())
