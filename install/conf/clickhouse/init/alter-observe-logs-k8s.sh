#!/bin/bash
# =============================================================================
# observe.logs 增量加 K8S 维度列（存量环境升级用）
#
# 背景：日志检索页新增「集群 → 命名空间 → Pod」级联筛选，走 logs 表上的
#       MATERIALIZED 派生列。CREATE TABLE IF NOT EXISTS 不会给已建好的表补列，
#       因此已有环境必须单独执行本脚本，否则日志页的级联下拉永远为空。
#
# 行为：
#   1) 加 5 个派生列（cluster_uid / k8s_namespace / k8s_pod / k8s_container / k8s_node）
#   2) 加 3 个跳数索引（集群 / 命名空间 / Pod）
#   3) 默认**不回填**历史数据：ALTER ADD COLUMN 只影响新写入的 part。
#      需要历史日志也能按命名空间筛，加 --materialize（会重写所有 part，大表上很慢）。
#
# 用法：
#   ./alter-observe-logs-k8s.sh                  # 只加列与索引（秒级，推荐）
#   ./alter-observe-logs-k8s.sh --materialize    # 顺带回填历史（按数据量可能几十分钟）
#
# 环境变量：
#   CH_CONTAINER  容器名，默认 opsany-observe-clickhouse
#   CH_CLIENT     容器内客户端命令，默认 clickhouse-client
# =============================================================================
set -euo pipefail

CH_CONTAINER="${CH_CONTAINER:-opsany-observe-clickhouse}"
CH_CLIENT="${CH_CLIENT:-clickhouse-client}"

MATERIALIZE=0
for arg in "$@"; do
    case "$arg" in
        --materialize) MATERIALIZE=1 ;;
        -h|--help) sed -n '2,24p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "未知参数: $arg"; exit 1 ;;
    esac
done

ch() { docker exec -i "$CH_CONTAINER" "$CH_CLIENT" "$@"; }

if ! docker inspect "$CH_CONTAINER" >/dev/null 2>&1; then
    echo "❌ 容器不存在: $CH_CONTAINER"
    exit 1
fi

echo "=============================================================="
echo " observe.logs 加 K8S 维度列"
echo "--------------------------------------------------------------"
echo " 容器: $CH_CONTAINER"
echo " 回填: $([ "$MATERIALIZE" -eq 1 ] && echo '是（会重写历史 part）' || echo '否（仅新数据）')"
echo "=============================================================="

COLUMNS=(
    "cluster_uid LowCardinality(String) MATERIALIZED ResourceAttributes['observe.cluster.uid']"
    "k8s_namespace LowCardinality(String) MATERIALIZED ResourceAttributes['k8s.namespace.name']"
    "k8s_pod LowCardinality(String) MATERIALIZED ResourceAttributes['k8s.pod.name']"
    "k8s_container LowCardinality(String) MATERIALIZED ResourceAttributes['k8s.container.name']"
    "k8s_node LowCardinality(String) MATERIALIZED ResourceAttributes['k8s.node.name']"
)

echo "→ 添加派生列"
for item in "${COLUMNS[@]}"; do
    name="${item%% *}"
    ch --query "ALTER TABLE observe.logs ADD COLUMN IF NOT EXISTS ${item}" \
        && echo "   ✓ ${name}"
done

echo "→ 添加跳数索引"
ch --query "ALTER TABLE observe.logs ADD INDEX IF NOT EXISTS idx_k8s_cluster cluster_uid TYPE bloom_filter(0.01) GRANULARITY 1" \
    && echo "   ✓ idx_k8s_cluster"
ch --query "ALTER TABLE observe.logs ADD INDEX IF NOT EXISTS idx_k8s_namespace k8s_namespace TYPE bloom_filter(0.01) GRANULARITY 1" \
    && echo "   ✓ idx_k8s_namespace"
ch --query "ALTER TABLE observe.logs ADD INDEX IF NOT EXISTS idx_k8s_pod k8s_pod TYPE bloom_filter(0.01) GRANULARITY 1" \
    && echo "   ✓ idx_k8s_pod"

if [ "$MATERIALIZE" -eq 1 ]; then
    echo "→ 回填历史数据（重写 part，请耐心等待）"
    for item in "${COLUMNS[@]}"; do
        name="${item%% *}"
        echo "   … ${name}"
        ch --query "ALTER TABLE observe.logs MATERIALIZE COLUMN ${name}"
    done
    echo "   ✓ 回填完成"
fi

echo "→ 校验"
ch --query "SELECT name, type FROM system.columns WHERE database='observe' AND table='logs' AND name IN ('cluster_uid','k8s_namespace','k8s_pod','k8s_container','k8s_node') ORDER BY name" \
    --format PrettyCompactMonoBlock

echo "✅ 完成。登录平台「日志中心 → 日志检索」即可按集群/命名空间/Pod 过滤。"
if [ "$MATERIALIZE" -ne 1 ]; then
    echo "   提示：历史日志的这 5 列为空，只有新写入的日志可筛；需要历史也可筛请加 --materialize 重跑。"
fi
