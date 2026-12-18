# 全量测试综合报告 (`all_report`)

> **module**: global ｜ **type**: all_report ｜ **run_id**: 20261214_105601 ｜ **updated_at**: 2026-12-14 ｜ **status**: passed

## 1. 双轨执行总览

| 测试轨道 | 运行状态 | 退出码 | 用例总数 | 通过 / 完成 | 失败 / 退化 | 耗时 | 详细报告 |
|---|---|---|---|---|---|---|---|
| 单元测试 (`unittest`) | `passed` | `0` | 32 | 32 | 0 | 325.79 ms | [u_report_latest.md](u_report_latest.md) |
| 基准测试 (`benchmark`) | `completed` | `0` | 7 | 7 | 0 | 1396.25 ms | [b_report_latest.md](b_report_latest.md) |

## 2. 模块健康度矩阵

| 模块 (`module`) | 单测通过率 | 基准核心吞吐 (`ops/sec`) | 行覆盖率 | 未实现/待补项 (`Gaps`) | 综合评估 |
|---|---|---|---|---|---|
| `pricing_catalog` | 4/4 | `13845.3` (`BM-pricing_catalog-001`) | N/A | 2 | 单测全通过，基准完成；覆盖率未采集，剩余风险见 draft Gaps |
| `pricing_presentation` | 5/5 | `11920683.4` (`BM-pricing_presentation-001`) | N/A | 2 | 单测全通过，基准完成；覆盖率未采集，剩余风险见 draft Gaps |
| `artifact_contract` | 5/5 | `94833.5` (`BM-artifact_contract-001`) | N/A | 2 | 单测全通过，基准完成；覆盖率未采集，剩余风险见 draft Gaps |
| `quota_policy_contract` | 5/5 | `238312.8` (`BM-quota_policy_contract-001`) | N/A | 1 | 单测全通过，基准完成；覆盖率未采集，剩余风险见 draft Gaps |
| `provider_brand` | 7/7 | `86528935` (`BM-provider_brand-001`) | N/A | 2 | 单测全通过，基准完成；覆盖率未采集，剩余风险见 draft Gaps |
| `website_contract` | 6/6 | `2271.5` (`BM-website_contract-001`) | N/A | 2 | 单测全通过，基准完成；覆盖率未采集，剩余风险见 draft Gaps |

## 3. 本次运行信息

- **运行批次**：`20261214_105601`（执行时间：`2026-12-14T10:56:01+08:00`，范围：`all`）
- **单测命令**：`TMPDIR=tests/tmp node --test tests/unit/*.test.mjs`
- **基准命令**：`TMPDIR=tests/tmp node tests/benchmark/b_run_all.bench.mjs`
- **状态文件**：`tests/.state/last_run.json`
