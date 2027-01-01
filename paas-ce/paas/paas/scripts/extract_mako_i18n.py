#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""
Mako 模板词条提取器。

为什么需要它
------------
Django 的 `makemessages` 只认 .py / .html（Django 模板语法），对 Mako 的
`${_('...')}` 完全无感。paas 有 50+ 个 Mako 模板，如果靠手工维护词条，
必然会漏，所以这里自己扫。

用法
----
    # 1. 只生成 pot（默认）
    python scripts/extract_mako_i18n.py

    # 2. 生成 pot 并合并到各语言的 .po（需要 msgmerge）
    python scripts/extract_mako_i18n.py --merge

    # 3. 生成后编译 .mo（部署前必须做，否则翻译不生效）
    python scripts/extract_mako_i18n.py --merge --compile

    # 4. 只看哪些文件还有中文硬编码（还没改成 _() 的）
    python scripts/extract_mako_i18n.py --audit

扫描范围：PROJECT_ROOT/templates 下的 .html / .part / .mako
"""
import argparse
import itertools
import os
import re
import subprocess
import sys

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TEMPLATE_DIR = os.path.join(PROJECT_ROOT, "templates")
LOCALE_DIR = os.path.join(PROJECT_ROOT, "locale")
POT_PATH = os.path.join(LOCALE_DIR, "mako.pot")

TARGET_EXT = (".html", ".part", ".mako")

# 匹配 _('...') / gettext('...') / gettext_lazy('...')
# - (?<![\w.]) 排除 self._(...) / obj.gettext(...) 这类
# - 支持单双引号，允许多行
GETTEXT_PATTERN = re.compile(
    r"""(?<![\w.])(?:gettext_lazy|gettext|_)\s*\(\s*(['"])((?:\\.|(?!\1).)*)\1\s*\)""",
    re.S,
)

# Django 模板语法 {% trans "..." %}（ESB 那一套用的是 Django 模板，不是 Mako）
# 带 context 的写法 {% trans "x" context "menu" %} 也归到同一个 plain msgid
DJANGO_TRANS_PATTERN = re.compile(
    r"""\{%\s*trans\s+(['"])((?:\\.|(?!\1).)*)\1(?:\s+context\s+(['"])(?:\\.|(?!\3).)*\3)?\s*%\}""",
    re.S,
)

# pgettext('menu', '简介')：第一个参数是 context，真正要翻译的是第二个
PGETTEXT_PATTERN = re.compile(
    r"""pgettext\s*\(\s*(['"])(?:\\.|(?!\1).)*\1\s*,\s*(['"])((?:\\.|(?!\2).)*)\2""",
    re.S,
)

# 用于 audit：模板正文里的中文（排除已经被 _() 包住的）
CJK_PATTERN = re.compile(r"[\u4e00-\u9fff]+")

# 这些文件里出现中文属于正常（注释、示例代码），audit 时提示但不算问题
AUDIT_SKIP_DIRS = ("templates_module",)


# Python 源码里也能扫 gettext 调用（模板和 .py 共用一份 pot，
# 这样就不需要再跑 makemessages —— 它会和 mako 词条互相打 obsolete）
PY_SKIP_DIRS = {".venv", "venv", "locale", "templates_module", "migrations",
               "node_modules", "logs", "media", "static", "scripts", "__pycache__"}


def iter_python():
    for root, dirs, files in os.walk(PROJECT_ROOT):
        dirs[:] = [d for d in dirs if d not in PY_SKIP_DIRS and not d.startswith(".")]
        for name in files:
            if not name.endswith(".py"):
                continue
            path = os.path.join(root, name)
            yield path, os.path.relpath(path, PROJECT_ROOT)


def iter_django_templates():
    """遍历工程内所有 Django 模板（ESB 的模板散在 esb/apps/*/templates 下）"""
    for root, dirs, files in os.walk(PROJECT_ROOT):
        dirs[:] = [d for d in dirs if d not in PY_SKIP_DIRS and not d.startswith(".")]
        if "templates" not in root.split(os.sep):
            continue
        for name in files:
            if not name.endswith(".html"):
                continue
            path = os.path.join(root, name)
            yield path, os.path.relpath(path, PROJECT_ROOT)


def iter_templates():
    for root, dirs, files in os.walk(TEMPLATE_DIR):
        dirs[:] = [d for d in dirs if d not in AUDIT_SKIP_DIRS]
        for name in files:
            if not name.endswith(TARGET_EXT):
                continue
            path = os.path.join(root, name)
            yield path, os.path.relpath(path, PROJECT_ROOT)


def unescape(text):
    r"""把 Mako/Python 字符串里的转义还原，pot 里要存真实字符"""
    return (text.replace("\\n", "\n")
                .replace("\\t", "\t")
                .replace('\\"', '"')
                .replace("\\'", "'")
                .replace("\\\\", "\\"))


def extract():
    """返回 {msgid: [(相对路径, 行号), ...]}"""
    found = {}
    for path, rel in itertools.chain(iter_templates(), iter_django_templates(), iter_python()):
        try:
            content = open(path, encoding="utf-8").read()
        except Exception as e:
            print("  [跳过] %s: %s" % (rel, e), file=sys.stderr)
            continue
        hits = [(m.group(2), m.start()) for m in GETTEXT_PATTERN.finditer(content)]
        hits += [(m.group(2), m.start()) for m in DJANGO_TRANS_PATTERN.finditer(content)]
        hits += [(m.group(3), m.start()) for m in PGETTEXT_PATTERN.finditer(content)]
        for raw, pos in hits:
            msgid = unescape(raw)
            if not msgid.strip():
                continue
            line = content.count("\n", 0, pos) + 1
            found.setdefault(msgid, []).append((rel, line))
    return found


def write_pot(found):
    if not os.path.isdir(LOCALE_DIR):
        os.makedirs(LOCALE_DIR)
    lines = [
        '# 词条（Mako 模板 + Python gettext 调用，由 scripts/extract_mako_i18n.py 生成，不要手工改）',
        'msgid ""',
        'msgstr ""',
        '"Project-Id-Version: opsany-paas\\n"',
        '"MIME-Version: 1.0\\n"',
        '"Content-Type: text/plain; charset=UTF-8\\n"',
        '"Content-Transfer-Encoding: 8bit\\n"',
        '"Language: \\n"',
        '',
    ]
    for msgid in sorted(found):
        for rel, line in found[msgid]:
            lines.append("#: %s:%s" % (rel, line))
        escaped = msgid.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")
        lines.append('msgid "%s"' % escaped)
        lines.append('msgstr ""')
        lines.append("")
    with open(POT_PATH, "w", encoding="utf-8") as f:
        f.write("\n".join(lines))
    return POT_PATH


def merge_po(pot):
    """把 pot 合并进各语言的 po（保留已有翻译）"""
    merged = 0
    if not os.path.isdir(LOCALE_DIR):
        return merged
    for lang in sorted(os.listdir(LOCALE_DIR)):
        po_dir = os.path.join(LOCALE_DIR, lang, "LC_MESSAGES")
        po_path = os.path.join(po_dir, "django.po")
        if not os.path.isdir(po_dir):
            continue
        if not os.path.exists(po_path):
            subprocess.check_call(["msginit", "--no-translator", "-l", lang,
                                   "-i", pot, "-o", po_path])
            print("  新建 %s" % os.path.relpath(po_path, PROJECT_ROOT))
        else:
            # 用 msgcat 而不是 msgmerge：msgmerge 会把 pot 里没有的词条
            # （也就是 makemessages 从 .py 提取的那些）标记成 obsolete，
            # 导致 Python 侧的翻译全部失效。
            tmp_po = po_path + ".merged"
            subprocess.check_call(["msgcat", "--use-first", "--no-wrap",
                                   "-o", tmp_po, po_path, pot])
            os.replace(tmp_po, po_path)
            print("  合并 %s" % os.path.relpath(po_path, PROJECT_ROOT))
        merged += 1
    return merged


def compile_mo():
    """编译 .mo。注意：部署时必须在镜像构建阶段执行，否则翻译不生效"""
    count = 0
    for lang in sorted(os.listdir(LOCALE_DIR)):
        lc = os.path.join(LOCALE_DIR, lang, "LC_MESSAGES")
        if not os.path.isdir(lc):
            continue
        subprocess.check_call(["msgfmt", "-o", os.path.join(lc, "django.mo"),
                               os.path.join(lc, "django.po")])
        count += 1
    return count


def audit():
    """列出还没改成 _() 的中文文案，用于跟进翻译进度"""
    total = 0
    for path, rel in itertools.chain(iter_templates(), iter_django_templates()):
        if rel.endswith(".pot"):
            continue
        content = open(path, encoding="utf-8").read()
        # 去掉已经被 _() 包住的部分和 Mako 注释
        stripped = GETTEXT_PATTERN.sub("", content)
        stripped = DJANGO_TRANS_PATTERN.sub("", stripped)
        stripped = PGETTEXT_PATTERN.sub("", stripped)
        stripped = re.sub(r"##.*?##", "", stripped, flags=re.S)   # <%doc>
        stripped = re.sub(r"<%.*?%>", "", stripped, flags=re.S)   # <% ... %>
        stripped = re.sub(r"<!--.*?-->", "", stripped, flags=re.S)  # HTML 注释不用翻译
        stripped = re.sub(r"/\*.*?\*/", "", stripped, flags=re.S)   # JS 块注释
        hits = CJK_PATTERN.findall(stripped)
        # 纯标点或单个字不算
        hits = [h for h in hits if len(h) >= 2]
        if hits:
            total += len(hits)
            print("  %-52s %d 处中文待处理" % (rel, len(hits)))
    print("\n合计 %d 处中文硬编码" % total)
    return total


def main():
    parser = argparse.ArgumentParser(description="Mako 模板词条提取")
    parser.add_argument("--merge", action="store_true", help="合并到各语言 .po")
    parser.add_argument("--compile", action="store_true", help="编译 .mo")
    parser.add_argument("--audit", action="store_true", help="只统计未国际化的中文")
    args = parser.parse_args()

    if args.audit:
        audit()
        return

    found = extract()
    path = write_pot(found)
    print("提取完成：%d 条词条 -> %s" % (len(found), os.path.relpath(path, PROJECT_ROOT)))

    if args.merge:
        n = merge_po(path)
        print("已合并到 %d 个语言" % n)
    if args.compile:
        n = compile_mo()
        print("已编译 %d 个 .mo" % n)


if __name__ == "__main__":
    main()
