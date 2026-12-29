# `provider_brand` 模块测试计划

> **module**: provider_brand ｜ **type**: module_plan ｜ **updated_at**: 2026-12-29 ｜ **status**: active

## 1. 功能点 ↔ 用例 ID ↔ 源码符号 双向追溯矩阵

| 功能点 ID | 用例 ID | 类型 (`u_`/`b_`) | 场景/负载分类 | 目标源码文件与函数签名 | 对应测试代码位置 | 优先级 | 状态 |
|---|---|---|---|---|---|---|---|
| `FP-provider_brand-01` | `UT-provider_brand-001` | `u_` | `normal` | `scripts/gen-provider-glyphs.mjs --dump-json` | `tests/unit/u_provider_brand.test.mjs :: test_ut_provider_brand_001_agent_glyph_coverage` | P0 | `active` |
| `FP-provider_brand-02` | `UT-provider_brand-002` | `u_` | `normal` | 同上 :: `agent-brand-parity.models[].glyph` | `tests/unit/u_provider_brand.test.mjs :: test_ut_provider_brand_002_model_glyph_coverage` | P0 | `active` |
| `FP-provider_brand-03` | `UT-provider_brand-003` | `u_` | `boundary` | 同上 :: `{viewBox, shapes}` 结构 | `tests/unit/u_provider_brand.test.mjs :: test_ut_provider_brand_003_glyph_geometry_integrity` | P1 | `active` |
| `FP-provider_brand-04` | `UT-provider_brand-004` | `u_` | `exception` | 同上 :: `unknownAgents/unknownModels` | `tests/unit/u_provider_brand.test.mjs :: test_ut_provider_brand_004_unknown_identity_absent` | P1 | `active` |
| `FP-provider_brand-05` | `UT-provider_brand-005` | `u_` | `normal` | `config/brand-registry.json` ↔ `BrandRegistryGenerated.swift`、`provider_registry_generated.rs` | `tests/unit/u_provider_brand.test.mjs :: test_ut_provider_brand_005_registry_generated_parity` | P0 | `active` |
| `FP-provider_brand-06` | `UT-provider_brand-006` | `u_` | `boundary` | `config/brand-registry.json :: nothingRamp / agentTiers / providerPrefixes / statusLabels / statusTones` | `tests/unit/u_provider_brand.test.mjs :: test_ut_provider_brand_006_registry_structure` | P1 | `active` |
| `FP-provider_brand-01` | `BM-provider_brand-001` | `b_` | `hotspot` | 同上 :: glyph 键查表 | `tests/benchmark/b_provider_brand.bench.mjs :: bench_bm_provider_brand_001_lookup` | P2 | `active` |

### 场景选择与剩余风险

| 功能点 | 优先级依据 | 适用场景及 UT 编号 | 未覆盖项、原因与后续验证 |
|---|---|---|---|
| `FP-provider_brand-01` / `02` | 图形缺失或错配即出现错图标 | 正常覆盖（UT-001/002） | 位图与徽章渲染由 Swift 渲染基线覆盖 |
| `FP-provider_brand-03` | 生成器改坏几何会白屏 | 边界结构（UT-003） | SVG path 语义不校验，只校验结构 |
| `FP-provider_brand-04` | 误映射会把未知身份画成假图标 | 异常输入（UT-004） | 未知身份的散列落档由 Rust 与 Swift 单测覆盖 |
| `FP-provider_brand-05` | 手改生成物或忘记重跑生成器会造成漂移 | 正常一致性（UT-005） | 只核对文本内容，见 `GAP-provider_brand-02`，由 `verify-local` 的 `--check` 兜底 |
| `FP-provider_brand-06` | 注册表结构越界会让消费端运行时崩溃 | 边界（UT-006） | 颜色可访问性对比度不做门槛 |

## 2. 模块夹具与 Mock 策略

- **数据夹具**：`tests/fixtures/provider_brand_fixtures.json`（`_meta` + 期望 glyph 键集合 + 注册表 JSON/生成物路径）
- **共享对拍夹具**：`tests/fixtures/agent-brand-parity/cases.json`（原路径保留）
- **Mock 边界**：无 Mock；以子进程运行生成器的 `--dump-json`，只读取输出，不写文件。
