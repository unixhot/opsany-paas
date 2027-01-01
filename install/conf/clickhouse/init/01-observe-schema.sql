-- OpsAny 可观测平台 ClickHouse 初始化脚本
-- 由官方镜像 /docker-entrypoint-initdb.d 机制在首次启动（空数据目录）时执行
-- 库名 observe；分区统一按天；TTL 后续可在平台「数据保留」页调整
--
-- 🔴 已有环境升级：本脚本只对新库生效（CREATE ... IF NOT EXISTS）。
--    早期版本的时间列没有声明时区，已建过的库不会被修正，需要重建：
--        ./rebuild-observe-schema.sh -y
--    开发期按用户决策直接重建、不做数据迁移；上线前若需保留数据，
--    必须改为「建新表 + INSERT SELECT 转换时区」的迁移方案。

CREATE DATABASE IF NOT EXISTS observe;

-- =============================================================
-- 1. 链路原始 span（APM + RUM 服务端 span 共用）
--    列名/类型必须与 otelcol clickhouse exporter 的 INSERT 完全一致
--    （对齐 otelcol-contrib v0.165 默认 traces schema），可自定义
--    ORDER BY / PARTITION / TTL / 索引。
--    env 与 service_type 为 MATERIALIZED 派生列，INSERT 不含它们，
--    由 ResourceAttributes 自动计算，用于环境过滤与 RUM 区分。
--
--    时区约定（重要）：OTel collector 的 clickhouse exporter 把 span 时间
--    按 UTC 名义值写入，而 ClickHouse 服务器默认时区为 Asia/Shanghai。
--    若列声明为无时区 DateTime，写入值会被当作本地时间解释，整体偏移 8 小时，
--    导致「最近 1 小时」查询查不到刚上报的数据。因此所有时间列显式声明
--    'UTC'（存储语义与 exporter 一致），查询侧再 toTimeZone 转本地展示。
-- =============================================================
CREATE TABLE IF NOT EXISTS observe.spans (
    Timestamp DateTime64(9, 'UTC') CODEC(Delta, ZSTD(3)),
    TraceId String CODEC(ZSTD(3)),
    SpanId String CODEC(ZSTD(3)),
    ParentSpanId String CODEC(ZSTD(3)),
    TraceState String CODEC(ZSTD(3)),
    SpanName LowCardinality(String) CODEC(ZSTD(3)),
    SpanKind LowCardinality(String) CODEC(ZSTD(3)),
    ServiceName LowCardinality(String) CODEC(ZSTD(3)),
    ResourceAttributes Map(LowCardinality(String), String) CODEC(ZSTD(3)),
    ScopeName String CODEC(ZSTD(3)),
    ScopeVersion String CODEC(ZSTD(3)),
    SpanAttributes Map(LowCardinality(String), String) CODEC(ZSTD(3)),
    Duration UInt64 CODEC(ZSTD(3)),
    StatusCode LowCardinality(String) CODEC(ZSTD(3)),
    StatusMessage String CODEC(ZSTD(3)),
    Events Nested (
        Timestamp DateTime64(9, 'UTC'),
        Name LowCardinality(String),
        Attributes Map(LowCardinality(String), String)
    ) CODEC(ZSTD(3)),
    Links Nested (
        TraceId String,
        SpanId String,
        TraceState String,
        Attributes Map(LowCardinality(String), String)
    ) CODEC(ZSTD(3)),
    -- OpsAny 扩展派生列（不参与 exporter INSERT，自动计算）
    env LowCardinality(String) MATERIALIZED ResourceAttributes['deployment.environment.name'] COMMENT 'deployment.environment.name',
    service_type LowCardinality(String) MATERIALIZED if(mapContains(ResourceAttributes, 'rum.site.id'), 'browser', '') COMMENT '空=服务端应用; browser=RUM',
    INDEX idx_trace_id TraceId TYPE bloom_filter(0.001) GRANULARITY 1,
    INDEX idx_span_attr_key mapKeys(SpanAttributes) TYPE bloom_filter(0.01) GRANULARITY 1,
    INDEX idx_span_attr_value mapValues(SpanAttributes) TYPE bloom_filter(0.01) GRANULARITY 1,
    INDEX idx_res_attr_value mapValues(ResourceAttributes) TYPE bloom_filter(0.01) GRANULARITY 1,
    INDEX idx_duration Duration TYPE minmax GRANULARITY 1
) ENGINE = MergeTree
-- 分区按东八区自然日切分（时间列是 UTC 存储，需显式指定业务时区，
-- 否则 UTC 23:00 的 span 会落到次日分区，与运维「今天/昨天」认知错位）
PARTITION BY toDate(Timestamp, 'Asia/Shanghai')
ORDER BY (ServiceName, env, toStartOfMinute(Timestamp), TraceId)
TTL toDateTime(Timestamp) + INTERVAL 7 DAY
SETTINGS index_granularity=8192, ttl_only_drop_parts = 1;

