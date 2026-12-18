# `provider_brand` 模块测试计划

> **module**: provider_brand ｜ **type**: module_plan ｜ **updated_at**: 2026-12-14 ｜ **status**: active

## 1. 功能点 ↔ 用例 ID ↔ 源码符号 双向追溯矩阵

| 功能点 ID | 用例 ID | 类型 (`u_`/`b_`) | 场景/负载分类 | 目标源码文件与函数签名 | 对应测试代码位置 | 优先级 | 状态 |
|---|---|---|---|---|---|---|---|
| `FP-provider_brand-01` | `UT-provider_brand-001` | `u_` | `normal` | `apps/win/src/provider-brand.js :: window.BRUCE_PROVIDER_GLYPHS` | `tests/unit/u_provider_brand.test.mjs :: test_ut_provider_brand_001_agent_glyph_coverage` | P0 | `active` |
| `FP-provider_brand-02` | `UT-provider_brand-002` | `u_` | `normal` | 同上 :: `agent-brand-parity.models[].glyph` | `tests/unit/u_provider_brand.test.mjs :: test_ut_provider_brand_002_model_glyph_coverage` | P0 | `active` |
| `FP-provider_brand-03` | `UT-provider_brand-003` | `u_` | `boundary` | 同上 :: `{vb, shapes}` 结构 | `tests/unit/u_provider_brand.test.mjs :: test_ut_provider_brand_003_glyph_geometry_integrity` | P1 | `active` |
| `FP-provider_brand-04` | `UT-provider_brand-004` | `u_` | `exception` | 同上 :: `unknownAgents/unknownModels` | `tests/unit/u_provider_brand.test.mjs :: test_ut_provider_brand_004_unknown_identity_absent` | P1 | `active` |
| `FP-provider_brand-05` | `UT-provider_brand-005` | `u_` | `normal` | `apps/win/src/brand-registry.generated.js :: window.BRUCE_BRAND_REGISTRY` ↔ `config/brand-registry.json` | `tests/unit/u_provider_brand.test.mjs :: test_ut_provider_brand_005_registry_generated_parity` | P0 | `active` |
| `FP-provider_brand-06` | `UT-provider_brand-006` | `u_` | `boundary` | `brand-registry.generated.js :: nothingRamp / agentTiers / providerPrefixes / statusLabels / statusTones` | `tests/unit/u_provider_brand.test.mjs :: test_ut_provider_brand_006_registry_structure` | P1 | `active` |
| `FP-provider_brand-07` | `UT-provider_brand-007` | `u_` | `normal` | `brand-registry.generated.js :: utf8Bytes / fnv1a64` | `tests/unit/u_provider_brand.test.mjs :: test_ut_provider_brand_007_fnv1a64_utf8` | P0 | `active` |
| `FP-provider_brand-01` | `BM-provider_brand-001` | `b_` | `hotspot` | 同上 :: glyph 键查表 | `tests/benchmark/b_provider_brand.bench.mjs :: bench_bm_provider_brand_001_lookup` | P2 | `active` |

### 场景选择与剩余风险

| 功能点 | 优先级依据 | 适用场景及 UT 编号 | 未覆盖项、原因与后续验证 |
|---|---|---|---|
| `FP-provider_brand-01` / `02` | 双端徽章一旦漂移即出现错图标 | 正常覆盖（UT-001/002） | 资产位图渲染由各端原生测试覆盖 |
| `FP-provider_brand-03` | 生成器改坏几何会白屏 | 边界结构（UT-003） | SVG path 语义不校验，只校验结构 |
| `FP-provider_brand-04` | 误映射会把未知身份画成假图标 | 异常输入（UT-004） | 未知散列落档由设计 08 规则 7 的三端实现覆盖 |
| `FP-provider_brand-05` | 手改生成物或忘记重跑生成器是三端漂移的入口 | 正常一致性（UT-005） | Rust/Swift 生成产物见 `GAP-provider_brand-02`，由 `verify-local` 的 `--check` 兜底 |
| `FP-provider_brand-06` | 注册表结构越界会让消费端运行时崩溃 | 边界（UT-006） | 颜色可访问性对比度不做门槛 |
| `FP-provider_brand-07` | 未知 agent 的散列决定其色阶档位，UTF-16/32-bit 漂移会让三端同身份不同色 | 正常向量（UT-007） | Rust/Swift 端散列实现不在 Node 内执行，靠共享规则与各端单测 |

## 2. 模块夹具与 Mock 策略

- **数据夹具**：`tests/fixtures/provider_brand_fixtures.json`（`_meta` + 期望 glyph 键集合 + 注册表 JSON/生成物路径）
- **共享对拍夹具**：`tests/fixtures/agent-brand-parity/cases.json`（原路径保留）
- **Mock 边界**：使用 `node:vm` 在隔离上下文中执行生成文件，仅提供空 `window`，不加载 DOM 或 Tauri。
