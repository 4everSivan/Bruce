# 单元测试执行报告 (`u_report`)

> **module**: global ｜ **type**: unit_report ｜ **run_id**: 20261214_105601 ｜ **updated_at**: 2026-12-14 ｜ **status**: passed

## 1. 执行概览

- **执行命令**：`TMPDIR=tests/tmp node --test tests/unit/*.test.mjs`
- **退出码（Exit Code）**：`0`
- **执行时间**：`2026-12-14T10:56:01+08:00`（总耗时：`325.79 ms`）

| 总用例数 | 通过 (Passed) | 失败 (Failed) | 跳过 (Skipped) | 通过率 | 行覆盖率 | 分支覆盖率 |
|---|---|---|---|---|---|---|
| 32 | 32 | 0 | 0 | 100.00% | N/A | N/A |

- 覆盖率未采集：`unit.coverage.status = not_supported`，JavaScript (Node.js 25, ESM) 不在首批覆盖率采集栈（Python / Go）内；覆盖率不参与本次判定。

## 2. 模块与用例执行明细

| 用例 ID | 所属模块 | 场景类型 | 绑定测试函数 | 状态 | 耗时 (ms) |
|---|---|---|---|---|---|
| `UT-pricing_catalog-001` | `pricing_catalog` | `normal` | `test_ut_pricing_catalog_001_schema_contract` | PASS | 1.891 |
| `UT-pricing_catalog-002` | `pricing_catalog` | `boundary` | `test_ut_pricing_catalog_002_unique_model_ids` | PASS | 0.374 |
| `UT-pricing_catalog-003` | `pricing_catalog` | `exception` | `test_ut_pricing_catalog_003_numeric_field_integrity` | PASS | 0.737 |
| `UT-pricing_catalog-004` | `pricing_catalog` | `normal` | `test_ut_pricing_catalog_004_updated_at_format` | PASS | 4.788 |
| `UT-pricing_presentation-001` | `pricing_presentation` | `normal` | `test_ut_pricing_presentation_001_copy_parity` | PASS | 2.340 |
| `UT-pricing_presentation-002` | `pricing_presentation` | `boundary` | `test_ut_pricing_presentation_002_current_catalog_subtitle` | PASS | 0.245 |
| `UT-pricing_presentation-003` | `pricing_presentation` | `normal` | `test_ut_pricing_presentation_003_sync_time_format` | PASS | 0.817 |
| `UT-pricing_presentation-004` | `pricing_presentation` | `normal` | `test_ut_pricing_presentation_004_stage_display_matrix` | PASS | 6.760 |
| `UT-pricing_presentation-005` | `pricing_presentation` | `boundary` | `test_ut_pricing_presentation_005_button_enablement` | PASS | 1.840 |
| `UT-artifact_contract-001` | `artifact_contract` | `normal` | `test_ut_artifact_contract_001_bucket_totals` | PASS | 1.224 |
| `UT-artifact_contract-002` | `artifact_contract` | `normal` | `test_ut_artifact_contract_002_model_breakdown_totals` | PASS | 0.112 |
| `UT-artifact_contract-003` | `artifact_contract` | `boundary` | `test_ut_artifact_contract_003_empty_artifact` | PASS | 1.041 |
| `UT-artifact_contract-004` | `artifact_contract` | `exception` | `test_ut_artifact_contract_004_partial_statuses` | PASS | 0.301 |
| `UT-artifact_contract-005` | `artifact_contract` | `exception` | `test_ut_artifact_contract_005_bridge_response_contract` | PASS | 6.558 |
| `UT-quota_policy_contract-001` | `quota_policy_contract` | `normal` | `test_ut_quota_policy_contract_001_quota_cases_structure` | PASS | 1.257 |
| `UT-quota_policy_contract-002` | `quota_policy_contract` | `exception` | `test_ut_quota_policy_contract_002_provider_set_consistency` | PASS | 0.143 |
| `UT-quota_policy_contract-003` | `quota_policy_contract` | `normal` | `test_ut_quota_policy_contract_003_carry_over_structure` | PASS | 0.387 |
| `UT-quota_policy_contract-004` | `quota_policy_contract` | `boundary` | `test_ut_quota_policy_contract_004_refresh_boundary_types` | PASS | 0.150 |
| `UT-quota_policy_contract-005` | `quota_policy_contract` | `normal` | `test_ut_quota_policy_contract_005_alert_state_structure` | PASS | 0.240 |
| `UT-provider_brand-001` | `provider_brand` | `normal` | `test_ut_provider_brand_001_agent_glyph_coverage` | PASS | 4.701 |
| `UT-provider_brand-002` | `provider_brand` | `normal` | `test_ut_provider_brand_002_model_glyph_coverage` | PASS | 2.454 |
| `UT-provider_brand-003` | `provider_brand` | `boundary` | `test_ut_provider_brand_003_glyph_geometry_integrity` | PASS | 0.434 |
| `UT-provider_brand-004` | `provider_brand` | `exception` | `test_ut_provider_brand_004_unknown_identity_absent` | PASS | 0.204 |
| `UT-provider_brand-005` | `provider_brand` | `normal` | `test_ut_provider_brand_005_registry_generated_parity` | PASS | 6.111 |
| `UT-provider_brand-006` | `provider_brand` | `boundary` | `test_ut_provider_brand_006_registry_structure` | PASS | 0.519 |
| `UT-provider_brand-007` | `provider_brand` | `normal` | `test_ut_provider_brand_007_fnv1a64_utf8` | PASS | 1.955 |
| `UT-website_contract-001` | `website_contract` | `normal` | `test_ut_website_contract_001_sources_and_assets` | PASS | 0.722 |
| `UT-website_contract-002` | `website_contract` | `boundary` | `test_ut_website_contract_002_build_placeholders_and_anchors` | PASS | 8.365 |
| `UT-website_contract-003` | `website_contract` | `normal` | `test_ut_website_contract_003_restraint_and_orbit_gauge` | PASS | 7.156 |
| `UT-website_contract-004` | `website_contract` | `boundary` | `test_ut_website_contract_004_continuous_transitions_and_skeletons` | PASS | 11.559 |
| `UT-website_contract-005` | `website_contract` | `normal` | `test_ut_website_contract_005_masthead_pages_link` | PASS | 0.485 |
| `UT-website_contract-006` | `website_contract` | `boundary` | `test_ut_website_contract_006_380pt_ratio_system` | PASS | 1.574 |

- **执行范围**：应测 32 条 UT，实际发现并执行 32 条（无参数化实例）；通过率分母 32。
- **未验证项**：无跳过、无未收集用例；覆盖率未采集（原因见第 1 节），其余已登记差异见各模块 draft 的 Gaps。

## 3. 失败与异常诊断

本次运行全部通过，无失败用例。

## 4. 未覆盖符号

未采集覆盖率（`unit.coverage.status = not_supported`，JavaScript 栈不在首批采集范围），因此没有未覆盖符号清单。
