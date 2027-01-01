#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""插件中心（Agent 插件包）初始化与自愈 —— 幂等，新装 / 升级 / 重跑都安全。

背景：插件中心的「包文件在磁盘上」和「台账在 control 库里」是两套东西：
  - 插件包曾经是「平台下发一个 opsany-agent-vX.tar.gz、装上时解压」，
    `agent_package_version` / `agent_package_file` 里没有任何记录 → 插件管理页面
    「有包定义、没有版本」，版本列表空、装不了；
  - 反过来，台账里登记过的包如果被覆盖成老版本脚本，页面能点安装，
    下发到主机才发现装的是旧脚本。

  注：opsany-agent 整包已不再由平台下发（改为按插件增量分发
  uploads/agent/<code>/<version>/），所以解压阶段默认**不扫描、不提示**，
  只有显式加 --unpack-archive 时才处理本地遗留的 opsany-agent*.tar.gz。

本脚本把这两套东西收敛到一致，每一步都是「缺什么补什么」，不删除、不覆盖人工维护的值：

  1. 解包（可选）uploads/ 下有 opsany-agent*.tar.gz 且包里的文件在磁盘上还有缺失时，
               就地解压（同名文件一律跳过，不覆盖；解压过一次会写标记，二次 0 秒跳过）
  2. 补位      历史布局（docker/*.tgz、zabbix-agent/<发行版>/…）硬链接进标准布局
               uploads/agent/<code>/<version>/，让 Proxy 通用通道能按
               /uploads/agent/<code>/<version>/<file> 取到
  3. 对齐脚本  用权威源（deploy/agent-plugins）覆盖「版本目录里已经存在」的安装脚本，
               内容相同则不落盘；只更新已存在的，不凭空新增（老版本包未必吃新 ABI）
  4. 登记台账  在 control 容器里用 Django ORM 幂等补齐 agent_package_version /
               agent_package_file，键为 (package, version, os_type) 与 (version, file_name)；
               新建的版本按上线门槛定初始状态（过得了就 online，过不了留 offline）
  5. 体检      按插件中心「上线门槛」（online_blockers）逐个版本检查，
               列出还不能安装的版本与原因

**版本与插件都不写死在脚本里**：版本目录是从 uploads/agent/ 现扫的，包数量是从
control 库的 agent_package 现读的。新增一个版本 = 把包丢进 uploads/agent/<code>/<新版本>/
再跑一次脚本；新增一个插件 = 先让 agent_package 里有包定义（migration seed 或页面新建），
再放包跑脚本。只有两种情况需要改本文件，见 saas/README.md「什么时候需要改脚本」。

用法（在 install 目录下，即安装包里的 ./install）：
    python3 ../saas/init_agent_packages.py                     # 执行（幂等）
    python3 ../saas/init_agent_packages.py --dry-run           # 只打印计划，不落盘不写库
    python3 ../saas/init_agent_packages.py --files-only        # 只做文件层，不碰数据库
    python3 ../saas/init_agent_packages.py --skip-scripts      # 跳过脚本对齐
    python3 ../saas/init_agent_packages.py --offline-only      # 新建版本一律 offline（不做门槛判断）
    python3 ../saas/init_agent_packages.py --upload-dir /data/opsany/uploads
    python3 ../saas/init_agent_packages.py --script-source /opt/opsany/deploy/agent-plugins
    python3 ../saas/init_agent_packages.py --container opsany-saas-ce-control
    docker cp init_agent_packages.py opsany-saas-ce-control:/tmp/ && \\
      docker exec -e BK_ENV=production opsany-saas-ce-control \\
        python /tmp/init_agent_packages.py --in-container --upload-dir /opt/opsany/uploads

退出码：0 表示文件层与台账层都成功（体检发现「不可上线」不算失败）；
        1 表示有阶段抛错（其余阶段仍会继续跑）。
"""
import argparse
import base64
import hashlib
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tarfile
import time

PREFIX_INFO = "[INFO]"
PREFIX_OK = "[ OK ]"
PREFIX_NEW = "[NEW ]"
PREFIX_SKIP = "[SKIP]"
PREFIX_WARN = "[WARN]"
PREFIX_FAIL = "[FAIL]"

PACKAGE_BASE = "uploads/agent"

# 版本目录：数字开头（28.4.0 / 8.12.0 / 5.0.44），排除 centos / ubuntu / almalinux 这类发行版目录
VERSION_DIR_RE = re.compile(r"^v?\d+(?:\.\d+)*$")

# 权威安装脚本：package_code -> (deploy/agent-plugins 下的子目录, 该包会被同步的脚本文件名)
# ⚠️ zabbix-agent 的 v4 脚本在 zabbix-agent2/ 下；zabbix-agent/ 里那份是「配置监控 → Zabbix」
#    老链路的 ABI（install <zabbix_ip> <hostname> <url> <version>），覆盖过去会让所有发行版
#    的主机监控安装全废，见 deploy/agent-plugins/README.md「zabbix-agent 有两个脚本」。
SCRIPT_SOURCE_MAP = {
    # docker：安装 Docker Engine 本身（可选能力），与「采集插件不容器化」是两件事
    "docker": ("docker", ("docker.sh",)),
    "filebeat": ("filebeat", ("filebeat.sh",)),
    "metricbeat": ("metricbeat", ("metricbeat.sh",)),
    "node-exporter": ("node-exporter", ("node-exporter.sh", "node-exporter.ps1")),
    "otel-collector": ("otel-collector", ("otel-collector.sh", "otel-collector.ps1")),
    "zabbix-agent": ("zabbix-agent2", ("zabbix-agent.sh", "zabbix-agent.ps1")),
    # opsmini：把主机接入 OpsAnt 的 Agent（等价于「添加主机 → 自定义添加 → OpsMini」，
    # 但插件中心可一次选多台）。社区版与企业版都提供，不在 EDITION_EXCLUDED_PACKAGES 里。
    "opsmini": ("opsmini", ("opsmini.sh",)),
    "mysqld-exporter": ("mysqld-exporter", ("mysqld-exporter.sh",)),
    "redis-exporter": ("redis-exporter", ("redis-exporter.sh",)),
    "mongodb-exporter": ("mongodb-exporter", ("mongodb-exporter.sh",)),
    "consul-exporter": ("consul-exporter", ("consul-exporter.sh",)),
    "nginx-exporter": ("nginx-exporter", ("nginx-exporter.sh",)),
}

# 历史布局：文件不在 <version>/ 子目录里，按文件名解析版本后补位到标准布局。
# 与 opsany-saas-control 的 sync_agent_packages 保持一致。
LEGACY_LAYOUT = {
    "docker": {
        "subdirs": [""],
        "name_re": re.compile(r"^docker-(\d+(?:\.\d+)+)-(amd64|arm64)\.tgz$"),
        "script_names": ["docker-install.sh"],
    },
    "zabbix-agent": {
        "subdirs": ["almalinux", "centos", "debain", "openEuler", "rocky", "ubuntu", "windows"],
        "name_re": re.compile(r"^zabbix-agent[-_](\d+(?:\.\d+)+)[-_]"),
        "script_names": ["zabbix-agent.sh"],
    },
}

# v4 只支持「一个 arch 一个包」的二进制分发。下面这些包的某些形态不满足该目标：
#   zabbix-agent：经典 agent1 的 .rpm/.deb 是发行版绑定包（官方也没有 arm64 静态归档），
#                 与「Linux amd64/arm64 各一个包」不一致 → 不再登记新版本。
#   ⚠️ 已经登记过的历史版本**不动**（2026-11-24 口径：只考虑新增）。
V4_UNSUPPORTED_PKG_TYPES = {
    "zabbix-agent": ("rpm", "deb"),
}

# 企业版专属插件：社区版不登记、不体检（包里也不带，避免 agent 目录过大、更新下载慢）。
# cadvisor 目前没有 control 包定义，放在这里是为了「万一有人把目录塞进来也不登记」。
EDITION_EXCLUDED_PACKAGES = {
    "ce": ("docker", "cadvisor", "filebeat", "metricbeat", "otel-collector"),
    "ee": (),
}


def edition_excluded(edition):
    return tuple(EDITION_EXCLUDED_PACKAGES.get(edition or "ee", ()))


# 包根目录下的「独立工具脚本」：放 uploads/agent/<code>/<name>，一口气下载安装用，
# 与插件中心的 ABI 脚本（<code>/<version>/<code>.sh）互不影响。
# 目前只有 docker：install.sh 让同网络其它主机用本机离线包快速装 Docker。
# 包根目录脚本里的地址占位符：部署时替换成 <public_base>/uploads/agent/<code>，
# 这样使用方执行 `curl ... | sudo bash` 不需要再传 --base。
BASE_URL_PLACEHOLDER = b"__OPSANY_BASE_URL__"

ROOT_HELPER_SCRIPTS = {
    "docker": ("install.sh",),
}

SCRIPT_EXTS = (".sh", ".ps1", ".script", ".bat", ".py")
WINDOWS_EXTS = (".msi", ".ps1", ".exe")

# 版本目录里不该被登记成插件包的东西：脚本同步留下的备份、编辑器临时文件、隐藏文件
IGNORE_FILE_RE = re.compile(r"(\.bak(\.|$)|\.orig$|\.tmp$|\.swp$|~$|^\.)")

DEFAULT_CONTAINER = "opsany-saas-ce-control"
DEFAULT_MANAGE_DIR = "/opt/opsany/control"

UPLOAD_DIR_CANDIDATES = ("/data/opsany/uploads", "/opt/opsany/uploads", "/opsany/uploads")


# --------------------------------------------------------------------------- 输出

def log(tag, msg):
    sys.stdout.write("{} {}\n".format(tag, msg))
    sys.stdout.flush()


def hr(title=""):
    if title:
        sys.stdout.write("\n===== {} =====\n".format(title))
    sys.stdout.flush()


# --------------------------------------------------------------------------- 工具

def run(cmd, stdin_text=None, timeout=1800):
    """跑一条命令，返回 (rc, out, err)。不抛异常。"""
    try:
        p = subprocess.Popen(
            cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            stdin=subprocess.PIPE if stdin_text is not None else None)
        out, err = p.communicate(
            stdin_text.encode("utf-8") if stdin_text is not None else None, timeout=timeout)
        return p.returncode, out.decode("utf-8", "replace"), err.decode("utf-8", "replace")
    except Exception as exc:  # noqa: BLE001
        return 1, "", str(exc)


def stable_hash(path):
    """内容哈希（LF 归一化）。

    仓库里的脚本是 CRLF、线上是 LF，直接用 md5 比对会「每次都不同」，
    导致同步阶段每跑一次都覆盖一遍 —— 那样就不幂等了。
    """
    h = hashlib.sha256()
    try:
        with open(path, "rb") as f:
            for chunk in iter(lambda: f.read(1024 * 1024), b""):
                h.update(chunk.replace(b"\r\n", b"\n"))
    except Exception:  # noqa: BLE001
        return ""
    return h.hexdigest()


def has_crlf(path):
    """文件里是否有 CRLF 行尾。.sh 带 CRLF 在 Linux 上会 `bad interpreter: /bin/bash^M`。"""
    try:
        with open(path, "rb") as f:
            while True:
                chunk = f.read(1024 * 1024)
                if not chunk:
                    return False
                if b"\r\n" in chunk:
                    return True
    except Exception:  # noqa: BLE001
        return False


def human(size):
    if size is None:
        return "-"
    if size >= 1048576:
        return "{:.1f} MB".format(size / 1048576.0)
    if size >= 1024:
        return "{:.1f} KB".format(size / 1024.0)
    return "{} B".format(size)


def detect_arch(name):
    low = name.lower()
    # 先判 arm：windows_arm64 / linux-arm64 / aarch64
    if any(k in low for k in ("aarch64", "arm64")):
        return "aarch64"
    # x64 是 Elastic / OTel 官方对 x86_64 的另一种写法（otelcol-..._windows_x64.msi）
    if any(k in low for k in ("x86_64", "amd64", "x64")):
        return "x86_64"
    if "i386" in low or "i686" in low:
        return "i386"
    return "noarch"


def detect_pkg_type(name):
    low = name.lower()
    if low.endswith(".tar.gz"):
        return "tar.gz"
    for ext in (".tgz", ".zip", ".deb", ".rpm", ".msi", ".gz"):
        if low.endswith(ext):
            return ext.lstrip(".")
    return "tar.gz"


def is_script(name):
    return name.lower().endswith(SCRIPT_EXTS)


def is_windows_file(name):
    low = name.lower()
    return low.endswith(WINDOWS_EXTS)


# --------------------------------------------------------------------------- 路径

def resolve_upload_dir(explicit):
    """返回 (upload_dir, agent_dir)。--upload-dir 允许传 uploads 本身或它的父目录。

    顺序：显式参数 > INSTALL_PATH 环境变量 > 生产固定路径 > 脚本同级（仓库开发场景）。
    生产路径必须排在前面：仓库根下也有个 uploads/（示例数据），先命中的话会去登记一堆
    跟运行环境无关的文件。
    """
    cands = []
    if explicit:
        cands.append(os.path.abspath(explicit))
    env_root = os.environ.get("INSTALL_PATH") or os.environ.get("OPSANY_INSTALL_PATH")
    if env_root:
        cands.append(os.path.join(os.path.abspath(env_root), "uploads"))
    cands.extend(UPLOAD_DIR_CANDIDATES)
    here = os.path.dirname(os.path.abspath(__file__))          # .../opsany-paas/saas
    cands.append(os.path.join(os.path.dirname(here), "uploads"))   # .../opsany-paas/uploads（仓库开发）
    for c in cands:
        c = os.path.normpath(c)
        if os.path.basename(c) != "uploads" and os.path.isdir(os.path.join(c, "uploads")):
            c = os.path.join(c, "uploads")
        if os.path.isdir(c):
            return c, os.path.join(c, "agent")
    return "", ""


def resolve_script_source(explicit):
    """权威脚本源目录（deploy/agent-plugins）。找不到返回空串。"""
    cands = []
    if explicit:
        cands.append(os.path.abspath(explicit))
    env_dir = os.environ.get("AGENT_PLUGIN_SCRIPT_DIR")
    if env_dir:
        cands.append(os.path.abspath(env_dir))
    here = os.path.dirname(os.path.abspath(__file__))          # .../opsany-paas/saas
    repo_root = os.path.dirname(here)                         # .../opsany-paas
    cands.extend([
        os.path.join(repo_root, "deploy", "agent-plugins"),   # 仓库布局（saas/ 与 deploy/ 同级）
        os.path.join(repo_root, "install", "deploy", "agent-plugins"),
        os.path.join(repo_root, "saas", "agent-plugins"),     # 随安装包分发时的落点
        "/opt/opsany/deploy/agent-plugins",
        "/opt/opsany/agent-plugins",
        "/opt/opsany/saas/agent-plugins",
    ])
    for c in cands:
        c = os.path.normpath(c)
        if os.path.isdir(c) and any(os.path.isdir(os.path.join(c, k)) for k in SCRIPT_SOURCE_MAP):
            return c
    return ""


def list_version_dirs(agent_dir, code):
    pkg_dir = os.path.join(agent_dir, code)
    if not os.path.isdir(pkg_dir):
        return []
    return sorted(e for e in os.listdir(pkg_dir)
                  if VERSION_DIR_RE.match(e) and os.path.isdir(os.path.join(pkg_dir, e)))


def version_dirs_for(agent_dir, code, virtual=None):
    """版本目录列表。virtual 是「历史布局补位后将会存在」的那部分（dry-run 用）。"""
    versions = set(list_version_dirs(agent_dir, code))
    if virtual:
        versions |= set(virtual.get(code, {}).keys())
    return sorted(versions)


# --------------------------------------------------------------------------- 1 解包

def stage_unpack(upload_dir, dry_run, result):
    hr("1/5 解压离线包")
    if not os.path.isdir(upload_dir):
        log(PREFIX_SKIP, "上传目录不存在：{}".format(upload_dir))
        return
    archives = sorted(f for f in os.listdir(upload_dir)
                      if f.startswith("opsany-agent") and f.endswith((".tar.gz", ".tgz")))
    if not archives:
        log(PREFIX_SKIP, "{} 下没有 opsany-agent*.tar.gz，视为已离线准备好".format(upload_dir))
        return
    for name in archives:
        src = os.path.join(upload_dir, name)
        marker = unpack_marker(src, upload_dir)
        if os.path.isfile(marker):
            log(PREFIX_SKIP, "{} 已完整解压过（标记 {}），跳过".format(name, os.path.basename(marker)))
            continue
        need, missing_sample = archive_has_missing(src, upload_dir)
        if not need:
            log(PREFIX_SKIP, "{} 里的文件在 {} 下都已存在，跳过".format(name, upload_dir))
            if not dry_run:
                write_marker(marker, name)
            continue
        if dry_run:
            log(PREFIX_NEW, "将解压 {}（{}，例如缺 {}）".format(
                name, human(os.path.getsize(src)), missing_sample))
            result["unpacked"] += 1
            continue
        log(PREFIX_INFO, "解压 {}（{}）…".format(name, human(os.path.getsize(src))))
        created, skipped, failed = safe_extract(src, upload_dir)
        log(PREFIX_OK if not failed else PREFIX_WARN,
            "{}：写入 {} 个、跳过已存在 {} 个、失败 {} 个".format(name, created, skipped, failed))
        result["unpacked"] += 1
        if failed:
            result["errors"].append("解压 {} 失败 {} 个成员".format(name, failed))
        else:
            write_marker(marker, name)


def unpack_marker(tar_path, upload_dir):
    """解压标记：同一个包（大小+mtime 不变）解过一次就不再来回扫。"""
    return os.path.join(upload_dir, ".agent-unpacked-{}-{}".format(
        os.path.getsize(tar_path), int(os.path.getmtime(tar_path))))


def write_marker(marker, archive_name):
    try:
        with open(marker, "w", encoding="utf-8") as f:
            f.write("{}\t{}\n".format(archive_name, time.strftime("%Y-%m-%d %H:%M:%S")))
    except Exception:  # noqa: BLE001
        pass


def archive_has_missing(tar_path, upload_dir):
    """归档里是否有磁盘上还不存在的文件。

    老包（v2.3.3 那种）解压后没有 <code>/<version>/ 布局，靠「有没有版本目录」
    判断会误判成没解压过，每次安装都白扫 600MB 的 tar。改成逐成员判断，
    一发现缺失就停，最多读完整个 gzip 流一次。
    """
    dest_abs = os.path.abspath(upload_dir)
    sample = ""
    try:
        with tarfile.open(tar_path, "r:*") as tf:
            for member in tf:
                if not member.isfile():
                    continue
                target = os.path.normpath(os.path.join(dest_abs, member.name))
                if not target.startswith(dest_abs + os.sep):
                    continue
                if not os.path.exists(target):
                    return True, member.name
    except Exception as exc:  # noqa: BLE001
        log(PREFIX_WARN, "读取归档索引失败（按需要解压处理）：{}".format(exc))
        return True, "（索引读取失败）"
    return False, sample


def safe_extract(tar_path, dest):
    """解压到 dest，已存在文件一律跳过（幂等），拒绝路径穿越。"""
    created = skipped = failed = 0
    dest_abs = os.path.abspath(dest)
    try:
        tf = tarfile.open(tar_path, "r:*")
    except Exception as exc:  # noqa: BLE001
        log(PREFIX_FAIL, "打开归档失败：{}：{}".format(tar_path, exc))
        return 0, 0, 1
    with tf:
        while True:
            try:
                member = tf.next()
            except Exception as exc:  # noqa: BLE001
                log(PREFIX_FAIL, "读取归档中断：{}".format(exc))
                failed += 1
                break
            if member is None:
                break
            if not (member.isfile() or member.isdir()):
                continue
            target = os.path.normpath(os.path.join(dest_abs, member.name))
            if not (target == dest_abs or target.startswith(dest_abs + os.sep)):
                log(PREFIX_WARN, "跳过越界成员：{}".format(member.name))
                skipped += 1
                continue
            if os.path.exists(target):
                skipped += 1
                continue
            try:
                if member.isdir():
                    os.makedirs(target, exist_ok=True)
                else:
                    parent = os.path.dirname(target)
                    if parent and not os.path.isdir(parent):
                        os.makedirs(parent, exist_ok=True)
                    src = tf.extractfile(member)
                    if src is None:
                        failed += 1
                        continue
                    with src, open(target, "wb") as out:
                        shutil.copyfileobj(src, out, 1024 * 1024)
                    os.chmod(target, member.mode & 0o777 or 0o644)
                created += 1
            except Exception as exc:  # noqa: BLE001
                log(PREFIX_WARN, "解出失败 {}：{}".format(member.name, exc))
                failed += 1
    return created, skipped, failed


# --------------------------------------------------------------------------- 2 历史布局补位

def stage_legacy_layout(agent_dir, dry_run, result, only_codes=None):
    hr("2/5 历史布局补位到标准布局")
    virtual = {}
    if not os.path.isdir(agent_dir):
        log(PREFIX_SKIP, "插件目录不存在：{}".format(agent_dir))
        return virtual
    total_new = total_skip = 0
    for code in sorted(LEGACY_LAYOUT):
        if only_codes and code not in only_codes:
            continue
        rule = LEGACY_LAYOUT[code]
        pkg_dir = os.path.join(agent_dir, code)
        if not os.path.isdir(pkg_dir):
            continue
        for subdir in rule["subdirs"]:
            scan_dir = os.path.join(pkg_dir, subdir) if subdir else pkg_dir
            if not os.path.isdir(scan_dir):
                continue
            for name in sorted(os.listdir(scan_dir)):
                full = os.path.join(scan_dir, name)
                if not os.path.isfile(full) or name in rule["script_names"]:
                    continue
                m = rule["name_re"].match(name)
                if not m:
                    continue
                version = m.group(1)
                dst_dir = os.path.join(pkg_dir, version)
                dst = os.path.join(dst_dir, name)
                if os.path.exists(dst):
                    total_skip += 1
                    continue
                # dry-run 时这些文件还没落盘，交给后面的台账阶段当「将要存在」处理，
                # 否则 --dry-run 会显示「没有可登记的版本」，与真实执行结果不一致。
                virtual.setdefault(code, {}).setdefault(version, []).append((name, full))
                if dry_run:
                    log(PREFIX_NEW, "{} -> {}/{}/{}".format(
                        os.path.relpath(full, agent_dir), code, version, name))
                    total_new += 1
                    continue
                try:
                    os.makedirs(dst_dir, exist_ok=True)
                    try:
                        os.link(full, dst)      # 同盘硬链接，不占额外空间
                    except OSError:
                        shutil.copy2(full, dst)
                    total_new += 1
                except Exception as exc:  # noqa: BLE001
                    log(PREFIX_WARN, "补位失败 {}：{}".format(dst, exc))
                    result["errors"].append("补位失败：{}".format(dst))
    result["legacy_linked"] = total_new
    if total_new == 0:
        log(PREFIX_SKIP, "标准布局已完整（{} 个文件已就位）".format(total_skip))
    else:
        log(PREFIX_NEW if dry_run else PREFIX_OK,
            "补位 {} 个文件到 <code>/<version>/（{} 个已存在跳过）".format(total_new, total_skip))
    return virtual


# --------------------------------------------------------------------------- 3 对齐安装脚本

def detect_public_base():
    """推断本机对外基址（http://<ip>），优先级：环境变量 → LOCAL_IP → 出口 IP → 主机名。"""
    for env_name in ("OPSANT_PUBLIC_BASE", "OPSANY_PUBLIC_BASE", "LOCAL_IP"):
        val = (os.getenv(env_name) or "").strip()
        if not val:
            continue
        if val.startswith("http://") or val.startswith("https://"):
            return val.rstrip("/")
        return "http://{}".format(val.rstrip("/"))
    # 出口 IP：UDP connect 不真正发包，只用来取路由地址
    try:
        import socket
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        sock.settimeout(0.5)
        sock.connect(("223.5.5.5", 53))
        ip = sock.getsockname()[0]
        sock.close()
        if ip and not ip.startswith("127."):
            return "http://{}".format(ip)
    except Exception:
        pass
    try:
        import socket
        ip = socket.gethostbyname(socket.gethostname())
        if ip and not ip.startswith("127."):
            return "http://{}".format(ip)
    except Exception:
        pass
    return ""


def stage_root_helpers(agent_dir, script_source, dry_run, result, only_codes=None, public_base=""):
    """把包根目录的独立脚本同步到 uploads/agent/<code>/<name>（幂等）。

    与版本目录里的 ABI 脚本分开处理：这里不做上线门槛校验、不登记台账，
    只是让「一键安装脚本」跟着部署一起更新，避免线上还是老版本。
    """
    if not script_source:
        return
    hr("3.5/5 同步包根目录脚本（一键安装工具）")
    src_root = script_source
    changed = same = 0
    for code in sorted(ROOT_HELPER_SCRIPTS):
        if only_codes and code not in only_codes:
            continue
        sub, names = SCRIPT_SOURCE_MAP.get(code, (code, ()))
        src_dir = os.path.join(src_root, sub)
        dst_dir = os.path.join(agent_dir, code)
        if not os.path.isdir(src_dir) or not os.path.isdir(dst_dir):
            continue
        for name in ROOT_HELPER_SCRIPTS[code]:
            src = os.path.join(src_dir, name)
            if not os.path.isfile(src):
                log(PREFIX_WARN, "缺少源脚本 {}".format(src))
                continue
            dst = os.path.join(dst_dir, name)
            try:
                with open(src, "rb") as f:
                    payload = f.read().replace(b"\r\n", b"\n")
            except Exception as exc:  # noqa: BLE001
                log(PREFIX_WARN, "读取失败 {}：{}".format(src, exc))
                continue
            # 把脚本内置的包地址占位符替换成本机真实地址（一行命令免 --base）
            if BASE_URL_PLACEHOLDER in payload:
                base = (public_base or detect_public_base()).rstrip("/")
                if base:
                    payload = payload.replace(
                        BASE_URL_PLACEHOLDER,
                        "{}/uploads/agent/{}".format(base, code).encode("utf-8"))
                    log(PREFIX_INFO, "{}/{} 内置地址：{}/uploads/agent/{}".format(code, name, base, code))
                else:
                    log(PREFIX_WARN, "无法推断本机对外地址，{} 保留占位符（使用时需传 --base）".format(name))
            if os.path.isfile(dst):
                try:
                    with open(dst, "rb") as f:
                        if f.read() == payload:
                            same += 1
                            continue
                except Exception:
                    pass
            if dry_run:
                log(PREFIX_NEW, "{}/{} 将更新".format(code, name))
                changed += 1
                continue
            with open(dst, "wb") as f:
                f.write(payload)
            try:
                os.chmod(dst, 0o755)
            except Exception:
                pass
            log(PREFIX_OK, "{}/{} 已更新".format(code, name))
            changed += 1
            result["created_files"] = result.get("created_files", 0) + 1
    log(PREFIX_INFO, "包根目录脚本：更新 {} 个、未变 {} 个".format(changed, same))


def stage_sync_scripts(agent_dir, script_source, dry_run, result, virtual=None, only_codes=None,
                       create_missing=False):
    hr("3/5 对齐安装脚本（权威源 → 版本目录）")
    if not script_source:
        log(PREFIX_WARN, "未找到权威脚本目录（deploy/agent-plugins）。"
                         "本阶段跳过，可用 --script-source 指定；"
                         "不影响台账登记，但版本目录里的脚本不会被纠正")
        return
    log(PREFIX_INFO, "权威源：{}".format(script_source))
    changed = same = absent = 0
    for code in sorted(SCRIPT_SOURCE_MAP):
        if only_codes and code not in only_codes:
            continue
        sub, names = SCRIPT_SOURCE_MAP[code]
        src_dir = os.path.join(script_source, sub)
        if not os.path.isdir(src_dir):
            log(PREFIX_WARN, "{} 缺少源目录 {}".format(code, src_dir))
            continue
        versions = version_dirs_for(agent_dir, code, virtual)
        if not versions:
            continue
        for name in names:
            src = os.path.join(src_dir, name)
            if not os.path.isfile(src):
                continue
            src_hash = stable_hash(src)
            try:
                with open(src, "rb") as f:
                    src_data = f.read().replace(b"\r\n", b"\n")   # 统一 LF：Windows 检出的是 CRLF
            except Exception as exc:  # noqa: BLE001
                log(PREFIX_WARN, "读取权威脚本失败 {}：{}".format(src, exc))
                continue
            for ver in versions:
                dst = os.path.join(agent_dir, code, ver, name)
                if not os.path.isfile(dst):
                    if not create_missing:
                        absent += 1  # 不凭空新增：老版本包未必吃新 ABI
                        continue
                    # 显式要求补齐（--create-missing-scripts）：典型场景是「同一版本本来就该有
                    # 这个脚本、只是发布时漏了」（例如 otel-collector 0.165.0 Windows 少了 .ps1）。
                    # 仍然只补该版本目录里缺失的文件，不覆盖任何已有内容。
                    #
                    # 🔴 只补「平台对得上」的脚本：一个只有 Linux 包的版本目录，如果被塞进
                    #    .ps1，会凭空多出一条 os_type=Windows、没有安装包的假版本（实测过）。
                    # 同一版本目录可能同时放 Linux 与 Windows 包，
                    # 所以按「有没有对应平台的包」判断，而不是看目录里有没有别的平台：
                    #   .sh  需要至少一个 Linux 包；.ps1 需要至少一个 Windows 包。
                    ver_dir = os.path.dirname(dst)
                    siblings = [f for f in os.listdir(ver_dir)
                                if not is_script(f) and not IGNORE_FILE_RE.search(f)]
                    has_win_pkg = any(is_windows_file(f) for f in siblings)
                    has_linux_pkg = any(not is_windows_file(f) for f in siblings)
                    needs_ps1 = name.lower().endswith((".ps1", ".bat"))
                    if needs_ps1 and not has_win_pkg:
                        absent += 1
                        continue
                    if (not needs_ps1) and not has_linux_pkg:
                        absent += 1
                        continue
                    if dry_run:
                        log(PREFIX_NEW, "{}/{}/{} 缺失，将新增".format(code, ver, name))
                        changed += 1
                        continue
                    try:
                        with open(dst, "wb") as f:
                            f.write(src_data)
                        log(PREFIX_NEW, "{}/{}/{} 已补入（来自权威源）".format(code, ver, name))
                        changed += 1
                    except Exception as exc:  # noqa: BLE001
                        log(PREFIX_WARN, "补入 {}/{}/{} 失败：{}".format(code, ver, name, exc))
                    continue
                dst_crlf = has_crlf(dst)
                if stable_hash(dst) == src_hash and not dst_crlf:
                    same += 1
                    continue
                reason = "行尾是 CRLF（Linux 上会 bad interpreter）" if dst_crlf else "内容与权威源不一致"
                if dry_run:
                    log(PREFIX_NEW, "{}/{}/{} {}（将覆盖）".format(code, ver, name, reason))
                    changed += 1
                    continue
                try:
                    # 备份放到 uploads/.agent-plugin-backup/ 下，不塞回版本目录：
                    # 版本目录里多出来的 .bak 会被当成插件包登记进台账。
                    backup_dir = os.path.join(os.path.dirname(agent_dir),
                                              ".agent-plugin-backup", code, ver)
                    os.makedirs(backup_dir, exist_ok=True)
                    backup = os.path.join(backup_dir, "{}.bak.{}".format(
                        name, time.strftime("%Y%m%d%H%M%S")))
                    shutil.copy2(dst, backup)
                    with open(dst, "wb") as f:
                        f.write(src_data)
                    os.chmod(dst, 0o755 if name.endswith(".sh") else 0o644)
                    log(PREFIX_OK, "{}/{}/{} 已按权威源更新（{}，备份 uploads/.agent-plugin-backup/{}/{}/{}）".format(
                        code, ver, name, reason, code, ver, os.path.basename(backup)))
                    changed += 1
                except Exception as exc:  # noqa: BLE001
                    log(PREFIX_WARN, "同步失败 {}/{}/{}：{}".format(code, ver, name, exc))
                    result["errors"].append("脚本同步失败：{}/{}/{}".format(code, ver, name))
    result["scripts_changed"] = changed
    if changed == 0:
        log(PREFIX_SKIP, "全部已一致（一致 {} 个；版本目录里缺脚本 {} 个，按设计不新增）".format(same, absent))
    else:
        # 老链路专用：uploads/agent/zabbix-agent/zabbix-agent.sh（根目录、无版本目录）。
        # control 的「配置监控 → Zabbix」执行的就是这个文件，ABI 是
        #   install <zabbix_ip> <hostname> <proxy_url> [version]
        # 与版本目录里的 v4 脚本不是同一个，不能混用；这里单独同步，
        # 顺带把 2026-11-24 之前那份「按发行版下发 deb/rpm」的 agent1 脚本换掉。
        if not only_codes or "zabbix-agent" in only_codes:
            legacy_src = os.path.join(script_source, "zabbix-agent", "zabbix-agent.sh")
            legacy_dst = os.path.join(agent_dir, "zabbix-agent", "zabbix-agent.sh")
            if os.path.isfile(legacy_src):
                try:
                    with open(legacy_src, "rb") as f:
                        legacy_data = f.read().replace(b"\r\n", b"\n")
                    need = True
                    if os.path.isfile(legacy_dst):
                        with open(legacy_dst, "rb") as f:
                            need = f.read().replace(b"\r\n", b"\n") != legacy_data
                    if need:
                        if dry_run:
                            log(PREFIX_NEW, "zabbix-agent/zabbix-agent.sh（老链路入口）将更新")
                        else:
                            os.makedirs(os.path.dirname(legacy_dst), exist_ok=True)
                            if os.path.isfile(legacy_dst):
                                backup_dir = os.path.join(
                                    os.path.dirname(agent_dir),
                                    ".agent-plugin-backup", "zabbix-agent", "_legacy")
                                os.makedirs(backup_dir, exist_ok=True)
                                shutil.copy2(legacy_dst, os.path.join(
                                    backup_dir,
                                    "zabbix-agent.sh.bak.{}".format(time.strftime("%Y%m%d%H%M%S"))))
                            with open(legacy_dst, "wb") as f:
                                f.write(legacy_data)
                            os.chmod(legacy_dst, 0o755)
                            log(PREFIX_NEW, "zabbix-agent/zabbix-agent.sh（老链路入口）已更新")
                        changed += 1
                    else:
                        same += 1
                except Exception as exc:  # noqa: BLE001
                    log(PREFIX_WARN, "同步老链路脚本失败：{}".format(exc))

        log(PREFIX_NEW if dry_run else PREFIX_OK,
            "{} {} 个脚本（一致 {} 个；缺脚本 {} 个未新增）".format(
                "将更新" if dry_run else "已更新", changed, same, absent))


# --------------------------------------------------------------------------- 4 台账计划

def build_plan(agent_dir, packages, virtual=None):
    """扫描文件系统，生成「应该长什么样」的计划。

    packages: [(code, name)] —— 只处理 control 库里存在的包定义，避免造出孤儿台账。
    virtual:  {code: {version: [(name, src_path)]}} —— dry-run 时尚未落盘的补位文件。
    """
    plan = []
    for code, _name in packages:
        versions = version_dirs_for(agent_dir, code, virtual)
        if not versions:
            continue
        pkg_plan = {"code": code, "versions": []}
        for ver in versions:
            ver_dir = os.path.join(agent_dir, code, ver)
            file_map = {}
            if os.path.isdir(ver_dir):
                for name in sorted(os.listdir(ver_dir)):
                    if IGNORE_FILE_RE.search(name):
                        continue
                    full = os.path.join(ver_dir, name)
                    if os.path.isfile(full):
                        file_map[name] = full
            for name, src_path in (virtual or {}).get(code, {}).get(ver, []):
                if IGNORE_FILE_RE.search(name):
                    continue
                file_map.setdefault(name, src_path)
            files = []
            for name in sorted(file_map):
                full = file_map[name]
                try:
                    size = os.path.getsize(full)
                except OSError:
                    continue
                files.append({
                    "name": name,
                    "arch": "noarch" if is_script(name) else detect_arch(name),
                    "kind": "script" if is_script(name) else "package",
                    "size": size,
                    "windows": is_windows_file(name),
                })
            if not files:
                continue
            groups = []
            linux_files = [f for f in files if not f["windows"]]
            win_files = [f for f in files if f["windows"]]
            if linux_files:
                groups.append(_make_group(code, ver, "Linux", linux_files))
            if win_files:
                groups.append(_make_group(code, ver, "Windows", win_files))
            # 过滤掉 v4 不再支持的包形态：只影响「新登记」，已存在的台账记录不删不改
            kept = []
            unsupported = V4_UNSUPPORTED_PKG_TYPES.get(code, ())
            for grp in groups:
                if grp["os_type"] == "Linux" and grp["pkg_type"] in unsupported:
                    log(PREFIX_SKIP, "{} {} Linux 是 {}（经典 agent1 发行版包），"
                                     "v4 只支持 agent2 静态 tar.gz，跳过新增".format(
                                         code, ver, grp["pkg_type"]))
                    continue
                kept.append(grp)
            groups = kept
            if not groups:
                continue
            pkg_plan["versions"].append({"version": ver, "groups": groups})
        if pkg_plan["versions"]:
            plan.append(pkg_plan)
    return plan


def _make_group(code, version, os_type, files):
    """一个版本目录 → 一条 (version, os_type) 台账。

    rep：代表包（插件列表/安装默认用的那个），Linux 优先 x86_64 的 tar.gz，
    Windows 优先 msi。script：该形态的安装脚本，没有就留空（页面会提示缺脚本，
    与「不能装」的判定一致，不伪造）。
    """
    script_name = ""
    for f in files:
        if f["kind"] == "script" and f["name"].lower() == "{}{}".format(
                code, ".ps1" if os_type == "Windows" else ".sh").lower():
            script_name = f["name"]
            break
    if not script_name:
        want_ps1 = (os_type == "Windows")
        for f in files:
            if f["kind"] != "script":
                continue
            low = f["name"].lower()
            if low.endswith(".ps1") == want_ps1 and low.endswith((".sh", ".ps1")):
                script_name = f["name"]
                break

    packages = [f for f in files if f["kind"] == "package"]
    rep = None
    prefs = (".msi",) if os_type == "Windows" else (".tar.gz", ".tgz", ".rpm", ".deb", ".zip")
    for ext in prefs:
        cand = [f for f in packages if f["name"].lower().endswith(ext)]
        cand = [f for f in cand if f["arch"] in ("x86_64", "aarch64", "i386", "noarch")]
        if not cand:
            continue
        cand.sort(key=lambda x: (0 if x["arch"] == "x86_64" else 1, x["name"]))
        rep = cand[0]
        break
    if rep is None and packages:
        rep = packages[0]

    return {
        "os_type": os_type,
        "script": script_name,
        "rep": rep["name"] if rep else "",
        "rep_size": rep["size"] if rep else None,
        "pkg_type": detect_pkg_type(rep["name"]) if rep else "tar.gz",
        "files": [{"name": f["name"], "arch": f["arch"], "kind": f["kind"], "size": f["size"]}
                  for f in files],
    }


def stage_write_agent2_matrix(agent_dir, plan, dry_run, result):
    """生成 uploads/agent/zabbix-agent/agent2-VERSIONS.txt。

    老链路脚本（deploy/agent-plugins/zabbix-agent/zabbix-agent.sh）跑在目标机上，
    只能通过 proxy 的静态目录取文件，没法问 control 库；所以发布时把「有哪些版本、
    各支持哪些架构」落成一个清单，脚本按它选版本。没有清单就只能退化成硬编码默认版本。
    """
    code = "zabbix-agent"
    rows = []
    for pkg in plan:
        if pkg.get("code") != code:
            continue
        for ver in pkg.get("versions", []):
            archs = set()
            for group in ver.get("groups", []):
                if group.get("os_type") != "Linux" or group.get("pkg_type") != "tar.gz":
                    continue
                for f in group.get("files", []):
                    if f.get("kind") != "package" or not f["name"].endswith(".tar.gz"):
                        continue
                    arch = f.get("arch")
                    if arch in ("x86_64", "aarch64"):
                        archs.add("amd64" if arch == "x86_64" else "arm64")
            if archs:
                rows.append((ver["version"], sorted(archs)))

    if not rows:
        log(PREFIX_SKIP, "没有 agent2 静态包，跳过版本清单")
        result["matrix"] = 0
        return

    def ver_key(item):
        return [int(x) for x in item[0].split(".") if x.isdigit()]

    rows.sort(key=ver_key)
    lines = ["# 由 init_agent_packages.py 生成，供 zabbix-agent.sh（老链路）解析版本",
             "# version archs"]
    lines += ["{} {}".format(ver, ",".join(archs)) for ver, archs in rows]
    content = "\n".join(lines) + "\n"

    path = os.path.join(agent_dir, code, "agent2-VERSIONS.txt")
    old = ""
    if os.path.isfile(path):
        try:
            with open(path, "r", encoding="utf-8") as f:
                old = f.read()
        except OSError:
            old = ""
    # 架构覆盖提醒：只有 amd64 时，arm64 主机在页面上会装不了，而日志里只看到「可安装」，
    # 很容易漏掉（实际就发生过：台账只有 amd64，arm64 主机下发时才发现缺包）。
    for ver, archs in rows:
        if "amd64" in archs and "arm64" not in archs:
            log(PREFIX_WARN, "zabbix-agent {} 只有 amd64，缺 arm64 包；arm64 主机需要 "
                             "ARCHES=arm64 ZBX_VERSION={} build.sh 后上传".format(ver, ver))
        if "arm64" in archs and "amd64" not in archs:
            log(PREFIX_WARN, "zabbix-agent {} 只有 arm64，缺 amd64 包".format(ver))

    if old == content:
        log(PREFIX_SKIP, "agent2 版本清单无变化（{} 个版本）".format(len(rows)))
        result["matrix"] = 0
        return
    log(PREFIX_NEW, "{} agent2 版本清单：{}".format(
        "将写入" if dry_run else "已写入",
        ", ".join("{}({})".format(v, "/".join(a)) for v, a in rows)))
    if not dry_run:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8", newline="\n") as f:
            f.write(content)
    result["matrix"] = len(rows)


def describe_plan(plan):
    total_ver = sum(len(p["versions"]) for p in plan)
    total_file = sum(len(g["files"]) for p in plan for v in p["versions"] for g in v["groups"])
    log(PREFIX_INFO, "计划覆盖 {} 个插件包 / {} 个版本目录 / {} 个文件".format(
        len(plan), total_ver, total_file))
    for p in plan:
        for v in p["versions"]:
            for g in v["groups"]:
                log(PREFIX_INFO, "  {:<18} {:<10} {:<8} 包={:<44} 脚本={:<24} 文件 {}".format(
                    p["code"], v["version"], g["os_type"],
                    g["rep"] or "-", g["script"] or "（缺）", len(g["files"])))


# --------------------------------------------------------------------------- 4 台账落库

CONTAINER_CODE = r'''# -*- coding: utf-8 -*-
import base64
import json

from django.conf import settings

from control.models import AgentPackageModel, AgentPackageVersionModel, AgentPackageFileModel
from control.agent.package_views import online_blockers

PLAN = json.loads(base64.b64decode("__PLAN_B64__").decode("utf-8"))
APPLY = __APPLY__
# 新建版本时，过得了「上线门槛」就直接 online，否则留 offline 等人处理。
# 新装环境如果全留 offline，插件管理页面 14 个版本全灰、每个都要手点上线，实际不可用。
ONLINE_READY = __ONLINE_READY__
PACKAGE_BASE = "uploads/agent"
UPLOAD_ROOT = str(settings.UPLOAD_PATH)
MIN_PACKAGE_BYTES = 1024 * 1024

CONFIG_DIR = {
    "zabbix-agent": "/etc/zabbix",
    "filebeat": "/etc/filebeat",
    "metricbeat": "/etc/metricbeat",
    "logstash": "/etc/logstash",
    "docker": "/etc/docker",
    "node-exporter": "/etc/opsany/node-exporter",
    "otel-collector": "/etc/opsany/otel-collector",
    "opsmini": "/etc/opsmini",
    "mysqld-exporter": "/etc/mysqld-exporter",
    "redis-exporter": "/etc/redis-exporter",
    "mongodb-exporter": "/etc/mongodb-exporter",
    "consul-exporter": "/etc/consul-exporter",
    "nginx-exporter": "/etc/nginx-exporter",
}

res = {
    "created_versions": [],
    "patched_versions": [],
    "online_versions": [],
    "blocked_versions": [],
    "created_files": 0,
    "skipped_files": 0,
    "missing_package": [],
    "errors": [],
}


def rel(code, version, name):
    return "{}/{}/{}/{}".format(PACKAGE_BASE, code, version, name)


def pick(candidates, os_type):
    """在 (package, version) 下的若干记录里，找出形态匹配的那条。

    正常情况是 (package, version, os_type) 唯一；但历史数据里可能只有一条、
    os_type 却写着 Linux，靠 install_script_path 后缀（.sh/.ps1）判形态。
    """
    if not candidates:
        return None
    for c in candidates:
        if (c.os_type or "") == os_type:
            return c
    for c in candidates:
        sp = (c.install_script_path or "").lower()
        if os_type == "Windows" and sp.endswith(".ps1"):
            return c
        if os_type == "Linux" and sp.endswith(".sh"):
            return c
    return None


for pkg_plan in PLAN:
    code = pkg_plan["code"]
    pkg = AgentPackageModel.objects.filter(package_code=code).first()
    if not pkg:
        res["missing_package"].append(code)
        continue
    for ver_plan in pkg_plan["versions"]:
        version = ver_plan["version"]
        for grp in ver_plan["groups"]:
            os_type = grp["os_type"]
            obj = pick(list(AgentPackageVersionModel.objects.filter(package=pkg, version=version)), os_type)
            tag = "{}/{}/{}".format(code, version, os_type)
            if obj is None:
                if not APPLY:
                    res["created_versions"].append(tag)
                    res["created_files"] += len(grp["files"])
                    # dry-run 只能按「包 ≥1MB + 有安装脚本」预估，apply 时用真实门槛复核
                    if ONLINE_READY and grp["script"] and (grp["rep_size"] or 0) >= MIN_PACKAGE_BYTES:
                        res["online_versions"].append(tag)
                    elif ONLINE_READY:
                        reason = "缺少安装脚本" if not grp["script"] else "安装包小于 1MB"
                        res["blocked_versions"].append("{}（{}）".format(tag, reason))
                    continue
                try:
                    obj = AgentPackageVersionModel.create(
                        package=pkg, version=version, os_type=os_type, install_types="host",
                        pkg_type=grp["pkg_type"],
                        pkg_file_name=grp["rep"] or None,
                        pkg_file_path=rel(code, version, grp["rep"]) if grp["rep"] else None,
                        pkg_size=grp["rep_size"],
                        install_script_path=rel(code, version, grp["script"]) if grp["script"] else None,
                        default_config_dir=CONFIG_DIR.get(code) or None,
                        status="offline", create_user="system",
                        version_note="init_agent_packages 按 uploads 存量文件登记",
                    )
                    res["created_versions"].append(tag)
                    if ONLINE_READY:
                        # 门槛用的是真实磁盘路径与体积，比 plan 估算准
                        try:
                            blocker = online_blockers(obj, UPLOAD_ROOT)
                        except Exception as exc:
                            blocker = "门槛检查异常: {}".format(exc)
                        if blocker:
                            res["blocked_versions"].append("{}（{}）".format(tag, blocker))
                        else:
                            obj.update(status="online")
                            res["online_versions"].append(tag)
                except Exception as exc:
                    res["errors"].append("建版本失败 {}: {}".format(tag, exc))
                    continue
            else:
                patch = {}
                if grp["rep"] and not obj.pkg_file_path:
                    patch["pkg_file_path"] = rel(code, version, grp["rep"])
                    patch["pkg_file_name"] = grp["rep"]
                    patch["pkg_size"] = grp["rep_size"]
                if grp["rep"] and not obj.pkg_type:
                    patch["pkg_type"] = grp["pkg_type"]
                if grp["script"] and not obj.install_script_path:
                    patch["install_script_path"] = rel(code, version, grp["script"])
                if not obj.default_config_dir and CONFIG_DIR.get(code):
                    patch["default_config_dir"] = CONFIG_DIR[code]
                if patch:
                    if APPLY:
                        try:
                            obj.update(**patch)
                        except Exception as exc:
                            res["errors"].append("补字段失败 {}: {}".format(tag, exc))
                    res["patched_versions"].append("{} ({})".format(tag, ",".join(sorted(patch))))
            if obj is None:
                continue
            for f in grp["files"]:
                if AgentPackageFileModel.objects.filter(version=obj, file_name=f["name"]).exists():
                    res["skipped_files"] += 1
                    continue
                if not APPLY:
                    res["created_files"] += 1
                    continue
                try:
                    AgentPackageFileModel.create(
                        version=obj, file_kind=f["kind"], arch=f["arch"],
                        file_name=f["name"], file_path=rel(code, version, f["name"]),
                        file_size=f["size"], upload_user="system")
                    res["created_files"] += 1
                except Exception as exc:
                    res["errors"].append("建文件失败 {}: {}".format(f["name"], exc))

print("OPSANY_AGENT_PKG_RESULT=" + json.dumps(res, ensure_ascii=False))
'''


def django_exec(code_text, ctx):
    """执行一段用到 Django ORM 的代码，返回 (rc, out, err)。

    两种跑法，同一个实现：
      - in_container=False（默认）：宿主机写入临时文件 → docker cp → 容器里
        `manage.py shell < file` 执行。复用容器里的 Django 配置，不碰数据库密码。
      - in_container=True：脚本本身就在 control 容器里（宿主机没有 python3 时用
        `docker cp` + `docker exec python ... --in-container`），直接 exec。
    """
    if ctx.get("in_container"):
        buf = io.StringIO()
        old = sys.stdout
        sys.stdout = buf
        try:
            exec(compile(code_text, "<opsany-agent-pkg>", "exec"),
                 {"__name__": "__opsany_agent_pkg__"})
        except Exception as exc:  # noqa: BLE001
            sys.stdout = old
            return 1, buf.getvalue(), "{}: {}".format(type(exc).__name__, exc)
        finally:
            sys.stdout = old
        return 0, buf.getvalue(), ""
    tmp = "/tmp/opsany_agent_pkg_{}.py".format(int(time.time() * 1000))
    remote = "/tmp/opsany_agent_pkg_task.py"
    try:
        with open(tmp, "w", encoding="utf-8") as f:
            f.write(code_text)
        rc, out, err = run(["docker", "cp", tmp, "{}:{}".format(ctx["container"], remote)])
        if rc != 0:
            return 1, "", "docker cp 失败：{}".format(err.strip() or out.strip())
        return run([
            "docker", "exec", "-i", "-e", "BK_ENV=production", ctx["container"],
            "/bin/sh", "-c",
            "cd {} && python manage.py shell < {}".format(ctx["manage_dir"], remote)],
            stdin_text="")
    finally:
        try:
            os.remove(tmp)
        except OSError:
            pass


def stage_ledger(upload_dir, agent_dir, ctx, apply, result, virtual=None):
    hr("4/5 登记台账（control 库 agent_package_version / agent_package_file）")
    if not ctx.get("in_container"):
        rc, out, err = run(["docker", "exec", ctx["container"], "python", "-c", "print(1)"])
        if rc != 0:
            log(PREFIX_WARN, "容器 {} 不可用，跳过台账阶段：{}".format(
                ctx["container"], (err or out).strip()[:200]))
            result["errors"].append("台账阶段跳过：容器不可用")
            return
    packages = query_packages(ctx)
    if packages is None:
        log(PREFIX_WARN, "读取插件包定义失败，跳过台账阶段")
        result["errors"].append("台账阶段跳过：读不到 agent_package")
        return
    if not packages:
        log(PREFIX_WARN, "control 库里没有任何插件包定义（agent_package 空），跳过台账阶段")
        return
    log(PREFIX_INFO, "control 库现有 {} 个插件包定义：{}".format(
        len(packages), ", ".join(p[0] for p in packages)))
    only_codes = ctx.get("only_codes")
    if only_codes:
        packages = [p for p in packages if p[0] in only_codes]
        log(PREFIX_INFO, "仅处理指定插件：{}（其余跳过）".format(", ".join(sorted(only_codes))))
        if not packages:
            log(PREFIX_WARN, "指定的插件在 control 库中不存在：{}".format(", ".join(sorted(only_codes))))
            return
    # 社区版：先在包定义层面裁掉企业版插件（磁盘上残留目录也不登记）
    excluded = edition_excluded(ctx.get("edition"))
    if excluded:
        dropped = [p[0] for p in packages if p[0] in excluded]
        packages = [p for p in packages if p[0] not in excluded]
        if dropped:
            log(PREFIX_SKIP, "社区版跳过企业版插件：{}".format(", ".join(sorted(set(dropped)))))
        if not packages:
            log(PREFIX_SKIP, "社区版没有需要登记的企业版之外插件")
            return

    plan = build_plan(agent_dir, packages, virtual)
    if not plan:
        log(PREFIX_SKIP, "文件系统里没有可登记的版本目录")
        return
    describe_plan(plan)
    # 注意：本函数作用域里没有 dry_run（只有 apply），列表阶段用 not apply 判断演练
    stage_write_agent2_matrix(agent_dir, plan, (not apply), result)
    result["plan"] = plan
    payload = base64.b64encode(json.dumps(plan, ensure_ascii=True).encode("utf-8")).decode("ascii")
    body = CONTAINER_CODE.replace("__PLAN_B64__", payload).replace(
        "__APPLY__", "True" if apply else "False").replace(
        "__ONLINE_READY__", "False" if ctx.get("offline_only") else "True")
    rc, out, err = django_exec(body, ctx)
    if rc != 0:
        log(PREFIX_FAIL, "台账阶段执行失败：{}".format((err or out).strip()[-800:]))
        result["errors"].append("台账阶段执行失败")
        return
    data = None
    for line in out.splitlines():
        if line.startswith("OPSANY_AGENT_PKG_RESULT="):
            try:
                data = json.loads(line.split("=", 1)[1])
            except Exception:  # noqa: BLE001
                data = None
    if data is None:
        log(PREFIX_FAIL, "台账阶段没有返回结果，原始输出：{}".format((out or err).strip()[-800:]))
        result["errors"].append("台账阶段无返回值")
        return
    if data.get("missing_package"):
        log(PREFIX_WARN, "文件有包但库里没有包定义（未登记）：{}".format(", ".join(data["missing_package"])))
    if data.get("created_versions"):
        log(PREFIX_NEW if apply else PREFIX_INFO,
            "版本记录{} {} 条：{}".format(
                "新增" if apply else "待新增",
                len(data["created_versions"]), ", ".join(data["created_versions"])))
    if data.get("patched_versions"):
        log(PREFIX_OK if apply else PREFIX_INFO,
            "版本记录{}字段 {} 条：{}".format(
                "已补" if apply else "待补",
                len(data["patched_versions"]), "; ".join(data["patched_versions"])))
    if data.get("created_files"):
        log(PREFIX_NEW if apply else PREFIX_INFO,
            "文件记录{} {} 条".format("新增" if apply else "待新增", data["created_files"]))
    log(PREFIX_SKIP, "文件记录已存在跳过 {} 条".format(data.get("skipped_files", 0)))
    if data.get("online_versions"):
        log(PREFIX_OK if apply else PREFIX_INFO,
            "新建版本{} {} 条（已过上线门槛）：{}".format(
                "直接上线" if apply else "可上线", len(data["online_versions"]),
                ", ".join(data["online_versions"])))
    if data.get("blocked_versions"):
        log(PREFIX_WARN, "新建版本保持 offline（过不了上线门槛）{} 条：".format(
            len(data["blocked_versions"])))
        for item in data["blocked_versions"]:
            log(PREFIX_WARN, "  {}".format(item))
    for e in data.get("errors", []):
        log(PREFIX_WARN, e)
        result["errors"].append(e)
    result["ledger"] = data


def query_packages(ctx):
    """读 agent_package 定义（包定义由 migration seed，本脚本不新建）。"""
    code = (
        "from control.models import AgentPackageModel\n"
        "print('OPSANY_PKGS=' + ','.join(sorted("
        "p.package_code for p in AgentPackageModel.objects.all())))\n"
    )
    rc, out, err = django_exec(code, ctx)
    if rc != 0:
        log(PREFIX_WARN, "读取包定义失败：{}".format((err or out).strip()[-400:]))
        return None
    for line in out.splitlines():
        if line.startswith("OPSANY_PKGS="):
            codes = [c for c in line.split("=", 1)[1].split(",") if c]
            return [(c, c) for c in codes]
    return None


# --------------------------------------------------------------------------- 5 体检

VERIFY_CODE = r'''# -*- coding: utf-8 -*-
import json

from django.conf import settings
from control.models import AgentPackageVersionModel
from control.agent.package_views import online_blockers

upload_root = str(settings.UPLOAD_PATH)
rows = []
for v in AgentPackageVersionModel.objects.select_related("package").all().order_by(
        "package__package_code", "version", "os_type"):
    blocker = online_blockers(v, upload_root)
    rows.append({
        "code": v.package.package_code,
        "version": v.version,
        "os_type": v.os_type,
        "status": v.status,
        "blocker": blocker,
        "files": v.file_list.count(),
    })
print("OPSANY_AGENT_PKG_VERIFY=" + json.dumps(rows, ensure_ascii=False))
'''


def stage_verify(ctx, result):
    hr("5/5 体检（插件中心上线门槛）")
    rc, out, err = django_exec(VERIFY_CODE, ctx)
    rows = None
    for line in out.splitlines():
        if line.startswith("OPSANY_AGENT_PKG_VERIFY="):
            try:
                rows = json.loads(line.split("=", 1)[1])
            except Exception:  # noqa: BLE001
                rows = None
    if rows is None:
        log(PREFIX_WARN, "体检没有返回结果：{}".format((err or out).strip()[-400:]))
        return
    excluded = edition_excluded(ctx.get("edition"))
    if excluded:
        rows = [r for r in rows if r.get("code") not in excluded]
    ready = [r for r in rows if not r["blocker"]]
    blocked = [r for r in rows if r["blocker"]]
    online_blocked = [r for r in blocked if r["status"] == "online"]
    log(PREFIX_INFO, "共 {} 条版本记录：可安装 {} 条，不可安装 {} 条".format(
        len(rows), len(ready), len(blocked)))
    for r in blocked:
        log(PREFIX_WARN if r["status"] == "online" else PREFIX_INFO,
            "{:<18} {:<10} {:<8} [{}] {}".format(
                r["code"], r["version"], r["os_type"], r["status"], r["blocker"]))
    if online_blocked:
        log(PREFIX_WARN, "有 {} 条已上线版本文件不完整，页面会显示可安装但下发必然失败，"
                         "建议在「插件管理」重新上传或下线".format(len(online_blocked)))
    result["verify"] = {
        "total": len(rows),
        "ready": len(ready),
        "blocked": len(blocked),
        "online_blocked": len(online_blocked),
    }


# --------------------------------------------------------------------------- 清理：v4 不支持的包形态

PRUNE_BACKUP = ".agent-plugin-prune"


def _dir_size(path):
    total = 0
    for root, _dirs, files in os.walk(path):
        for name in files:
            try:
                total += os.path.getsize(os.path.join(root, name))
            except OSError:
                continue
    return total


def _human_size(size):
    if size >= 1048576:
        return "{:.1f} MB".format(size / 1048576.0)
    if size >= 1024:
        return "{:.0f} KB".format(size / 1024.0)
    return "{} B".format(size)


def collect_unsupported(agent_dir, include_legacy=False):
    """收集 v4 不再分发的包：返回 [(path, size, reason)]。

    只处理 V4_UNSUPPORTED_PKG_TYPES 里声明过的包；脚本、tar.gz/msi 一律保留。
    include_legacy=True 时，连历史布局目录（ubuntu/centos/… 那种 per-distro 包）
    一起纳入 —— 这些目录是「配置监控 → Zabbix」老链路的下载源。
    """
    targets = []
    for code, exts in V4_UNSUPPORTED_PKG_TYPES.items():
        code_dir = os.path.join(agent_dir, code)
        if not os.path.isdir(code_dir):
            continue
        # 历史布局目录（ubuntu/centos/…）是「配置监控 → Zabbix」老链路的下载源，
        # 默认不动：它们和被淘汰的版本目录在名字上无法区分（都不会匹配 VERSION_DIR_RE），
        # 只能靠 LEGACY_LAYOUT 的 subdirs 白名单识别。
        legacy_dirs = set(LEGACY_LAYOUT.get(code, {}).get("subdirs", [])) - {""}
        for name in sorted(os.listdir(code_dir)):
            full = os.path.join(code_dir, name)
            if not os.path.isdir(full) or IGNORE_FILE_RE.search(name):
                continue
            if name in legacy_dirs and not include_legacy:
                continue
            files = [f for f in os.listdir(full)
                     if os.path.isfile(os.path.join(full, f)) and not IGNORE_FILE_RE.search(f)]
            drop = [f for f in files if not is_script(f) and detect_pkg_type(f) in exts]
            keep = [f for f in files if f not in drop]
            if not drop:
                continue
            kinds = ",".join(sorted({detect_pkg_type(f) for f in drop}))
            if not keep:
                # 整个目录都是要被淘汰的包 → 整目录移走（版本目录 / 历史布局目录同理）
                reason = "整个目录只有 {}".format(kinds)
                if name in legacy_dirs:
                    reason = "历史布局目录，仅有 {}".format(kinds)
                targets.append((full, _dir_size(full), reason))
            else:
                for f in drop:
                    path = os.path.join(full, f)
                    targets.append((path, os.path.getsize(path),
                                    "v4 不支持的包形态 {}".format(detect_pkg_type(f))))
    return targets


def stage_prune_unsupported(agent_dir, upload_dir, apply, include_legacy, result):
    """把 v4 不支持的包移到 uploads/.agent-plugin-prune/<时间戳>/ 下（不直接 rm）。"""
    hr("清理 v4 不支持的包形态")
    targets = collect_unsupported(agent_dir, include_legacy)
    if not targets:
        log(PREFIX_SKIP, "没有需要清理的包")
        result["pruned"] = 0
        return
    total = sum(item[1] for item in targets)
    log(PREFIX_INFO, "计划清理 {} 个路径，共 {}（移动到 {}/{}）".format(
        len(targets), _human_size(total), upload_dir, PRUNE_BACKUP))
    for path, size, reason in targets:
        log(PREFIX_NEW if apply else PREFIX_INFO, "{:>9}  {}  {}".format(
            _human_size(size), os.path.relpath(path, agent_dir), reason))
    if not apply:
        log(PREFIX_WARN, "演练模式：未移动任何文件，确认无误后加 --yes 执行")
        result["pruned"] = 0
        return
    stamp = time.strftime("%Y%m%d-%H%M%S")
    backup_root = os.path.join(upload_dir, PRUNE_BACKUP, stamp)
    moved = 0
    for path, _size, _reason in targets:
        dest = os.path.join(backup_root, os.path.relpath(path, agent_dir))
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        try:
            shutil.move(path, dest)
            moved += 1
        except Exception as exc:  # noqa: BLE001
            log(PREFIX_WARN, "移动失败 {}：{}".format(path, exc))
    log(PREFIX_OK, "已移出 {} 个路径，释放 {}，备份：{}".format(
        moved, _human_size(total), backup_root))
    result["pruned"] = moved


# --------------------------------------------------------------------------- 审计（只读）

AUDIT_CODE = r'''# -*- coding: utf-8 -*-
import json

from django.conf import settings
from control.models import AgentPackageModel, AgentPackageFileModel, AgentPackageVersionModel
from control.agent.package_views import online_blockers

upload_root = str(settings.UPLOAD_PATH)
files = []
for f in AgentPackageFileModel.objects.select_related("version__package").all():
    v = f.version
    files.append({
        "code": v.package.package_code,
        "version": v.version,
        "os_type": v.os_type,
        "status": v.status,
        "kind": f.file_kind,
        "path": f.file_path,
        "size": f.file_size,
    })

packages = []
for p in AgentPackageModel.objects.all().order_by("package_code"):
    versions = list(AgentPackageVersionModel.objects.filter(package=p))
    blocked = []
    for v in versions:
        reason = online_blockers(v, upload_root)
        if reason:
            blocked.append({"version": v.version, "os_type": v.os_type,
                            "status": v.status, "reason": reason})
    packages.append({
        "code": p.package_code,
        "version_count": len(versions),
        "blocked": blocked,
    })

print("OPSANY_AGENT_AUDIT=" + json.dumps(
    {"files": files, "packages": packages}, ensure_ascii=False))
'''


def _audit_rows(ctx):
    rc, out, err = django_exec(AUDIT_CODE, ctx)
    for line in out.splitlines():
        if line.startswith("OPSANY_AGENT_AUDIT="):
            try:
                return json.loads(line.split("=", 1)[1])
            except Exception:  # noqa: BLE001
                return None
    log(PREFIX_WARN, "审计查询没有返回结果：{}".format((err or out).strip()[-400:]))
    return None


def scan_orphans(upload_dir, agent_dir, db_paths):
    """磁盘上存在、但不在台账里的文件。"""
    orphans = []
    if not os.path.isdir(agent_dir):
        return orphans
    root_abs = os.path.abspath(upload_dir)
    for dirpath, _dirnames, filenames in os.walk(agent_dir):
        for name in filenames:
            full = os.path.join(dirpath, name)
            rel = os.path.relpath(full, root_abs).replace(os.sep, "/")
            if os.path.normpath(rel) in db_paths:
                continue
            try:
                size = os.path.getsize(full)
            except OSError:
                size = 0
            orphans.append({"path": rel, "size": size})
    orphans.sort(key=lambda x: x["path"])
    return orphans


def stage_audit(ctx, upload_dir, agent_dir, result, prune=False, assume_yes=False, only_codes=None):
    """只读审计：台账缺文件 / 不可上线版本 / 空壳包 / 磁盘多余文件。"""
    hr("审计：台账 vs 磁盘")
    data = _audit_rows(ctx)
    if data is None:
        result["errors"].append("审计阶段读不到台账")
        return

    root_abs = os.path.abspath(upload_dir)
    db_paths = set()
    missing = []
    per_code = {}
    for f in data["files"]:
        # 台账里的 file_path 是相对安装根的 "uploads/agent/..."，这里统一成相对 uploads 的 "agent/..."
        rel = str(f["path"]).lstrip("/").replace("\\", "/")
        if rel.startswith("uploads/"):
            rel = rel[len("uploads/"):]
        db_paths.add(os.path.normpath(rel))
        exists = os.path.isfile(os.path.join(root_abs, rel))
        if not exists:
            missing.append(f)
        info = per_code.setdefault(f["code"], {"files": 0, "size": 0, "missing": 0})
        info["files"] += 1
        info["size"] += f["size"] or 0
        if not exists:
            info["missing"] += 1

    packages = data["packages"]
    if only_codes:
        packages = [p for p in packages if p["code"] in only_codes]
        per_code = {k: v for k, v in per_code.items() if k in only_codes}
        missing = [m for m in missing if m["code"] in only_codes]

    total_ver = sum(p["version_count"] for p in packages)
    total_file = sum(v["files"] for v in per_code.values())
    total_size = sum(v["size"] for v in per_code.values())

    log(PREFIX_INFO, "台账：{} 个插件包 / {} 个版本 / {} 个文件 / {}".format(
        len(packages), total_ver, total_file, human(total_size)))
    log(PREFIX_INFO if not missing else PREFIX_WARN,
        "台账缺文件：{} 个".format(len(missing)))
    for m in missing:
        log(PREFIX_WARN, "  {:<18} {:<10} {:<8} {} （{}）".format(
            m["code"], m["version"], m["os_type"], m["path"], m["kind"]))

    shells = [p["code"] for p in packages if p["version_count"] == 0]
    if shells:
        log(PREFIX_WARN, "空壳包（有包定义但没有任何版本，页面里点进去不可用）：{}".format(
            ", ".join(shells)))

    blocked = [(p["code"], b) for p in packages for b in p["blocked"]]
    log(PREFIX_INFO if not blocked else PREFIX_WARN,
        "不可上线的版本：{} 条".format(len(blocked)))
    for code, b in blocked:
        log(PREFIX_WARN, "  {:<18} {:<10} {:<8} [{}] {}".format(
            code, b["version"], b["os_type"], b["status"], b["reason"]))

    orphans = scan_orphans(upload_dir, agent_dir, db_paths)
    if only_codes:
        orphans = [o for o in orphans
                   if len(o["path"].split("/")) > 1 and o["path"].split("/")[1] in only_codes]
    orphan_size = sum(o["size"] for o in orphans)
    log(PREFIX_INFO if not orphans else PREFIX_WARN,
        "磁盘多余（不在台账里）：{} 个文件 / {}".format(len(orphans), human(orphan_size)))
    groups = {}
    for o in orphans:
        parts = o["path"].split("/")          # agent/<code>/[<version>/]...<file>
        key = parts[1] if len(parts) > 1 else o["path"]
        g = groups.setdefault(key, {"n": 0, "size": 0})
        g["n"] += 1
        g["size"] += o["size"]
    for key in sorted(groups):
        g = groups[key]
        log(PREFIX_INFO, "  {:<44} {:>3} 个 {:>9}".format(key, g["n"], human(g["size"])))

    # 历史布局的安装脚本：删了对应插件就永远上不了线（例如 docker/docker-install.sh）。
    # 只对「确实因缺脚本而不可上线」的包提示，避免把已经自带脚本的包也列进来。
    script_only = {n for rule in LEGACY_LAYOUT.values() for n in rule["script_names"]}
    missing_script_codes = {code for code, b in blocked if "缺少安装脚本" in (b["reason"] or "")}
    keep_hint = [o for o in orphans
                 if os.path.basename(o["path"]) in script_only
                 and len(o["path"].split("/")) > 1
                 and o["path"].split("/")[1] in missing_script_codes]
    if keep_hint:
        log(PREFIX_WARN, "注意：以下多余文件是历史布局的安装脚本，建议先登记到版本目录而不是删除：")
        for o in keep_hint:
            log(PREFIX_WARN, "  {}".format(o["path"]))

    result["audit"] = {
        "missing": len(missing),
        "shells": shells,
        "blocked": len(blocked),
        "orphans": len(orphans),
        "orphan_size": orphan_size,
    }

    if prune and orphans:
        if not assume_yes:
            log(PREFIX_INFO, "待删除清单（前 200 条）：")
            for o in orphans[:200]:
                log(PREFIX_INFO, "  {:<72} {:>9}".format(o["path"], human(o["size"])))
            if len(orphans) > 200:
                log(PREFIX_INFO, "  …… 其余 {} 条省略".format(len(orphans) - 200))
            log(PREFIX_WARN, "以上文件没有被删除；确认要删除请追加 --yes（删除不可恢复）")
            return
        deleted = freed = 0
        for o in orphans:
            full = os.path.join(root_abs, o["path"])
            try:
                os.remove(full)
                deleted += 1
                freed += o["size"]
            except OSError as exc:
                log(PREFIX_WARN, " 删除失败 {}：{}".format(o["path"], exc))
        # 清掉删空的目录（自底向上，只删空目录）
        for dirpath, dirnames, filenames in os.walk(agent_dir, topdown=False):
            if dirpath == agent_dir:
                continue
            try:
                if not os.listdir(dirpath):
                    os.rmdir(dirpath)
            except OSError:
                pass
        log(PREFIX_OK, "已删除 {} 个多余文件，释放 {}".format(deleted, human(freed)))
        result["audit"]["pruned"] = deleted


# --------------------------------------------------------------------------- main

def main():
    parser = argparse.ArgumentParser(
        description="插件中心 Agent 插件包初始化与自愈（幂等，新装/升级均可执行）")
    parser.add_argument("--upload-dir", default="", help="uploads 目录（或安装根目录），默认自动探测")
    parser.add_argument("--script-source", default="", help="权威安装脚本目录，默认 deploy/agent-plugins")
    parser.add_argument("--public-base", default="",
                        help="本机对外基址（如 http://1.2.3.4），用于替换 install.sh 内置的包地址")
    parser.add_argument("--container", default=DEFAULT_CONTAINER, help="control 容器名")
    parser.add_argument("--manage-dir", default=DEFAULT_MANAGE_DIR, help="容器内 control 工程目录")
    parser.add_argument("--dry-run", action="store_true", help="只打印计划，不落盘不写库")
    parser.add_argument("--skip-unpack", action="store_true", help="跳过解压离线包")
    parser.add_argument("--unpack-archive", action="store_true",
                        help="解压 uploads 下遗留的 opsany-agent*.tar.gz（默认不扫描：平台已改为按插件增量分发）")
    parser.add_argument("--skip-scripts", action="store_true", help="跳过安装脚本对齐")
    parser.add_argument("--create-missing-scripts", action="store_true",
                        help="把权威源里存在、但版本目录缺失的脚本补进去（默认只覆盖已有脚本，不新增）")
    parser.add_argument("--skip-ledger", action="store_true", help="跳过台账登记")
    parser.add_argument("--skip-verify", action="store_true", help="跳过体检")
    parser.add_argument("--files-only", action="store_true", help="等价于 --skip-ledger --skip-verify")
    parser.add_argument("--offline-only", action="store_true",
                        help="新建的版本记录一律留 offline（默认：过得了上线门槛就直接 online）")
    parser.add_argument("--in-container", action="store_true",
                        help="当前进程就在 control 容器里（宿主机没有 python3 时用），直接 exec 不走 docker")
    parser.add_argument("--only-code", default="",
                        help="只处理指定插件包（逗号分隔，如 filebeat,zabbix-agent），用于单个插件的增量发布")
    parser.add_argument("--audit", action="store_true",
                        help="只读审计：台账缺文件 / 不可上线版本 / 空壳包 / 磁盘多余文件（不做任何变更）")
    parser.add_argument("--edition", choices=("ce", "ee"), default="ee",
                        help="插件集：ce=社区版（跳过 docker/cadvisor/filebeat/metricbeat/otel-collector），"
                             "ee=企业版全量（默认，保持旧行为）")
    parser.add_argument("--prune-unsupported", action="store_true",
                        help="清理 v4 不再分发的包形态（当前是 zabbix-agent 的 agent1 rpm/deb）；"
                             "默认演练，加 --yes 才移动到 uploads/.agent-plugin-prune/")
    parser.add_argument("--prune-legacy-layout", action="store_true",
                        help="连同历史布局目录（ubuntu/centos/… 这类 per-distro 包）一起清理；"
                             "需确认「配置监控 → Zabbix」老链路已不再使用")
    parser.add_argument("--prune-orphans", action="store_true",
                        help="删除磁盘上不在台账里的文件（连同 --audit 一起用；必须再加 --yes 才真正删除）")
    parser.add_argument("--yes", action="store_true",
                        help="确认执行破坏性操作（目前仅 --prune-orphans 需要）")
    options = parser.parse_args()

    try:
        sys.stdout.reconfigure(encoding="utf-8")   # 某些宿主机 locale 是 POSIX，中文会报编码错
    except Exception:  # noqa: BLE001
        pass

    only_codes = {c.strip() for c in (options.only_code or "").split(",") if c.strip()}
    ctx = {
        "edition": options.edition,
        "in_container": options.in_container,
        "container": options.container,
        "manage_dir": options.manage_dir,
        "offline_only": options.offline_only,
        "only_codes": only_codes,
    }
    if ctx["in_container"]:
        # 容器里跑：自己把 Django 装起来，后面直接 exec ORM 代码
        sys.path.insert(0, ctx["manage_dir"])
        os.environ.setdefault("DJANGO_SETTINGS_MODULE", "settings")
        try:
            import django
            django.setup()
        except Exception as exc:  # noqa: BLE001
            sys.stderr.write("[FAIL] Django 初始化失败（--in-container 需在 control 容器内执行）：{}\n".format(exc))
            return 1

    dry_run = options.dry_run
    skip_ledger = options.skip_ledger or options.files_only
    skip_verify = options.skip_verify or options.files_only

    # 审计是只读动作：不补位、不对齐脚本、不写台账，只查台账 + 扫磁盘
    audit_mode = options.audit or options.prune_orphans
    if audit_mode:
        options.skip_unpack = True
        options.skip_scripts = True
        skip_ledger = True
        skip_verify = True
        if not (options.prune_orphans and options.yes):
            dry_run = True
    if (options.prune_unsupported or options.prune_legacy_layout) and not options.yes:
        dry_run = True

    result = {"unpacked": 0, "legacy_linked": 0, "scripts_changed": 0, "pruned": 0, "matrix": 0, "errors": []}
    started = time.time()

    hr("插件中心插件包初始化")
    log(PREFIX_INFO, "模式：{}".format("DRY-RUN（不落盘不写库）" if dry_run else "APPLY"))
    _ex = edition_excluded(options.edition)
    log(PREFIX_INFO, "插件集：{}（{}）".format(
        "社区版 ce" if options.edition == "ce" else "企业版 ee",
        "排除 " + ", ".join(_ex) if _ex else "全量"))
    upload_dir, agent_dir = resolve_upload_dir(options.upload_dir)
    if not upload_dir:
        log(PREFIX_FAIL, "找不到 uploads 目录，请用 --upload-dir 指定")
        return 1
    log(PREFIX_INFO, "上传目录：{}".format(upload_dir))
    log(PREFIX_INFO, "插件目录：{}".format(agent_dir))
    script_source = "" if options.skip_scripts else resolve_script_source(options.script_source)
    if not options.skip_scripts:
        log(PREFIX_INFO, "权威脚本源：{}".format(script_source or "未找到"))

    if not options.skip_unpack:
        if options.unpack_archive:
            stage_unpack(upload_dir, dry_run, result)
        else:
            # 平台已不再下发 opsany-agent 整包（改为按插件增量分发 uploads/agent/<code>/<version>/），
            # 所以默认既不扫描也不提示「没有 opsany-agent*.tar.gz」这类无关日志；
            # 只有显式 --unpack-archive 才处理本地遗留的旧压缩包。
            log(PREFIX_INFO, "1/5 解压阶段未启用（插件包按目录增量分发；兼容旧的整包请加 --unpack-archive）")
    if options.prune_unsupported or options.prune_legacy_layout:
        stage_prune_unsupported(agent_dir, upload_dir,
                                apply=(not dry_run) and options.yes,
                                include_legacy=options.prune_legacy_layout,
                                result=result)

    virtual = {}
    if os.path.isdir(agent_dir):
        virtual = stage_legacy_layout(agent_dir, dry_run, result, only_codes)
        if not options.skip_scripts:
            stage_sync_scripts(agent_dir, script_source, dry_run, result, virtual, only_codes,
                               create_missing=bool(getattr(options, "create_missing_scripts", False)))
            stage_root_helpers(agent_dir, script_source, dry_run, result, only_codes,
                               public_base=getattr(options, "public_base", "") or "")
    if not skip_ledger:
        stage_ledger(upload_dir, agent_dir, ctx, (not dry_run), result, virtual)
    if not skip_verify:
        stage_verify(ctx, result)
    if audit_mode:
        stage_audit(ctx, upload_dir, agent_dir, result,
                    prune=options.prune_orphans, assume_yes=options.yes, only_codes=only_codes)

    hr("汇总")
    log(PREFIX_INFO, "解压离线包 {} 个、历史布局补位 {} 个、脚本更新 {} 个".format(
        result["unpacked"], result["legacy_linked"], result["scripts_changed"]))
    ledger = result.get("ledger") or {}
    if ledger:
        log(PREFIX_INFO, "台账：新增版本 {} 条、补字段 {} 条、新增文件 {} 条、已存在跳过 {} 条".format(
            len(ledger.get("created_versions") or []),
            len(ledger.get("patched_versions") or []),
            ledger.get("created_files", 0),
            ledger.get("skipped_files", 0)))
    verify = result.get("verify") or {}
    if verify:
        log(PREFIX_INFO, "体检：{} 条版本记录，可安装 {} 条，不可安装 {} 条".format(
            verify["total"], verify["ready"], verify["blocked"]))
    log(PREFIX_INFO, "耗时 {:.1f}s{}".format(
        time.time() - started, "（DRY-RUN，未做任何变更）" if dry_run else ""))
    if result["errors"]:
        log(PREFIX_FAIL, "有 {} 个错误：".format(len(result["errors"])))
        for e in result["errors"]:
            log(PREFIX_FAIL, "  {}".format(e))
        return 1
    log(PREFIX_OK, "完成")
    return 0


if __name__ == "__main__":
    sys.exit(main())
