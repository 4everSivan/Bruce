# `website_contract` 模块性能基准规格 (`b_website_contract_cases`)

> **module**: website_contract ｜ **type**: benchmark_cases ｜ **updated_at**: 2026-12-14 ｜ **status**: active

## 1. 基准测试用例总表

| 用例 ID | 基准名称 | 关联功能点 | 目标源码符号 | 负载规模 | 核心采集指标 | 绑定基准函数 | 状态 |
|---|---|---|---|---|---|---|---|
| `BM-website_contract-001` | 官网源码契约扫描 | `FP-website_contract-02` | `website/index.html` + `website/js/data.js` | 2,000 轮占位符/锚点/名录校验 | `ops/sec`, `us/op` | `bench_bm_website_contract_001_source_contract_scan` | `active` |

## 2. 基准规格详情

### BM-website_contract-001: 官网源码契约扫描

- **关联功能点与热点说明**：`FP-website_contract-02`；`check-site-sync`、构建前门禁与本地验证都会读取并校验官网源码契约，HTML 与数据脚本体积增长会拖慢每次校验。
- **目标符号**：`website/index.html :: 占位符/锚点扫描`、`website/js/data.js :: 数据源名录解析`
- **负载规模（Workload）**：仓库内 `index.html`（约 60 KB）与 `data.js`（约 8 KB）各 2,000 轮校验。
- **预热与迭代策略**：100 次预热后固定 2,000 轮采样；计时区间只含 `includes`/`match` 扫描与名录计数，结果在计时外断言。
- **采集指标与基线阈值**：`ops/sec`、`us/op`；回归阈值沿用 `tests/.state/config.json` 的 15%。首次运行记录基线。
