# `quota_policy_contract` 模块测试计划

> **module**: quota_policy_contract ｜ **type**: module_plan ｜ **updated_at**: 2026-12-14 ｜ **status**: active

## 1. 功能点 ↔ 用例 ID ↔ 源码符号 双向追溯矩阵

| 功能点 ID | 用例 ID | 类型 (`u_`/`b_`) | 场景/负载分类 | 目标源码文件与函数签名 | 对应测试代码位置 | 优先级 | 状态 |
|---|---|---|---|---|---|---|---|
| `FP-quota_policy_contract-01` | `UT-quota_policy_contract-001` | `u_` | `normal` | `tests/fixtures/quota-policy-parity/cases.json` :: `cases[].expected` | `tests/unit/u_quota_policy_contract.test.mjs :: test_ut_quota_policy_contract_001_quota_cases_structure` | P0 | `active` |
| `FP-quota_policy_contract-02` | `UT-quota_policy_contract-002` | `u_` | `exception` | 同上 :: `enabledProviders` ⊆ 校验 | `tests/unit/u_quota_policy_contract.test.mjs :: test_ut_quota_policy_contract_002_provider_set_consistency` | P0 | `active` |
| `FP-quota_policy_contract-03` | `UT-quota_policy_contract-003` | `u_` | `normal` | `tests/fixtures/quota-carry-over-parity/cases.json` :: `previous/current/expected` | `tests/unit/u_quota_policy_contract.test.mjs :: test_ut_quota_policy_contract_003_carry_over_structure` | P1 | `active` |
| `FP-quota_policy_contract-04` | `UT-quota_policy_contract-004` | `u_` | `boundary` | `tests/fixtures/refresh-policy-parity/cases.json` :: `boundaryIds/boundaryWake/backoff` | `tests/unit/u_quota_policy_contract.test.mjs :: test_ut_quota_policy_contract_004_refresh_boundary_types` | P1 | `active` |
| `FP-quota_policy_contract-05` | `UT-quota_policy_contract-005` | `u_` | `normal` | `tests/fixtures/quota-alert-state-parity/cases.json` :: `steps[].expected` 与窗口身份 | `tests/unit/u_quota_policy_contract.test.mjs :: test_ut_quota_policy_contract_005_alert_state_structure` | P0 | `active` |
| `FP-quota_policy_contract-01` | `BM-quota_policy_contract-001` | `b_` | `hotspot` | 四份夹具 :: 加载+结构校验 | `tests/benchmark/b_quota_policy_contract.bench.mjs :: bench_bm_quota_policy_contract_001_fixture_validation` | P2 | `active` |

### 场景选择与剩余风险

| 功能点 | 优先级依据 | 适用场景及 UT 编号 | 未覆盖项、原因与后续验证 |
|---|---|---|---|
| `FP-quota_policy_contract-01` / `02` | 门禁输入损坏会让双端同时误判 | 正常结构 + provider 子集（UT-001/002） | 门禁算法结果由 Rust/Swift 对拍 |
| `FP-quota_policy_contract-03` / `04` | 回填与边界唤醒依赖裁判输入完整 | 正常结构 + 时间戳边界（UT-003/004） | 算法语义不在 Node 侧复刻 |
| `FP-quota_policy_contract-05` | 预警状态机是 T28–T32 的唯一裁判，身份键或事件数组漂移会让双端静默分歧 | 正常结构（UT-005） | 档位跃迁与去重结果由 Rust `alert_parity.rs` 与 Swift Harness 执行 |

## 2. 模块夹具与 Mock 策略

- **数据夹具**：`tests/fixtures/quota_policy_contract_fixtures.json`（`_meta` + 三份夹具的路径与期望条数）
- **共享对拍夹具**：`tests/fixtures/{quota-policy-parity,quota-carry-over-parity,refresh-policy-parity}/`（原路径保留）
- **Mock 边界**：不调用 Rust/Swift 策略实现；策略语义由原生测试对拍，本模块只校验裁判输入契约。
