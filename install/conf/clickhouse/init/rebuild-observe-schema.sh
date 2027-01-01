#!/bin/bash
# =============================================================================
# observe 库「重建」脚本（开发期专用）
#
# 背景：2026-11 之前 01-observe-schema.sql 的时间列没有声明时区，ClickHouse 会把
#       collector 写入的 UTC 名义值当成服务器本地时间（Asia/Shanghai），整条链路
#       数据偏移 8 小时，「最近 1 小时」永远查不到刚上报的数据。
#       DDL 已改为 DateTime64(n,'UTC') + 分区按东八区自然日切分。
#
# 🔴 已有环境（表已建过）不会被 CREATE TABLE IF NOT EXISTS 修正 —— 必须重建。
#    当前仍在开发期，用户决策：**不做数据迁移，直接重建**。
#    上线前若数据需要保留，必须改成迁移方案（先建新表 + INSERT SELECT 转换时区）。
#
# 用法：
#   ./rebuild-observe-schema.sh                 # 交互确认后重建
#   ./rebuild-observe-schema.sh -y              # 跳过确认（CI / 脚本调用）
#   ./rebuild-observe-schema.sh -y --no-backup  # 连备份也跳过
#
# 环境变量：
#   CH_CONTAINER   容器名，默认 opsany-observe-clickhouse
#   CH_CLIENT      容器内客户端命令，默认 clickhouse-client
#   BACKUP_DIR     备份落地目录，默认 /tmp/observe-schema-backup-<时间戳>
# =============================================================================
set -euo pipefail

CH_CONTAINER="${CH_CONTAINER:-opsany-observe-clickhouse}"
CH_CLIENT="${CH_CLIENT:-clickhouse-client}"
BACKUP_DIR="${BACKUP_DIR:-/tmp/observe-schema-backup-$(date +%Y%m%d%H%M%S)}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SQL_FILE="${SCRIPT_DIR}/01-observe-schema.sql"

ASSUME_YES=0
DO_BACKUP=1
for arg in "$@"; do
    case "$arg" in
        -y|--yes) ASSUME_YES=1 ;;
        --no-backup) DO_BACKUP=0 ;;
        -h|--help) sed -n '2,30p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "未知参数: $arg"; exit 1 ;;
    esac
done

ch() { docker exec -i "$CH_CONTAINER" "$CH_CLIENT" "$@"; }

if ! docker inspect "$CH_CONTAINER" >/dev/null 2>&1; then
    echo "❌ 容器不存在: $CH_CONTAINER"
    exit 1
fi
if [ ! -f "$SQL_FILE" ]; then
    echo "❌ 找不到 DDL 文件: $SQL_FILE"
    exit 1
fi

TABLES="$(ch --query "SELECT name FROM system.tables WHERE database='observe' AND engine NOT IN ('MaterializedView','View') ORDER BY name" 2>/dev/null || true)"
MV_TABLES="$(ch --query "SELECT name FROM system.tables WHERE database='observe' AND engine IN ('MaterializedView','View') ORDER BY name" 2>/dev/null || true)"

echo "=============================================================="
echo " observe 库重建（时间列 UTC 语义）"
echo "--------------------------------------------------------------"
echo " 容器    : $CH_CONTAINER"
echo " DDL     : $SQL_FILE"
echo " 物化视图: ${MV_TABLES:-（无）}"
echo " 数据表  : $(echo "$TABLES" | tr '\n' ' ')"
echo "=============================================================="

if [ "$ASSUME_YES" -ne 1 ]; then
    echo "⚠️  此操作会删除 observe 库全部数据表并重建，数据不可恢复。"
    read -r -p "确认继续? 输入 yes 回车: " ans
    [ "$ans" = "yes" ] || { echo "已取消"; exit 1; }
fi

# ---------------------------------------------------------------- 备份
if [ "$DO_BACKUP" -eq 1 ]; then
    mkdir -p "$BACKUP_DIR"
    echo "→ 备份到 $BACKUP_DIR"
    for t in $TABLES; do
        if docker exec "$CH_CONTAINER" "$CH_CLIENT" --query "SELECT * FROM observe.$t FORMAT Native" \
            > "${BACKUP_DIR}/${t}.native" 2>/dev/null; then
            echo "   ✓ $t  $(du -h "${BACKUP_DIR}/${t}.native" | cut -f1)"
        else
            echo "   ⚠ $t  备份失败（表可能为空，继续）"
            rm -f "${BACKUP_DIR}/${t}.native"
        fi
    done
else
    echo "→ 已跳过备份（--no-backup）"
fi

# ---------------------------------------------------------------- 删除
echo "→ 删除物化视图与数据表"
for t in $MV_TABLES; do
    ch --query "DROP TABLE IF EXISTS observe.$t" && echo "   ✓ drop mv $t"
done
for t in $TABLES; do
    ch --query "DROP TABLE IF EXISTS observe.$t" && echo "   ✓ drop $t"
done

# ---------------------------------------------------------------- 重建
echo "→ 应用新 DDL"
docker exec -i "$CH_CONTAINER" "$CH_CLIENT" --multiquery < "$SQL_FILE"
echo "→ 校验时间列时区"
ch --query "SELECT table, name, type FROM system.columns WHERE database='observe' AND name IN ('Timestamp','minute','ts','started_at','ended_at') ORDER BY table, name" \
    --format PrettyCompactMonoBlock

echo "✅ observe 库重建完成"
