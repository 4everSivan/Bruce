# `website_contract` 模块功能点与测试草稿

> **module**: website_contract ｜ **type**: draft ｜ **updated_at**: 2026-12-14 ｜ **status**: active

## 1. 来源与模块边界

- **源文档路径**：`docs/devel/design/13-官方网站.md`（§3.1 定位与边界、§3.4 构建管线与版本单一事实源、§3.5 品牌资产同步、§3.8 样张与交互边界、§4.2 门禁契约）、`website/spec/panel-spec.md`、`website/spec/system-spec.md`、`README.md`
- **目标源码路径**：`website/index.html`、`website/js/{data,panel,analysis,egress,site}.js`、`website/css/{base,site,panel,settings}.css`、`website/VERSION`、`scripts/build-site.mjs`、`scripts/check-site-sync.mjs`
- **存量测试备份**：无（本模块接管的是仓库内既有的手写契约测试 `tests/unit/u_website_contract.test.mjs`，原断言全部保留并归入受管用例）
- **模块职责边界**：官网静态源码的门禁级契约：数据源名录与品牌资产存在、构建占位符与关键版式锚点、样张克制与原生还原、连续过渡/持久骨架、顶栏个人站点链接、380pt 收窄比例体系。不覆盖真实构建产物注入（`build-site.mjs --strict`）、Pages 部署流水线、像素级视觉截图比对与移动端断点（由 `scripts/build-site.mjs` / `check-site-sync.mjs` / `responsive-check.mjs` / 截图工具负责）。

## 2. 功能点拆解清单 (Functional Points)

| 功能点 ID | 功能名称 | 触发与输入约束 | 预期行为与输出 | 边界与异常规则 | 来源定位 |
|---|---|---|---|---|---|
| `FP-website_contract-01` | 数据源名录与品牌资产完整 | `website/js/data.js` 的 `window.BRUCE_DATA.sources` | `agents` 与 `providers` 各 11 条；每行含非空 `name`/`tag`；`icon`/`image`/`logo` 引用的 SVG/PNG 必须存在于 `website/assets/` | 名录缺行或资产缺失即门禁失败 | design/13 §3.5；`website/js/data.js` |
| `FP-website_contract-02` | 构建占位符与关键锚点 | `website/index.html` | 保留 `{{VERSION}}`/`{{DMG_SIZE}}`/`{{EXE_SIZE}}`；保留 `hero-menubar`、`anatomy-menubar`、双源名录与 `deck-switcher` 锚点；不得残留已退役套话与首屏材质切换按钮 | 占位符被写死或锚点丢失即构建契约破损 | design/13 §3.4、§6.5 |
| `FP-website_contract-03` | 样张克制与原生还原 | `website/js/panel.js`、`analysis.js`、`egress.js` | 热力图图例走 CSS 主题变量（无行内 `levelColor(`）；提供 `orbitGaugeSvg` 22pt 配额环；分析/出口脚本不含装饰性 Emoji | 行内写死颜色或装饰 Emoji 视为偏离原生样张 | design/13 §3.8、§6.3、§6.6 |
| `FP-website_contract-04` | 连续过渡与持久骨架 | `website/css/*.css` 与 `panel/site/egress/analysis`.js | `base.css` 声明 `--ease-silk`/`--ease-morph`；各样张脚本不得含 `prefers-reduced-motion`/`reduceMq` 降级；`panel.js` 使用 `slotOrder`+`anatomy__glider`；`egress.js`/`analysis.js` 使用 `ensure*Mounted` 持久骨架；十字准星原地更新 | 降级跳过动效或整块重建 DOM 视为回归 | design/13 §6.8；C244/C245 |
| `FP-website_contract-05` | 顶栏个人站点图标链接 | `website/index.html` 的 `.masthead__meta` | 含 `.masthead__icon-link` 完整 `<a>`：`href="https://4eversivan.github.io/"`、`target="_blank"`、`rel="noopener"`、明确 `aria-label`、内联 GitHub SVG，且位于 `.masthead__meta` 内 | 缺链接、协议/属性缺失或不在顶栏右侧即失败 | design/13 §3.6；C247 |
| `FP-website_contract-06` | 380pt 收窄比例体系 | `website/css/panel.css`、`site.css`、`website/js/panel.js`、`index.html` | 面板固定宽 380px、卡片内距 11/14、26 周热力图自适应、14 日点阵 5px/1.5px、Hero 44px/-0.88px；`DECK_W=716`、量条 20 段、缩放基准 380；HTML 文案写 380pt | 残留 440px/440pt/呼吸动画或旧比例即失败 | design/13 §3.8；C275/C276 |

## 3. 候选测试点分流

### 3.1 单元测试候选 (`u_`)

| 候选编号 | 关联功能点 | 场景维度 (`normal`/`boundary`/`exception`) | 候选测试描述 | 来源类型 |
|---|---|---|---|---|
| `CAND-U-01` | `FP-website_contract-01` | `normal` | 11+11 数据源逐行校验名称/标签，所有引用图标文件存在 | `legacy_tests` |
| `CAND-U-02` | `FP-website_contract-02` | `boundary` | 三个构建占位符与五个关键锚点存在；退役套话与首屏切换按钮不残留 | `legacy_tests` |
| `CAND-U-03` | `FP-website_contract-03` | `normal` | 图例无行内绿色、`orbitGaugeSvg` 存在、分析/出口脚本无装饰 Emoji | `legacy_tests` |
| `CAND-U-04` | `FP-website_contract-04` | `boundary` | 缓动变量存在、全站无 reduced-motion 降级、持久骨架与滑块锚点存在 | `legacy_tests` |
| `CAND-U-05` | `FP-website_contract-05` | `normal` | 顶栏个人站点链接的 URL/属性/SVG/位置逐项校验 | `legacy_tests` |
| `CAND-U-06` | `FP-website_contract-06` | `boundary` | 380pt 比例体系与 716px 牌堆、20 段量条、5px 点阵逐项校验，440 残留为失败 | `legacy_tests` |

### 3.2 性能基准候选 (`b_`)

| 候选编号 | 关联功能点 | 性能热点原因 | 计划负载规模 | 关注指标 |
|---|---|---|---|---|
| `CAND-B-01` | `FP-website_contract-02` | 每次门禁/构建前都要读取并校验 `index.html` 与 `data.js` 的契约标记 | `index.html` + `data.js` × 2,000 轮校验 | `ops/sec`, `us/op` |

## 4. 待确认与实现差异 (Gaps)

| 差异编号 | 涉及功能点 | 差异类型 (`unimplemented`/`conflict`/`missing_data`) | 详细说明与处置方式 |
|---|---|---|---|
| `GAP-website_contract-01` | `FP-website_contract-02` | `missing_data` | 构建期占位符注入（`build-site.mjs --strict`）需要真实 Release 资产大小或本地缓存，Node 契约测试只校验源码保留占位符；注入结果由构建门禁与线上部署验证 |
| `GAP-website_contract-02` | `FP-website_contract-06` | `missing_data` | 像素级视觉还原、字体渲染与移动端断点不在 Node 可执行范围；由 `website/tools/responsive-check.mjs` 与截图复核覆盖，本模块只锁定源码常数与类名 |
