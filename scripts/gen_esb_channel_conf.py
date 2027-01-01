#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""从 ESB 的 SQL 种子生成 / 校验「声明式通道配置」。

背景
====
OpsAny 的 ESB 通道在**全新安装**时靠 `install/init/esb-init/esb_channel.sql` 这份
mysqldump 种子导入（`install/paas-install.sh` / `paas-k8s-install.sh` 里的
`mysql < esb_channel.sql`）；升级路径改由 `manage.py sync_system_and_channel_data` 增量同步。
这份 dump：

  * 开头 `DROP TABLE IF EXISTS esb_channel` —— 每次升级都把表推倒重建；
  * 每一行带显式自增 id —— 与环境绑定，换个环境导出就对不上；
  * `esb_app_component_perm.component_id` 是**普通整数**（不是外键），
    id 一变，历史授权就静默指向别的组件。

蓝鲸 ESB 本身的设计是「组件自描述 + 管理命令落库」：
`python manage.py sync_system_and_channel_data` 读
`components/esb_conf.py`（蓝鲸默认组件）+ `components/generic/apis/conf.py`
（本项目自定义组件）里的 SYSTEMS / CHANNELS，幂等地 upsert 到 DB。
问题是 OpsAny 从来没有建过这个 `conf.py`，于是 400+ 个自有组件只能靠 dump 维护。

本脚本做两件事
==============
  1. `--check`：比对 SQL 种子与 `components/generic/apis/conf.py`，列出差异
     （缺失 / 多余 / 路径不规范 / 组件文件不存在），作为发布门禁；
  2. `--write`：从 SQL 种子生成 `conf.py`（按系统分组、稳定排序），
     生成后即可用管理命令代替 SQL 导入。

用法
====
    python scripts/gen_esb_channel_conf.py --check
    python scripts/gen_esb_channel_conf.py --write
    python scripts/gen_esb_channel_conf.py --check --sql <path> --conf <path>