-- =============================================================
-- 2. 分钟聚合表 + 物化视图（应用列表/大盘只查这里）
-- =============================================================
CREATE TABLE IF NOT EXISTS observe.service_metrics_1m (
    minute DateTime('UTC'),
    service_type LowCardinality(String),
    service_name LowCardinality(String),
    env LowCardinality(String),
    span_kind LowCardinality(String),
    cnt SimpleAggregateFunction(sum, UInt64),
    err_cnt SimpleAggregateFunction(sum, UInt64),
    dur_q AggregateFunction(quantiles(0.5, 0.95, 0.99), UInt64)
) ENGINE = AggregatingMergeTree
PARTITION BY toDate(minute, 'Asia/Shanghai')
ORDER BY (service_type, service_name, env, span_kind, minute)
TTL minute + INTERVAL 90 DAY;

CREATE MATERIALIZED VIEW IF NOT EXISTS observe.mv_service_metrics_1m TO observe.service_metrics_1m AS
SELECT
    toStartOfMinute(Timestamp) AS minute,
    service_type,
    ServiceName AS service_name,
    env,
    SpanKind AS span_kind,
    count() AS cnt,
    countIf(StatusCode = 'Error') AS err_cnt,
    quantilesState(0.5, 0.95, 0.99)(Duration) AS dur_q
FROM observe.spans
GROUP BY minute, service_type, service_name, env, span_kind;

-- =============================================================
-- 3. RUM 指标样本（PV / LCP / INP / CLS / FCP / TTFB）
-- =============================================================
CREATE TABLE IF NOT EXISTS observe.rum_events (
    ts DateTime64(3, 'UTC'),
    site_id LowCardinality(String),
    env LowCardinality(String),
    session_id String,
    page_url String,
    metric_name LowCardinality(String),
    value Float64,
    rating LowCardinality(String),
    attrs Map(String, String)
) ENGINE = MergeTree
PARTITION BY toDate(ts, 'Asia/Shanghai')
ORDER BY (site_id, metric_name, ts)
TTL toDateTime(ts) + INTERVAL 30 DAY;

-- =============================================================
-- 4. RUM JS 错误（指纹分组）
-- =============================================================
CREATE TABLE IF NOT EXISTS observe.rum_errors (
    ts DateTime64(3, 'UTC'),
    site_id LowCardinality(String),
    env LowCardinality(String),
    session_id String,
    page_url String,
    error_type LowCardinality(String),
    message String,
    stack String,
    filename String,
    lineno UInt32,
    colno UInt32,
    ua String,
    fingerprint String COMMENT 'hash(type + 规范化 message + 业务栈首帧)'
) ENGINE = MergeTree
PARTITION BY toDate(ts, 'Asia/Shanghai')
ORDER BY (site_id, fingerprint, ts)
TTL toDateTime(ts) + INTERVAL 30 DAY;

