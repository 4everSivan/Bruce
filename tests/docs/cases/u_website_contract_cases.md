# `website_contract` 模块单元测试规格 (`u_website_contract_cases`)

> **module**: website_contract ｜ **type**: unit_cases ｜ **updated_at**: 2026-12-18 ｜ **status**: active

## 1. 单元测试用例总表

| 用例 ID | 用例标题 | 关联功能点 | 场景类型 (`normal`/`boundary`/`exception`) | 目标源码符号 | 绑定测试函数 | 状态 |
|---|---|---|---|---|---|---|
| `UT-website_contract-001` | 11 类本地会话与 14 家云端订阅数据源及图标完整 | `FP-website_contract-01` | `normal` | `website/js/data.js :: window.BRUCE_DATA.sources` | `test_ut_website_contract_001_sources_and_assets` | `active` |
| `UT-website_contract-002` | 官网 HTML 保留构建占位符、关键锚点且无自指套话 | `FP-website_contract-02` | `boundary` | `website/index.html :: 占位符与关键锚点` | `test_ut_website_contract_002_build_placeholders_and_anchors` | `active` |
| `UT-website_contract-003` | 面板图例与分析工作台保持原生克制 | `FP-website_contract-03` | `normal` | `website/js/{panel,analysis,egress}.js :: 主题变量与图形` | `test_ut_website_contract_003_restraint_and_orbit_gauge` | `active` |
| `UT-website_contract-004` | 样张使用连续过渡与持久骨架并强制开启动效 | `FP-website_contract-04` | `boundary` | `website/css/*.css` + `js/{panel,site,egress,analysis}.js` | `test_ut_website_contract_004_continuous_transitions_and_skeletons` | `active` |
| `UT-website_contract-005` | 顶栏右上角提供个人 GitHub Pages 图标链接 | `FP-website_contract-05` | `normal` | `website/index.html :: .masthead__icon-link` | `test_ut_website_contract_005_masthead_pages_link` | `active` |
| `UT-website_contract-006` | 看板样张对齐 380pt 收窄比例体系 | `FP-website_contract-06` | `boundary` | `website/css/{panel,site}.css` + `js/panel.js` | `test_ut_website_contract_006_380pt_ratio_system` | `active` |
| `UT-website_contract-007` | 官网 02 数据源计数口径与来源说明含 Ollama | `FP-website_contract-07` | `normal` | `website/index.html :: 02 章数据源` + `js/data.js :: sources.providers` | `test_ut_website_contract_007_section_02_ollama_counts` | `active` |

## 2. 用例规格详情

### UT-website_contract-001: 11 类本地会话与 14 家云端订阅数据源及图标完整

- **关联功能点**：`FP-website_contract-01`（数据源名录与品牌资产完整）
- **目标符号**：`website/js/data.js :: window.BRUCE_DATA.sources`
- **场景类型**：`normal`
- **前置条件与夹具**：`website_contract_fixtures.json` 的 `site_root`、`expected_agent_sources`（11）、`expected_provider_sources`（14）
- **输入参数（Given / When）**：`node:vm` 执行 `data.js` 后读取 `window.BRUCE_DATA`
- **预期结果与断言（Then）**：
  1. `BRUCE_DATA` 挂载到 `window`，`agents` 长度 11，`providers` 长度 14
  2. 每行 `name` 与 `tag` 为非空字符串
  3. `icon` 指向的 `assets/provider-icons/<icon>.svg` 存在
  4. `image` 指向的 `assets/agent-icons/<image>.png`、`logo` 指向的 `assets/agent-icons/<logo>.svg` 存在

### UT-website_contract-002: 官网 HTML 保留构建占位符、关键锚点且无自指套话

- **关联功能点**：`FP-website_contract-02`（构建占位符与关键锚点）
- **目标符号**：`website/index.html :: {{VERSION}} / {{DMG_SIZE}} / {{EXE_SIZE}} 与版式锚点`
- **场景类型**：`boundary`
- **前置条件与夹具**：`website_contract_fixtures.json` 的 `required_placeholders`、`required_anchor_ids`、`forbidden_phrases`
- **输入参数（Given / When）**：只读 `website/index.html`
- **预期结果与断言（Then）**：
  1. 三个构建占位符均出现
  2. `hero-menubar`、`anatomy-menubar`、`source-agents-list`、`source-providers-list`、`deck-switcher` 锚点均存在
  3. `纸色 #f1efe9`、`还没有发生的日子`、`桌面上标题在左` 等套话不残留
  4. 首屏不再渲染 `deck-switcher__btn` 或 `data-focus-theme`

### UT-website_contract-003: 面板图例与分析工作台保持原生克制

- **关联功能点**：`FP-website_contract-03`（样张克制与原生还原）
- **目标符号**：`website/js/panel.js :: orbitGaugeSvg`、`analysis.js` / `egress.js` 文本契约
- **场景类型**：`normal`
- **前置条件与夹具**：`website_contract_fixtures.json` 的 `forbidden_emojis`
- **输入参数（Given / When）**：只读三个 JS 源文件
- **预期结果与断言（Then）**：
  1. `panel.js` 不含 `levelColor(`（图例颜色由 CSS 主题变量控制）
  2. `panel.js` 含 `orbitGaugeSvg`（22pt 配额环按源码常数绘制）
  3. `analysis.js` 与 `egress.js` 不含 `🔥`/`📍`/`📁`/`💡`/`🗑` 等装饰 Emoji

