# `provider_brand` 模块功能点与测试草稿

> **module**: provider_brand ｜ **type**: draft ｜ **updated_at**: 2026-12-29 ｜ **status**: active

## 1. 来源与模块边界

- **源文档路径**：`docs/devel/design/06-Agent用量分析与Token统计工作台.md`、`docs/devel/design/08-跨端共享策略核心.md`（规则 7 品牌与 Agent 色阶注册表，C263/C268）、`docs/assets/provider-icons/SOURCES.json`
- **目标源码路径**：`scripts/gen-provider-glyphs.mjs`（`--dump-json` 输出与 `ProviderBrandGlyphData.swift` 同源的归一化图形）、`config/brand-registry.json`、`apps/macos/Sources/BruceAppCore/BrandRegistryGenerated.swift` 与 `core/collector/crates/collector-policy/src/provider_registry_generated.rs`（由 `scripts/gen-brand-registry.mjs` 生成）、`tests/fixtures/agent-brand-parity/cases.json`
- **存量测试备份**：`_test_anything_backup/original_tests/tests/fixtures/agent-brand-parity/`（已回填至新 `tests/fixtures/`）
- **模块职责边界**：品牌身份数据：图形几何表、Agent/模型身份覆盖，以及品牌注册表（色阶、Agent 档位、provider 前缀归一、展示名、状态词/灯色）的 JSON 与生成产物一致性。不覆盖 Swift `AgentBrandPalette` 的渲染。

## 2. 功能点拆解清单 (Functional Points)

| 功能点 ID | 功能名称 | 触发与输入约束 | 预期行为与输出 | 边界与异常规则 | 来源定位 |
|---|---|---|---|---|---|
| `FP-provider_brand-01` | Agent 身份覆盖 | `agent-brand-parity.agents[].glyph` | 每个已登记 glyph ID 都存在于图形表 | 缺失即徽章缺图 | `scripts/gen-provider-glyphs.mjs`；design/06 |
| `FP-provider_brand-02` | 模型身份覆盖 | `agent-brand-parity.models[].glyph` | 同上，模型映射的 glyph ID 也必须在表内 | 未知 glyph 不生成假图标 | 同上 |
| `FP-provider_brand-03` | 几何结构合法 | 遍历 glyph 表 | 每项含非空 `viewBox` 字符串与 `shapes` 数组；每个 shape 的 `d` 非空、`opacity` 为有限数；只有 `googleOne` 带四条官方色值 | 空 shapes 或空路径视为生成损坏 | `scripts/gen-provider-glyphs.mjs` |
| `FP-provider_brand-04` | 未知身份回退 | `unknownAgents` / `unknownModels` | 未登记身份不得出现在 glyph 表中 | 出现即为误映射 | `agent-brand-parity.cases.json` |
| `FP-provider_brand-05` | 注册表生成产物一致 | `config/brand-registry.json` 与两份生成产物 | Swift 产物含 `schemaVersion`、全部 Agent 档位、色值与前缀；策略 crate 产物含全部前缀 | 任一缺失即说明手改了生成物或未重新生成 | design/08 规则 7；`scripts/gen-brand-registry.mjs` |
| `FP-provider_brand-06` | 注册表结构边界 | 遍历注册表各分区 | Nothing 深浅色阶各 5 阶合法 hex；Agent 档位为 0–4 整数且覆盖全部已知 agent；`providerPrefixes` 非空且唯一；展示名/状态词非空、状态灯色映射完整 | 空数组、重复前缀、越界档位视为注册表损坏 | `config/brand-registry.json` |

## 3. 候选测试点分流

### 3.1 单元测试候选 (`u_`)

| 候选编号 | 关联功能点 | 场景维度 (`normal`/`boundary`/`exception`) | 候选测试描述 | 来源类型 |
|---|---|---|---|---|
| `CAND-U-01` | `FP-provider_brand-01` | `normal` | 全部 Agent 的 glyph ID 均存在 | `legacy_tests` |
| `CAND-U-02` | `FP-provider_brand-02` | `normal` | 全部模型映射的 glyph ID 均存在 | `legacy_tests` |
| `CAND-U-03` | `FP-provider_brand-03` | `boundary` | 所有 glyph 的 `viewBox` 与 `shapes` 结构合法 | `docs` |
| `CAND-U-04` | `FP-provider_brand-04` | `exception` | `unknown-agent`/`windsurf`/`qwen3-coder` 等未登记身份不在表中 | `legacy_tests` |
| `CAND-U-05` | `FP-provider_brand-05` | `normal` | 两份生成产物包含 `config/brand-registry.json` 的档位、色值与前缀 | `docs` |
| `CAND-U-06` | `FP-provider_brand-06` | `boundary` | 色阶 5 阶、档位 0–4、前缀唯一、状态词/灯色映射完整 | `docs` |

### 3.2 性能基准候选 (`b_`)

| 候选编号 | 关联功能点 | 性能热点原因 | 计划负载规模 | 关注指标 |
|---|---|---|---|---|
| `CAND-B-01` | `FP-provider_brand-01` | 工作台逐行渲染时按 Agent/模型键查表 | 19 个键 × 20,000 轮 | `ops/sec`, `ns/op` |

## 4. 待确认与实现差异 (Gaps)

| 差异编号 | 涉及功能点 | 差异类型 (`unimplemented`/`conflict`/`missing_data`) | 详细说明与处置方式 |
|---|---|---|---|
| `GAP-provider_brand-01` | `FP-provider_brand-01` | `missing_data` | 生成器 `scripts/gen-provider-glyphs.mjs` 的输出与 `docs/assets/provider-icons/SOURCES.json` 的许可证台账需人工复核；本模块只校验结构一致性与身份覆盖 |
| `GAP-provider_brand-02` | `FP-provider_brand-05` | `missing_data` | Rust 与 Swift 生成产物不在 Node 内执行，本模块只核对文本内容；完整一致性由 `verify-local` 的 `--check` 保证，未知身份的 FNV-1a 64 散列由各端单测覆盖 |
