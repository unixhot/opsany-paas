#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""
Mako 模板中文化辅助工具：把标签之间的中文文本包成 ${_("...")}。

**这是一个辅助脚本，不是万能转换器。** 它只处理最安全的一种形态：
纯文本节点（`>中文<`），并且会跳过以下区域，避免破坏代码：
- `<script>...</script>`、`<style>...</style>` 内部
- Mako 代码块 `<% ... %>`、`<%! ... %>`
- 已经是 `${...}` 的表达式
- HTML 属性值（正则本身就是 `>...<`，天然不会碰属性）

属性里的文案（title / placeholder）以及含引号、`${}` 的复杂文本需要人工处理。

用法
----
    python scripts/wrap_cjk.py templates/app/list.html          # 预览（只打印 diff）
    python scripts/wrap_cjk.py templates/app/list.html --write  # 实际写入
    python scripts/wrap_cjk.py --all --write                    # 批量处理（谨慎）
"""
import argparse
import difflib
import os
import re
import sys

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# 标签之间的文本节点，且包含中文。
# 关键：用 [^<>\n] 而不是 [^<>]，跨行文本会被拼成一个 Mako 字符串字面量，
# 直接造成 SyntaxError（unterminated string literal）。跨行内容一律交给人工。
TEXT_NODE = re.compile(r">([^<>\n]*?[\u4e00-\u9fff][^<>\n]*?)<")

# 需要翻译的属性值。刻意排除含 ${ } < > 的值（那是拼接逻辑，交给人工）
ATTR = re.compile(r'\b(title|placeholder|alt)="([^"${}<>]*?[\u4e00-\u9fff][^"${}<>]*?)"')
CJK = re.compile(r"[\u4e00-\u9fff]")

# 需要整体跳过的区块
SKIP_BLOCKS = [
    re.compile(r"<script\b[^>]*>.*?</script>", re.S | re.I),
    re.compile(r"<style\b[^>]*>.*?</style>", re.S | re.I),
    re.compile(r"<%doc>.*?</%doc>", re.S),
    re.compile(r"<%[!]?.*?%>", re.S),
    re.compile(r"<!--.*?-->", re.S),
]


def find_skip_ranges(content):
    ranges = []
    for pattern in SKIP_BLOCKS:
        for m in pattern.finditer(content):
            ranges.append((m.start(), m.end()))
    return ranges


def in_ranges(pos, ranges):
    for start, end in ranges:
        if start <= pos < end:
            return True
    return False


def convert_one(text):
    """把一段文本节点转成 Mako 表达式；不能安全转换时返回 None"""
    if not CJK.search(text):
        return None
    # 已经含 Mako 表达式，交给人工
    if "${" in text or "<%" in text:
        return None
    stripped = text.strip()
    if not stripped:
        return None
    # Mako 控制行混进来会破坏模板逻辑
    if stripped.startswith("%") or "\n" in text:
        return None
    # 前后空白留在表达式外面，避免影响行内排版
    leading = text[:len(text) - len(text.lstrip())]
    trailing = text[len(text.rstrip()):]
    if '"' not in stripped:
        return '%s${_("%s")}%s' % (leading, stripped, trailing)
    if "'" not in stripped:
        return "%s${_('%s')}%s" % (leading, stripped, trailing)
    # 两种引号都有，人工处理
    return None


def convert_attr(value):
    """属性值转成 ${_('...')}；属性外层是双引号，所以内部统一用单引号"""
    if not value.strip() or not CJK.search(value):
        return None
    if "${" in value or "<%" in value or "'" in value:
        return None
    return "${_('%s')}" % value


def convert(content):
    ranges = find_skip_ranges(content)

    # 先处理属性值（一次替换，不动位置计算）
    attr_changed = [0]

    def attr_repl(matched):
        converted = convert_attr(matched.group(2))
        if not converted:
            return matched.group(0)
        attr_changed[0] += 1
        return '%s="%s"' % (matched.group(1), converted)

    content = ATTR.sub(attr_repl, content)

    out = []
    last = 0
    changed = 0
    for m in TEXT_NODE.finditer(content):
        if in_ranges(m.start(), ranges):
            continue
        text = m.group(1)
        replaced = convert_one(text)
        if not replaced:
            continue
        out.append(content[last:m.start(1)])
        out.append(replaced)
        last = m.end(1)
        changed += 1
    out.append(content[last:])
    return "".join(out), changed + attr_changed[0]


def main():
    parser = argparse.ArgumentParser(description="把模板里的中文文本节点包成 _()")
    parser.add_argument("files", nargs="*", help="模板路径（相对项目根或绝对路径）")
    parser.add_argument("--write", action="store_true", help="写回文件（默认只预览）")
    parser.add_argument("--all", action="store_true", help="处理 templates 下所有 .html/.part")
    args = parser.parse_args()

    files = list(args.files)
    if args.all:
        for root, _, names in os.walk(os.path.join(PROJECT_ROOT, "templates")):
            for name in names:
                if name.endswith((".html", ".part")):
                    files.append(os.path.join(root, name))

    if not files:
        parser.print_help()
        return

    total = 0
    for rel in files:
        path = rel if os.path.isabs(rel) else os.path.join(PROJECT_ROOT, rel)
        if not os.path.exists(path):
            print("  [跳过] 不存在：%s" % rel)
            continue
        original = open(path, encoding="utf-8").read()
        converted, changed = convert(original)
        if not changed:
            continue
        total += changed
        short = os.path.relpath(path, PROJECT_ROOT)
        print("  %-52s %3d 处" % (short, changed))
        if args.write:
            open(path, "w", encoding="utf-8").write(converted)
        else:
            diff = list(difflib.unified_diff(
                original.splitlines(True), converted.splitlines(True),
                fromfile=short, tofile=short + " (converted)", n=0))
            sys.stdout.writelines(diff[:40])

    print("\n合计 %d 处%s" % (total, "（已写入）" if args.write else "（预览，未写入）"))


if __name__ == "__main__":
    main()