-- =============================================================
-- 5. RUM 会话聚合（增量覆盖）
-- =============================================================
CREATE TABLE IF NOT EXISTS observe.rum_sessions (
    site_id LowCardinality(String),
    session_id String,
    env LowCardinality(String),
    started_at DateTime64(3, 'UTC'),
    ended_at DateTime64(3, 'UTC'),
    pv UInt32,
    error_count UInt32,
    entry_page String,
    device LowCardinality(String),
    browser LowCardinality(String),
    country LowCardinality(String),
    version UInt64
) ENGINE = ReplacingMergeTree(version)
PARTITION BY toDate(started_at, 'Asia/Shanghai')
ORDER BY (site_id, session_id)
TTL toDate(started_at) + INTERVAL 30 DAY;

-- =============================================================
-- 6. 日志原始表（日志中心）
--    列名/类型必须与 otelcol clickhouse exporter 的 INSERT 完全一致
--    （对齐 otelcol-contrib v0.166 logs schema，含 EventName 特性列）；
--    k8s.* 与 deployment.environment.name 为 MATERIALIZED 派生列。
-- =============================================================
CREATE TABLE IF NOT EXISTS observe.logs (
    Timestamp DateTime64(9, 'UTC') CODEC(Delta(8), ZSTD(3)),
    TraceId String CODEC(ZSTD(3)),
    SpanId String CODEC(ZSTD(3)),
    TraceFlags UInt8 CODEC(ZSTD(3)),
    SeverityText LowCardinality(String) CODEC(ZSTD(3)),
    SeverityNumber UInt8 CODEC(ZSTD(3)),
    ServiceName LowCardinality(String) CODEC(ZSTD(3)),
    Body String CODEC(ZSTD(3)),
    ResourceSchemaUrl LowCardinality(String) CODEC(ZSTD(3)),
    ResourceAttributes Map(LowCardinality(String), String) CODEC(ZSTD(3)),
    ScopeSchemaUrl LowCardinality(String) CODEC(ZSTD(3)),
    ScopeName String CODEC(ZSTD(3)),
    ScopeVersion LowCardinality(String) CODEC(ZSTD(3)),
    ScopeAttributes Map(LowCardinality(String), String) CODEC(ZSTD(3)),
    LogAttributes Map(LowCardinality(String), String) CODEC(ZSTD(3)),
    EventName String CODEC(ZSTD(3)),
    env LowCardinality(String) MATERIALIZED ResourceAttributes['deployment.environment.name'],
    -- K8S 维度派生列：日志检索页的 集群 → 命名空间 → Pod 级联筛选走这些列，
    -- 比每次扫 ResourceAttributes Map 快一个量级（Map 查询要遍历整张 key 表）。
    -- 应用侧直接 OTLP 上报的日志没有这些属性，取到空串，不影响原有检索。
    cluster_uid LowCardinality(String) MATERIALIZED ResourceAttributes['observe.cluster.uid'],
    k8s_namespace LowCardinality(String) MATERIALIZED ResourceAttributes['k8s.namespace.name'],
    k8s_pod LowCardinality(String) MATERIALIZED ResourceAttributes['k8s.pod.name'],
    k8s_container LowCardinality(String) MATERIALIZED ResourceAttributes['k8s.container.name'],
    k8s_node LowCardinality(String) MATERIALIZED ResourceAttributes['k8s.node.name'],
    INDEX idx_trace_id TraceId TYPE bloom_filter(0.001) GRANULARITY 1,
    INDEX idx_res_attr_key mapKeys(ResourceAttributes) TYPE bloom_filter(0.01) GRANULARITY 1,
    INDEX idx_res_attr_value mapValues(ResourceAttributes) TYPE bloom_filter(0.01) GRANULARITY 1,
    INDEX idx_log_attr_key mapKeys(LogAttributes) TYPE bloom_filter(0.01) GRANULARITY 1,
    INDEX idx_log_attr_value mapValues(LogAttributes) TYPE bloom_filter(0.01) GRANULARITY 1,
    INDEX idx_lower_body lower(Body) TYPE tokenbf_v1(32768, 3, 0) GRANULARITY 8,
    INDEX idx_event_name EventName TYPE bloom_filter(0.01) GRANULARITY 1,
    INDEX idx_k8s_cluster cluster_uid TYPE bloom_filter(0.01) GRANULARITY 1,
    INDEX idx_k8s_namespace k8s_namespace TYPE bloom_filter(0.01) GRANULARITY 1,
    INDEX idx_k8s_pod k8s_pod TYPE bloom_filter(0.01) GRANULARITY 1
) ENGINE = MergeTree
PARTITION BY toDate(Timestamp, 'Asia/Shanghai')
ORDER BY (toStartOfFiveMinutes(Timestamp), ServiceName, Timestamp)
TTL toDateTime(Timestamp) + INTERVAL 30 DAY
SETTINGS index_granularity = 8192, ttl_only_drop_parts = 1;

