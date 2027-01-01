#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""校验 ESB「组件 ↔ 通道」的双向一致性。

背景
====
ESB 的通道登记在 `install/init/esb-init/esb_channel.sql`（由 `conf.py` 生成），
组件是 `components/generic/apis/<system>/<name>.py`。两者靠 codename 关联：

    generic.<system>.<component>  ←→  esb_channel.component_codename

历史上有三类问题，都是"静默"的（不报错、只是接口不可用）：

  1. 组件存在但没登记通道   → 有代码却拿不到网关地址，等于死代码；
  2. 通道指向不存在的组件   → 调用即 500（ComponentNotFound）；
  3. 组件目录整体未注册     → 目录是历史遗留（如 auto/dashboard/log 已并入其它平台）。

用法
====
    python scripts/check_esb_component_channel.py
    python scripts/check_esb_component_channel.py --list     # 打印明细

退出码：0 = 一致；1 = 有问题（便于接 CI）。
"""

import argparse
import collections
import os
import sys

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
COMPONENT_ROOT = os.path.join(BASE, "paas-ce/paas/esb/components/generic/apis")
CHANNEL_SQL = os.path.join(BASE, "install/init/esb-init/esb_channel.sql")

sys.path.insert(0, os.path.join(BASE, "scripts"))
from gen_esb_channel_conf import load_channels  # noqa: E402


def iter_components():
    for root, _, files in os.walk(COMPONENT_ROOT):
        for fn in files:
            if not fn.endswith(".py") or fn in ("__init__.py", "conf.py"):
                continue
            if "toolkit" in root or "__pycache__" in root:
                continue
            rel = os.path.relpath(os.path.join(root, fn), COMPONENT_ROOT).replace("\\", "/")
            yield rel, "generic." + ".".join(rel[:-3].split("/"))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--list", action="store_true", help="打印全部明细")
    args = ap.parse_args()

    channels = load_channels(CHANNEL_SQL)
    chan_by_code = {}
    for ch in channels:
        code = ch.get("codename")
        if code:
            chan_by_code[code] = ch

    # code -> 相对路径（不能用 dict(iter_components())，那是 rel -> code，键就错了）
    comps = {code: rel for rel, code in iter_components()}
    orphan_comps = {c: rel for c, rel in comps.items() if c not in chan_by_code}
    orphan_chans = {c: ch for c, ch in chan_by_code.items() if c not in comps}

    print("组件 %d 个，通道 %d 条" % (len(comps), len(chan_by_code)))
    print("  组件无通道：%d" % len(orphan_comps))
    print("  通道无组件：%d" % len(orphan_chans))

    if orphan_comps:
        by_sys = collections.Counter(p.split("/")[0] for p in orphan_comps.values())
        print("    按系统：", dict(by_sys))
        if args.list:
            for code, rel in sorted(orphan_comps.items(), key=lambda x: x[1]):
                print("      -", rel)

    if orphan_chans:
        if args.list:
            for code in sorted(orphan_chans):
                print("      ! 通道指向缺失组件：", code, orphan_chans[code].get("path"))

    # 目录级：整目录都没注册，多半是历史遗留目录
    dirs = collections.Counter(rel.split("/")[0] for rel in comps.values())
    dirs_registered = collections.Counter(
        comps[code].split("/")[0] for code in comps if code in chan_by_code)
    dead_dirs = [d for d in dirs if dirs_registered.get(d, 0) == 0]
    if dead_dirs:
        print("  整目录未注册（疑似遗留）：%s" % ", ".join(sorted(dead_dirs)))

    sys.exit(0 if not (orphan_comps or orphan_chans) else 1)


if __name__ == "__main__":
    main()
