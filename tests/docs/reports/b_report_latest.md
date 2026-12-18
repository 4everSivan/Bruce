# 性能基准测试报告 (`b_report`)

> **module**: global ｜ **type**: benchmark_report ｜ **run_id**: 20261214_105601 ｜ **updated_at**: 2026-12-14 ｜ **status**: completed

## 1. 运行环境与执行概览

- **运行环境**：`Darwin 27.2.0 arm64, Node.js v25.2.1`
- **执行命令**：`TMPDIR=tests/tmp node tests/benchmark/b_run_all.bench.mjs`
- **退出码（Exit Code）**：`0`（总耗时：`1396.25 ms`）

## 2. 性能基准核心指标表

| 基准 ID | 所属模块 | 负载规模 | 采样轮次 | 平均耗时 | P99 延迟 | 吞吐量 (`ops/sec`) | 内存分配 | 较上次变化 (`Δ%`) |
|---|---|---|---|---|---|---|---|---|
| `BM-pricing_catalog-001` | `pricing_catalog` | 107 models / 25 KB catalog | 5000 | 72.227 µs/op | n/a | 13845.3 | n/a | baseline |
| `BM-pricing_presentation-001` | `pricing_presentation` | 13 stages x 2000 rounds | 26000 | 0.084 µs/op | n/a | 11920683.4 | n/a | baseline |
| `BM-pricing_presentation-002` | `pricing_presentation` | 3 input shapes | 10000 | 0.353 µs/op | n/a | 2831391 | n/a | baseline |
| `BM-artifact_contract-001` | `artifact_contract` | valid agent-usage artifact | 5000 | 10.545 µs/op | n/a | 94833.5 | n/a | baseline |
| `BM-quota_policy_contract-001` | `quota_policy_contract` | 21 quota + 15 carry-over + refresh + 7 alert cases | 2000 | 4.196 µs/op | n/a | 238312.8 | n/a | baseline |
| `BM-provider_brand-001` | `provider_brand` | 18 glyph keys x 20000 rounds | 360000 | 0.012 µs/op | n/a | 86528935 | n/a | baseline |
| `BM-website_contract-001` | `website_contract` | index.html placeholders/anchors + data.js sources | 2000 | 440.247 µs/op | n/a | 2271.5 | n/a | baseline |

## 3. 热点分析与基线对比

- **比较依据**：`tests/.state/last_run.json` 此前不存在，本次是本套件首个基准批次，全部指标记为 `baseline`；后续批次按同一 BM ID、同一负载与单位比较，回归阈值取 `tests/.state/config.json` 的 15%。
- **结果与限制**：7 个基准全部完成并产出实测值（exit 0）；P99 延迟与内存分配未由 `node:perf_hooks` 采集，记为 n/a；单次观测不构成跨机器绝对性能结论，`BM-website_contract-001` 每轮重建 vm 上下文，绝对吞吐低于纯字段校验属预期。
