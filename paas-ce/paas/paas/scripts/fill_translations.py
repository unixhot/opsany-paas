#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""
把 locale/translations/<lang>.json 里的翻译填进对应的 .po。

为什么用 JSON 而不是直接编辑 .po
--------------------------------
1. .po 里的 msgid 会被 msgmerge 折行（超过 ~76 字符时拆成多段），手工编辑很容易破坏格式；
2. 翻译内容与提取结果分离：重新 extract（会重写 pot 并 merge）之后，翻译不会丢，
   重跑本脚本即可；
3. 便于批量增量维护——新增文案只需要往 JSON 里补条目。

用法
----
    python scripts/fill_translations.py          # 填充所有语言
    python scripts/fill_translations.py --stats  # 只看各语言翻译覆盖率
"""
import argparse
import glob
import io
import json
import os
import re
import subprocess
import sys

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LOCALE_DIR = os.path.join(PROJECT_ROOT, "locale")
TRANS_DIR = os.path.join(LOCALE_DIR, "translations")

UNQUOTE = re.compile(r'^"((?:[^"\\]|\\.)*)"$')


def unescape(text):
    return (text.replace('\\"', '"')
                .replace("\\n", "\n")
                .replace("\\t", "\t")
                .replace("\\\\", "\\"))


def escape(text):
    return (text.replace("\\", "\\\\")
                .replace('"', '\\"')
                .replace("\n", "\\n")
                .replace("\t", "\\t"))


def parse_blocks(content):
    """按空行切块，返回 [(原始块文本, msgid, msgstr), ...]"""
    blocks = []
    for raw in re.split(r"\n\s*\n", content):
        if not raw.strip():
            continue
        lines = raw.splitlines()
        msgid_parts, msgstr_parts = [], []
        mode = None
        for line in lines:
            stripped = line.strip()
            if stripped.startswith("msgid "):
                mode = "id"
                msgid_parts.append(stripped[6:])
            elif stripped.startswith("msgstr "):
                mode = "str"
                msgstr_parts.append(stripped[7:])
            elif stripped.startswith('"') and mode:
                (msgid_parts if mode == "id" else msgstr_parts).append(stripped)

        def join(parts):
            out = []
            for part in parts:
                matched = UNQUOTE.match(part)
                out.append(unescape(matched.group(1)) if matched else "")
            return "".join(out)

        blocks.append((raw, join(msgid_parts), join(msgstr_parts)))
    return blocks


def rebuild_block(raw, new_msgstr):
    """保留注释与 msgid 原样（可能折行），只把 msgstr 换成单行"""
    kept = []
    mode = None
    for line in raw.splitlines():
        stripped = line.strip()
        if stripped.startswith("msgid "):
            mode = "id"
            kept.append(line)
        elif stripped.startswith("msgstr "):
            mode = "str"
            break                      # msgstr 之后的内容丢弃，下面统一重写
        elif stripped.startswith('"') and mode == "id":
            kept.append(line)
        elif stripped.startswith("#"):
            kept.append(line)
    kept.append('msgstr "%s"' % escape(new_msgstr))
    return "\n".join(kept)


def po_path(lang):
    return os.path.join(LOCALE_DIR, lang, "LC_MESSAGES", "django.po")


def translations_path(lang):
    return os.path.join(TRANS_DIR, lang + ".json")


def collect_keys(po_content):
    """收集 po 里真实存在的 (msgctxt, msgid) 组合。

    Django 会给同一文案在不同语境下带上上下文（例如 esb 菜单里的 msgctxt "menu"），
    (msgctxt, msgid) 才是唯一键——只按 msgid 填会漏掉带上下文的那些条目；
    但也**不能**为每个 msgid 乘以所有 ctxt，那会造出大量源码里根本不存在的条目。
    """
    keys = set()
    for raw, msgid, _ in parse_blocks(po_content):
        if not msgid:
            continue
        matched = re.search(r'^msgctxt "((?:[^"\\]|\\.)*)"$', raw, re.M)
        ctx = unescape(matched.group(1)) if matched else None
        keys.add((ctx, msgid))
    return keys


def build_trans_po(mapping, path, keys):
    """把 JSON 翻译写成一份 po，交给 msgcat 合并（而不是手工改 po 的消息块）"""
    lines = [
        'msgid ""',
        'msgstr ""',
        '"Content-Type: text/plain; charset=UTF-8\\n"',
        '"Content-Transfer-Encoding: 8bit\\n"',
        '',
    ]
    written = set()
    for ctx, msgid in sorted(keys, key=lambda k: (k[0] or "", k[1])):
        if msgid not in mapping or (ctx, msgid) in written:
            continue
        written.add((ctx, msgid))
        if ctx:
            lines.append('msgctxt "%s"' % escape(ctx))
        lines.append('msgid "%s"' % escape(msgid))
        lines.append('msgstr "%s"' % escape(mapping[msgid]))
        lines.append("")
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines))


def fill(lang, mapping):
    """把翻译合并进 po。

    关键：不要自己拼 po 的消息块 —— po 里同一 msgid 可能有多条（不同源码引用），
    手工重建会产生 `duplicate message definition`，msgfmt 直接失败。
    交给 msgcat 去做合并与去重。
    """
    path = po_path(lang)
    if not os.path.exists(path):
        print("  [跳过] %s 的 po 不存在，先跑 extract_mako_i18n.py --merge" % lang)
        return 0, 0

    trans = path + ".trans.po"
    merged = path + ".merged.po"
    existing = open(path, encoding="utf-8").read()
    build_trans_po(mapping, trans, collect_keys(existing))
    try:
        subprocess.check_call(["msgcat", "--use-first", "--no-wrap",
                               "-o", merged, trans, path])
        os.replace(merged, path)
    finally:
        for tmp in (trans, merged):
            if os.path.exists(tmp):
                os.remove(tmp)

    blocks = parse_blocks(open(path, encoding="utf-8").read())
    entries = [(m, s) for _, m, s in blocks if m]
    hit = sum(1 for m, _ in entries if m in mapping)
    return hit, len(entries)


def stats():
    rows = []
    for path in sorted(glob.glob(os.path.join(LOCALE_DIR, "*", "LC_MESSAGES", "django.po"))):
        lang = path.split(os.sep)[-3]
        content = open(path, encoding="utf-8").read()
        blocks = parse_blocks(content)
        entries = [(m, s) for _, m, s in blocks if m]
        done = sum(1 for _, s in entries if s)
        total = len(entries)
        pct = (done * 100.0 / total) if total else 0
        rows.append((lang, done, total, pct))
    print("  %-10s %8s %8s %8s" % ("语言", "已翻译", "总词条", "覆盖率"))
    for lang, done, total, pct in rows:
        print("  %-10s %8d %8d %7.1f%%" % (lang, done, total, pct))


def main():
    parser = argparse.ArgumentParser(description="把 JSON 翻译填进 .po")
    parser.add_argument("--stats", action="store_true", help="只看翻译覆盖率")
    args = parser.parse_args()

    if args.stats:
        stats()
        return

    if not os.path.isdir(TRANS_DIR):
        print("没有 %s，先创建翻译文件" % TRANS_DIR)
        return
    langs = [os.path.splitext(os.path.basename(p))[0]
             for p in glob.glob(os.path.join(TRANS_DIR, "*.json"))]
    if not langs:
        print("translations 目录下没有 json")
        return
    for lang in sorted(langs):
        mapping = json.load(io.open(translations_path(lang), encoding="utf-8"))
        hit, total = fill(lang, mapping)
        print("  %-8s 填入 %d 条（po 共 %d 条）" % (lang, hit, total))
    print("")
    stats()


if __name__ == "__main__":
    main()
