# `website_contract` 模块测试计划

> **module**: website_contract ｜ **type**: module_plan ｜ **updated_at**: 2026-12-31 ｜ **status**: active

## 1. 功能点 ↔ 用例 ID ↔ 源码符号 双向追溯矩阵

| 功能点 ID | 用例 ID | 类型 (`u_`/`b_`) | 场景/负载分类 | 目标源码文件 | 对应测试代码位置 | 优先级 | 状态 |
|---|---|---|---|---|---|---|---|
| `FP-website_contract-01` | `UT-website_contract-001` | `u_` | `normal` | `website/js/data.js :: AGENTS / PLANS` | `tests/unit/u_website_contract.test.mjs` | P0 | `active` |
| `FP-website_contract-02` | `UT-website_contract-002` | `u_` | `boundary` | `website/index.html` | `tests/unit/u_website_contract.test.mjs` | P0 | `active` |
| `FP-website_contract-03` | `UT-website_contract-003` | `u_` | `normal` | `website/assets/panel/manifest.json` | `tests/unit/u_website_contract.test.mjs` | P0 | `active` |
| `FP-website_contract-04` | `UT-website_contract-004` | `u_` | `boundary` | `website/{index.html,css,js}` | `tests/unit/u_website_contract.test.mjs` | P1 | `active` |
| `FP-website_contract-05` | `UT-website_contract-005` | `u_` | `normal` | `website/index.html`、`website/css/base.css` | `tests/unit/u_website_contract.test.mjs` | P1 | `active` |
| `FP-website_contract-06` | `UT-website_contract-006` | `u_` | `boundary` | `website/assets/fonts/song.woff2` | `tests/unit/u_website_contract.test.mjs` | P0 | `active` |
| `FP-website_contract-07` | `UT-website_contract-007` | `u_` | `boundary` | `css/{chapters,desktop}.css`、`js/{chapters,scroll,panel}.js` | `tests/unit/u_website_contract.test.mjs` | P1 | `active` |
| `FP-website_contract-08` | `UT-website_contract-008` | `u_` | `exception` | `scripts/build-site.mjs` | `tests/unit/u_website_contract.test.mjs` | P0 | `active` |
| `FP-website_contract-09` | `UT-website_contract-009` | `u_` | `normal` | `website/js/gesture.js :: createGesture` | `tests/unit/u_website_gesture.test.mjs` | P0 | `active` |
| `FP-website_contract-09` | `UT-website_contract-010` | `u_` | `boundary` | `website/js/gesture.js :: createGesture` | `tests/unit/u_website_gesture.test.mjs` | P0 | `active` |
| `FP-website_contract-09` | `UT-website_contract-011` | `u_` | `normal` | `website/js/gesture.js :: createGesture` | `tests/unit/u_website_gesture.test.mjs` | P0 | `active` |
| `FP-website_contract-09` | `UT-website_contract-012` | `u_` | `boundary` | `website/js/gesture.js :: createGesture` | `tests/unit/u_website_gesture.test.mjs` | P1 | `active` |
| `FP-website_contract-02` | `BM-website_contract-001` | `b_` | `hotspot` | `website/index.html` + `js/data.js` | `tests/benchmark/b_website_contract.bench.mjs` | P2 | `active` |

### 剩余风险

| 功能点 | 未覆盖项、原因与后续验证 |
|---|---|
| `FP-website_contract-01` | 图标与源目录的逐字节一致由 `scripts/check-site-sync.mjs` 负责 |
| `FP-website_contract-03` | 画面内容是否仍与应用一致，须重新运行 `scripts/site-render/render.mjs` 才能确认 |
| `FP-website_contract-07` / `09` | 各窗口尺寸的版式、动效与真实输入设备的手感不在 Node 断言内，由浏览器实测与人工验收覆盖 |

## 2. 模块夹具与 Mock 策略

- **数据夹具**：`tests/fixtures/website_contract_fixtures.json`
- **Mock 边界**：不启动浏览器、不访问网络；`UT-008` 在临时目录运行 `build-site.mjs`，Release 信息用替身；其余用例只读 `website/` 源码。站点脚本以 `data:` 地址按 ES 模块载入。
