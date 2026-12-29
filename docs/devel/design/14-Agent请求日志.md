# Agent 请求日志设计方案

<!-- @topic: RequestLog -->
> **created**: 2026-11-19 ｜ **last-change**: 2026-12-24 ｜ **status**: baseline
> **文档ID**: DESIGN-REQUESTLOG ｜ **状态**: 现行基线（2026-11-19 维护者确认开工；2026-12-22 补充多源计时/速度与页面刷新设计已由 T43 实现，待人工验收；2026-12-23 页面交互修订已确认并先落文档，待建卡实施；2026-12-24 明确仅 macOS、不做 Windows 端）
> **最后更新**: 2026-12-24 ｜ **所属总体**: [00-系统总体设计.md](00-系统总体设计.md) ｜ **对应 Topic**: `RequestLog`
> 📌 **关联设计**: [01-数据采集与多模型计费引擎.md](01-数据采集与多模型计费引擎.md)（观测、去重键与增量缓存）｜ [06-Agent用量分析与Token统计工作台.md](06-Agent用量分析与Token统计工作台.md)（工作台承载）｜ [15-Antigravity接入.md](15-Antigravity接入.md)（本机来源与 Token 口径）

---

## 1. 简介

Bruce 现有用量链路只产出**聚合桶**（日 / 月 / 周 / 模型 / 小时 / 工程），回答「某天某模型用了多少 Token」，无法回答「具体哪一次请求、什么时间、用了哪个模型、花了多少、是否成功」。cc-switch 的「请求日志」把这个问题做成了请求粒度的用量台账：一行对应一次模型响应，保存 Token、费用、耗时与状态，不保存对话正文。

本方案为 Bruce 定义同类能力，但**不复刻 cc-switch 的本地代理**。Bruce 是只读监控工具，数据全部来自本机 Agent 已经落盘的会话记录；请求日志是聚合历史的**下钻视图**，不是替代品。

**当前状态**：2026-11-19 维护者确认前端骨架并下达「开工」，本文转为现行基线；实现由 T34–T38 承接，代码交付与验收证据以任务卡为准。

**2026-12-22 设计补充**：维护者确认将请求计时与速度展示扩展至请求日志四源（Claude Code、Codex、Antigravity、ZCode），并在现有请求日志页内完善刷新行为。约束为**不新增页面/设置项/Bridge 命令/Collector 模块等入口、仅 mac 版本实施、不采用最小改动式快速开发**；Windows 端对齐项登记至 `docs/devel/todo/future.md`。本轮只落设计文档、不拆卡、不改代码；设计内容见 §4.2.11，实施状态以 §4.3 为准。

**2026-12-23 页面交互修订**：维护者确认请求日志页去重与 Agent 筛选行内化：摘要条「请求数」作为唯一总数口径，删除页脚 / 页签重复计数；页脚移除每页条数选择器、固定 50 条/页并居中分页；Agent 筛选由多选复选弹层改为「全部 + 当前时间范围内使用过的受支持 Agent 图标」行内单选胶囊（点图标只看该 Agent，重复点击不取消；范围切换后选中 Agent 不存在则回落「全部」）；macOS 配置页品牌徽章统一 18px 并去掉系列色外圈与基底描边（作用于 macOS 所有配置页面；Windows 端按 2026-12-24 决定「不做win端」，见 design/04 §5.1 规则 11）。2026-12-24 由 T47 在 macOS 实施并完成验收（completed）；Windows 端不做；细则见 §4.2.12。

---

## 2. 索引

- 文档 ID：`DESIGN-REQUESTLOG`
- 所属总体：[00-系统总体设计.md](00-系统总体设计.md)
- 对应主题：`RequestLog`
- 关联设计：
  - [01-数据采集与多模型计费引擎.md](01-数据采集与多模型计费引擎.md)（`TokenUsage`）：观测值、去重键、三套增量缓存与价卡；
  - [06-Agent用量分析与Token统计工作台.md](06-Agent用量分析与Token统计工作台.md)（`AgentAnalytics`）：设置中心工作台的前端承载；
  - [15-Antigravity接入.md](15-Antigravity接入.md)（`AntigravityUsage`）：新增本机来源与 Token 口径。
