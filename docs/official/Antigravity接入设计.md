# Antigravity接入设计

Antigravity 是 Bruce 接入的第 11 个本机 Agent。它同时存在 CLI 与 IDE 两套会话目录，transcript 只记录模型切换与完成响应，部分版本没有 Token 字段。接入把它统一为与其他 Agent 相同的用量贡献与请求日志行：按 session 与 step 合并双根会话，只计量完成且 Token 非零的规划响应，模型归属从最近一次 `Model Selection` 继承。

## 目录

- [1. 目标与范围](#chapter-1)
- [2. 模型设计](#chapter-2)
  - [2.1 数据源](#data-sources)
  - [2.2 会话与步骤](#session-step)
- [3. 字段与约束](#chapter-3)
  - [3.1 Token 口径](#token-semantics)
  - [3.2 模型归属](#model-attribution)
  - [3.3 工程归属](#project-attribution)
- [4. 数据生命周期](#chapter-4)
  - [4.1 缓存与重读](#cache)
  - [4.2 请求日志联动](#request-log)
- [5. 一致性与兼容](#chapter-5)
- [6. 场景推演](#chapter-6)

<a id="chapter-1"></a>
## 1. 目标与范围

**目标**：

- 扫描 CLI 与 IDE 两个 brain 根，同一 session 跨根按 step 合并，不重复计量。
- 只统计 `PLANNER_RESPONSE` 且 `status = DONE`、四个 Token 桶任一大于 0 的响应。
- Token 归一化与聚合链路一致：`input` 已排除缓存，`output` 已包含思考，缓存读与缓存写单列。
- 模型切换到基础模型 ID 后参与模型用量与计价；没有公开模型 ID 的标签保留原始显示名，不猜测映射、不参与计价。
- 请求日志为每个计入的完成响应产出一行，并在原生数据库可用时补充首字与总耗时。

**非目标**：不读取加密会话内容，不保存 prompt、response 或工具调用，不修复 Antigravity 数据库，不接入订阅额度查询。Antigravity 的订阅额度方案仍处于未实施阶段，当前只做本机用量。

<a id="chapter-2"></a>
## 2. 模型设计

<a id="data-sources"></a>
### 2.1 数据源

`<root>` 取两个位置：

- `~/.gemini/antigravity-cli`：CLI。
- `~/.gemini/antigravity`：IDE。

每个根下的关键路径：

```text
<root>/brain/<session-id>/.system_generated/logs/transcript_full.jsonl
<root>/brain/conversation_summaries.db
<root>/brain/conversations/<session-id>.db
```

- `session-id` 必须非空且只含字母、数字与连字符。
- transcript 必须真实存在，规范化后仍位于 `<root>/brain` 内，防止符号链接越界。
- 不扫描 `antigravity-backup`、`antigravity-ide` 等其他目录。
- Windows 使用相同的 `home/.gemini/...` 结构，路径解析集中在 Collector 的路径模块。

![CLI 与 IDE 两个 brain 根按 session 与 step 合并，完成响应分别产出用量样本与请求观测](../assets/km/antigravity-usage-flow.svg)

图：Antigravity 双根会话到用量与请求行。合并后的完成响应同时进入聚合历史与请求日志，两者共用同一 Token 口径。

<a id="session-step"></a>
### 2.2 会话与步骤

1. 对每个根列出 `brain/<session-id>/`，读取 transcript 元数据。
2. 同一 session ID 出现在两个根时，不二选一，而是按 `step_index` 合并：
   - 同 step 取 `created_at` 较晚者；
   - 时间相同或缺失时取后遍历的根；
   - 内容不同的副本计入冲突计数，并在 note 中说明。
3. transcript 按 `step_index` 构建有序表，同 step 后写覆盖前写。流式完成时 Antigravity 会重写同一 step，因此最终值以最后一次完整写入为准。
4. 只处理可解析的完整 JSON 行；尾行截断留到下一轮重试。

<a id="chapter-3"></a>
## 3. 字段与约束

<a id="token-semantics"></a>
### 3.1 Token 口径

| 归一化字段 | transcript 字段 | 说明 |
|---|---|---|
| `input` | `input_tokens` | 已排除缓存的新鲜输入，不再减 cache |
| `cache_read` | `cache_read_tokens` | 单列 |
| `output` | `output_tokens` | 已包含思考，不再加 reasoning |
| `cache_creation` | `cache_write_tokens` | 缺省为 0 |
| `cache_creation_1h` | — | Antigravity 无 TTL 区分，固定为 0 |

导入门槛是四个归一化桶任一大于 0；类型不是 `PLANNER_RESPONSE`、状态不是 `DONE` 或 Token 全零的行不导入。计数按归一化后的字段累加，不把 `cache_read` 重复计入 `input`。

<a id="model-attribution"></a>
### 3.2 模型归属

响应行通常没有 `model` 字段，模型切换写在用户输入中：

```text
Model Selection` from None to Gemini 3.6 Flash (High).
```

解析与继承规则：

1. 按 step 顺序扫描；遇到用户输入且内容包含 `Model Selection` 时，取 ` to ` 之后、`.`、换行或反引号之前的显示名。
2. 后续规划响应继承最近一次选择。
3. 响应行自身有非空 `model` 时优先使用。
4. 显示名转基础 ID：`Gemini 3.6 Flash (High)` → `gemini-3.6-flash`，`Gemini 4 Pro (Low)` → `gemini-4-pro`；无空格的值视为已经是 ID。
5. 档位后缀 `-xhigh`、`-high`、`-medium`、`-low`、`-max`、`-trial`、`-tiered`、`-n` 不进入聚合模型键。
6. `Orchestrator Carbon/Argon/Neon` 是模式标签，不是可计价的公开模型：保留原始显示名作为模型键，参与模型用量与请求日志，不参与计价。
7. `gemini-api` 是入口标签，不参与模型归属。
8. 完全没有模型标签的旧版会话计入“未标注模型”，参与 Token 总量，不参与计价。

<a id="project-attribution"></a>
### 3.3 工程归属

- 可选读取 `conversation_summaries.db` 的 `conversation_id` 与 `workspace_uris`。
- `workspace_uris` 是 JSON 数组，取第一个 `file://` URI 转路径，再做百分号解码，只保留目录名。
- 只存目录名，不存完整路径。
- summaries 数据库缺失、锁定或缺少列时 `project` 为空，不影响用量与 Token 统计。
- 不读取 `title`、`preview` 或会话正文。

<a id="chapter-4"></a>
## 4. 数据生命周期

<a id="cache"></a>
### 4.1 缓存与重读

Antigravity 使用按文件缓存，当前版本为 `3`，位于采集缓存目录的 `antigravity` 子目录。缓存条目记录：

- 文件 `mtime_ns`、`size`、设备号与 inode；
- 生成缓存时的时区（时区影响 ISO 时间戳换算，时区变化时整体重建）；
- 每个 step 的类型、状态、时间戳、模型、选择显示名与四类 Token；
- 不保存 content、thinking 或工具调用内容。

文件元数据未变化时直接复用缓存；变化时整文件重读并重建 step 表，不维护字节偏移。读取失败时不写空条目，保留旧缓存并在下一轮重试。缓存文件权限 `0600`，与现有采集缓存同级。超过 30 天未更新且不再被任何现存 transcript 引用的缓存文件会被清理。

原生计时来自 `conversations/<session-id>.db`：只读打开，先按 `steps.idx` 的 metadata 找到 generation，再从 `gen_metadata` 读取首字与总耗时。只为本轮需要且位于请求日志 30 天窗口内的 step 打开原生库；缺失、锁定或解析失败时忽略，请求行仍保留 Token 与 `—` 速度。

<a id="request-log"></a>
### 4.2 请求日志联动

每个计入的完成响应同时产出请求行：

- `request_key = sha256("antigravity-request:" + session_id + ":" + step_index)` 截断 128 位；
- `model` 为归一化基础 ID；无法归一化时回退原始显示名；
- `raw_model` 为显示名，如 `Orchestrator (Neon)`；
- Token 与聚合口径完全相同；
- 原生库可用时写入 `latency_ms` 与 `first_token_ms`，不可用时为 `NULL`。

请求日志只接收 `REQUEST_LOG_AGENT_IDS` 内的来源，Antigravity 已在首批范围内。

<a id="chapter-5"></a>
## 5. 一致性与兼容

**状态与 note**：

| 场景 | 状态 | note |
|---|---|---|
| 两个根都不存在 | `not_found` | 未发现会话记录 |
| 有完成响应且有 Token | `ok` | Antigravity CLI/IDE 本机会话聚合 |
| 只有旧版 CLI 无 Token 行 | `ok` | 会话未记录 Token，未计入用量 |
| 没有完成响应 | `ok` | 未发现可计量的完成响应 |
| 部分响应未记录 Token | `ok` | N 个完成响应未记录 Token，已跳过 |
| 双根重复会话 | `ok` | N 个会话在 CLI/IDE 多根出现，已按 step 合并 |
| 副本内容不同 | `ok` | N 个会话副本存在差异，已取较新 step |
| 文件读取失败 | `ok` | N 个会话读取失败，已跳过 |
| 解析故障 | `error` | `LOCAL_SOURCE_SCHEMA_INCOMPATIBLE` |

**注册位置**：Collector 的 Agent 规格表新增第 11 项，扫描任务新增 Antigravity 作业；macOS 与 Windows 的品牌色阶、图标与欢迎向导探测根同步；请求日志 Agent 白名单包含 `antigravity`。价格表按基础模型 ID 匹配 Gemini 3.x/4.x 条目；没有对应条目时费用为 `NULL`，界面显示“未计价”，不估算。

**兼容性**：旧版 CLI 只写会话、不写 Token 时仍可能被发现，但不产生用量；Antigravity 升级改变 transcript 字段或路径时，解析失败按来源诊断保留，已在库中的请求行与聚合历史不回滚。

<a id="chapter-6"></a>
## 6. 场景推演

**正常计量**：IDE 根下某 session 有 12 个 step。第 1 个用户输入记录 `Model Selection ... to Gemini 3.6 Flash (High)`，第 2 个规划响应 `DONE`，Token 为 input 2239、output 723、cache_read 15474。解析器把模型归一为 `gemini-3.6-flash`，生成一条用量贡献与一条请求行；工程从 summaries 取到 `Bruce`。原生库可用时请求行同时写入首字与总耗时，请求日志页面显示估算速度。

**双根合并**：同一 session 同时存在于 CLI 与 IDE。CLI 的 step 5 时间较早，IDE 的 step 5 时间较晚且 Token 更完整。合并保留 IDE 的 step 5，其余 step 按各自来源保留；note 提示“1 个会话在 CLI/IDE 多根出现，已按 step 合并”。用量不重复。

**旧版无 Token**：会话存在完成响应，但 transcript 没有 Token 字段。解析后 `token_rows = 0`、`saw_completed > 0`，Agent 状态仍为 `ok`，note 说明“会话未记录 Token，未计入用量”。界面不显示虚假的零费用记录。

**Orchestrator 标签**：用户输入记录 `Orchestrator (Neon)`，后续响应没有可比价的公开模型 ID。模型键保留 `Orchestrator (Neon)`，参与模型用量与请求日志，但价卡不命中，费用为 `NULL`，详情显示“未计价”。

最后更新：2026-12-14
