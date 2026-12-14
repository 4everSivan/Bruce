# Agent请求日志设计

Bruce 的聚合链路回答“某天某模型用了多少 Token”，请求日志回答“哪一次响应、什么时候、用了哪个模型、花了多少”。请求日志是采集轮对现有观测流的旁路输出，写入独立的本机 SQLite 库，保留 30 天逐请求明细，并在 macOS 与 Windows 设置中心提供只读查询页面。它不启动代理、不拦截 Agent 网络请求，也不保存对话内容。

## 目录

- [1. 目标与职责](#chapter-1)
- [2. 对外契约](#chapter-2)
  - [2.1 Bridge 查询请求](#bridge-request)
  - [2.2 查询响应](#bridge-response)
- [3. 内部结构](#chapter-3)
- [4. 详细设计](#chapter-4)
  - [4.1 数据模型](#data-model)
  - [4.2 请求键与来源范围](#request-keys)
  - [4.3 采集写入与幂等](#merge-rules)
  - [4.4 计价与保留](#pricing-retention)
  - [4.5 查询语义](#query-semantics)
  - [4.6 前端呈现与刷新](#frontend)
- [5. 流程与状态](#chapter-5)
  - [5.1 一轮采集的旁路写入](#collection-flow)
  - [5.2 查询与刷新状态](#query-flow)
- [6. 异常与恢复](#chapter-6)

<a id="chapter-1"></a>
## 1. 目标与职责

**功能需求**：维护者需要在本机查看请求粒度的用量明细，同时保持聚合 KPI、趋势和模型构成的既有口径不变。请求日志必须复用现有会话解析与去重结果，不能引入第二套解析或游标体系。

**职责边界**：

- 每个可计量的已落盘响应产出一行，Token 全零的行不落库。
- 只读本机会话；不代理、不转发、不改写 Agent 配置与凭据。
- 不保存 prompt、response、工具调用、文件路径、session id 或凭据；工程字段只保留目录名。
- 写入独立数据库，不混入不可再生的用量历史台账。
- 只作为聚合结果的下钻视图，不参与订阅额度、预警或网络出口判断。

**支持范围**：Claude Code、Codex、Antigravity、ZCode 四个来源。范围由共享常量 `REQUEST_LOG_AGENT_IDS` 统一约束，适配器即使产出其他 Agent 的请求观测，落库前也会被过滤。其余 Agent 在查询页面显示为“暂不支持逐请求明细”，不生成空行。

<a id="chapter-2"></a>
## 2. 对外契约

<a id="bridge-request"></a>
### 2.1 Bridge 查询请求

请求日志查询与 `agent-usage` 采集共用 Bridge 请求封套，`module` 取 `request-log`。`context` 只允许查询字段，`credentials` 为空对象。

| 字段 | 类型 | 必需 | 规则 |
|---|---|---|---|
| `schemaVersion` | 整数 | 是 | 必须为 `1` |
| `runId` | 字符串 | 是 | 有效 UUID，与响应关联 |
| `module` | 字符串 | 是 | `request-log` |
| `timeouts` | 对象 | 是 | 查询路径不发起外部请求；mac 客户端另设 12 秒总超时 |
| `context.home` | 字符串 | 是 | 非空，用于解析默认库路径 |
| `context.start` / `context.end` | 整数 | 是 | 毫秒时间戳；`end` 不得早于 `start`，跨度不超过 31 天 |
| `context.page` | 整数 | 否 | 默认 `0`，允许 `0…1000` |
| `context.pageSize` | 整数 | 否 | 默认 `50`，允许 `1…200` |
| `context.agentIds` | 字符串数组 | 否 | 最多 32 项，只能取 `REQUEST_LOG_AGENT_IDS` 内的值 |
| `context.model` | 字符串 | 否 | 最长 128 字符，空字符串视为未筛选 |
| `context.status` | 整数 | 否 | `100…599` |
| `context.paths.request_log_db` | 字符串 | 否 | 宿主或测试注入的库路径，优先于 `home` 解析 |

参数非法时 Bridge 返回协议错误，不执行 SQL。库不存在不视为协议错误，查询返回空页并附 `notice`。

<a id="bridge-response"></a>
### 2.2 查询响应

响应与 `agent-usage` 响应分属不同封套形态，直接包含分页与汇总字段：

| 字段 | 含义 |
|---|---|
| `total` | 当前筛选集的总行数，不受分页限制 |
| `summary.tokens` | 四类归一化 Token 合计 |
| `summary.costUsd` | 已计价行的费用合计；未计价行按 0 计入 |
| `summary.avgTokens` | 每请求平均 Token |
| `models` | 按当前时间、Agent、状态筛选得到的分面候选模型列表，不含模型条件本身 |
| `entries` | 当前页明细，按 `occurredAt` 倒序 |
| `notice` | 仅空库等场景出现的说明 |

`models` 使用分面口径：用户选中某个模型后，模型菜单仍列出同一时间与 Agent 范围内的其他模型，便于直接切换；选中条件只影响 `entries` 与 `total`。

<a id="chapter-3"></a>
## 3. 内部结构

| 组件 | 责任 |
|---|---|
| `collector-local` 适配器 | 在产生 `UsageSample` 的同一处产出 `RequestObservation`，复用原有消息去重键与归一化 Token |
| `collector-application` | 在价卡就绪后统一落库、清理与截断计数；提供只读查询入口 |
| `collector-request-log` | 独立 SQLite 库：schema 版本、WAL、忙等待、原子合并与分页查询 |
| `collector-domain` | `REQUEST_LOG_AGENT_IDS` 与 30 天截止时间计算 |
| `collector-bridge` | 接受 `module=request-log`，校验请求并包装查询错误 |
| macOS `RequestLogClient` / `RequestLogViewModel` | 以 `module=request-log` 调用捆绑 Collector，管理筛选、分页、代次与高亮 |
| Windows `get_request_log` 命令与设置页 | 以同一协议查询本机请求库，渲染摘要、表格与详情 |

请求行不是第二次解析的产物。适配器在记录 `UsageSample` 的同一位置判断是否存在稳定请求键，存在则同时记录请求观测；缓存命中时也从缓存的观测重新产出，因此删除请求库后可由热缓存重建明细。

![会话记录经适配器与装配写入独立请求库，再经 Bridge 查询到桌面页面](../assets/km/request-log-data-flow.svg)

图：请求日志的数据血缘。请求观测从现有适配器旁路产出，写入独立库后由只读查询提供服务；写入与查询不共享事务。

装配阶段按 30 天窗口过滤请求行并计算费用，随后执行清理；查询路径只读打开数据库，不创建库、不改动 WAL 状态。请求库与用量历史台账分库，前者可重建，后者单调保留。

<a id="chapter-4"></a>
## 4. 详细设计

<a id="data-model"></a>
### 4.1 数据模型

数据库 `request-log-v1.sqlite` 使用 `PRAGMA user_version = 1`，主键为 `(agent_id, request_key)`：

| 列 | 类型 | 含义 |
|---|---|---|
| `agent_id` | TEXT | 来源 Agent |
| `request_key` | TEXT | 观测去重键的 32 位十六进制摘要 |
| `occurred_at` | INTEGER | 响应发生时间，epoch 毫秒 |
| `model` | TEXT | 归一化模型键，用于聚合与计价 |
| `raw_model` | TEXT | 原始显示名，如 `Gemini 3.6 Flash (High)` |
| `project` | TEXT | 工程目录名 |
| `input` / `output` / `cache_read` / `cache_creation` | INTEGER | 四类归一化 Token |
| `cache_creation_1h` | INTEGER | Anthropic 1 小时 TTL 缓存，其他来源为 0 |
| `cost_usd` | REAL | 费用；`NULL` 表示未计价 |
| `pricing_model` | TEXT | 实际命中的价卡键；未计价为 `NULL` |
| `status_code` | INTEGER | 响应状态，默认 `200` |
| `fidelity` | TEXT | `exact` 或 `estimated` |
| `latency_ms` / `first_token_ms` | INTEGER | 原生计时；无计时为 `NULL` |

四个 Token 列与聚合链路使用同一归一化口径，不允许在请求日志另写“input 减 cache”或“output 加 reasoning”的换算。时间索引、Agent 时间索引、模型时间索引与状态时间索引支撑筛选与倒序分页。

<a id="request-keys"></a>
### 4.2 请求键与来源范围

请求键复用现有观测去重键，不新增会话游标：

| Agent | 键来源 | 说明 |
|---|---|---|
| Claude Code | `sha256("claude-message:" + message.id)` 截断 128 位 | 同一 message 的流式多行取最终值 |
| Codex | `sha256("codex-request:" + response_id)` | 无 `response_id` 的旧数据用时间戳与用量签名 |
| Antigravity | `sha256("antigravity-request:" + session_id + ":" + step_index)` | 同 step 后写覆盖 |
| ZCode | `sha256("zcode-request:" + model_usage.rowid)` | 每轮直接只读查询本机近 30 天 `model_usage` |

请求键已落库，字节布局由金值测试锁定；新增来源必须同时修改共享常量、适配器与双端筛选白名单。ZCode 没有原生耗时，`latency_ms` 与 `first_token_ms` 保持 `NULL`。

<a id="merge-rules"></a>
### 4.3 采集写入与幂等

一轮扫描的全部来源在一个事务内写入；失败整轮回滚，不留下半轮数据。合并使用 `INSERT ... ON CONFLICT(agent_id, request_key) DO UPDATE`，只有以下情况更新旧行：

1. 新观测的 Token 总量更大（流式响应继续增长），各 Token 列按 `max` 合并。
2. 重放行覆盖了库内 Token 时，费用与 `pricing_model` 按当前价卡重算；否则仅在旧费用为 `NULL` 且新值可计价时补齐。
3. 旧状态不是终态且新状态为 `200`。

模型、原始模型、工程与计价模型取新值，新值为空时保留旧值；耗时与首字只在首次出现时写入；保真度取新值。`DO UPDATE` 附带与上述规则逐项对应的 `WHERE` 守卫，重放结果没有变化的行不会重写。合并返回实际写入与清理行数，写入 Collector 指标。

每个来源在扫描期间最多保留 50,000 条请求行。缓冲达到上限时按时间压缩到最新 5 万条，按到达顺序丢弃不会发生；截断数量精确计数，并在首批来源发生截断时给出 `LOCAL_SOURCE_NOTICE` 信息级诊断。

<a id="pricing-retention"></a>
### 4.4 计价与保留

计价复用聚合链路的价卡匹配与分档规则，为每条请求构造单样本 `TokenBucket`，把实际命中的价卡键写入 `pricing_model`。模型为 `unknown`、价卡未命中或价格无效时，`cost_usd` 与 `pricing_model` 均为 `NULL`，界面显示“未计价”，不显示 `$0.00`。

保留窗口为当前本地自然日向前 30 天（含今日）。每轮写入后按时间索引删除更早的行；本轮没有首批来源的请求行时，已存在的请求库照常清理，不存在的库不创建。30 天前的聚合数据已经保存在用量历史台账，请求日志不做二次汇总。请求库可整体删除，下一轮从热缓存重建；缓存也已清空时，只能从仍存在的会话文件重建。

<a id="query-semantics"></a>
### 4.5 查询语义

查询以只读方式打开数据库，不创建库、不改动 WAL 状态。库路径优先取 `context.paths.request_log_db`，否则按 `home` 解析为 `~/Library/Application Support/Bruce/request-log-v1.sqlite`（Windows 为 `%LOCALAPPDATA%\Bruce\request-log-v1.sqlite`）。

- `total`、`summary` 与 `models` 都按完整筛选集计算，不分页。
- `entries` 只返回当前页，按 `occurred_at DESC` 排序。
- 模型筛选为空时不过滤；状态筛选只接受三位状态码。
- `pageSize` 为 0、页码超过 1000、时间跨度超过 31 天或 `agentIds` 含范围外值时，返回协议错误。

<a id="frontend"></a>
### 4.6 前端呈现与刷新

两个平台都把请求日志作为设置中心的一级分类，页面顺序为筛选条、摘要条、表格、分页；点击行打开居中详情。表格默认列为时间、Agent 品牌徽章、模型、新鲜输入、输出、缓存读、费用、速度、工程；缓存写、耗时与状态默认隐藏。详情包含可复制的 request id、原始模型、计价模型、四象限 Token、费用、工程、时间、来源与保真度。

- **默认筛选**：首次进入只勾选今日有用量的受支持 Agent；用户手动改选后不再自动覆盖。“全部 Agent”重复点击保持全选。
- **刷新**：进入分类查询一次；Agent 用量 artifact 更新后 250 ms 防抖重查；页面可见期间每 30 秒兜底查询；手动刷新执行“同步后查询”。
- **并发**：用户发起的查询按代次后发先至，旧结果作废；后台刷新在已有查询在途时跳过；总量收缩使当前页越界时回到最后一页再查。
- **原地更新**：后台刷新不清空整表，只对新出现的行做约 1.8 秒的强调色高亮；仅第 1 页自动刷新，翻页后不自动跳页。
- **速度**：按 `output ÷ 总耗时` 估算，仅当 `output ≥ 200` 且总耗时 `≥ 1000 ms` 时显示 `≈N/s`；无原生计时的来源显示“—”。

<a id="chapter-5"></a>
## 5. 流程与状态

<a id="collection-flow"></a>
### 5.1 一轮采集的旁路写入

1. 本机扫描轮按来源并行执行现有适配器。
2. 适配器为每个可计量响应生成 `UsageSample` 与请求观测；没有稳定键的来源不生成请求观测。
3. 全部来源结果进入装配阶段，价卡解析完成后按 `REQUEST_LOG_AGENT_IDS` 过滤并统一写入请求库。
4. 写入完成后执行 30 天清理；截断与失败原因只进入信息级诊断，不改变响应封套状态。
5. 菜单栏与仪表盘继续使用聚合 artifact；请求日志库的可用性不影响本轮快照发布。

正常路径下，同一窗口的请求行 Token 合计应与该 Agent 的聚合 Token 基本一致；费用允许因未计价行与舍入产生差异。

<a id="query-flow"></a>
### 5.2 查询与刷新状态

查询只读取本机数据库，不触发采集。页面状态包括：

- **空库**：返回零值摘要与空列表，并附“请求日志库尚未生成”。
- **筛选项无结果**：总量为 0，模型菜单保留分面候选。
- **加载中**：用户查询显示加载态；后台刷新不切换整表加载态。
- **错误**：内联错误与重试入口，保留上次成功结果。

<a id="chapter-6"></a>
## 6. 异常与恢复

| 故障 | 采集与聚合 | 请求日志页面 | 诊断 |
|---|---|---|---|
| 请求库创建或打开失败 | 正常发布 | 显示不可用，保留上次结果 | `LOCAL_REQUEST_LOG_UNAVAILABLE`，信息级 |
| 写入忙或超时 | 正常发布 | 保留上次结果，下一轮重试 | 同上，附原因 |
| schema 版本未知或库损坏 | 不删除、不截断 | 查询报错，不自动重建 | 信息级；需人工处理 |
| 查询参数非法 | 不受影响 | 协议错误，不执行 SQL | 查询错误 |
| 单条请求字段异常 | 跳过该条并计数 | 该行缺失 | 不改变整轮 |
| 某来源解析失败 | 沿用该源既有降级 | 该 Agent 无新行 | `LOCAL_SOURCE_SCHEMA_INCOMPATIBLE` 或 `LOCAL_SOURCE_NOTICE` |

请求库写入失败不会回滚聚合 artifact，也不会把菜单栏切到故障态。删除请求库后，热缓存存在时可在下一轮重建；冷缓存下只能重建仍保留在会话文件中的明细。

> **注意**：会话日志通常只保存成功响应，未落盘的失败请求不在请求日志范围内。页面文案始终标注“基于本机会话日志，不包含未落盘的失败请求”。

最后更新：2026-12-14