- 执行记录：[变更总账 (RequestLog)](../change/index.json#RequestLog)、[任务总账](../task/index.json)
- 外部参考：cc-switch 4.0.35 / 4.0.60（MIT）`src-tauri/src/database/schema.rs`、`services/session_usage*.rs`、`services/usage_stats.rs`、`database/dao/usage_rollup.rs`、`src/hooks/useUsageAutoRefresh.ts`、`src/hooks/useUsageEventBridge.ts`；仅借鉴数据模型与处理策略，不复制代码（2026-12-22 补充对照见 §4.6）。

---

## 3. 规范

### 3.1 定位与边界

1. **请求粒度用量台账**：一行 = 一次已落盘的模型响应；字段是派生数值与标识，不是原始请求报文。
2. **只读本机会话**：不启动本地代理、不拦截 Agent 网络请求、不修改任何 Agent 配置或凭据。
3. **不保存内容**：不保存 prompt、response、工具调用内容、文件路径、session id 或凭据；工程字段只保留目录名。
4. **独立存储**：请求日志写入独立 SQLite，不混入 `usage-history-v1.sqlite`。历史台账是不可再生资产，请求日志是可再生资产，两者的保留策略、故障降级与语义不同。
5. **下钻而非替代**：聚合 KPI、趋势、模型构成仍以现有 artifact 为唯一事实源；请求日志只提供逐条明细。

### 3.2 目标

| 编号 | 目标 |
|---|---|
| G1 | 为支持的 Agent 产出逐请求明细：时间、模型、输入/输出/缓存 Token、费用、工程、状态 |
| G2 | 复用现有增量缓存与去重键，不新增第二次会话解析、不新增独立游标体系 |
| G3 | 请求日志可幂等重放：同一轮重复扫描不产生重复行，删除请求库后可从热缓存重建 |
| G4 | 明细保留 30 天，支持按时间、Agent、模型、状态筛选与分页查询 |
| G5 | 查询失败或请求库不可用时，不影响菜单栏刷新与聚合 artifact 发布 |
| G6 | 与聚合口径一致：同一窗口内请求行 Token 合计应等于该 Agent 的聚合 Token |
| G7 | 四源统一请求计时模型：区分原生计时与按会话日志时间戳估算并保留来源，供速度与详情一致展示 |
| G8 | macOS 请求日志页在现有功能内完善刷新：不新增入口即可在页面查看期间导入并展示新请求行 |

### 3.3 非目标

1. **不做代理记账**：不实现 cc-switch 的本地路由、转发、故障转移或 `proxy_request_logs` 的 `proxy` 数据源。
2. **不记录失败请求**：会话日志通常只保存成功响应；未落盘的 4xx/5xx、超时与流中断不在本能力范围内，UI 必须明示「不包含未落盘的失败请求」。
3. **不一次性覆盖全部 Agent**：首批四源（Claude Code、Codex、Antigravity，C248 补入 ZCode）；其余 SQLite 源与无稳定 ID 的源放二期。范围以 `collector-domain::REQUEST_LOG_AGENT_IDS` 为唯一门槛（C249），见 §4.2.2。
4. **不做请求内容检索**：没有全文搜索、没有 prompt 回放、没有对话预览。
5. **不替代额度查询**：请求日志不参与订阅额度、预警或出口校验。
6. **Windows 端本阶段不改代码**：collector 与查询协议保持跨平台兼容；本次计时、速度与页面刷新设计仅在 macOS 落地，Windows 前端代码不动。但共享 collector 新增计时后，Windows 现有速度公式会直接消费并展示这些来源的速度（缺少上限与来源文案），该连带影响已如实记录在 §4.2.11.6 并登记 `docs/devel/todo/future.md`（TD-014），待后续评审立项补齐。

### 3.4 功能需求

| 编号 | 需求 | 说明 |
|---|---|---|
| R1 | 逐请求采集 | 每个可计量的已落盘响应产出一行；Token 全零的行跳过 |
| R2 | 去重与幂等 | 同一请求重复扫描只保留一行；流式写入的同一 message 以最终值为准 |
| R3 | 费用 | 复用聚合链路的价卡与分档规则；未定价记 NULL，不伪造 0 |
| R4 | 保留 | 30 天明细；过期行直接删除，不做二次汇总（聚合历史已存在） |
| R5 | 查询 | 时间范围、Agent、模型、状态筛选；分页；按时间倒序 |
| R6 | 详情 | request id 可复制、原始模型、计价模型、Token 语义、工程、数据来源、保真度 |
| R7 | 降级 | 请求库打开/写入/查询失败只产生信息级诊断或内联错误，不改变 envelope |
| R8 | 重建 | 请求库可删除重建；JSONL / Codex / Antigravity 来源在缓存命中时仍可重放 |
| R9 | 计时与速度 | 四源产出统一请求计时（原生或估算，含来源）；mac 速度按统一门槛展示，无计时或未达门槛显示「—」；详情区分计时来源 |
| R10 | 页面刷新 | mac 请求日志页通过正交前台本机观测意图在现有功能内刷新：进入、可见聚焦/失焦期间与手动刷新可导入新请求行并刷新当前页；不新增入口，不改变后台 30 min 采集周期与告警/状态语义 |

### 3.5 非功能约束

1. **性能**：热刷新只写有变化的请求行，新增一条请求时写入耗时（`request_log_merge_ms`）不超过 30 ms，且不随 30 天总行数增长；每日全量校准一次（§4.2.4）。首版每轮重放全部行，约定超过 200 ms 时改为增量；C249 时 6.4 万行为 116 ms，2026-12-28 时 7.4 万行已达 267–380 ms，由 C315 改为增量。
2. **存储**：请求库独立，WAL，`busy_timeout` 3 秒；目录 `0700`、文件 `0600`；30 天自然日截止。
3. **内存**：每个来源在扫描期间最多保留 50,000 条请求行；超出时按时间倒序截断并附信息级说明，避免冷扫描峰值失控。C249 起所有来源（含 ZCode）共用 `RequestRowCollector`：缓冲达 10 万条时按时间压缩到最新 5 万条再继续收集（到达顺序不影响保留哪些行），精确计数截断量；首批来源有截断时以 `LOCAL_SOURCE_NOTICE`（stage = Agent）给出「未记录较早的 N 条」。
4. **隐私**：请求键是 hash；工程只存 basename；不存 session id；不读会话正文进入任何持久化文件。
5. **一致性**：请求行使用与 `UsageSample` 相同的归一化 Token 口径；不允许另写一套「input 减 cache / output 加 reasoning」。
6. **可观测**：截断与失败原因进入信息级诊断（`LOCAL_SOURCE_NOTICE` / `LOCAL_REQUEST_LOG_UNAVAILABLE`）；每轮例行的写入 / 清理 / 截断数量与合并耗时进入 collector 指标（`request_log_rows_written` / `_pruned` / `_truncated` / `request_log_merge_ms`，仅 `BRUCE_COLLECTOR_METRICS_PATH` 开启时输出），不逐轮刷诊断（C249）；均不进入菜单栏故障态。
7. **计时缓存与隐私**：请求计时随观测缓存持久化时同样只保存派生数值、来源与去重键哈希（Claude 尾部上下文额外仅存哈希锚点与未完结草稿），不保存原始 JSONL 行、对话内容、路径或 session id；缓存条目与窗口无关，解析口径变化按对应来源缓存版本重建（Claude 独立 parser version 不连带其他 JSONL 来源），不依赖增量重置。
8. **刷新成本**：页面可见期间通过正交前台观测意图复用现有本机采集与增量缓存：可见聚焦每 60 s、可见失焦每 120 s，隐藏/切离暂停；同一时刻只允许一轮本机采集在途，不推进 30 min 主排程；页面关闭后不增加后台扫描。

### 3.6 输入输出与失败条件

**存储路径**：

- macOS：`~/Library/Application Support/Bruce/request-log-v1.sqlite`
- Windows：`%LOCALAPPDATA%\Bruce\request-log-v1.sqlite`

**写入输入**：现有本机扫描轮产出的 `RequestObservation` 集合 + `PricingTable` + 当前时间。

**查询输入**：Bridge `module=request-log` 的只读请求，包含 `home`、时间范围、Agent 列表、模型、状态、分页。

**查询输出**：`total / page / pageSize / summary / models / entries[] / generatedAt`（空库时同形，另附 `notice`）。

**失败条件**：

| 条件 | 行为 |
|---|---|
| 请求库不存在 | 写入轮创建；查询返回空页并附 notice |
| 请求库 schema 版本未知或损坏 | 不删除、不截断；信息级诊断；查询返回错误，UI 保留上次结果 |
| 写入超时 / busy | 跳过本轮写入，保留已有数据，下一轮重试 |
| 单条请求字段异常 | 跳过该条并计数，不影响整轮 |
| 查询参数非法 | Bridge 返回协议错误，不执行 SQL |

---

## 4. 设计详情

### 4.1 架构与行为

```text
Agent 会话文件
   │
   ▼
collector-local 适配器（现有解析 / 去重 / 增量缓存 + 统一计时推导）
   │
   ├── UsageContribution ──────────────► usage-history-v1.sqlite ─► artifact ─► 现有 KPI/趋势
   │
   └── RequestObservation（复用 dedupe key + 归一化 Token + RequestTiming）
              │
              ▼
       request-log-v1.sqlite（独立库，30 天，WAL）
              ▲ 只读查询
              │
App 工作台「请求日志」──► Bruce-collector(module=request-log) ──► 单页 JSON
```

**行为顺序**：

1. 正常本机扫描轮启动，按现有 `local_source_jobs` 并行扫描；
2. 适配器在产生 `UsageSample` 的同一处判断是否有稳定请求键；有则同时产出 `RequestObservation`；
3. 扫描结果进入 `assemble`；`resolve_pricing_table` 完成后统一写请求库；
4. 请求库按 30 天截止清理过期行；
5. 前端按需调用查询模块；查询不扫描会话、不写库。

**2026-12-22 补充设计要点**：

- 请求计时是观测流的派生属性：各来源把自身日志归一化为统一 `RequestTiming`（含来源 `Native` / `Estimated`），与请求行共用同一套去重键、缓存与落库链路；不新增第二次扫描、独立游标或新 collector 模块。
- mac 请求日志页的刷新在 `RefreshScheduler` 内新增正交的「前台本机观测」意图（`observeLocalUsage`，不伪装成手动刷新、不更新主排程状态、不激活手动告警/状态闪烁、在途附着而非排队），由页面可见/聚焦状态按节奏触发；不新增页面、Bridge 命令或 Collector 模块。完整约束见 §4.2.11.5。

**关键设计**：请求行不是第二次解析的产物，而是现有观测流的**旁路输出**。这保证请求日志与聚合共用同一套消息去重、流式合并、Codex 增量计费与 Antigravity step 覆盖规则，避免两套口径漂移。

### 4.2 核心业务规则

<!-- @topic: RequestLog -->

#### 4.2.1 数据模型

目标 schema（`request-log-v1.sqlite`，`PRAGMA user_version = 3`；2026-12-22 补充设计新增 `timing_source`（T43），并由 design/17 T44 升至 v3 新增可空 `provider_id` 列，事务迁移与 v1/v2 只读兼容见 §4.3 与 [17-请求日志供应商与模型汇总.md](17-请求日志供应商与模型汇总.md) §4.2.1）：

```sql
CREATE TABLE request_log (
    agent_id            TEXT NOT NULL,
    request_key         TEXT NOT NULL,    -- 32 位十六进制，观测 dedupe key 的 128bit hash
    occurred_at         INTEGER NOT NULL, -- epoch millis
    model               TEXT,             -- 归一化模型；计价与聚合使用
    raw_model           TEXT,             -- 原始显示名，如 Gemini 3.6 Flash (High)
    provider_id         TEXT,             -- 来源日志记录的供应商路由/配置标识；NULL = 未记录或隐私过滤
    project             TEXT,             -- 仅工程名，不存完整路径
    input               INTEGER NOT NULL DEFAULT 0,
    output              INTEGER NOT NULL DEFAULT 0,
    cache_read          INTEGER NOT NULL DEFAULT 0,
    cache_creation      INTEGER NOT NULL DEFAULT 0,
    cache_creation_1h   INTEGER NOT NULL DEFAULT 0,
    cost_usd            REAL,             -- NULL = 未定价
    pricing_model       TEXT,             -- 实际命中的价卡键（内置行优先，仅覆盖时取覆盖键）；未计价为 NULL
    status_code         INTEGER NOT NULL DEFAULT 200,
    fidelity            TEXT NOT NULL DEFAULT 'exact', -- exact / estimated
    latency_ms          INTEGER,          -- NULL = 无计时
    first_token_ms      INTEGER,          -- NULL = 无计时
    timing_source       TEXT,             -- native / estimated；NULL = 无计时或历史行未知
    PRIMARY KEY (agent_id, request_key)
);

CREATE INDEX idx_request_log_time        ON request_log(occurred_at DESC);
CREATE INDEX idx_request_log_agent_time  ON request_log(agent_id, occurred_at DESC);
CREATE INDEX idx_request_log_model_time  ON request_log(model, occurred_at DESC);
CREATE INDEX idx_request_log_status_time ON request_log(status_code, occurred_at DESC);
```

字段口径：

- `input / output / cache_read / cache_creation` 与 `UsageSample` 相同，是**归一化后**的四象限，不是厂商原始字段；
- `cache_creation_1h` 只对 Anthropic 1 小时 TTL 缓存有意义，其余来源为 0；
- `cost_usd` 每轮重放按当前价卡计算：重放行各 Token 列均不少于库内值（同一响应或更完整）时，费用与 `pricing_model` 随当前价卡更新（涨价、降价、改为未计价都跟随），与聚合 artifact 每轮按价卡重算同口径；部分重放只能补齐空费用（C249，取代原「价格变更不回改历史行」）；
- `fidelity`：`exact` 表示来源给出精确 Token 计数；`estimated` 留给 Grok 等估算源；
- `latency_ms` / `first_token_ms`：一次请求的总耗时与首字耗时（毫秒）；`latency_ms` 含首字等待；无计时为 `NULL`；两者出现时必须满足 §4.2.11.1 不变量；
- `timing_source`：`native` 表示来源原生记录的计时；`estimated` 表示按会话日志时间戳重建的估算计时；`NULL` 表示无计时或 v1 历史行（下次重放按新来源补齐）；
- `provider_id`：来源会话日志记录的供应商路由/配置标识（Claude `api-request-route.provider`、Codex `session_meta.payload.model_provider`、ZCode `model_usage.provider_id`；Antigravity 恒为 `NULL`）；采集与入库双边界经 `collector_domain::normalize_provider_id` 拦截 URL/路径/空白/控制字符/超 128 字节，非法或缺失为 `NULL`；v1/v2 只读投影为 `NULL`，合并时新非空覆盖、空值不清除；
- `model` 与 `raw_model` 分离，既支持模型归并/计价，也保留原始显示名。

**schema 迁移**：

- 写入打开时在 `BEGIN IMMEDIATE` 事务内重新读取 `PRAGMA user_version` 再分派：v0 直接建 v3 表；v1 执行 `ALTER TABLE request_log ADD COLUMN timing_source TEXT` 与 `ADD COLUMN provider_id TEXT` 后置 `user_version = 3`；v2 仅补 `provider_id` 后置 3；v3 幂等无操作；不得在事务外读取版本后直接 `ALTER TABLE`（并发写进程会撞 `duplicate column name`）。`RequestLogStore::migrated()` 报告本次是否由 v1/v2 迁移而来。
- 只读查询兼容 v1/v2/v3：v1 的查询投影补 `NULL AS timing_source` 与 `NULL AS provider_id`，v2 补 `NULL AS provider_id`，不因版本旧而报错；未知版本或损坏仍按 §3.6 失败条件处理。
- 迁移发生（或库被替换回 v1/v2）时库内没有来源版本记录（见 §4.2.4「来源版本」），各来源须给出全部行，确保历史行补齐 `timing_source`/`provider_id` 与计时；迁移当轮没有给出行的来源不登记版本，由后续可读轮次补齐历史 `provider_id`（见 §4.2.11.3 与 design/17 §4.2.1）。

#### 4.2.2 请求键与来源覆盖

请求键复用现有观测去重键，不新增缓存字段：

| Agent | 请求键来源 | 首版 | 计时来源（目标） | 说明 |
|---|---|---|---|---|
| Claude Code | `DedupeKey` = hash(`claude-message`, `message.id`) 的 128bit | ✓ | `estimated` | 同一 message 多行流式写入，取最终值；按 `api-request` / 对话链起点与内容块时间戳重建请求耗时，首字取首块思考的 `thinkingDurationMs` |
| Codex | `r:<response_id>`；旧版无 response_id 时用 `t:<timestamp>:<usage>` 签名 | ✓ | `estimated` | 与现有 Codex 副本合并共用同一键；按请求边界、模型输出项与 `token_usage_record` 事件时间戳重建耗时与首字 |
| Antigravity | hash(`antigravity`, `session_id:step_index`) | ✓ | `native` | transcript 同 step 后写覆盖；计时来自原生 protobuf field 11/12（现有实现） |
| ZCode | hash(`zcode-request`, `model_usage.rowid`) | ✓ | `native` | 聚合缓存只存总量；请求行以库签名为版本，库未变时不读取，库变化时续读（见 §4.2.3「ZCode 续读」）；按列探测读取 `duration_ms` / `time_to_first_token_ms`，旧库缺列时回退 `NULL` |
| OpenCode | `message` 表 id / time + model | 二期 | — | 同上 |
| CodeBuddy | `DedupeKey` = hash(codebuddy 需跨文件键) | 二期 | — | JSONL 观测已具备 |
| DSH | 现有消息 id / 去重键 | 二期 | — | 需确认 dsh 观测是否带稳定键 |
| Kimi Code / Kimi Work / Pi | 当前 `dedupe_key = None` | 二期 | — | 需合成启发式键，或明确不支持 |
| Grok | 时间戳 + 估算用量 | 二期 | — | `fidelity = estimated`，UI 标注估算 |

首版只承诺四源（Claude Code / Codex / Antigravity / ZCode）。其余来源在 UI 显示「该 Agent 暂无逐请求明细」，不伪造空行。计时重建算法、统一校验与缓存合并规则见 §4.2.11。

**范围门槛（C249）**：`collector-domain::REQUEST_LOG_AGENT_IDS` 是请求行落库与 Bridge 查询 `agentIds` 的唯一门槛。CodeBuddy / DSH 与 Claude 共用 `DedupedAggregator`，扫描时也会产出请求行，但落库前按该常量过滤；查询传入范围外 Agent 视为协议错误。Mac `RequestLogAgentFilter.supportedAgentIDs` 与之由 `tests/fixtures/bridge/request-log-agents.json` 双端锁定，二期扩源时三处同改。三源请求键统一为 SHA-256(`{namespace}:{id}`) 前 128 位（`codex-request` / `zcode-request` / `antigravity-request`），键已落库，字节布局由金值测试锁定。

#### 4.2.3 采集与写入

1. **旁路产出**：`UsageContributionBuilder` 增加 `record_request(sample, request_meta)`；适配器在调用 `record` 的同一处调用。没有稳定键的适配器不调用。
2. **缓存命中也要重放**：JSONL 聚合器在 `absorb` / `finish` 时从缓存观测重新产出 `RequestObservation`；Codex 从 `CachedUsageObservation` 产出；Antigravity 从独立缓存产出。这样删除请求库后，热缓存仍能重建明细。
3. **来源结果携带**：`SourceScan` / `LocalAgentResult` 增加 `requests: Vec<RequestObservation>`；`assemble` 在价卡就绪后统一落库。
4. **截断**：每个来源保留最近 30 天、最多 50,000 条；按 `occurred_at` 倒序保留，超出计数进入信息级说明。
5. **单事务**：一轮扫描的全部来源在一个事务内写入；失败整轮回滚，不留下半轮数据。
6. **失败隔离**：请求库失败只产生 `LOCAL_REQUEST_LOG_UNAVAILABLE` 信息级诊断；artifact 仍发布。

**ZCode 续读（C316）**：库变化时只读上次位置之后的部分，不再查询整个 30 天窗口。读取范围为：rowid 大于上次末行的新增行、末尾 500 行重叠（完成后短时间内仍可能补写计时），以及上次仍为 `running` 的行（完成时原地更新，rowid 不变）。rowid 是写入顺序，因此开始时间乱序的行不会漏读。以下任一情况改为全量读取：

- 请求日志记录的版本与保存的位置不是同一版本（例如上一轮写入失败）；
- 库文件的设备号、inode 变化，或主库 change counter 回退（整库被替换）；
- 上次末行不存在或其 `started_at` 不同，或原有行数减少（行被删除、rowid 被重排）；
- 可选列有增减；库内没有 `status` 列，无法得知哪些行还会更新；
- 每日校准（§4.2.4）。

行数超过单来源 5 万条上限后仍续读：全量读取交出的是最新 5 万条，更早的行此前已写入请求日志且不会被删除，两种读法得到的库相同。重叠范围之外、非 `running` 行的事后改动由每日校准补上。

#### 4.2.4 幂等与更新规则

使用 `INSERT ... ON CONFLICT(agent_id, request_key) DO UPDATE`，只在以下条件更新：

1. 新 Token 总量大于旧值（流式响应继续增长）；
2. 费用或计价键变化：重放行覆盖库内 Token 时随当前价卡更新，否则仅在旧 `cost_usd IS NULL` 且新值可计价时补齐；
3. 旧 `status_code` 非终态且新值为 200（首版均为 200，预留给二期错误状态）；
4. 计时 / 计时来源按 §4.2.11.3 的来源感知规则更新（空补值、估算可修正、原生不被估算降级）；改写已有非空计时须满足 `COVERS`（新行 Token 覆盖旧行），`timing_source` 纳入 `WHERE` 守卫且所有可空比较使用 `IS NOT`。

其余情况保持旧行。**禁止**把已落库的 Token 改小；Antigravity step 覆盖若出现修正值，按 `max` 合并，不向下覆盖。

实现细则（C249 回写）：各 Token 列按列取 `max`；费用与计价键按规则 2 更新；模型 / 原始模型 / 工程 / 计价模型取新值（新值为空时保留旧值）；耗时与首字在 C249 时点只在首次出现时写入，2026-12-22 设计改为来源感知更新（§4.2.11.3）；保真度取新值。`DO UPDATE` 带与上述规则逐项对应的 `WHERE` 守卫，取值未变的重放行不再重写——重放 30 天窗口时若无守卫，本机约 6.4 万行每轮全表重写（实测 267–287 ms、每轮约 3.9 MB WAL），加守卫后 0 行写入、约 116 ms。`merge` 返回实际写入与清理行数，写入指标。

**来源版本（C317）**：请求日志库的 `request_log_sync` 表记录每个来源已写入到哪个版本，以及写入时的价卡指纹、映射版本（`REQUEST_LOG_MAPPING_VERSION`）与本地日期，与请求行在同一事务提交。扫描前先读该表决定向来源要什么：

- 四项全部相符：只要该版本之后的变化；来源也停在同一版本时不产出任何行，本轮不重放（`request_log_replay_skipped = 1`，仍执行保留期清理）。
- 任一项不符（价卡或映射变化、跨日、首次写入、库被替换或迁移）：来源给出 30 天内全部行并重新写入。跨日的这一次同时是每日校准，手工删掉的行由此补回。
- 来源本轮状态不确定（有文件读不到、读取期间文件变化）：不登记版本，下一轮给出全部行。
- 不参与请求日志的来源不产出请求行。

版本以来源的输入摘要为准（design/01 §7.1「来源快照与版本」；ZCode 为库签名）。它取代了库外的 `.replay.json` 标记（C260 / C273），后者在首次写入后删除：标记与库分属两个文件时，恢复旧库备份会让二者不一致。

**只写变化行（C315）**：来源给出全部行时，先与该来源上次写入的摘要（`request_log_digest` 表，每个请求键 16 字节：键与内容的 64 位散列）比较，只对变化和新增的行计价并写入，摘要在同一事务更新。同一键有多行时整组重写。内容散列含价卡指纹、映射版本与日期，因此这三项任一变化都会写入全部行，与来源版本的失效条件一致。摘要只用来省写：缺失、残缺或散列算法变化只会多写，结果不变。来源续读（§4.2.3）给出的已是变化部分，直接写入。

每日首轮的全量写入就是定期校准：当天库内行被手工删改不会立即修复，次日补回。

不需要 cc-switch 式的 `session_usage_dedup` 墓碑表：写入前按 30 天截止过滤，旧行即使被重放也不会重新插入；主键本身保证幂等。

#### 4.2.5 保留与清理

- 保留窗口：当前本地自然日向前 30 天（含今日），与查询上限一致；
- 每轮写入后执行 `DELETE FROM request_log WHERE occurred_at < cutoff`；走时间索引；本轮没有首批来源请求行时，请求库已存在也照常清理，不存在则不创建（C249）；
- 不做二次 rollup：30 天前的聚合数据已在 `usage-history-v1.sqlite`；
- 每周一次 `PRAGMA incremental_vacuum`（或等价维护），避免频繁 `VACUUM`；
- 请求库可删除：删除后下一轮从热缓存重建；缓存也已清空时，只能从仍存在的会话文件重建。

#### 4.2.6 费用

- 复用 `PricingTable::calculate_cost` 与 `pricing::rate_class_for`，不另写计价；
- 每条请求构造单样本 `TokenBucket`（含 `cache_creation_1h` 与 `rate_splits`），按同一分档规则计费；
- 价卡命中键写入 `pricing_model`（`PricingTable::resolve_with_key`，与 `resolve` 同一匹配）并经查询响应 `pricingModel` 回传；未命中或模型为 `unknown` 时 `cost_usd` 与 `pricing_model` 均为 NULL；
- UI 对 NULL 显示「未计价」，不显示 `$0.00`；
- 请求行费用合计允许与 artifact 费用存在舍入差，但同一窗口、同一价卡下应基本一致；验收时以「差额 < 0.01 USD 或因未计价而少计」为口径。

#### 4.2.7 查询协议

Bridge 增加 `module = "request-log"`，与 `agent-usage` 并列；`context` 只允许查询字段，不携带凭据。

请求：

```json
{
  "schemaVersion": 1,
  "runId": "uuid",
  "module": "request-log",
  "timeouts": { "externalRequestSeconds": 0, "moduleSeconds": 10 },
  "context": {
    "home": "/Users/example",
    "operation": "query",
    "start": 1760000000000,
    "end": 1762500000000,
    "agentIds": ["claude-code", "codex", "antigravity"],
    "model": "claude-opus-5-5",
    "status": 200,
    "page": 0,
    "pageSize": 50
  },
  "credentials": {}
}
```

响应：

```json
{
  "schemaVersion": 1,
  "module": "request-log",
  "generatedAt": "2026-11-19T12:00:00Z",
  "total": 1234,
  "page": 0,
  "pageSize": 50,
  "entries": [
    {
      "requestId": "a1b2c3d4e5f60718293a4b5c6d7e8f90",
      "agentId": "claude-code",
      "model": "claude-opus-5-5",
      "rawModel": "claude-opus-5-5",
      "occurredAt": 1760000000000,
      "input": 2,
      "output": 381,
      "cacheRead": 9947,
      "cacheCreation": 19932,
      "costUsd": 0.12,
      "pricingModel": "claude-opus-5-5",
      "statusCode": 200,
      "project": "Bruce",
      "fidelity": "exact",
      "latencyMs": 3200,
      "firstTokenMs": 900,
      "timingSource": "estimated"
    }
  ]
}
```

2026-12-22 design/17 增量字段（均可选、向后兼容旧消费方）：`entries[].providerId`、`summary.pricedRequestCount` / `summary.unpricedRequestCount`，以及同一快照单遍聚合返回的 `stats.providers[]` / `stats.models[]`；空库响应返回同形零值与空数组。字段口径、单遍流式扫描与三页签契约见 [17-请求日志供应商与模型汇总.md](17-请求日志供应商与模型汇总.md) §4.2.4–§4.2.7。

校验规则：

- `page` 0–1000，`pageSize` 1–200；
- `start` / `end` 必须是毫秒时间戳，范围不超过 31 天；
- `agentIds` 只接受 `REQUEST_LOG_AGENT_IDS` 内的 Agent；`model` 最长 128 字符；`status` 100–599；
- 查询只读打开；库路径由 `home` 解析，或使用与写入轮相同的 `paths.request_log_db` 覆盖（测试与宿主路径注入沿用全局 `paths` 机制），不接受其他路径字段；
- `total` 与 `summary`（Token 合计、已计价费用、平均每请求 Token）按完整筛选集计算，不限当前页；`models` 是**分面候选**：按除模型外的同一筛选（时间 / Agent / 状态）列出，选中某模型后菜单仍可直接切换其他模型（C249）；
- `latencyMs` / `firstTokenMs` 保持扁平字段兼容现有查询客户端；`timingSource` 取 `native` / `estimated` / `null`（无计时或 v1 历史行），为 2026-12-22 补充设计新增的可选字段；
- SQL 全部参数化。

#### 4.2.8 前端信息架构（2026-11-19 已定骨架）

2026-11-19 评审确定三条骨架：

1. **入口：侧栏一级分类**。设置侧栏在「模型用量」与「模型计费」之间新增「请求日志」，不占用模型用量页签。
2. **详情：居中 Sheet**。表格保持全宽，点击行打开居中详情 Sheet；不采用右侧 Inspector，避免 823pt 面板下表格被压到约 560pt。
3. **密度：摘要条 + 表格**。表格上方只放一条轻量摘要，不做与概览页重复的大 KPI 磁贴。

> **2026-11-19 维护者确认 / 2026-12-23 修订**：原定「表格 18px、筛选菜单 16px、详情 Sheet 18px」；2026-12-23 起筛选菜单弹层由行内 Agent 图标胶囊取代并统一 18px，配置页 Agent / 模型品牌徽章统一 18px 且去掉外圈与基底描边（§4.2.12、design/04 §5.1 规则 11）。

页面结构：

- **侧栏分类**：新增 `SettingsCategory.requestLog`，标题「请求日志」，图标 `list.bullet.rectangle`（或等价）。
- **页面**：标题「请求日志」→ 筛选条 → 摘要条 → 范围说明 → 表格卡片（页签 + 表格 + 页脚）。
- **筛选条（2026-12-23 修订）**：今日 / 近 7 天 / 近 30 天分段；Agent 行内单选胶囊（「全部」+ 当前时间范围内使用过的受支持 Agent 品牌图标；默认「全部」；点某图标只筛该 Agent，点「全部」不过滤 Agent；重复点击当前图标保持选中；切换范围后图标集合随该范围使用情况更新，若当前选中 Agent 不存在则回落「全部」；交互与数据口径见 §4.2.12）；模型下拉（单箭头）；刷新按钮。原「N 个 Agent ⌄」文字按钮 + 多选复选弹层及「今日有 Token 用量」默认勾选逻辑退役。
- **摘要条**：请求数、Token 合计、已计价费用、平均每请求 Token；标注「仅本机会话记录」。
- **表格列**：时间、Agent（品牌徽章，不使用色点）、模型（优先归一化模型，归一化失败回退原始标签如 `Orchestrator (Neon)`，模型用量与请求日志同口径；两者皆缺才显示「未标注模型」；Orchestrator 行维持不计价）、新鲜输入、输出、缓存读、费用、速度、工程；缓存写 / 耗时 / 状态默认隐藏（首版会话行均为 200，状态列无信息量）。速度按 cc-switch 会话日志估算口径：`output ÷ 总耗时`（含首字等待），仅 2xx、`output ≥ 200`、`总耗时 ≥ 1000ms` 且 `output × 1000 ≤ 10000 × 总耗时`（过滤异常突发计时）时展示，前缀 `≈`；无计时或未达门槛显示「—」。速度门槛与格式抽为独立策略类型并测试，不散落在视图中。
- **Agent 徽章**：配置页统一 18px 无框真彩档（无系列色外圈、无基底描边，仅保留图标本体，见 design/04 §5.1 规则 11）；请求日志的筛选胶囊、明细行、供应商/模型汇总行一致；Antigravity 使用官方 App 图标（指示性识别），缺素材时回退字标。
- **详情 Sheet**：request id（可复制）、原始模型、计价模型（实际命中的价卡键；未命中价卡时显示「未计价」，原始标签见「模型」）、四象限 Token、费用、工程、时间、数据来源、保真度、速度 / 总耗时 / 首字；计时来源按 `timingSource` 显示（`native` →「原生计时」，`estimated` →「按会话日志时间戳估算」，空 →「未记录」），不再以是否存在耗时猜测来源。
- **空态**：区分「还没有请求」「筛选无结果」「该 Agent 暂不支持逐请求明细」「请求库不可用」；Agent 单取下不再存在「还没有选中任何 Agent / 未选 Agent」状态。
- **刷新**：进入分类立即查询一次并触发一次前台本机观测（`RefreshScheduler.observeLocalUsage(.agentUsage)`）；页面可见且窗口聚焦每 60 s、可见但失焦降频每 120 s 触发；隐藏/最小化/切离分类暂停，重新聚焦且距上次完成 ≥10 s 立即补扫。本机观测周期结束（成功/失败/跳过）递增单调周期号；ViewModel 以唯一协调器作真防抖（取消前一重查任务）后 `refreshInPlace()`。手动刷新触发同一前台本机观测并在周期结束后查询（失败也查询已落库数据）；保留当前筛选与页码，总量收缩时回退一页；自动刷新不重置当前选择、页码与详情 Sheet（范围使用集合变化且当前 Agent 失效时按 §4.2.12 回落「全部」并重查）；仅第 1 页自动刷新，后台结果不切整表加载态，只对新行强调色高亮并淡出（约 1.8 s）。移除无脑 30 s 轮询数据库与独立滚动范围计时器，查询仅由进入、筛选/分页、观测周期结束、手动操作及跨日/范围边界变化驱动。请求日志页失败状态与 dashboard 刷新失败隔离。
- **深链**：概览页后续可从模型 / Agent 行跳到已筛选的请求日志分类（二期）。
- **文案边界**：C281 起可见范围行收敛为「本机会话日志 · 保留 30 天」，「基于本机会话日志，不包含未落盘的失败请求；明细保留 30 天。首版支持 …」完整口径保留在范围行帮助提示（tooltip）中，不得丢失。

**design/17 增量（2026-12-22，T46 落地；2026-12-23 修订）**：表格卡片顶部新增「请求日志 / 供应商 / 模型」三页签（2026-12-23 修订后：请求日志不带总数，供应商 / 模型显示分组数；默认请求日志；切换页签只改 `activeTab`、不发起新查询）；供应商与模型为 7 列可排序汇总表，排序（空值恒置底）/内置供应商标签/未计价/命中率/汇总速度/首字来源与双中位数 tooltip 统一由 `BruceAppCore.RequestLogStatsPolicy` 提供，`RequestLogFormat` 下沉 `BruceAppCore`，视图拆为 `RequestLogView` / `RequestLogStatsTableView` / `RequestLogDetailSheet`。摘要条与汇总表在全未定价时统一显示「未计价」；供应商/模型页签按加载中 → 错误 → 旧采集器缺 `stats` → 空结果 → 正常表降级（不再有「未选 Agent」分支）；`refreshInPlace()` 对汇总页签不受明细 `page == 0` 限制、保留明细页码且不触发明细行高亮。完整口径见 [17-请求日志供应商与模型汇总.md](17-请求日志供应商与模型汇总.md) §4.2.6 与本文件 §4.2.12。

首版范围：不做列设置与导出；Windows 前端与计时/刷新/汇总对齐项登记 `docs/devel/todo/future.md`（TD-014、TD-015），不在本阶段实施；状态列等二期错误状态出现后再显示。

**高保真 demo 先行**：已产出 `local/designs/request-log-demo/index.html`（`local/` 未跟踪，不进入仓库），支持 `?theme=dark`、`?state=empty|loading|error`、`?sheet=1`、`?agent=antigravity`、`?menu=agent` 直接预览各状态；Agent 列已按 `AgentBrandBadge` 口径接入 Claude / Codex / Antigravity / ZCode / OpenCode 图标。页面已由 T35–T38 实施；C248 按实机验收补齐速度列、筛选图标、自动刷新、ZCode 请求行与默认勾选。

#### 4.2.9 隐私与安全

1. 请求库不存 prompt、response、工具调用、文件路径、session id、凭据；
2. `request_key` 是 SHA-256 截断 128 位；`project` 只存 basename；
3. 目录 `0700`、文件 `0600`；WAL 与 SHM 文件同权限；
4. 查询模块不联网、不读 Keychain、不写 Agent 目录；
5. 导出/复制只允许单条 `request_id` 与派生数值，不提供整库导出（后续如需导出另评审）。

#### 4.2.10 失败降级

| 故障 | artifact | 请求日志 UI | 诊断 |
|---|---|---|---|
| 请求库创建/打开失败 | 正常发布 | 显示「请求日志不可用」 | `LOCAL_REQUEST_LOG_UNAVAILABLE`（信息级） |
| 写入 busy/超时 | 正常发布 | 保留上次结果 | 同上，附原因 |
| 查询模块超时 | 不受影响 | 内联错误 + 重试按钮 | 查询错误，不改 artifact |
| 某来源解析失败 | 该源既有降级逻辑不变 | 该 Agent 无新行 | 沿用 `LOCAL_SOURCE_SCHEMA_INCOMPATIBLE` / `LOCAL_SOURCE_NOTICE` |
| schema 版本未知 | 不删除库 | 错误提示 | 信息级；不自动重建 |

#### 4.2.11 多源计时、速度与 mac 刷新架构（2026-12-22 补充设计）

**状态**：设计已确认并由 T43 在 macOS 与共享采集层实现，待人工验收与收口；实施范围仅 macOS 请求日志，不新增外部入口，Windows 代码不在本轮修改；Windows 对齐见 §4.2.11.6 与 `docs/devel/todo/future.md`（TD-014）。

##### 4.2.11.1 一等领域模型与不变量

请求计时提升为 `collector-domain` 中的一等领域类型，不再把两个裸 `Option<i64>` 散落在各适配器与缓存里：

```rust
enum TimingSource {
    Native,      // 来源原生日志直接记录（Antigravity / ZCode）
    Estimated,   // 由会话日志时间戳重建（Claude Code / Codex）
}

struct RequestTiming {
    latency_ms: i64,             // 总耗时，含首字等待
    first_token_ms: Option<i64>, // 首字耗时；推不出时为 None
    source: TimingSource,
}
```

统一构造器负责校验，不在各解析器重复写规则：

- 共同不变量：`latency_ms > 0`；`first_token_ms` 仅在 `0 < first_token_ms <= latency_ms` 时保留，否则降级为 `None`，**不因首字异常丢弃合法总耗时**，也不伪造 0 或负值；
- `Estimated` 构造器额外施加合理区间：总耗时必须在 100 ms～1 h 内，否则不产出计时；首字按上述共同规则降级；
- `Native` 构造器：`latency_ms > 0` 即保留总耗时（覆盖 Antigravity 首字为 0/越界、ZCode 首字缺失或超界等情况），首字不合法只降级为 `None`；
- `RequestTiming` 提供确定、满足交换律与结合律的观测合并函数（见 §4.2.11.2），供缓存追加、同文件重复与跨文件去重共用，不依赖文件枚举顺序；
- `RequestRecord` 携带 `Option<RequestTiming>`；请求库/`RequestLogEntry` 以 `latency_ms` / `first_token_ms` / `timing_source` 列承载（兼容 v1 历史行 source 为空的场景）；Bridge 输出保留 `latencyMs` / `firstTokenMs` 扁平字段并新增 `timingSource`；请求库新增 `timing_source` 列（§4.2.1）；
- 合并、展示与缓存都只消费 `RequestTiming`，不各自解释两个数值字段；
- 所有计时推导使用毫秒级 ISO 解析（`CollectionWindow::epoch_millis_from_iso`），不复用秒级 `epoch_from_iso`，也不改既有观测时间戳与旧请求键（§4.2.11.2）。

##### 4.2.11.2 时间精度、统一推导与缓存

**时间精度契约（P0 必改）**：

- `collector-domain` 新增 `CollectionWindow::epoch_millis_from_iso(&str) -> Option<i64>`（RFC3339 解析后取 `timestamp_millis()`），**仅用于计时推导**；Claude 块 / `api-request` / 对话链与 Codex 顶层 / 边界 ISO 时间戳全部使用毫秒精度。
- 既有 `epoch_from_iso` 返回整秒，被现有观测时间戳沿用（调用方 `* 1000`）。本设计**不修改** `UsageSample` / `RequestRecord` 的 `timestamp_millis` 取值语义，也**不修改**旧版 Codex 无 `response_id` 请求键签名 `t:{timestamp_millis}:{input}:{cache_read}:{output}`（继续使用整秒截断后的毫秒值参与哈希，金值测试锁定），避免请求键漂移、新老两套重复行破坏 G6。
- `item_completed.started_at_ms` 本身是毫秒；它与毫秒解析的 ISO 边界相减不再有 ±999 ms 误差，`≤100 ms` 同批 flush 判断与 100 ms 估算下限才真正成立。

**共享行头提取器与推导模块**：

在 `collector-local/src/sources/timing/` 收敛共享策略与轻量行头提取器：

- 行头提取器只读取单行有界前缀（数 KB），以最小字段结构解析 `timestamp` / `type` / `payload.type` / `role` / `item.type` / `started_at_ms` / `uuid` / `parentUuid` / `attachment` 等分类字段；**不构建完整 `serde_json::Value` DOM**。
- 扫描器对超过 `MAX_JSONL_RECORD_BYTES`（1 MiB）被截断的记录，除保留 C195 的用量哨兵语义外，还向计时观察者提供已读取前缀与截断标记：Codex 超大工具输出行因此仍能被识别为 `ToolOutput` 边界并取得时间戳，不会丢失请求起点；Claude 旧日志的大 `tool_result` 同理。计时提取不改变 usage 预筛、`truncated_usage` 哨兵或畸形行计数。
- Codex / Claude 的计时状态机对短记录（如 `item_completed`、`token_usage_record`、`api-request`）可用小字段结构反序列化，大内容行一律走行头提取；两条来源共用这一层，避免 Codex 每轮全文件建 DOM 的性能悬崖。
- 缓存追加、同键重复与跨文件去重共用 `merge_timing(a, b)`：按固定全序选取（来源 `Native > Estimated` → 有首字优先 → `latency_ms` 较大 → `first_token_ms` 较大者为胜，完全相等即幂等），满足交换律与结合律，不依赖目录遍历、副本或追加顺序。

**来源推导**：

- **ZCode（原生）**：
  - 按 `PRAGMA table_info(model_usage)` 探测 `duration_ms` / `time_to_first_token_ms` / 可选 `status`；缺列回退 `NULL`，不把计时列加入聚合 `schema_fingerprint` 必需列。
  - 列值用 `rusqlite::types::ValueRef` 宽容读取：整数直接取，有限非负实数四舍五入取整，`NULL`/文本/非法值降级 `None`；不得因某列类型不符（如 REAL 字符串）让整条请求日志扫描失败。
  - 存在 `status` 列且值为 `running` 时即使有非空 `duration_ms` 也不产出计时；缺失 `status` 列时按有效 `duration_ms` 产出。完成/失败/取消行按值构造 `Native`。
  - 请求行以库签名为版本：库未变且请求日志已写到该版本时不读取（C317），库变化时续读（C316）；读取口径变化时递增 `ZCODE_REQUEST_PARSER`。聚合缓存不存逐请求明细，不受影响。
- **Antigravity（原生）**：
  - 现有 protobuf field 11/12 推导迁入统一 `RequestTiming` 构造；**原生计时必须纳入缓存**：缓存条目按会话/step 保存已完结 DONE step 的 `Option<RequestTiming>` 与 native 库签名（如 `SqliteSignature`，含 WAL 变化），签名未变且所需 step 已有缓存结果时不再打开 `conversations/<id>.db` / 不重查 `gen_metadata`。
  - native 库签名变化时只查询缺失/待确认的 step；native 库不可读时保留已缓存计时而非清空；缓存版本递增一次重建。这样页面 60 s 前台观测不会放大为每轮全量打开所有会话库。
- **Codex（估算，RequestTimer）**：
  - 输入归一化事件：`turn_context` / 用户消息等边界、工具结果、模型输出项（`response_item` 的 assistant message / reasoning / call）、`event_msg.item_completed`、`token_usage_record`、`token_count`、`task_started` / `turn_aborted`。
  - 起点取本次请求第一个输出项之前最近的边界；终点优先取 `token_usage_record`，旧版只有 `token_count` 时按「是否紧跟工具结果」区分响应结束或改用最后模型输出时刻；同批 flush（≤100 ms，真实毫秒）补写的旧输出项忽略；`task_started` / `turn_aborted` 重置。
  - **首字定义明确**：仅取 `event_msg.item_completed` 中 item 类型为 `Reasoning` / `AgentMessage` 的 `started_at_ms`，多次取最早；若本次响应开头是工具调用、没有这些输出项，则 `first_token_ms = None`（不估算、不丢总耗时）。
  - 不使用 `task_complete` 的 `duration_ms` / `time_to_first_token_ms`（整轮含工具执行，口径不匹配）。
  - Codex 文件缓存原本在文件变化时整文件重解析；计时附到对应观测后递增 `CODEX_FILE_CACHE_SCHEMA`。`merge_codex_copies` 保持「总量最大者胜」主规则，但同键等量副本间优先保留带有效计时者；跨副本计时合并使用确定顺序规则（见下），不依赖副本遍历序。
- **Claude Code（估算，message 级重建）**：
  - 结束时刻取同一 `message.id` 所有内容块的最晚毫秒 `timestamp`；
  - 起点优先用回复首块 `requestRef` 对应的 `api-request.timestamp`，旧版再用 `parentUuid` 沿对话链回溯（跳过 `attachment`）取请求发出时刻；两者都存在时取较大值；
  - **首字公式（修正）**：首块为 `thinking` 且 `thinkingDurationMs > 0` 时，`first_token_ms = (first_block_end_ms − thinkingDurationMs) − request_start_ms`，并校验 `0 < first_token_ms ≤ latency_ms`；否则只保留总耗时；
  - **旧日志首块判定**：有 `apiBlockIndex` 时仅 `== 0` 视为首块（首见索引 > 0 说明缺少前块，不估）；缺 `apiBlockIndex` 的旧格式仅当同一 `message.id` 只观察到一条带完整 `stop_reason` 的 assistant 行时视为首块完整回复；同 `message.id` 出现多条无块索引碎片时宁可不估，不取错起点/首字；
  - 仅对 `stop_reason` 非空且能看到首块的完整回复估算；缺首块、过期或超范围则不产出计时；
  - **缓存结构拆分（消除抽象泄漏）**：通用 `JsonlObservation` 只增加 `Option<RequestTiming>`；Claude 专属的「尾部恢复上下文」（未完结消息计时草稿 + 最近 `api-request` / 对话链节点锚点，锚点用哈希标识，仅存时间戳/父子关系/类型）放入缓存条目的 Claude 私有 sidecar（仅 Claude 读写、不进入通用观测与 `DedupedAggregator`）。**废除 256 KiB / 1 MiB 向后字节 seek**；追加读取直接从 sidecar 延续上下文，锚点/草稿有固定容量上限，溢出时丢弃未完结草稿并放弃该条估算（不猜错起点）；99.9% 已完结历史消息只落最终 `Option<RequestTiming>`。
  - 独立 `CLAUDE_PARSER_VERSION` 仅使 Claude 缓存重建；通用 JSONL 缓存 schema 仅在载荷不兼容变化时升级，不连带重建 Kimi / CodeBuddy / Grok / Pi。
  - 跨文件去重与追加合并中，计时使用与顺序无关的 `merge_timing`（交换律/结合律/幂等）；后到的空计时不得覆盖已有计时，目录枚举顺序变化结果一致。

**缓存与隐私口径**：计时以 `Option<RequestTiming>` 随对应来源观测载荷/适配器状态持久化，缺省不落盘；缓存仍只存派生计时、时间戳与哈希标识，不存原始 JSONL 行、对话内容、路径或 session id。版本递增：JSONL 通用 schema 仅在不可兼容时、Claude 独立 parser version、Codex `CODEX_FILE_CACHE_SCHEMA`、ZCode `ZCODE_REQUEST_CACHE_SCHEMA_VERSION`、Antigravity 缓存 `ANTIGRAVITY_CACHE_VERSION`。

##### 4.2.11.3 请求库合并语义

请求库 `merge` 采用来源感知的计时更新策略，并沿用费用规则的 `COVERS` 守卫（新行各 Token 列均不少于库内值）；同步修改 `ON CONFLICT ... DO UPDATE` 与 `WHERE` 守卫：

| 已存计时 | 新计时 | 结果 |
|---|---|---|
| `NULL` | 任意有效计时 | 写入新计时与 `timing_source` |
| 任意非空 | `NULL` / 无效 | 保持旧计时，不擦除 |
| `Estimated` | `Native` | 需 `COVERS`；整组替换为 `Native` 计时（不拼接旧估算首字） |
| `Estimated` | `Estimated` | 需 `COVERS`；有效新计时更新（完整回复修正早期估算）；同来源新值缺首字时保留旧首字 |
| `Native` | `Estimated` | 保持已存 `Native`，不降级 |
| `Native` | `Native` | 需 `COVERS`；有效新计时更新；同来源新值缺首字时保留旧首字 |
| v1 历史行（有计时但 `timing_source = NULL`） | 任意有效新计时 | 需 `COVERS`；补齐 `timing_source` 并按上表规则更新数值 |

- **部分重放保护**：任何对已有非空计时的改写（含同源修正与来源升级）都必须满足 `COVERS`；Token 更少或不完整的局部重放不得覆盖完整计时，避免有效耗时被改错、有效 `first_token_ms` 被擦成 `NULL` 后下一轮再改回形成写放大乒乓；`timing_source` 为 `NULL` 时补来源也受同样约束（迁移后首次完整重放满足等值 `COVERS`）。
- `first_token_ms` 在跨来源升级时随 `RequestTiming` 整组替换，不跨来源拼接；同来源更新时 `first_token_ms` 使用 `COALESCE(excluded.first_token_ms, request_log.first_token_ms)`，新值缺首字不清空旧值，新值非空且不同则更新。
- **NULL 安全**：`SET` 与 `WHERE` 守卫中的所有可空字段（`latency_ms` / `first_token_ms` / `timing_source`）比较一律使用 `IS NOT` / `IS NULL`，不依赖 SQLite `<>` 的 NULL 语义。
- v1 历史行的 `timing_source` 为 `NULL`，首次重放补齐（见下）。
- 判断请求行有没有变化时，计时与 `timing_source` 都计入（C315 起摘要覆盖 `RequestRecord` 的全部字段）；字段映射变化时递增 `REQUEST_LOG_MAPPING_VERSION` 触发一次全量重放。
- **迁移强制重放**：来源版本记录在请求日志库内（§4.2.4），v1/v2 库没有该记录，因此恢复旧库备份后各来源必然给出全部行，不会让 `timing_source` 长期为空。
- 稳态重放值未变时 `WHERE` 守卫仍保证 0 行重写，不回退 C249 的写放大优化。

##### 4.2.11.4 速度与展示策略

- mac 侧将速度规则抽为独立纯策略类型（如 `RequestLogSpeedPolicy`），由表格/详情共用并在 `RequestLogHarness` 覆盖：
  - 适用条件：2xx（当前会话行均为 200）、`output ≥ 200`、`latency ≥ 1000ms`、`output × 1000 ≤ 10000 × latency`（上限过滤整段突发或异常计时）；
  - 计算：`speed = output ÷ (latency_ms / 1000)`，含首字等待；结果有效则前缀 `≈`，否则显示「—」；无需代理精确口径（`output ÷ (latency − 首字)`），因为 Bruce 没有代理数据源；
  - 原生计时与估算计时在速度公式上一视同仁（都是会话行总耗时口径）；`timing_source` 只决定来源文案与合并优先级。
- **跨端口径锁定**：速度阈值与边界用例作为共享契约夹具（如 `tests/fixtures/bridge/request-log-speed-policy.json`，含达标/未达标/上限/来源文案输入输出）由 mac Harness 消费；Windows 后续测试复用同一夹具。评估结论：速度属于展示策略，不塞入 `collector-policy` 运行时共享库（避免为 UI 规则引入跨端 FFI/构建耦合），用契约夹具 + 双端测试防漂移更清晰。
- 详情 Sheet 按 `timingSource` 显示来源：`native` →「原生计时」，`estimated` →「按会话日志时间戳估算」，`NULL` →「未记录」；v1 历史行即使有耗时也显示「未记录」直到重放补齐，不误标原生。

##### 4.2.11.5 mac 页面刷新架构

**否决旧方案**：不得把 `refreshLocalUsage(.agentUsage)` / `refreshAgentUsageLocalOnly()` 复用为 60 s 前台刷新。它构造的是 `RefreshIntent.manualLocalUsage()`（`reason: .manual`、`includesManual: true`、`scope: .all`），会：推进 `lastSuccessAt` 并重置 30 分钟自动排程导致额度刷新被饿死；每轮以手动全量语义重新激活出口阻断告警；绕过断网 / `authRequired` / 退避门禁并触发菜单栏 `.refreshing` 闪烁与 Codex 账号状态刷新；在途时写入 `pendingIntent` 立即背靠背再拉一轮；且为 fire-and-forget、失败时没有完成信号。

**RefreshScheduler 正交的前台轻观测意图**：在不新增页面、设置项、Bridge 命令或 Collector 模块的前提下，于 `RefreshScheduler` 内部新增 `observeLocalUsage(.agentUsage)`（`reason: .observe`、`includesManual: false`、`localUsageOnly: true`、`forceQuotaRefresh: false`），与既有 full / timer / wake / manual / backoff 语义分离：

1. **主排程隔离**：主排程只由全量/定时/唤醒等既有周期推进；observe 完成不更新主排程用 `lastSuccessAt`（可另维护 `lastObservedAt` 仅作信息）、不调用 `scheduleNextRefresh`、不修改 `windowBoundaries` / `pendingEgressRetryAt`、不重置退避计数与现有定时器；用户在请求日志页停留不会推迟 30 分钟外部额度刷新。
2. **状态与告警隔离**：observe 不触发 `.refreshing` / `.fresh` / `.partial` 状态回调（菜单栏不闪），不参与额度预警决策，不重新激活出口阻断气泡，不调用 `onRunCycleCompleted` / Codex 账号状态刷新等全量副作用；成功时仍可将本机扫描结果写回 artifact / 请求库供数据展示，失败只记录内部结果，不改模块状态、排程或告警。
3. **门禁遵守**：observe 尊重断网、锁屏、`authRequired`、退避与容量限制；命中门禁时跳过，不取消或改变现有定时器/退避状态，也不绕过任何门禁。
4. **在途语义与全量优先**：`observeLocalUsage` 在任意 `agentUsage` 采集或 observe 在途时不写入 `pendingIntent`、不背靠背再拉一轮，而是附着等待当前周期结束（不破坏已有 pendingIntent）；若全量/手动刷新在 observe 在途时到达，按既有 intent 优先级/合并规则在 observe 结束后启动，observe 不阻塞也不削弱全量意图；observe 之间单飞，不排队累积。
5. **完成信号与单调周期号**：scheduler 暴露单调递增 `localRefreshCycleID`（或等价发布/回调）与可作为手动 await 的 completion：
   - 每个真实 `agentUsage` 采集周期完成（成功或失败）严格递增一次；多个附着者共享同一次递增；
   - 未启动真实周期而因门禁被跳过的 observe 调用，以 skipped 结果递增一次（一次调用一次）；
   - 不依赖 artifact 内容是否变化，`publish` 失败或采集失败同样有递增；取消/停止时等待者被明确收尾（skipped/cancelled），不悬挂。

**`RequestLogRefreshCoordinator`（`BruceAppCore`，协议注入、假时钟可测）**：

1. **单一节拍源**：observe 触发与页面查询都由 coordinator 统一驱动；移除 `RequestLogView` 的 30 s 任务循环与独立滚动范围定时器，避免双 60 s 查询。
2. **两级可见性门控（适配副屏/终端并排观察）**：
   - 页面不可见 / 关闭 / 最小化 / 切离请求日志分类：停止触发；在途周期可自然结束。
   - 页面可见且窗口聚焦：每 60 s 触发一次 `observeLocalUsage(.agentUsage)`。
   - 页面可见但窗口失焦：保持较低频每 120 s 触发，不暂停。
   - 重新聚焦：若距上次完成周期 ≥ 10 s 立即补扫一次（短冷却防抖）。
3. **完成驱动重查与真防抖**：coordinator 监听 `localRefreshCycleID` 增量（含手动与失败/跳过），维护唯一的可取消防抖 Task —— 新事件到来时取消旧 Task 再排程（如 250 ms），随后调用 `ViewModel.refreshInPlace()`；ViewModel 既有查询代次仍负责后发先至、silent 与高亮。
4. **手动刷新**：按钮触发同一 `observeLocalUsage` 并等待 completion（或周期号推进）后查询当前页；失败/跳过也查询已有数据库，页面保留数据并只显示自身刷新状态，不依赖 artifact 变化；无返回值 fire-and-forget 链不成立。
5. **查询范围**：页面进入、筛选/分页、手动操作、每个观测周期结束（成功或失败）触发查询；因门禁跳过不重复重查，除非当前时间范围边界跨过（如今日跨午夜）时单次重查。请求日志实际范围仅「今日 / 近 7 天 / 近 30 天」（均以查询时 now 为终点，不存在「近 24 小时」），不另设第二个 60 s 滚动范围定时器。
6. **交互稳定**：自动刷新不重置当前筛选与页码。默认 Agent 集合仅在首次进入/用户未手动改选时应用；页面打开期间自动默认集变化不调用 `reloadForFilterChange()` 强制 `page = 0`，只在当前页/越界回退最后一页规则下原地刷新；详情 Sheet 打开时不跳页；后台刷新不切换整表加载态，仅对新行做强调色高亮并淡出（约 1.8 s）。
7. **失败隔离**：observe 失败或门禁跳过不把请求日志页替换为不可用错误，页面继续读取已落库数据；查询失败沿用内联错误与重试。刷新状态与查询状态分离。
8. **架构取舍**：observe 复用现有本机扫描流水线与缓存，成功结果仍可更新 `agentUsage` artifact 供菜单栏/看板展示（单一采集事实源），但主排程、告警与模块状态不被触碰。

`RequestLogHarness` / 策略单测（假时钟 + 假执行器）须覆盖：observe 不推进主排程、不激活告警/不闪状态、遵守门禁；在途附着不双跑且全量优先；`localRefreshCycleID` 成败/跳过递增语义；可见聚焦 60 s、可见失焦 120 s、隐藏暂停、回焦 ≥10 s 补扫；可取消真防抖；手动失败仍查询；默认 Agent 变化不重置页码/Sheet。

##### 4.2.11.6 范围与跨端连带影响

- 本设计实施仅覆盖 macOS App（请求日志页、速度策略、刷新协调器）及共享 Rust collector/Bridge 的计时契约；不新增外部入口、不新增 Collector 模块、不修改 Windows 前端代码，也不在 Windows 实施刷新对齐。
- **不得声称 Windows「保持现状」而忽略共享收集器影响**：Windows 链接同一套 Rust collector，现有 `apps/win/src/settings-requestlog.js` 已直接消费 `latencyMs` / `output` 计算并展示速度，但缺少 10,000 tok/s 上限过滤和 `timingSource` 文案。共享 collector 产出 Claude/Codex/ZCode 计时后，Windows 会立即开始显示这些来源的速度（遇异常突发短耗时可能直接显示荒诞数值），只是其页面刷新与来源标签仍未对齐。
- 该连带影响与前置风险已登记 `docs/devel/todo/future.md`（TD-014）：后续 Windows 对齐必须补齐速度上限与 `timingSource` 文案（复用 §4.2.11.4 共享契约夹具）、刷新语义与本设计一致；mac 实施验收时须验证共享契约与 v1/v2 请求库兼容，不能破坏 Windows 现有可读性。是否把速度策略下沉为 `collector-policy` 共享运行时：本轮评估为不必要（展示策略，契约夹具 + 双端测试足够），后续如需运行时统一再评审。

#### 4.2.12 请求日志页交互修订（2026-12-23 已确认，2026-12-24 由 T47 实施）

**状态**：维护者已确认设计；2026-12-24 由 T47 在 macOS 实施并完成验收（completed）；Windows 端不做。

1. **计数去重（单一口径）**：
   - 摘要条「请求数」是整页唯一的总数口径；
   - 表格卡片页签为「请求日志」「供应商 N」「模型 N」：请求日志页签不再显示总数；供应商 / 模型页签保留各自分组数；
   - 「请求日志」页签页脚不再显示「共 N 条」；供应商 / 模型页签底部「共 N 个供应商 / 模型」整行移除（分组数已有页签展示，汇总页签无页脚，表格区域占满卡片剩余高度）；
   - 页脚、页签、摘要不得再出现第二个总请求数副本。
2. **页脚布局与每页条数**：
   - 请求日志页签固定每页 50 条，移除「50 条/页」选择器（不再提供 50 / 100 / 200 切换；查询协议 `pageSize` 1–200 兼容保留，UI 恒以 50 发起查询并计算页数）；
   - 页脚只保留水平居中的分页组：上一页按钮 + 「第 N / M 页」+ 下一页按钮；上下页禁用规则沿用现有边界（首页禁用上一页、末页禁用下一页），页脚高度沿用 38pt；
   - 供应商 / 模型页签不渲染页脚（见上条）。
3. **Agent 行内单选图标胶囊**：
   - 控件结构：替换原「N 个 Agent ⌄」文字按钮与多选复选弹层，为 Fluent 胶囊分组：左侧「全部」文字项，右侧按 `RequestLogViewModel.agents` 受支持顺序排列当前时间范围内**使用过的 Agent** 的 18px 品牌图标（无外圈 / 无基底描边）；选中项使用白色浮岛高亮；悬停显示 Agent 名称 tooltip，并带可访问标签与选中状态；
   - 「使用过的 Agent」口径：取所选时间范围对应的本机用量快照 `analyticsSnapshot(range:)` 中 `totalTokens > 0` 的受支持 Agent（`RequestLogRange.today / sevenDays / thirtyDays` 与 `AnalyticsTimeRange.today / sevenDays / thirtyDays` 一一映射）；该范围未使用过的 Agent 不显示图标；集合随范围动态更新，顺序保持受支持 Agent 顺序；
   - 选择语义（单选）：
     - 默认选中「全部」：不做 Agent 过滤（查询 `agentIds` 传受支持 Agent 全集）；点击「全部」同样回到不过滤；
     - 点击某个 Agent 图标：只显示该 Agent 的请求日志（查询 `agentIds = [该 Agent]`）；再次点击当前已选图标保持选中，**不得取消选择**（非多选切换）；
     - 选择变化走 `reloadForFilterChange()` 语义：重置到第 1 页（`page = 0`）、清除新行高亮后重查；不使用原地刷新；
     - 切换时间范围时图标集合按新范围重算：若当前选中 Agent 不在新范围集合内则自动回到「全部」，仍在集合内则保留选择；范围切换与 Agent 选择变化均重置页码；
     - 取消旧多选默认勾选逻辑（不再按当日 Token 用量默认多选），不再存在「未选 Agent / 还没有选中任何 Agent」状态；
     - 所选范围使用集合为空时仅显示「全部」，按现有空结果空态渲染；
   - 刷新联动：后台观测 / 用量快照变化导致当前范围使用集合变化时，若当前选中 Agent 从集合中消失，按上条回落「全部」并重查；若仍存在或当前为「全部」，保留当前选择与页码，不打断用户操作。
4. **模型菜单**：`全部模型` 下拉只保留尾部单箭头（与 Agent 筛选控件方向一致），不改变菜单选项、筛选语义或查询参数。
5. **配置页品牌徽章规格**：配置页 Agent / 模型品牌图标统一 18px、无系列色外圈、无基底描边，**仅作用于 macOS 设置中心全部配置页**；完整规则见 design/04 §5.1 规则 11。请求日志的 Agent 筛选胶囊、明细行、供应商 / 模型汇总行同步；若详情 Sheet 承载品牌徽章亦遵循同一规则。**Windows 端不做本轮调整（用户 2026-12-24「不做win端」）。**
6. **保留不变与非目标**：时间范围分段、模型筛选、刷新按钮与刷新协调器、三页签与排序、摘要条其余指标、范围说明「本机会话日志 · 保留 30 天」、查询协议与 collector schema 均不改；交互修订实施范围仍为 macOS 请求日志页，Windows 请求日志功能与配置页图标本轮均不做（用户 2026-12-24「不做win端」），既有对齐缺口继续按 TD-014 / TD-015 跟踪。
7. **验收要点（实施后）**：
   - 去重与布局：全页只有一个总请求数（摘要条）；请求日志页签无数字；供应商 / 模型页签无「共 N 个…」页脚；无每页条数选择器；分页组水平居中、固定每页 50 条；
   - 筛选：默认「全部」；点图标后明细 / 摘要 / 页签计数联动为仅该 Agent；重复点击当前图标仍保持选中；图标集合随 今日 / 近 7 天 / 近 30 天 变化；范围切换使当前 Agent 失效时回落「全部」；无「未选 Agent」空态；
   - 图标：配置页品牌徽章统一 18px、无外圈与基底描边；
   - 回归：查询协议与 schema 未改，三页签 / 排序 / 刷新 / 详情 Sheet / 模型筛选无回归。

### 4.3 验证与实现情况

**实现状态**：基础能力已实现。T34–T38 交付独立库、四源请求行、Bridge 查询与 Mac 页面；C248 补齐 ZCode 请求行、速度列与默认筛选；C249 收紧查询调度、模型分面、写放大、来源范围、ZCode 归一化复用，并补齐截断说明、例行指标、空闲清理、价卡命中键与按当前价卡重算费用。**2026-12-22 补充设计（§4.2.11）已由 T43 在 macOS 与共享采集层实现**：`RequestTiming` / `TimingSource`、`epoch_millis_from_iso`、请求库 schema v2 事务迁移与来源感知合并、四源计时与缓存升级、mac 速度策略/来源文案与正交前台观测刷新均已落地；Windows 前端对齐仍登记 `docs/devel/todo/future.md`（TD-014）。**2026-12-23 页面交互修订（§4.2.12）已由 T47 于 2026-12-24 在 macOS 实施并完成验收（completed）；Windows 端不做，不改变以上已实现能力结论。**

**残余说明（截至 2026-12-22）**：

- 合并按列取 `max`，同一请求的修正值若有升有降，库内可能是两次观测的组合（设计 §4.2.4 已接受）；此时费用保留最近一次覆盖性重放计得的值；
- ZCode 请求行以库签名为版本（C317），已读取原生计时列（`duration_ms` / `time_to_first_token_ms`，可选 `status` 与 REAL 容错）；
- 四源计时与 mac 来源展示已实现；Windows 现有 `speedText` 仍无 10,000 tok/s 上限与 `timingSource` 来源文案，但共享 collector 新增计时会被其直接消费，该连带影响按 TD-014 跟踪；
- 截断说明是信息级诊断，请求日志页本身不展示「已截断」提示；需要时另卡评审。

**计划测试**：

| 编号 | 场景 | 期望 |
|---|---|---|
| V1 | 同一 fixture 连续扫描两轮 | 行数、费用、Token 不变 |
| V2 | 删除请求库、热缓存存在，再扫描 | 三源明细重建，Token 合计与删除前一致 |
| V3 | 冷缓存 + 删除请求库 | 从会话文件重建，结果与热缓存一致 |
| V4 | Claude 流式 message 多行 | 只留一行，取最终 Token |
| V5 | Codex 旧版无 response_id | 用时间戳 + 用量签名去重，历史请求键字节布局不变 |
| V6 | Antigravity 同 step 重写 | 只留一行，取最后一次 |
| V7 | 请求行 Token 合计 vs artifact | 同窗口一致（允许未计价差异单独说明） |
| V8 | 查询分页/筛选/排序 | total、页边界、倒序正确 |
| V9 | 非法分页/模型/时间范围 | 协议错误，不执行 SQL |
| V10 | 请求库损坏/权限不足 | artifact 正常，信息级诊断，UI 内联错误 |
| V11 | 50,000 条截断 | 保留最近行，有截断说明 |
| V12 | ZCode 原生计时（运行中/完成/失败/旧库缺列/REAL 列/请求缓存） | 合法 `duration_ms`/`time_to_first_token_ms` 为 `Native`；running 即使有数值不产出计时；缺列回退 `NULL` 且聚合不受影响；非整数宽容读取不导致整源失败；请求缓存版本升级后命中/重建一致 |
| V13 | Codex 计时状态机（新旧布局、毫秒精度、工具开头、大行截断、副本合并） | 起点/终点/同批 flush ≤100 ms 正确；首字仅来自 Reasoning/AgentMessage 的 `started_at_ms`，工具开头无首字但保留耗时；>1 MiB 工具输出行仍作为边界；`task_complete` 不参与；等量副本优先保留有效计时 |
| V14 | Claude 计时（api-request/旧链、首字公式、旧首块、尾部上下文、跨文件顺序） | 首字 `(首块结束−thinkingDurationMs)−起点`、区间校验正确；旧日志单行完整回复可估、多行碎片无块索引不估；追加通过私有尾部上下文延续（无向后 seek）；跨文件合并结果与文件遍历顺序无关；仅 Claude 缓存重建 |
| V15 | 请求库 v1→v2 迁移（并发/只读/来源版本） | `BEGIN IMMEDIATE` 内复检版本并加列无竞态；v1 只读返回 `NULL` 来源；迁移或恢复 v1 库后没有来源版本记录，强制重放补齐 `timing_source` |
| V16 | 计时合并优先级、COVERS 与空值语义 | 空补值、估算修正、估算→原生升级、原生不降级；部分重放（Token 更少）不覆写计时/首字；缺首字不擦除旧值；原生 `first_token=0/越界` 只降首字保留总耗时；NULL 比较用 `IS NOT`；稳态重放 0 行写入 |
| V17 | 速度策略契约与来源展示 | 共享契约夹具覆盖阈值/2xx/上限/格式；`native` / `estimated` / 空来源文案区分正确；mac 与契约一致 |
| V18 | Antigravity 原生计时缓存 | 缓存命中且 native 库签名未变时不重开 native 库；签名变化只查缺失 step；native 库不可读保留已缓存计时；缓存版本重建 |
| V19 | RefreshScheduler 前台观测意图 | observe 不推进 30 min 主排程/不更新主 `lastSuccessAt`、不激活额度或出口告警、不闪模块状态、遵守断网/锁屏/authRequired/退避门禁；在途附着不写 pendingIntent 不背靠背双跑、全量优先；`localRefreshCycleID` 成功/失败/跳过递增语义与等待者收尾正确 |
| V20 | mac 页面刷新协调器 | 可见聚焦 60 s、可见失焦 120 s、隐藏/切离暂停、回焦 ≥10 s 补扫；可取消真防抖；手动刷新等周期结束并失败仍查询；默认 Agent 变化不重置页码/Sheet；无 30 s 盲轮询与第二个 60 s 定时器 |
| V21 | 毫秒解析与旧键稳定性 | `epoch_millis_from_iso` 处理亚秒小数；既有观测时间戳与旧版 Codex 签名键仍按整秒截断（金值锁定） |

**验收要点**：

1. 菜单栏刷新耗时相对现状无明显回退（热扫描增量 < 100 ms 量级）；Codex/Claude 大行不构建完整 DOM，前台 observe 不触发全量 native 库重开；
2. 四源请求行可在 UI 查询，且聚合 KPI 不变；
3. 删除请求库不影响 `usage-history-v1.sqlite`；
4. 不出现会话正文、路径或凭据落库；计时缓存同样只含派生值、哈希锚点与去重 key；
5. 共享 collector 契约夹具在双端产出一致；v1/v2 请求库可无痛读取/迁移；Windows 现有前端可读取新增字段不报错，其速度上限/来源文案/刷新缺口按 TD-014 记录真实影响；
6. 四源速度按契约策略展示，原生与估算来源可区分，无计时显示「—」；
7. mac 请求日志页在页面进入、可见聚焦/失焦与手动刷新时无需新增入口即可看到新请求行，隐藏/切离暂停；observe 不饿死 30 min 主排程、不引发告警/状态闪烁；
8. 现有扩展与性能基线不回退：缓存命中、重放守卫、页内筛选分页与详情交互保持，且默认 Agent 自动更新不重置用户页码/Sheet。

### 4.4 规则演进

| 编号 | 类型 | 简介 | 规则演进 |
|---|---|---|---|
| 本设计 | Baseline | 请求日志独立库、复用观测去重键、三源首批、30 天明细、查询模块；前端为侧栏分类 + 摘要条 + 表格 + 居中 Sheet | 2026-11-19 维护者确认开工，转现行基线；由 T34–T38 实施 |
| C248 | BugFix | ZCode 请求行、速度口径、默认筛选、未归一化模型原标签 | 首批扩为四源；速度按 output ÷ 总耗时；默认只勾选今日有用量的受支持 Agent |
| C249 | BugFix | 评审收紧：查询后发先至、模型分面、upsert 守卫、来源范围门槛、ZCode 归一化复用、请求键收敛、截断说明与指标、空闲清理、价卡命中键、按当前价卡重算 | `REQUEST_LOG_AGENT_IDS` 为唯一范围门槛；`models` 为分面候选；重放未变行不写；空库响应同形；`cost_usd` 随当前价卡重算（取代「不回改历史行」）；`pricing_model` 为命中价卡键并回传 |
| C315 | Enhancement | 请求日志由每轮全量重放改为只写变化行 | §3.5.1 改为增量耗时约束；§4.2.4 新增「只写变化行」与每日校准 |
| C316 | Enhancement | ZCode 请求行由全量重查改为续读 | §4.2.3 新增「ZCode 续读」：读取范围、重叠行与全量回退条件 |
| C317 | Refactor | 来源版本并入请求日志库，取代 `.replay.json`；来源没有变化时不再产出请求行 | §4.2.4 新增「来源版本」；§4.2.2 / §4.2.11 的 ZCode 侧缓存（C260）移除 |
| 2026-12-22 补充设计（含评审修订） | Design | 多源计时/速度与 mac 请求日志页刷新架构（§4.2.11）；不新增入口、仅 mac 实施、Windows 登记 future；不拆卡 | 计时升级为一等领域模型 `RequestTiming`（含 `Native` / `Estimated` 来源；合法总耗时保留、异常首字降级）；毫秒级 ISO 解析与旧整秒请求键隔离；共享行头提取器兼容大行截断；Claude 私有尾部恢复上下文取代向后 seek；Antigravity 原生计时入缓存；请求库 schema v2 含事务内迁移、`COVERS` 守卫与 NULL-safe 合并；`RefreshScheduler` 新增正交前台观测意图（不推进主排程/不激活告警/遵守门禁/在途附着）与可取消防抖协调器（可见聚焦 60 s、可见失焦 120 s、回焦 ≥10 s 补扫、无 30 s 盲轮询与双 60 s 定时器）；共享 collector 对 Windows 的连带影响如实记录 |
| 2026-12-23 页面交互修订（T47 于 2026-12-24 实施完成） | Design | 请求日志页去重、Agent 范围感知单选图标胶囊、页脚固定 50 条/页并居中分页、配置页徽章统一 18px 无框 | 摘要条「请求数」为唯一总数口径；请求日志页签不带总数、供应商/模型页签保留分组数且移除重复页脚计数；删除「50 条/页」选择器并居中分页；Agent 筛选替换为「全部 + 当前时间范围使用过的受支持 Agent 图标」单选胶囊（点图标只看该 Agent，重复点击不取消，范围切换失效回落全部）；macOS 配置页品牌图标统一 18px 去外圈/基底描边；交互与图标修订仅 mac 实施（Windows 不做） |

### 4.5 决策记录

| 决策 | 约束 | 否决方案 | 重议条件 |
|---|---|---|---|
| 统一计时领域模型并贯穿来源 | 需要来源感知的 `RequestTiming` 同时服务合并、Bridge 与 UI 来源文案；避免逐解析器打补丁 | 仅在各适配器填 `latency_ms` / `first_token_ms` 并在 UI 按 agentId 猜来源 | 若模型在实施中被证明过度抽象或阻塞性能目标 |
| 前台刷新使用正交 observe 意图，不复用 manual 刷新 | 不新增外部入口、不新增 Bridge 命令/Collector 模块；页面刷新不得推进 30 min 主排程、不得触发手动出口告警、不得绕过断网/锁屏/认证/退避门禁、不得在途排队双跑 | 复用 `refreshLocalUsage(.agentUsage)` / `manualLocalUsage()` 做 60 s 轮询；或新增 `request-log-sync` 专用模块/命令/页面入口 | 若 observe 意图与现有调度器状态机/管道耦合无法在合理复杂度内隔离，或需跨端独立同步 |
| Claude 增量计时使用适配器私有尾部上下文 | 通用 `JsonlObservation` 只携带 `Option<RequestTiming>`；不改共享观测/聚合器语义、不连带重建其他 JSONL 来源缓存 | 在共享 `CachedFilePayload`/`DedupedAggregator` 存 Claude 草稿状态；增量时按 256 KiB / 1 MiB 向后字节 seek | 若尾部上下文在真实日志上估算命中率显著不足（需实测），再评估补全策略 |
| 时间精度分离且锁定旧请求键 | 新增毫秒 ISO 解析仅供计时推导；既有观测秒级时间戳与旧版 Codex 签名键保持不变 | 直接改观测 `timestamp_millis` 为真毫秒并沿用新值生成请求键 | 若未来允许迁移旧 Codex 请求键并接受重放/去重变化 |
| 请求库合并采用来源感知 + COVERS 守卫 + 事务内迁移 | 已有非空计时不得被部分/更少 Token 重放覆写；首字不因空值擦除；迁移/并发幂等且强制重放 | 无 COVERS 仅按新值覆盖；在事务外读取版本后 ALTER；版本记录放在库外的旁路文件 | 若请求日志存储引擎或合并语义整体替换 |
| 不新增入口、本轮仅 mac、Windows 落 future 且如实声明连带影响 | 只完善现有请求日志功能；Windows 代码不动但共享 collector 会让其现有前端自动消费新计时（无上限/来源文案），列入 TD-014 | 同期改 Windows 前端或宣称 Windows 行为完全不变 | Windows 请求日志体验需要对齐、或异常速度显示不可接受时优先立项补齐上限与来源文案 |
| 本轮只落设计、不拆卡 | 用户明确要求本轮不建 C/T 卡、不改代码 | 立即拆卡实施 | 进入实施阶段时按 ad-flow 流程建卡 |
| 请求日志 Agent 筛选改为范围感知的单选行内图标胶囊 | 只显示所选时间范围内使用过的受支持 Agent 图标；点图标只看该 Agent，重复点击不取消；「全部」默认且始终可用；范围切换失效回落「全部」；不新增后端协议 | 保留原多选复选弹层；固定显示受支持 4 个图标、不随日期范围变化；允许再次点击取消选中 | 若用户明确要求同时查看多个 Agent 的日志对比，或范围集合来源无法与用量快照稳定一致时再评审 |
| 请求日志页脚固定 50 条/页、去除条数选择器并居中分页；摘要条为唯一总数口径 | 请求日志页签无「共 N 条」、无 pageSize 选择器；供应商/模型页签无「共 N 个…」页脚；分页组居中；查询协议 `pageSize` 1–200 保留兼容 | 保留 50/100/200 选择器或左对齐页脚；保留页脚/页签重复计数 | 若请求明细规模增长需要可调页大，或产品要求页脚恢复其他控件时再评审 |
| 配置页品牌徽章统一 18px 无外圈/无基底描边，仅作用于 macOS 设置中心配置页 | macOS 设置中心所有配置页（Agent 用量、请求日志等）统一 18×18pt 无框真彩档；看板、首次引导与 Windows 端保持原尺寸样式（用户 2026-12-24「不做win端」） | 仅请求日志页去外圈；保留 12/13/16/20 多档尺寸；或把 18px 无框规则同步到看板/引导/Windows | 看板/引导/Windows 需要重新评审统一规格，或 18px 在配置页紧凑上下文中被证明破坏布局时再评审 |
| 2026-12-23 交互修订先落设计文档、暂不建卡 | 用户确认方案后要求先落地相关文档；本轮只改设计文档，不改代码、不建卡 | 立即建卡并实施 | 用户下达建卡/实施指令时按 ad-flow 流程拆分与建卡 |

### 4.6 参考资料

1. cc-switch 4.0.35（MIT）：
   - `src-tauri/src/database/schema.rs`：`proxy_request_logs` 表；
   - `src-tauri/src/services/session_usage.rs`：会话导入、去重、30 天明细；
   - `src-tauri/src/services/usage_stats.rs`：`get_request_logs` 筛选与分页；
   - `src-tauri/src/database/dao/usage_rollup.rs`：30 天汇总/清理；
   - `src-tauri/src/lib.rs`：启动同步 + 10 分钟兜底。
2. Bruce 现有实现：
   - `core/collector/crates/collector-local/src/jsonl_cache.rs`：JSONL 观测与去重键；
   - `core/collector/crates/collector-local/src/sources/jsonl_adapters.rs`：Claude / CodeBuddy 观测聚合；
   - `core/collector/crates/collector-local/src/sources/codex.rs`：Codex 单次响应去重；
   - `core/collector/crates/collector-application/src/lib.rs`：`AGENT_SPECS`、`local_source_jobs`、`assemble`；
   - `core/collector/crates/collector-bridge/src/lib.rs`：module 白名单与 envelope；
   - `core/collector/crates/collector-history/src/lib.rs`：历史台账边界；
   - `apps/macos/Sources/BruceApp/Settings/AgentUsageWorkbenchView.swift`：工作台承载；
   - `apps/macos/Sources/BruceAppCore/RefreshScheduler.swift`：现有 `refreshLocalUsage(.agentUsage)` 为手动本地语义（不得复用为前台轮询），新设计另增正交 `observeLocalUsage`；`OnboardingCoordinator.refreshAgentUsageLocalOnly()` 为现有调用入口；
   - `apps/macos/Sources/BruceAppCore/RefreshTypes.swift`、`RefreshExecutionPipeline.swift`：intent 合并与 local-only 管线语义；
   - `core/collector/crates/collector-domain/src/lib.rs`：现有 `epoch_from_iso` 为整秒解析；
   - `core/collector/crates/collector-request-log/src/lib.rs`：`ensure_schema` 事务外读版本（并发迁移风险）与 `merge_sql()` 的 `COVERS` 守卫；
   - `core/collector/crates/collector-application/src/lib.rs`：按来源版本决定全量或跳过（`request_log.rs`）；
   - `core/collector/crates/collector-local/src/sources/antigravity.rs`：原生计时未缓存、每轮按 `wanted_steps` 重开 native 库；
   - `core/collector/crates/collector-local/src/sources/jsonl_adapters.rs`、`jsonl_cache.rs`、`codex.rs`、`sqlite_adapters.rs`：JSONL/Codex/ZCode 解析与缓存；
   - `apps/win/src/settings-requestlog.js`：Windows 现有速度展示直接消费 `latencyMs` 且无上限/来源文案。
3. 本机只读抽查（2026-11-19，仅结构，不落内容）：Claude 会话含 `message.id`、`requestId`、`usage`、`timestamp`；Codex 含 `token_count`；Antigravity IDE transcript 含 `input_tokens` / `cache_read_tokens` / `output_tokens`。
4. cc-switch 4.0.60（2026-12-21 只读对照，仅借鉴策略，不复制代码、不留在仓库/系统）：
   - `src-tauri/src/services/session_usage_agy.rs`、`session_usage_agy/native_models.rs`：Antigravity protobuf field 11/12 原生耗时/首字与回填；
   - `src-tauri/src/services/session_usage_zcode.rs`：ZCode `model_usage.duration_ms` / `time_to_first_token_ms` 原生映射；
   - `src-tauri/src/services/session_usage_codex.rs`：`RequestTimer` 事件时间状态机与旧版布局处理；
   - `src-tauri/src/services/session_usage.rs`：Claude `api-request`/对话链起点、`thinkingDurationMs` 首字与有界回看（本设计改用适配器私有尾部上下文，不照搬向后 seek 回看）；
   - `src-tauri/src/services/usage_stats.rs`、`src/components/usage/format.ts`：会话估算速度门槛（200 token / 1000 ms / 10,000 tok/s）与来源区分；
   - `src-tauri/src/services/session_usage.rs`、`src-tauri/src/lib.rs`、`src/hooks/useUsageAutoRefresh.ts`、`src/hooks/useUsageEventBridge.ts`、`src/components/usage/UsageDashboard.tsx`：启动 + 10 分钟兜底同步、页面可见按 5/10/30/60 s（默认 60 s）同步、失焦暂停、单飞合并、`usage-log-recorded` 200 ms 防抖刷新。
5. 本机只读抽查（2026-12-22，仅结构/计数，不落内容）：
   - ZCode `~/.zcode/cli/db/db.sqlite` `model_usage` 存在 `duration_ms`、`time_to_first_token_ms`；近 7 天 `completed` 14,911 行全部有 `duration_ms`，14,599 行有首字；
   - Claude 近期 JSONL 含 `api-request`（`id`/`timestamp`）与 assistant 行 `parentUuid`/`apiBlockIndex`/`requestRef`/`thinkingDurationMs`/`stop_reason`；
   - Codex 近期 rollout 含 `turn_context`、`response_item`（message/reasoning）、`event_msg`（`task_started`/`item_completed.started_at_ms`/`token_count`/`task_complete`）与 `token_usage_record`。
