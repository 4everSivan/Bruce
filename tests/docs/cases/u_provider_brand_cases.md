# `provider_brand` 模块单元测试规格 (`u_provider_brand_cases`)

> **module**: provider_brand ｜ **type**: unit_cases ｜ **updated_at**: 2026-12-14 ｜ **status**: active

## 1. 单元测试用例总表

| 用例 ID | 用例标题 | 关联功能点 | 场景类型 (`normal`/`boundary`/`exception`) | 目标源码符号 | 绑定测试函数 | 状态 |
|---|---|---|---|---|---|---|
| `UT-provider_brand-001` | Agent glyph 覆盖 | `FP-provider_brand-01` | `normal` | `provider-brand.js :: window.BRUCE_PROVIDER_GLYPHS` | `test_ut_provider_brand_001_agent_glyph_coverage` | `active` |
| `UT-provider_brand-002` | 模型 glyph 覆盖 | `FP-provider_brand-02` | `normal` | 同上 | `test_ut_provider_brand_002_model_glyph_coverage` | `active` |
| `UT-provider_brand-003` | 几何结构合法 | `FP-provider_brand-03` | `boundary` | 同上 :: `{vb, shapes}` | `test_ut_provider_brand_003_glyph_geometry_integrity` | `active` |
| `UT-provider_brand-004` | 未知身份不回退到假图标 | `FP-provider_brand-04` | `exception` | 同上 :: `unknownAgents/unknownModels` | `test_ut_provider_brand_004_unknown_identity_absent` | `active` |
| `UT-provider_brand-005` | 注册表生成产物一致 | `FP-provider_brand-05` | `normal` | `brand-registry.generated.js :: window.BRUCE_BRAND_REGISTRY` | `test_ut_provider_brand_005_registry_generated_parity` | `active` |
| `UT-provider_brand-006` | 注册表结构边界 | `FP-provider_brand-06` | `boundary` | 同上 :: `nothingRamp/agentTiers/providerPrefixes` | `test_ut_provider_brand_006_registry_structure` | `active` |
| `UT-provider_brand-007` | 未知身份散列与三端口径一致 | `FP-provider_brand-07` | `normal` | `brand-registry.generated.js :: utf8Bytes/fnv1a64` | `test_ut_provider_brand_007_fnv1a64_utf8` | `active` |

## 2. 用例规格详情

### UT-provider_brand-001: Agent glyph 覆盖

- **关联功能点**：`FP-provider_brand-01`（Agent 身份覆盖）
- **目标符号**：`apps/win/src/provider-brand.js :: window.BRUCE_PROVIDER_GLYPHS`
- **场景类型**：`normal`
- **前置条件与夹具**：`agent-brand-parity/cases.json` 的 `agents`；用 `node:vm` 加载生成文件
- **输入参数（Given / When）**：9 个 agent 的 `glyph`
- **预期结果与断言（Then）**：
  1. 每个非空 `glyph` 都是 glyph 表的键
  2. 表内条目数为 11
  3. 缺键时断言失败并带出 agent id

### UT-provider_brand-002: 模型 glyph 覆盖

- **关联功能点**：`FP-provider_brand-02`（模型身份覆盖）
- **目标符号**：同上
- **场景类型**：`normal`
- **前置条件与夹具**：`agent-brand-parity/cases.json` 的 `models`
- **输入参数（Given / When）**：10 个模型的 `glyph`
- **预期结果与断言（Then）**：
  1. 每个非空 `glyph` 都是 glyph 表的键
  2. 模型映射与 agent 映射使用同一张表

### UT-provider_brand-003: 几何结构合法

- **关联功能点**：`FP-provider_brand-03`（几何结构合法）
- **目标符号**：`provider-brand.js :: {vb, shapes}`
- **场景类型**：`boundary`
- **前置条件与夹具**：`provider_brand_fixtures.json` 的期望键集合
- **输入参数（Given / When）**：遍历全部 glyph 条目
- **预期结果与断言（Then）**：
  1. `vb` 为非空字符串
  2. `shapes` 为非空数组
  3. 每个 shape 为 `[string, number]`，path 非空