### UT-website_contract-004: 样张使用连续过渡与持久骨架并强制开启动效

- **关联功能点**：`FP-website_contract-04`（连续过渡与持久骨架）
- **目标符号**：`website/css/base.css :: --ease-silk / --ease-morph` 与各样张脚本的持久骨架函数
- **场景类型**：`boundary`
- **前置条件与夹具**：`website_contract_fixtures.json` 的 `required_file_tokens`（文件 → 必备标记）
- **输入参数（Given / When）**：只读 `base/site/panel/settings.css` 与 `panel/site/egress/analysis.js`
- **预期结果与断言（Then）**：
  1. `base.css` 同时声明 `--ease-silk` 与 `--ease-morph`
  2. 全部 CSS/JS 不含 `prefers-reduced-motion` 与 `reduceMq`
  3. `panel.js` 含 `slotOrder` 与 `anatomy__glider`，且不含 `syncSwitcher`
  4. `egress.js` 含 `ensureSpecimenMounted`/`ensureSettingsMounted`，`analysis.js` 含 `ensureWorkbenchMounted`/`syncTimelineHover`
  5. `site.css` 含 `.wb-seg__glider`、`.anatomy__glider`、`.eg-issue-wrap.is-open`、`.wb-drawer.is-open`

### UT-website_contract-005: 顶栏右上角提供个人 GitHub Pages 图标链接

- **关联功能点**：`FP-website_contract-05`（顶栏个人站点图标链接）
- **目标符号**：`website/index.html :: .masthead__icon-link`
- **场景类型**：`normal`
- **前置条件与夹具**：`website_contract_fixtures.json` 的 `masthead_pages_url`
- **输入参数（Given / When）**：从 `class="masthead__icon-link"` 定位完整 `<a>` 元素
- **预期结果与断言（Then）**：
  1. 链接 `href` 等于 `https://4eversivan.github.io/`，并带 `target="_blank"` 与 `rel="noopener"`
  2. `aria-label` 以「访问 sivan 的 GitHub Pages」开头
  3. 链接内含内联 `<svg>`
  4. 链接位于 `.masthead__meta` 之后，处于顶栏右侧

### UT-website_contract-006: 看板样张对齐 380pt 收窄比例体系

- **关联功能点**：`FP-website_contract-06`（380pt 收窄比例体系）
- **目标符号**：`website/css/panel.css :: .bruce-panel` 等比例常数与 `website/js/panel.js :: DECK_W`
- **场景类型**：`boundary`
- **前置条件与夹具**：`website_contract_fixtures.json` 的 `panel_width_px`（380）与 `deck_width_px`（716）
- **输入参数（Given / When）**：只读 `panel.css`、`site.css`、`panel.js`、`index.html`
- **预期结果与断言（Then）**：
  1. `.bruce-panel` 宽度 380px，`.bp-card` 内距 11px 14px
  2. 热力图 `repeat(26, minmax(0, 1fr))`，14 日点阵 `repeat(3, 5px)` 且 `gap: 1.5px`
  3. Hero 数字 44px / letter-spacing -0.88px，且无 `animation: bp-breathe`
  4. `panel.js` 含 `var DECK_W = 716;`、`var total = 20;`、`avail / 380`，不含 `avail / 440`
  5. `index.html` 含 `380pt` 且不含 `440pt`；`site.css` 含 `width: 716px;` 与 `width: 380px;`，不含 `width: 440px;`

### UT-website_contract-007: 官网 02 数据源计数口径与来源说明含 Ollama

- **关联功能点**：`FP-website_contract-07`（02 章数据源口径与 Ollama 来源说明）
- **目标符号**：`website/index.html :: 02 章数据源计数与说明`、`website/js/data.js :: BRUCE_DATA.sources.providers`
- **场景类型**：`normal`
- **前置条件与夹具**：`website_contract_fixtures.json` 的 `page_count_tokens`、`stale_page_counts`、`section_02_ollama_description`、`ollama_provider_source`
- **输入参数（Given / When）**：`node:vm` 执行 `data.js` 并只读 `index.html`
- **预期结果与断言（Then）**：
  1. `index.html` 包含「十一类本地会话」「十四家云端订阅」「11 类客户端」「14 家服务商」，且不含旧计数「十类本地会话」「十一家云端订阅」「十三家云端订阅」「10 类客户端」「10 家服务商」「13 家服务商」
  2. `index.html` 02 章云端订阅栏说明包含「Ollama 还会同时查询每月额度与充值余额」
  3. `sources.providers` 含 Ollama 行，图标为 `ollama`，说明为「每月额度 · 充值余额」
  4. 本次仅补充 02 章，`subscriptions.sections` 不含 ollama 样张段