-- =============================================================
-- 5. 通用指标（OTLP /v1/metrics，三期）
--
--    otelcol clickhouse exporter 的指标数据**按类型分表**写入，表名与列由
--    exporter 固定（create_schema: false 时必须与下面完全一致，否则 INSERT 报
--    "no such column"）。此处结构由 exporter 自动建表后导出，只做了两处调整：
--      1) TimeUnix / StartTimeUnix / Exemplars.TimeUnix 显式声明 'UTC'
--         （与 spans/logs 同一原因：exporter 写 UTC 名义值，无时区列会被
--          按服务器本地时区解释，整体偏 8 小时）
--      2) 分区按东八区自然日，TTL 7 天（与运维「今天/昨天」认知一致）
--
--    ⚠️ 已知限制：TimeUnix 是 DateTime（秒精度），exporter 不支持更高精度；
--       主机指标采集间隔 ≥ 15s，秒级足够。
--    ⚠️ histogram / exponential_histogram / summary 三张表没有 Value 列，
--       查询走各自的 Count/Sum/BucketCounts，不并入 observe.metrics 视图。
-- =============================================================

CREATE TABLE IF NOT EXISTS observe.otel_metrics_gauge (
    ResourceAttributes Map(LowCardinality(String), String) CODEC(ZSTD(3)),
    ResourceSchemaUrl String CODEC(ZSTD(3)),
    ScopeName String CODEC(ZSTD(3)),
    ScopeVersion String CODEC(ZSTD(3)),
    ScopeAttributes Map(LowCardinality(String), String) CODEC(ZSTD(3)),
    ScopeDroppedAttrCount UInt32 CODEC(ZSTD(3)),
    ScopeSchemaUrl String CODEC(ZSTD(3)),
    ServiceName LowCardinality(String) CODEC(ZSTD(3)),
    MetricName LowCardinality(String) CODEC(ZSTD(3)),
    MetricDescription String CODEC(ZSTD(3)),
    MetricUnit String CODEC(ZSTD(3)),
    Attributes Map(LowCardinality(String), String) CODEC(ZSTD(3)),
    StartTimeUnix DateTime('UTC') CODEC(Delta(4), ZSTD(3)),
    TimeUnix DateTime('UTC') CODEC(Delta(4), ZSTD(3)),
    Value Float64 CODEC(ZSTD(3)),
    Flags UInt32 CODEC(ZSTD(3)),
    `Exemplars.FilteredAttributes` Array(Map(LowCardinality(String), String)) CODEC(ZSTD(3)),
    `Exemplars.TimeUnix` Array(DateTime('UTC')) CODEC(ZSTD(3)),
    `Exemplars.Value` Array(Float64) CODEC(ZSTD(3)),
    `Exemplars.SpanId` Array(String) CODEC(ZSTD(3)),
    `Exemplars.TraceId` Array(String) CODEC(ZSTD(3)),
    host LowCardinality(String) MATERIALIZED ResourceAttributes['host.name'],
    env LowCardinality(String) MATERIALIZED ResourceAttributes['deployment.environment.name'],
    INDEX idx_res_attr_key mapKeys(ResourceAttributes) TYPE bloom_filter(0.01) GRANULARITY 1,
    INDEX idx_res_attr_value mapValues(ResourceAttributes) TYPE bloom_filter(0.01) GRANULARITY 1,
    INDEX idx_scope_attr_key mapKeys(ScopeAttributes) TYPE bloom_filter(0.01) GRANULARITY 1,
    INDEX idx_scope_attr_value mapValues(ScopeAttributes) TYPE bloom_filter(0.01) GRANULARITY 1,
    INDEX idx_attr_key mapKeys(Attributes) TYPE bloom_filter(0.01) GRANULARITY 1,
    INDEX idx_attr_value mapValues(Attributes) TYPE bloom_filter(0.01) GRANULARITY 1,
    INDEX idx_time_minmax TimeUnix TYPE minmax GRANULARITY 1
) ENGINE = MergeTree
PARTITION BY toDate(TimeUnix, 'Asia/Shanghai')
ORDER BY (ServiceName, MetricName, toStartOfHour(TimeUnix), cityHash64(Attributes), TimeUnix)
TTL TimeUnix + INTERVAL 7 DAY
SETTINGS index_granularity = 8192, ttl_only_drop_parts = 1;