### UT-provider_brand-004: 未知身份不回退到假图标

- **关联功能点**：`FP-provider_brand-04`（未知身份回退）
- **目标符号**：`unknownAgents/unknownModels`
- **场景类型**：`exception`
- **前置条件与夹具**：`agent-brand-parity/cases.json`
- **输入参数（Given / When）**：`unknown-agent`、`cursor`、`gemini-3-pro`、`qwen3-coder`
- **预期结果与断言（Then）**：
  1. 这些标识不得作为 glyph 表的键
  2. 查表返回 `undefined`，由调用方保留原色点

### UT-provider_brand-005: 注册表生成产物一致

- **关联功能点**：`FP-provider_brand-05`（注册表生成产物一致）
- **目标符号**：`apps/win/src/brand-registry.generated.js :: window.BRUCE_BRAND_REGISTRY` ↔ `config/brand-registry.json`
- **场景类型**：`normal`
- **前置条件与夹具**：`provider_brand_fixtures.json` 的 `brand_registry_path` 与 `brand_registry_generated_path`；`node:vm` 执行生成文件
- **输入参数（Given / When）**：`config/brand-registry.json` 与生成物 `window.BRUCE_BRAND_REGISTRY`
- **预期结果与断言（Then）**：
  1. 两侧 `schemaVersion` 均为 1 且相等
  2. `nothingRamp`、`agentTiers`、`providerPrefixes`、`providerDisplayNames`、`statusLabels`、`statusTones` 六个分区 `deepEqual`
  3. 生成物除两个散列辅助函数（`utf8Bytes`/`fnv1a64`）外不得出现额外分区，且这两个辅助函数可调用

### UT-provider_brand-006: 注册表结构边界

- **关联功能点**：`FP-provider_brand-06`（注册表结构边界）
- **目标符号**：`brand-registry.generated.js :: nothingRamp / agentTiers / providerPrefixes / providerDisplayNames / statusLabels / statusTones`
- **场景类型**：`boundary`
- **前置条件与夹具**：`config/brand-registry.json` 与生成物
- **输入参数（Given / When）**：遍历各分区
- **预期结果与断言（Then）**：
  1. `nothingRamp.dark` 与 `nothingRamp.light` 各 5 个合法 `#RRGGBB` 色值
  2. 每个 `agentTiers` 值为 0–4 的整数；`agent-brand-parity` 的全部 agent id 都在档位表中
  3. `providerPrefixes` 非空、`prefix` 唯一且非空、`provider` 非空，且每个 provider 都有展示名
  4. `providerDisplayNames` 与 `statusLabels` 值均非空
  5. `statusTones` 三个分组（`collection`/`collectionWithData`/`section`）的状态键都属于 `statusLabels`，灯色值 ∈ `{ok, warn, error, neutral}`

### UT-provider_brand-007: 未知身份散列与三端口径一致

- **关联功能点**：`FP-provider_brand-07`（未知身份散列跨端一致）
- **目标符号**：`apps/win/src/brand-registry.generated.js :: utf8Bytes / fnv1a64`
- **场景类型**：`normal`
- **前置条件与夹具**：生成物 `window.BRUCE_BRAND_REGISTRY`；已知向量来自 FNV-1a 64 规范
- **输入参数（Given / When）**：`""`、`"a"`、`"foobar"` 与多字节样本 `"中"`、`"😀"`、`"未知-agent"`
- **预期结果与断言（Then）**：
  1. `utf8Bytes(text)` 与 `TextEncoder().encode(text)` 逐字节相等
  2. `fnv1a64("")` = `0xcbf29ce484222325`、`fnv1a64("a")` = `0xaf63dc4c8601ec8c`、`fnv1a64("foobar")` = `0x85944171f73967e8`
  3. 返回值为 `bigint` 且落在 64 位无符号范围
  4. 不同身份（`claude-code` 与 `claude`）不得散列到同一值
