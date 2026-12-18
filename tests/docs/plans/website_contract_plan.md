# `website_contract` 模块测试计划

> **module**: website_contract ｜ **type**: module_plan ｜ **updated_at**: 2026-12-14 ｜ **status**: active

## 1. 功能点 ↔ 用例 ID ↔ 源码符号 双向追溯矩阵

| 功能点 ID | 用例 ID | 类型 (`u_`/`b_`) | 场景/负载分类 | 目标源码文件与函数签名 | 对应测试代码位置 | 优先级 | 状态 |
|---|---|---|---|---|---|---|---|
| `FP-website_contract-01` | `UT-website_contract-001` | `u_` | `normal` | `website/js/data.js :: window.BRUCE_DATA.sources` | `tests/unit/u_website_contract.test.mjs :: test_ut_website_contract_001_sources_and_assets` | P0 | `active` |
| `FP-website_contract-02` | `UT-website_contract-002` | `u_` | `boundary` | `website/index.html :: 占位符与关键锚点` | `tests/unit/u_website_contract.test.mjs :: test_ut_website_contract_002_build_placeholders_and_anchors` | P0 | `active` |
| `FP-website_contract-03` | `UT-website_contract-003` | `u_` | `normal` | `website/js/{panel,analysis,egress}.js :: 主题变量与图形` | `tests/unit/u_website_contract.test.mjs :: test_ut_website_contract_003_restraint_and_orbit_gauge` | P1 | `active` |
| `FP-website_contract-04` | `UT-website_contract-004` | `u_` | `boundary` | `website/css/*.css` + `js/{panel,site,egress,analysis}.js :: 连续过渡与持久骨架` | `tests/unit/u_website_contract.test.mjs :: test_ut_website_contract_004_continuous_transitions_and_skeletons` | P1 | `active` |
| `FP-website_contract-05` | `UT-website_contract-005` | `u_` | `normal` | `website/index.html :: .masthead__icon-link` | `tests/unit/u_website_contract.test.mjs :: test_ut_website_contract_005_masthead_pages_link` | P1 | `active` |
| `FP-website_contract-06` | `UT-website_contract-006` | `u_` | `boundary` | `website/css/{panel,site}.css` + `js/panel.js :: 380pt 比例体系` | `tests/unit/u_website_contract.test.mjs :: test_ut_website_contract_006_380pt_ratio_system` | P0 | `active` |
| `FP-website_contract-02` | `BM-website_contract-001` | `b_` | `hotspot` | `website/index.html` + `js/data.js :: 契约标记扫描` | `tests/benchmark/b_website_contract.bench.mjs :: bench_bm_website_contract_001_source_contract_scan` | P2 | `active` |

### 场景选择与剩余风险

| 功能点 | 优先级依据 | 适用场景及 UT 编号 | 未覆盖项、原因与后续验证 |
|---|---|---|---|
| `FP-website_contract-01` | 数据源名录和图标是页面事实一致性的一部分，缺资产即线上破图 | 正常覆盖（UT-001） | 图标与 `docs/assets/provider-icons/` 的逐字节一致由 `scripts/check-site-sync.mjs` 负责 |
| `FP-website_contract-02` | 占位符写死会把版本/大小固化进源码 | 边界（UT-002） | 注入成功与否需真实构建，见 `GAP-website_contract-01` |
| `FP-website_contract-03` / `04` | 去 AI 腔与连续动效是 C244/C245 的硬要求 | 正常 + 边界（UT-003/004） | 动效观感与录制检查不在 Node 断言内 |
| `FP-website_contract-05` | 顶栏个人站点入口是 C247 的明确验收点 | 正常（UT-005） | 外链可达性不发起网络请求 |
| `FP-website_contract-06` | 380pt 是 C275/C276 的设计基线，残留 440 即回归 | 边界（UT-006） | 像素级比例与断点由截图/响应式工具覆盖 |

## 2. 模块夹具与 Mock 策略

- **数据夹具**：`tests/fixtures/website_contract_fixtures.json`（`_meta` + 站点根路径、期望名录数、占位符/锚点清单、禁用词与关键类名）
- **共享对拍夹具**：无；官网契约直接读取 `website/` 源码与静态资源
- **Mock 边界**：不启动浏览器、不运行 `build-site.mjs`、不访问 GitHub Release；仅用 `node:fs` 只读源码并用 `node:vm` 执行 `data.js`。
