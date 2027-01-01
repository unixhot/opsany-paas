#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""补全 ESB 组件文档里的「空壳章节」。

背景
====
开发中心「API 文档」有 400+ 个组件，章节骨架齐全（功能描述/请求参数/请求参数示例/
返回结果示例），但相当一部分是**有标题没内容**：参数表是空的、示例代码块是空的。
调用方点进去拿不到任何可用信息。

本脚本只做"填空"，不重写已有内容：
  1. `### 请求参数` 下没有表格 → 按组件 Form 的字段生成表格（参数名/类型/必填/说明）；
  2. `### 请求参数示例` 代码块为空 → 按 GET/POST 生成 query 串或 JSON 体；
  3. `### 返回结果示例` 代码块为空 → 填 ESB 标准返回壳 + 一句「data 结构以实际返回为准」；
  4. 没有 `### 调用示例` → 追加 curl（路径取自 `esb_channel.sql`，保证是真实网关地址）。

安全约定
========
  * 只处理 `class Xxx(Component)` 的类 docstring，别处的字符串不碰；
  * 非空章节一律跳过（人工写过的内容零风险）；
  * 保留原文件换行符（CRLF/LF）。

用法
====
    python scripts/esb_fill_api_docs.py --check                 # 只统计会改哪些
    python scripts/esb_fill_api_docs.py --write                # 全量补齐
    python scripts/esb_fill_api_docs.py --write --only rbac,control
    python scripts/esb_fill_api_docs.py --check --show rbac/get_all_user.py