CREATE TABLE IF NOT EXISTS observe.otel_metrics_sum (
    ResourceAttributes Map(LowCardinality(String), String) CODEC(ZSTD(3)),
    ResourceSchemaUrl String CODEC(ZSTD(3)),
    ScopeName String CODEC(ZSTD(3)),
    ScopeVersion String CODEC(ZSTD(3)),
    ScopeAttributes Map(LowCardinality(String), String) CODEC(ZSTD(3)),
    ScopeDroppedAttrCount UInt32 CODEC(ZSTD(3)),
    ScopeSchemaUrl String CODEC(ZSTD(3)),
    ServiceName LowCardinality(String) CODEC(ZSTD(3)),
    MetricName LowCardinality(String) CODEC(ZSTD(3)),
    MetricDescription String CODEC(ZSTD(3)),
    MetricUnit String CODEC(ZSTD(3)),
    Attributes Map(LowCardinality(String), String) CODEC(ZSTD(3)),
    StartTimeUnix DateTime('UTC') CODEC(Delta(4), ZSTD(3)),
    TimeUnix DateTime('UTC') CODEC(Delta(4), ZSTD(3)),
    Value Float64 CODEC(ZSTD(3)),
    Flags UInt32 CODEC(ZSTD(3)),
    `Exemplars.FilteredAttributes` Array(Map(LowCardinality(String), String)) CODEC(ZSTD(3)),
    `Exemplars.TimeUnix` Array(DateTime('UTC')) CODEC(ZSTD(3)),
    `Exemplars.Value` Array(Float64) CODEC(ZSTD(3)),
    `Exemplars.SpanId` Array(String) CODEC(ZSTD(3)),
    `Exemplars.TraceId` Array(String) CODEC(ZSTD(3)),
    AggregationTemporality Int32 CODEC(ZSTD(3)),
    IsMonotonic Bool CODEC(Delta(1), ZSTD(3)),
    host LowCardinality(String) MATERIALIZED ResourceAttributes['host.name'],
    env LowCardinality(String) MATERIALIZED ResourceAttributes['deployment.environment.name'],
    INDEX idx_res_attr_key mapKeys(ResourceAttributes) TYPE bloom_filter(0.01) GRANULARITY 1,
    INDEX idx_res_attr_value mapValues(ResourceAttributes) TYPE bloom_filter(0.01) GRANULARITY 1,
    INDEX idx_scope_attr_key mapKeys(ScopeAttributes) TYPE bloom_filter(0.01) GRANULARITY 1,
    INDEX idx_scope_attr_value mapValues(ScopeAttributes) TYPE bloom_filter(0.01) GRANULARITY 1,
    INDEX idx_attr_key mapKeys(Attributes) TYPE bloom_filter(0.01) GRANULARITY 1,
    INDEX idx_attr_value mapValues(Attributes) TYPE bloom_filter(0.01) GRANULARITY 1,
    INDEX idx_time_minmax TimeUnix TYPE minmax GRANULARITY 1
) ENGINE = MergeTree
PARTITION BY toDate(TimeUnix, 'Asia/Shanghai')
ORDER BY (ServiceName, MetricName, toStartOfHour(TimeUnix), cityHash64(Attributes), TimeUnix)
TTL TimeUnix + INTERVAL 7 DAY
SETTINGS index_granularity = 8192, ttl_only_drop_parts = 1;

