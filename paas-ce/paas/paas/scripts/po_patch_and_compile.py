#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""无 gettext 工具链环境下：给 .po 增量补词条并编译 .mo。

背景
----
extract_mako_i18n.py / fill_translations.py 依赖 msgmerge / msgcat / msgfmt，
Windows 本机没有这些命令。本脚本提供等价的最小实现：
  1) 从 locale/translations/<lang>.json 读取译文；
  2) 对某个 msgid，若 .po 里不存在则追加一个消息块（带 msgstr 译文）；
     若已存在则更新其 msgstr；
  3) 按 GNU MO 格式把 .po 编译成 .mo（Django gettext 走 .mo）。

用法
----
    python scripts/po_patch_and_compile.py "《 返回内置应用"
"""
import argparse
import array
import io
import json
import os
import re
import struct
import sys

PROJECT_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LOCALE_DIR = os.path.join(PROJECT_ROOT, "locale")
TRANS_DIR = os.path.join(LOCALE_DIR, "translations")
LANGS = ("zh_Hans", "en", "zh_Hant")


def unescape(text):
    return (text.replace('\\"', '"').replace("\\n", "\n")
                .replace("\\t", "\t").replace("\\\\", "\\"))


def escape(text):
    return (text.replace("\\", "\\\\").replace('"', '\\"')
                .replace("\n", "\\n").replace("\t", "\\t"))


def parse_po(content):
    """返回 [(raw_block, key, msgstr)]，key 为 context\\x04msgid（与 GNU MO 一致）。"""
    blocks = []
    for raw in re.split(r"\n\s*\n", content):
        if not raw.strip():
            continue
        ctxs, ids, strs, mode = [], [], [], None
        for line in raw.splitlines():
            s = line.strip()
            if s.startswith("msgctxt "):
                mode = "ctx"; ctxs.append(s[8:])
            elif s.startswith("msgid "):
                mode = "id"; ids.append(s[6:])
            elif s.startswith("msgid_plural "):
                mode = "id"; ids.append(s[13:])
            elif s.startswith("msgstr "):
                mode = "str"; strs.append(s[7:])
            elif re.match(r'^msgstr\[\d+\] ', s):
                mode = "str"; strs.append(s.split("] ", 1)[1])
            elif s.startswith('"') and mode:
                {"ctx": ctxs, "id": ids, "str": strs}[mode].append(s)

        def join(parts):
            out = []
            for p in parts:
                m = re.match(r'^"((?:[^"\\]|\\.)*)"$', p)
                out.append(unescape(m.group(1)) if m else "")
            return "".join(out)

        ctx, mid = join(ctxs), join(ids)
        # GNU gettext 把带上下文的条目存成 "context\x04msgid"
        key = (ctx + "\x04" + mid) if ctx else mid
        blocks.append([raw, key, join(strs)])
    return blocks


def set_msgstr(raw, new_msgstr):
    """保留注释与 msgid（含折行），只替换 msgstr 行。"""
    kept, mode = [], None
    for line in raw.splitlines():
        s = line.strip()
        if s.startswith("msgctxt "):
            kept.append(line)
        elif s.startswith("msgid "):
            mode = "id"; kept.append(line)
        elif s.startswith("msgid_plural "):
            mode = "id"; kept.append(line)
        elif s.startswith("msgstr "):
            mode = "str"; kept.append('msgstr "%s"' % escape(new_msgstr))
        elif s.startswith('"') and mode == "id":
            kept.append(line)
        elif s.startswith("#"):
            kept.append(line)
        elif s.startswith('"') and mode == "str":
            continue  # 丢弃旧的多行 msgstr
    return "\n".join(kept)


def patch_po(lang, msgid, msgstr, source_ref):
    path = os.path.join(LOCALE_DIR, lang, "LC_MESSAGES", "django.po")
    content = io.open(path, encoding="utf-8").read()
    blocks = parse_po(content)
    found = False
    out = []
    for raw, mid, _ in blocks:
        if mid == msgid:
            out.append(set_msgstr(raw, msgstr))
            found = True
        else:
            out.append(raw)
    if not found:
        block = '#: %s\nmsgid "%s"\nmsgstr "%s"' % (source_ref, escape(msgid), escape(msgstr))
        out.append(block)
    io.open(path, "w", encoding="utf-8").write("\n\n".join(out) + "\n")
    print("  %-8s %s" % (lang, "更新" if found else "新增"))
    return path


def compile_mo(po_path):
    """GNU MO 编译器（对齐 Python Tools/i18n/msgfmt.py）。"""
    blocks = parse_po(io.open(po_path, encoding="utf-8").read())
    catalog = {}
    for _, mid, mstr in blocks:
        # 注意：空 msgid（header）虽 msgstr 非空，正常会被收录——它带 charset=UTF-8
        # 声明，丢掉后 gettext 按 ascii 解码译文会 UnicodeDecodeError。
        # msgstr 为空的条目不编译（与 msgfmt 一致）：gettext 对空 value 直接返回
        # 空串而非 fallback 到 msgid，编进 .mo 会让简体中文界面全变空白。
        if mstr:
            catalog[mid] = mstr
    keys = sorted(catalog)
    offsets = []
    ids = b""
    strs = b""
    for k in keys:
        kb = k.encode("utf-8")
        vb = catalog[k].encode("utf-8")
        offsets.append((len(ids), len(kb), len(strs), len(vb)))
        ids += kb + b"\x00"
        strs += vb + b"\x00"
    n = len(keys)
    keystart = 7 * 4 + 16 * n
    valuestart = keystart + len(ids)
    koffsets, voffsets = [], []
    for o1, l1, o2, l2 in offsets:
        koffsets += [l1, o1 + keystart]
        voffsets += [l2, o2 + valuestart]
    output = struct.pack("Iiiiiii", 0x950412de, 0, n,
                         7 * 4, 7 * 4 + n * 8, 0, 0)
    output += array.array("i", koffsets).tobytes()
    output += array.array("i", voffsets).tobytes()
    output += ids + strs
    mo_path = po_path[:-1]  # django.po -> django.mo? 目录不同，需重建
    mo_path = os.path.join(os.path.dirname(os.path.dirname(po_path)), "LC_MESSAGES", "django.mo")
    with open(mo_path, "wb") as f:
        f.write(output)
    return mo_path


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("msgid", help="要补的 msgid")
    ap.add_argument("--source", default="templates/base_center.html", help="来源注释")
    args = ap.parse_args()

    mappings = {}
    for lang in os.listdir(TRANS_DIR):
        if lang.endswith(".json"):
            mappings[lang[:-5]] = json.load(io.open(os.path.join(TRANS_DIR, lang), encoding="utf-8"))

    for lang in LANGS:
        mapping = mappings.get(lang, {})
        # 简体中文原文即译文，msgstr 留空；其余语言从 JSON 取
        msgstr = "" if lang == "zh_Hans" else mapping.get(args.msgid, "")
        if lang != "zh_Hans" and not msgstr:
            print("  [警告] %s 缺少译文：%s" % (lang, args.msgid))
        po = patch_po(lang, args.msgid, msgstr, args.source)
        mo = compile_mo(po)
        print("     -> %s" % os.path.relpath(mo, PROJECT_ROOT))


if __name__ == "__main__":
    main()