"""

import argparse
import os
import re
import sys

DEFAULT_SQL_CHANNEL = "install/init/esb-init/esb_channel.sql"
DEFAULT_SQL_SYSTEM = "install/init/esb-init/esb_component_system.sql"
DEFAULT_CONF = "paas-ce/paas/esb/components/generic/apis/conf.py.generated"
COMPONENT_BASE = "paas-ce/paas/esb/components/generic/apis"

# 蓝鲸标准系统：已由 components/esb_conf.py 的 BK_SYSTEMS + preset_channels 管理，
# 自定义 conf.py 只声明 OpsAny 自己的系统，避免重复维护。
BK_STANDARD_SYSTEMS = {
    "BK_LOGIN", "BK_PAAS", "BK_CC", "CC", "GSE", "JOB", "CMSI", "SOPS",
    "FTA", "ITSM", "PAAS", "BK_NODEMAN",
}


def parse_tuples(sql_text, table_marker):
    """从 mysqldump 里解析 INSERT 的元组，返回字段字符串列表的列表。

    不依赖正则（转义引号会把正则打爆），逐字符扫描：
      * 引号内的内容原样进 token，逗号/括号不参与切分；
      * depth==1 的逗号切字段，depth 归零时收一条记录。
    """
    idx = sql_text.find(table_marker)
    if idx < 0:
        return []
    body = sql_text[idx:]
    tail = body.find("/*!40000 ALTER TABLE")
    if tail > 0:
        body = body[:tail]

    tuples, fields = [], []
    token = []
    in_str = False
    escape = False
    depth = 0
    for ch in body:
        if in_str:
            if escape:
                token.append(ch)
                escape = False
            elif ch == "\\":
                escape = True
            elif ch == "'":
                in_str = False
            else:
                token.append(ch)
            continue
        if ch == "'":
            in_str = True
            continue
        if ch == "(":
            depth += 1
            if depth == 1:
                fields, token = [], []
            continue
        if ch == ")":
            if depth == 1:
                fields.append("".join(token).strip())
                tuples.append(fields)
                fields, token = [], []
            depth = max(depth - 1, 0)
            continue
        if depth == 1 and ch == ",":
            fields.append("".join(token).strip())
            token = []
            continue
        if depth == 1 and ch in "\r\n":
            continue
        if depth == 1:
            token.append(ch)
    return tuples


DEFAULT_COLUMNS = [
    "id", "name", "path", "method", "component_codename", "is_active",
    "last_modified_time", "created_time", "component_system_id", "timeout_time",
    "type", "comp_conf", "component_name", "is_hidden", "perm_level",
    "rate_limit_conf", "rate_limit_required", "extra_info",
]

INSERT_RE = re.compile(
    r"INSERT\s+INTO\s+`esb_channel`\s*(?:\((.*?)\))?\s*VALUES(.*?);",
    re.S | re.I,
)


def load_channels(sql_path):
    """读出通道列表。

    兼容两种 INSERT 写法：
      * mysqldump 的**位置元组**（无列名，第一个字段是 id）；
      * 我们追加的**带列名清单**的写法（字段顺序按列名映射）。
    早期版本只处理前者，把列名清单 `(name, path, …)` 当成了数据行，
    生成了 path='`method`' 这类脏数据。
    """
    text = open(sql_path, encoding="utf-8", errors="ignore").read()
    channels = []
    for match in INSERT_RE.finditer(text):
        column_text, values_text = match.group(1), match.group(2)
        if column_text:
            columns = [c.strip().strip("`").strip() for c in column_text.split(",")]
        else:
            columns = list(DEFAULT_COLUMNS)
        index = {name: i for i, name in enumerate(columns)}
        for fields in parse_tuples(values_text, ""):
            def get(key):
                pos = index.get(key)
                return fields[pos].strip() if pos is not None and pos < len(fields) else ""

            path, codename = get("path"), get("component_codename")
            if not path or not codename or path.startswith("`"):
                continue
            channels.append({
                "name": get("name"),
                "path": path,
                "codename": codename,
                "is_hidden": get("is_hidden") in ("1", "true", "True"),
                "system_id": get("component_system_id"),
                "type": get("type"),
                # 超时时间：NULL 表示跟随系统级默认（execute_timeout/query_timeout）
                "timeout_time": get("timeout_time"),
            })
    return channels


def load_systems(sql_path):
    text = open(sql_path, encoding="utf-8", errors="ignore").read()
    rows = parse_tuples(text, "INSERT INTO `esb_component_system`")
    systems = []
    for f in rows:
        if len(f) < 3:
            continue
        systems.append({"id": f[0].strip(), "name": f[1].strip(), "label": f[2].strip()})
    return systems


def module_file_exists(codename):
    seg = codename.split(".")
    if len(seg) != 3 or seg[0] != "generic":
        return True  # 非 generic.* 的组件（bk 官方等）不在本仓库范围
    return os.path.exists(os.path.join(COMPONENT_BASE, seg[1], seg[2] + ".py"))


def path_is_standard(path, codename):
    seg = codename.split(".")
    if len(seg) != 3:
        return True
    sysname, comp = seg[1], seg[2]
    return re.match(r"^(/v2)?/%s/%s/$" % (re.escape(sysname), re.escape(comp)), path) is not None


def parse_conf(conf_path):
    """读取已生成的 conf.py 里 CHANNELS 的 (path, codename)。"""
    if not os.path.exists(conf_path):
        return None
    text = open(conf_path, encoding="utf-8").read()
    pairs = re.findall(r"\('([^']+)',\s*\{(.*?)\}\)", text)
    result = set()
    for path, body in pairs:
        m = re.search(r"'comp_codename':\s*'([^']+)'", body)
        if m:
            result.add((path, m.group(1)))
    return result


def render_conf(channels, systems):
    by_system = {}
    for ch in channels:
        seg = ch["codename"].split(".")
        system = seg[1] if len(seg) == 3 else "UNKNOWN"
        by_system.setdefault(system, []).append(ch)

    lines = [
        "# -*- coding: utf-8 -*-",
        '"""ESB 自定义组件声明（OpsAny 自有组件）。',
        "",
        "本文件由 `scripts/gen_esb_channel_conf.py --write` 根据",
        "`install/init/esb-init/esb_channel.sql` 生成，请勿手工大改：",
        "新增组件请先改 SQL 种子（或组件后重跑脚本），再执行一次",
        "`python manage.py sync_data_at_deploy`。",
        "",
        "为什么要声明：`sync_system_and_channel_data` 只认",
        "`components/esb_conf.py` + 本文件里的 SYSTEMS/CHANNELS，",
        "没有本文件时 400+ 个自有组件只能靠 SQL dump 维护（DROP TABLE + 显式 id，",
        "升级会丢运行期状态，且新增组件极易漏改）。",
        '"""',
        "",
        "SYSTEMS = [",
    ]
    opsany_systems = [s for s in systems if s["name"] not in BK_STANDARD_SYSTEMS]
    for s in opsany_systems:
        lines.append(
            "    {'name': '%s', 'label': '%s', 'remark': '%s'},"
            % (s["name"], s["label"], s["label"])
        )
    lines += ["]", "", "CHANNELS = ["]
    for system in sorted(by_system):
        lines.append("    # %s" % system)
        for ch in sorted(by_system[system], key=lambda x: x["path"]):
            extras = []
            timeout = (ch.get("timeout_time") or "").strip()
            if timeout and timeout.upper() not in ("NULL", "NONE"):
                extras.append("'timeout_time': %s" % timeout)
            if not path_is_standard(ch["path"], ch["codename"]):
                # 历史遗留路径（control 的 log-agent-*、repo 的拼写错误等）
                # 已被外部系统直接调用，显式豁免「路径必须等于组件名」的校验
                extras.append("'allow_nonstandard_path': True")
            if (ch.get("type") or "").strip() in ("1", "2"):
                # 1=execute / 2=query，直接影响未显式配置超时时用哪个系统级默认值；
                # 组件自身没有 api_type 时命令会一律推断成 1，所以这里显式兜底
                extras.insert(0, "'type': %s" % ch["type"].strip())
            body = "'comp_codename': '%s'" % ch["codename"]
            if extras:
                body += ", " + ", ".join(extras)
            lines.append("    ('%s', {%s})," % (ch["path"], body))
    lines += ["]", ""]
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description="ESB 通道声明生成/校验")
    parser.add_argument("--check", action="store_true", help="只比对，不写文件")
    parser.add_argument("--write", action="store_true", help="生成 conf.py")
    parser.add_argument("--sql", default=DEFAULT_SQL_CHANNEL)
    parser.add_argument("--system-sql", default=DEFAULT_SQL_SYSTEM)
    parser.add_argument("--conf", default=DEFAULT_CONF)
    parser.add_argument("--verbose", action="store_true")
    args = parser.parse_args()

    if not (args.check or args.write):
        parser.error("需要 --check 或 --write")

    channels = load_channels(args.sql)
    systems = load_systems(args.system_sql)
    print("SQL 种子：通道 %d 条，系统 %d 个" % (len(channels), len(systems)))

    missing_file = [c for c in channels if not module_file_exists(c["codename"])]
    nonstd = [c for c in channels if not path_is_standard(c["path"], c["codename"])]
    hidden = [c for c in channels if c["is_hidden"]]
    print("组件文件缺失：%d；路径不规范：%d；is_hidden：%d"
          % (len(missing_file), len(nonstd), len(hidden)))
    if args.verbose:
        for c in missing_file[:20]:
            print("  [缺文件] %s -> %s" % (c["path"], c["codename"]))
        for c in nonstd[:20]:
            print("  [路径] %s -> %s" % (c["path"], c["codename"]))

    if args.write:
        content = render_conf(channels, systems)
        with open(args.conf, "w", encoding="utf-8", newline="\n") as fp:
            fp.write(content)
        print("已生成：%s（通道 %d 条）" % (args.conf, len(channels)))
        return 0

    existing = parse_conf(args.conf)
    if existing is None:
        print("conf.py 不存在，可执行 --write 生成：%s" % args.conf)
        return 1
    wanted = {(c["path"], c["codename"]) for c in channels}
    only_sql = sorted(wanted - existing)
    only_conf = sorted(existing - wanted)
    print("conf.py：%d 条；SQL 有而 conf 缺 %d 条；conf 有而 SQL 缺 %d 条"
          % (len(existing), len(only_sql), len(only_conf)))
    for item in only_sql[:20]:
        print("  [仅 SQL] %s -> %s" % item)
    for item in only_conf[:20]:
        print("  [仅 conf] %s -> %s" % item)
    if only_sql or only_conf:
        return 1
    print("一致性检查通过")
    return 0


if __name__ == "__main__":
    sys.exit(main())