CREATE TABLE IF NOT EXISTS observe.otel_metrics_histogram (
    ResourceAttributes Map(LowCardinality(String), String) CODEC(ZSTD(3)),
    ResourceSchemaUrl String CODEC(ZSTD(3)),
    ScopeName String CODEC(ZSTD(3)),
    ScopeVersion String CODEC(ZSTD(3)),
    ScopeAttributes Map(LowCardinality(String), String) CODEC(ZSTD(3)),
    ScopeDroppedAttrCount UInt32 CODEC(ZSTD(3)),
    ScopeSchemaUrl String CODEC(ZSTD(3)),
    ServiceName LowCardinality(String) CODEC(ZSTD(3)),
    MetricName LowCardinality(String) CODEC(ZSTD(3)),
    MetricDescription String CODEC(ZSTD(3)),
    MetricUnit String CODEC(ZSTD(3)),
    Attributes Map(LowCardinality(String), String) CODEC(ZSTD(3)),
    StartTimeUnix DateTime('UTC') CODEC(Delta(4), ZSTD(3)),
    TimeUnix DateTime('UTC') CODEC(Delta(4), ZSTD(3)),
    Count UInt64 CODEC(ZSTD(3)),
    Sum Float64 CODEC(ZSTD(3)),
    BucketCounts Array(UInt64) CODEC(ZSTD(3)),
    ExplicitBounds Array(Float64) CODEC(ZSTD(3)),
    Min Float64 CODEC(ZSTD(3)),
    Max Float64 CODEC(ZSTD(3)),
    Flags UInt32 CODEC(ZSTD(3)),
    `Exemplars.FilteredAttributes` Array(Map(LowCardinality(String), String)) CODEC(ZSTD(3)),
    `Exemplars.TimeUnix` Array(DateTime('UTC')) CODEC(ZSTD(3)),
    `Exemplars.Value` Array(Float64) CODEC(ZSTD(3)),
    `Exemplars.SpanId` Array(String) CODEC(ZSTD(3)),
    `Exemplars.TraceId` Array(String) CODEC(ZSTD(3)),
    AggregationTemporality Int32 CODEC(ZSTD(3)),
    host LowCardinality(String) MATERIALIZED ResourceAttributes['host.name'],
    env LowCardinality(String) MATERIALIZED ResourceAttributes['deployment.environment.name'],
    INDEX idx_time_minmax TimeUnix TYPE minmax GRANULARITY 1
) ENGINE = MergeTree
PARTITION BY toDate(TimeUnix, 'Asia/Shanghai')
ORDER BY (ServiceName, MetricName, toStartOfHour(TimeUnix), cityHash64(Attributes), TimeUnix)
TTL TimeUnix + INTERVAL 7 DAY
SETTINGS index_granularity = 8192, ttl_only_drop_parts = 1;

-- 统一查询视图：gauge + sum（主机指标与计数器都在其中）。
-- histogram / summary 不并入（无 Value 列，按需查原表）。
CREATE VIEW IF NOT EXISTS observe.metrics AS
SELECT
    ServiceName, host, env, MetricName, MetricDescription, MetricUnit,
    Attributes, ResourceAttributes, TimeUnix AS Timestamp, Value, 'gauge' AS MetricType
FROM observe.otel_metrics_gauge
UNION ALL
SELECT
    ServiceName, host, env, MetricName, MetricDescription, MetricUnit,
    Attributes, ResourceAttributes, TimeUnix AS Timestamp, Value, 'sum' AS MetricType
FROM observe.otel_metrics_sum;