"""

import argparse
import ast
import io
import json
import os
import re
import sys

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
COMPONENT_ROOT = os.path.join(BASE, "paas-ce/paas/esb/components/generic/apis")
CHANNEL_SQL = os.path.join(BASE, "install/init/esb-init/esb_channel.sql")

sys.path.insert(0, os.path.join(BASE, "scripts"))
try:
    from gen_esb_channel_conf import load_channels  # noqa: E402
except Exception:  # noqa: BLE001
    load_channels = None

TYPE_MAP = {
    "CharField": "string",
    "TextField": "string",
    "EmailField": "string",
    "URLField": "string",
    "SlugField": "string",
    "ChoiceField": "string",
    "DateField": "string(date)",
    "DateTimeField": "string(date-time)",
    "TimeField": "string(time)",
    "IntegerField": "int",
    "FloatField": "float",
    "DecimalField": "float",
    "BooleanField": "bool",
    "ListField": "array",
    "JSONField": "object",
    "FileField": "file",
    "ImageField": "file",
    "Field": "string",
}

SKIP_FIELDS = {"bk_app_code", "bk_app_secret", "bk_username", "bk_token", "bkdata_authentication_method"}

DOC_RE = re.compile(r'(class\s+\w+\(Component\):\s*\n)(\s*)"""(.*?)"""', re.S)


def codename_of(rel_path):
    parts = rel_path.replace("\\", "/").split("/")
    return "generic." + ".".join(parts[:-1]) + "." + parts[-1][:-3] if False else "generic." + ".".join(
        [p for p in parts[:-1]] + [parts[-1][:-3]])


def parse_form_fields(src):
    """从 AST 里取组件 Form 的字段：[(name, type, required, default)]"""
    try:
        tree = ast.parse(src)
    except SyntaxError:
        return []
    fields = []
    for node in tree.body:
        if not isinstance(node, ast.ClassDef):
            continue
        for sub in node.body:
            if not isinstance(sub, ast.ClassDef) or sub.name != "Form":
                continue
            for stmt in sub.body:
                if not isinstance(stmt, ast.Assign) or not isinstance(stmt.value, ast.Call):
                    continue
                call = stmt.value
                cls_name = getattr(call.func, "id", None) or getattr(call.func, "attr", None)
                if not cls_name:
                    continue
                name = getattr(stmt.targets[0], "id", "")
                if not name or name in SKIP_FIELDS:
                    continue
                required = True
                for kw in call.keywords:
                    if kw.arg == "required" and isinstance(kw.value, ast.Constant):
                        required = bool(kw.value.value)
                fields.append((name, TYPE_MAP.get(cls_name, "string"), required))
    return fields


def get_docstring_span(src):
    m = DOC_RE.search(src)
    if not m:
        return None
    return m


def section_block(doc, title, next_titles):
    """取 title 到下一个同级标题之间的内容"""
    i = doc.find(title)
    if i < 0:
        return None, -1, -1
    start = i + len(title)
    end = len(doc)
    for nt in next_titles:
        j = doc.find(nt, start)
        if 0 <= j < end:
            end = j
    return doc[start:end], start, end


def has_table(text):
    return bool(re.search(r"^\s*\|.*\|\s*$", text, re.M)) and "---" in text


def code_block_content(text):
    """取第一个代码块的内容（去掉语言标记行），用于判断"是不是空壳"。"""
    parts = text.split("```")
    if len(parts) < 3:
        return ""
    body = parts[1]
    lines = body.split("\n")
    if lines and re.fullmatch(r"\s*[A-Za-z0-9_+-]*\s*", lines[0] or ""):
        body = "\n".join(lines[1:])
    return body


def build_params_table(fields, indent):
    if not fields:
        return ""
    lines = [indent + "| 参数名 | 类型 | 必填 | 说明 |", indent + "| --- | --- | --- | --- |"]
    for name, ftype, required in fields:
        lines.append(indent + "| %s | %s | %s | - |" % (name, ftype, "是" if required else "否"))
    return "\n".join(lines) + "\n"


def build_request_example(fields, method, indent, path=""):
    if method == "GET":
        pairs = ["bk_app_code=xxx", "bk_app_secret=xxx", "bk_username=admin"]
        for name, ftype, _ in fields:
            sample = "1" if ftype in ("int", "float") else ("true" if ftype == "bool" else "xxx")
            pairs.append("%s=%s" % (name, sample))
        query = "&".join(pairs)
        # 🔴 URL 行必须带缩进：sync_api_docs 用 textwrap.dedent 去缩进，
        #   只要有一行顶格，整段就退化成 markdown 的缩进代码块（标题全部失效）
        return ('%s```text\n%s%s?%s\n%s```\n'
                % (indent, indent, path or "/c/compapi/<system>/<component>/", query, indent))
    body = {"bk_app_code": "xxx", "bk_app_secret": "xxx", "bk_username": "admin"}
    for name, ftype, _ in fields:
        if ftype in ("int", "float"):
            body[name] = 1
        elif ftype == "bool":
            body[name] = True
        elif ftype == "array":
            body[name] = []
        elif ftype == "object":
            body[name] = {}
        else:
            body[name] = "xxx"
    return indent + "```json\n" + indent + json.dumps(body, ensure_ascii=False, indent=4).replace("\n", "\n" + indent) + "\n" + indent + "```\n"


def build_return_example(indent):
    body = {
        "result": True,
        "code": 200,
        "apicode": 20000,
        "message": "success",
        "request_id": "xxxxxxxxxxxxxxxxxxxxxxxx",
        "data": {},
    }
    example = indent + "```json\n" + indent + json.dumps(body, ensure_ascii=False, indent=4).replace("\n", "\n" + indent) + "\n" + indent + "```\n"
    note = indent + "\n" + indent + "> `data` 的具体结构由各接口决定，调用方请以上述字段为准、`data` 按接口文档说明使用。\n"
    return example + note


def build_curl(path, method, fields, indent):
    if method == "GET":
        pairs = ["bk_app_code=xxx", "bk_app_secret=xxx", "bk_username=admin"]
        for name, ftype, _ in fields:
            sample = "1" if ftype in ("int", "float") else "xxx"
            pairs.append("%s=%s" % (name, sample))
        url = "http://<网关地址>%s?%s" % (path, "&".join(pairs))
        line = "curl -s '%s'" % url
        return indent + "```bash\n" + indent + line + "\n" + indent + "```\n"

    body = {"bk_app_code": "xxx", "bk_app_secret": "xxx", "bk_username": "admin"}
    for name, ftype, _ in fields:
        body[name] = 1 if ftype in ("int", "float") else "xxx"
    payload = json.dumps(body, ensure_ascii=False)
    lines = [
        "curl -s -X POST 'http://<网关地址>%s' \\" % path,
        "  -H 'Content-Type: application/json' \\",
        "  -d '%s'" % payload,
    ]
    return indent + "```bash\n" + "".join(indent + l + "\n" for l in lines) + indent + "```\n"


def replace_first_code_block(doc, start, end, indent, new_block):
    """把 [start, end) 区间里的第一个空代码块整体替换成 new_block。"""
    open_fence = doc.find("```", start, end)
    if open_fence < 0:
        return doc[:end] + "\n" + new_block + doc[end:]
    close_fence = doc.find("```", open_fence + 3, end)
    if close_fence < 0:
        return doc[:end] + "\n" + new_block + doc[end:]
    # 保留代码块前的缩进，只把整块换掉（new_block 首行已带缩进，这里去掉避免叠加）
    return doc[:open_fence] + new_block.lstrip(" ") .rstrip("\n") + doc[close_fence + 3:]


def fill_doc(doc, fields, path, method, indent):
    """返回 (new_doc, changes[])

    只填空，不覆盖：已有表格 / 已有代码块 / 已有「调用示例」都跳过。
    """
    changes = []
    # 参数表的边界只到下一个 h3：「#### 接口参数」下的表格属于本节
    h3_next = ["\n    ### "]

    # 1) 参数表
    block, s, e = section_block(doc, "### 请求参数", h3_next)
    if block is not None and not has_table(block):
        if fields:
            table = build_params_table(fields, indent)
            anchor = "#### 接口参数"
            pos = doc.find(anchor, s, e)
            if pos >= 0:
                insert_at = pos + len(anchor)
                doc = doc[:insert_at] + "\n\n" + table.rstrip("\n") + doc[insert_at:]
            else:
                doc = doc[:e] + "\n" + table + doc[e:]
            changes.append("参数表")
        else:
            # Form 为空（组件不接收业务参数）：写清楚"无"，别留空章节
            if "本接口无业务参数" in block:
                pass  # 已写过，保持幂等
            else:
                note = (indent + "本接口无业务参数，仅需公共参数 bk_app_code / bk_app_secret / bk_username。\n")
                anchor = "#### 接口参数"
                pos = doc.find(anchor, s, e)
                if pos >= 0:
                    insert_at = pos + len(anchor)
                    doc = doc[:insert_at] + "\n\n" + note.rstrip("\n") + doc[insert_at:]
                else:
                    doc = doc[:e] + "\n" + note + doc[e:]
                changes.append("无参数说明")

    # 2) 请求参数示例（章节缺失、或章节内代码块为空，都补）
    block, s, e = section_block(doc, "### 请求参数示例", h3_next)
    if fields:
        example = build_request_example(fields, method, indent, path)
        if block is None:
            tail = doc.find("### 返回结果示例")
            if tail < 0:
                doc = doc.rstrip("\n ") + "\n\n" + indent + "### 请求参数示例\n\n" + example + "\n" + indent
            else:
                doc = doc[:tail] + indent + "### 请求参数示例\n\n" + example + "\n" + doc[tail:]
            changes.append("请求参数示例")
        elif not code_block_content(block).strip():
            doc = replace_first_code_block(doc, s, e, indent, example)
            changes.append("请求参数示例")

    # 3) 返回结果示例（章节缺失、或代码块为空，都补）
    block, s, e = section_block(doc, "### 返回结果示例", h3_next)
    if block is None:
        doc = (doc.rstrip("\n ") + "\n\n" + indent + "### 返回结果示例\n\n"
               + build_return_example(indent) + "\n" + indent)
        changes.append("返回结果示例")
    elif not code_block_content(block).strip():
        doc = replace_first_code_block(doc, s, e, indent, build_return_example(indent))
        changes.append("返回结果示例")

    # 4) 调用示例（没有才加）
    if "### 调用示例" not in doc and path:
        curl = build_curl(path, method, fields, indent)
        doc = doc.rstrip("\n ") + "\n\n" + indent + "### 调用示例\n\n" + curl + "\n" + indent
        changes.append("调用示例")

    return doc, changes


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--write", action="store_true")
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--only", default="", help="只处理这些平台目录，逗号分隔")
    ap.add_argument("--limit", type=int, default=0)
    ap.add_argument("--show", default="", help="打印某个文件的处理结果")
    args = ap.parse_args()

    channels = {}
    if load_channels and os.path.exists(CHANNEL_SQL):
        for ch in load_channels(CHANNEL_SQL):
            code = ch.get("codename") or ""
            if code:
                channels[code] = ch

    only = [x.strip() for x in args.only.split(",") if x.strip()]
    files = []
    for root, _, fs in os.walk(COMPONENT_ROOT):
        for fn in fs:
            if not fn.endswith(".py") or fn in ("__init__.py", "conf.py") or "toolkit" in root:
                continue
            rel = os.path.relpath(os.path.join(root, fn), COMPONENT_ROOT).replace("\\", "/")
            if only and rel.split("/")[0] not in only:
                continue
            files.append(rel)
    files.sort()
    if args.limit:
        files = files[:args.limit]

    stats = {"files": 0, "changed": 0, "param_table": 0, "req_example": 0, "ret_example": 0, "curl": 0}
    for rel in files:
        abs_path = os.path.join(COMPONENT_ROOT, rel)
        raw = open(abs_path, "rb").read()
        crlf = b"\r\n" in raw
        src = raw.decode("utf-8").replace("\r\n", "\n")
        m = get_docstring_span(src)
        stats["files"] += 1
        if not m:
            continue
        doc = m.group(3)
        indent = m.group(2)
        method = "GET"
        mm = re.search(r"apiMethod\s*(\w+)", doc)
        if mm:
            method = mm.group(1).upper()
        fields = parse_form_fields(src)
        codename = "generic." + ".".join(rel[:-3].split("/"))
        ch = channels.get(codename) or {}
        raw_path = ch.get("path") or ""
        path = ("/c/compapi" + raw_path) if raw_path.startswith("/") else ""

        new_doc, changes = fill_doc(doc, fields, path, method, indent)
        if not changes:
            continue
        stats["changed"] += 1
        for c, key in (("参数表", "param_table"), ("请求参数示例", "req_example"),
                       ("返回结果示例", "ret_example"), ("调用示例", "curl")):
            if c in changes:
                stats[key] += 1

        if args.show and rel == args.show:
            print("=" * 70)
            print(rel, "->", changes)
            print(new_doc)

        if args.write:
            new_src = src[:m.start(3)] + new_doc + src[m.end(3):]
            out = new_src.replace("\n", "\r\n") if crlf else new_src
            open(abs_path, "wb").write(out.encode("utf-8"))

    print("扫描 %d 个组件，需补全 %d 个" % (stats["files"], stats["changed"]))
    print("  参数表 %d / 请求示例 %d / 返回示例 %d / 调用示例 %d"
          % (stats["param_table"], stats["req_example"], stats["ret_example"], stats["curl"]))
    if not args.write:
        print("（--check 模式，未写入；加 --write 落盘）")


if __name__ == "__main__":
    main()
