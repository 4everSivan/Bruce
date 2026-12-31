# `website_contract` 模块单元测试规格 (`u_website_contract_cases`)

> **module**: website_contract ｜ **type**: unit_cases ｜ **updated_at**: 2026-12-31 ｜ **status**: active

## 1. 单元测试用例总表

| 用例 ID | 用例标题 | 关联功能点 | 场景类型 (`normal`/`boundary`/`exception`) | 目标源码符号 | 测试代码 | 状态 |
|---|---|---|---|---|---|---|
| `UT-website_contract-001` | 11 种本机工具与 14 家订阅的名录、图标与标题口径一致 | `FP-website_contract-01` | `normal` | `website/js/data.js :: AGENTS / PLANS` | `tests/unit/u_website_contract.test.mjs` | `active` |
| `UT-website_contract-002` | 标题、关键元素与下载地址完整，仅提供 macOS 下载并列展示 Windows 预告 | `FP-website_contract-02` | `boundary` | `website/index.html` | `tests/unit/u_website_contract.test.mjs` | `active` |
| `UT-website_contract-003` | 标题引用的数字与素材清单一致，各外观画面齐全且不超体积 | `FP-website_contract-03` | `normal` | `website/assets/panel/manifest.json` | `tests/unit/u_website_contract.test.mjs` | `active` |
| `UT-website_contract-004` | 动效强制播放，且不引用任何外部脚本、样式、字体或图片 | `FP-website_contract-04` | `boundary` | `website/{index.html,css,js}` | `tests/unit/u_website_contract.test.mjs` | `active` |
| `UT-website_contract-005` | 极简顶栏右侧含更新日志/历史版本/GitHub 项目主页，首页隐藏顶栏 Bruce 字标且全站英文使用 Times New Roman | `FP-website_contract-05` | `normal` | `website/index.html`、`website/css/base.css` | `tests/unit/u_website_contract.test.mjs` | `active` |
| `UT-website_contract-006` | 标题字体覆盖全部标题与主题名用字 | `FP-website_contract-06` | `boundary` | `website/assets/fonts/song.woff2` | `tests/unit/u_website_contract.test.mjs` | `active` |
| `UT-website_contract-007` | 样式与脚本共用的尺寸保持一致 | `FP-website_contract-07` | `boundary` | `css/{chapters,desktop}.css`、`js/{chapters,scroll,panel}.js` | `tests/unit/u_website_contract.test.mjs` | `active` |
| `UT-website_contract-008` | 构建注入版本号；`--strict` 在 Release 缺少 dmg 时失败 | `FP-website_contract-08` | `exception` | `scripts/build-site.mjs` | `tests/unit/u_website_contract.test.mjs` | `active` |
| `UT-website_contract-009` | 触控板一扫只翻一章，力度大小与惯性长短都不影响 | `FP-website_contract-09` | `normal` | `website/js/gesture.js :: createGesture` | `tests/unit/u_website_gesture.test.mjs` | `active` |
| `UT-website_contract-010` | 惯性未停时再甩或反向，各只多翻一章 | `FP-website_contract-09` | `boundary` | `website/js/gesture.js :: createGesture` | `tests/unit/u_website_gesture.test.mjs` | `active` |
| `UT-website_contract-011` | 滚轮拨一格即翻，连续快拨仍只翻一章，停顿后再拨才继续 | `FP-website_contract-09` | `normal` | `website/js/gesture.js :: createGesture` | `tests/unit/u_website_gesture.test.mjs` | `active` |
| `UT-website_contract-012` | 手指轻碰不翻章，慢速拖动累计到位后翻一章 | `FP-website_contract-09` | `boundary` | `website/js/gesture.js :: createGesture` | `tests/unit/u_website_gesture.test.mjs` | `active` |

## 2. 用例规格详情

### UT-website_contract-001: 11 种本机工具与 14 家订阅的名录、图标与标题口径一致

- **关联功能点**：`FP-website_contract-01`（数据源名录与图标完整）
- **目标符号**：`website/js/data.js :: AGENTS / PLANS`
- **场景类型**：`normal`
- **输入（Given / When）**：以 ES 模块载入 `data.js`，解析 `index.html` 的标题
- **预期结果与断言（Then）**：
  1. 名录长度为 11 与 14，同一面图标墙内不重名
  2. 每行引用的图标文件存在
  3. 标题「本地汇聚 N 种工具」「实时洞察 N 家订阅」中的 N 等于名录条数

### UT-website_contract-002: 标题、关键元素与下载地址完整，仅提供 macOS 下载并列展示 Windows 预告

- **关联功能点**：`FP-website_contract-02`（标题、关键元素与下载入口）
- **目标符号**：`website/index.html`
- **场景类型**：`boundary`
- **输入（Given / When）**：只读 `index.html`、`data.js`
- **预期结果与断言（Then）**：
  1. 标题与夹具 `headlines` 逐字一致
  2. `required_ids` 中的元素都存在
  3. 开头与页脚各有 1 个 macOS 下载按钮（唯一占位符为 `{{VERSION}}`）并列 1 个等宽等高、图标尺寸一致的「下载 Windows 版」预告（悬停平滑切换为 `Coming soon`）
  4. 不出现 `.exe`、`.msi`、托盘

### UT-website_contract-003: 标题引用的数字与素材清单一致，各外观画面齐全且不超体积

- **关联功能点**：`FP-website_contract-03`（标题数字与素材清单一致）
- **目标符号**：`website/assets/panel/manifest.json`
- **场景类型**：`normal`
- **输入（Given / When）**：读取清单并核对文件
- **预期结果与断言（Then）**：
  1. 峰值小时（`HH:00`）出现在标题中，清单记录有效缓存命中率
  2. 一天 25 帧、额度 14 帧
  3. 默认外观逐帧齐全，其余外观首末帧、拦截与告警画面齐全
  4. `website/assets` 总量不超过 6 MB

### UT-website_contract-004: 动效强制播放，且不引用任何外部脚本、样式、字体或图片

- **关联功能点**：`FP-website_contract-04`（动效强制播放与零外部依赖）
- **目标符号**：`website/{index.html,css,js}`
- **场景类型**：`boundary`
- **输入（Given / When）**：扫描全部源文件
- **预期结果与断言（Then）**：
  1. 不含 `prefers-reduced-motion`
  2. `url()`、`import`、`fetch` 与资源标签都不指向外部地址

### UT-website_contract-005: 极简顶栏右侧含更新日志/历史版本/GitHub 项目主页，首页隐藏顶栏 Bruce 字标且全站英文使用 Times New Roman

- **关联功能点**：`FP-website_contract-05`（项目链接、极简玻璃顶栏、英文衬线字体与驱动开发致谢）
- **目标符号**：`website/index.html`、`website/css/base.css`
- **场景类型**：`normal`
- **输入（Given / When）**：只读 `index.html` 与 `css/base.css`
- **预期结果与断言（Then）**：
  1. 顶栏清空看板/账目/数据源导航且无 `menu.js`，默认带 `is-home` 隐藏 `Bruce` 字标
  2. 顶栏右侧提供「更新日志」「历史版本」链接与 GitHub 项目主页（`repo_url`）图标，顶栏无下载按钮与仿 macOS 托盘
  3. `base.css` 通过 `@font-face` 将全站拉丁字母映射到 `Times New Roman`，首页副标题为「本地 Token、订阅、Agent 用量监控」
  4. 页脚含 `author_site_url` 以及 `ad-flow`、`test-anything`、`knowledge-map` 仓库链接与「驱动开发」文案

### UT-website_contract-006: 标题字体覆盖全部标题与主题名用字

- **关联功能点**：`FP-website_contract-06`（标题字体不缺字）
- **目标符号**：`website/assets/fonts/song.woff2`
- **场景类型**：`boundary`
- **输入（Given / When）**：解压 WOFF2 并读取字符表
- **预期结果与断言（Then）**：
  1. 标题与主题名的每个字都在字符表中
  2. 未用到的字不在其中，证明读取有效
  3. `OFL.txt` 存在

### UT-website_contract-007: 样式与脚本共用的尺寸保持一致

- **关联功能点**：`FP-website_contract-07`（样式与脚本共用的尺寸）
- **目标符号**：`css/{base,chapters,desktop}.css`、`js/{chapters,scroll,panel}.js`
- **场景类型**：`boundary`
- **输入（Given / When）**：解析两侧常数与关键守卫
- **预期结果与断言（Then）**：
  1. 章数为 8，每章 80vh，与样式中的滚动距离一致
  2. `base.css` 首帧即按舞台宽度计算 `--m` 并支持 `@media (prefers-color-scheme: dark)`；`desktop.css` 顶栏左右留白（108px）与胶囊最大宽（1140px）由纯 CSS 锁定且启用高斯模糊，与 `panel.js` 常量一致
  3. `chapters.js` 监听 `prefers-color-scheme: dark` 切换整页深浅色；出口校验章直接显示拦截态不等待刷新旋转，且保持当前深浅色不强制入夜；非看板章选主题不得强行弹出面板
  4. 各主题切口递增并覆盖整张面板
  5. 账目章 3 张设置窗口的浅色与深色 2x WebP 像素尺寸均与 `index.html` 的 `width`/`height` 一致，且 `chapters.css` 叠放高度比等于 `height / width + 2 × windows.js 阶梯比`

### UT-website_contract-008: 构建注入版本号；`--strict` 在 Release 缺少 dmg 时失败

- **关联功能点**：`FP-website_contract-08`（构建与发布校验）
- **目标符号**：`scripts/build-site.mjs`
- **场景类型**：`exception`
- **输入（Given / When）**：在临时目录构建，发布信息用替身
- **预期结果与断言（Then）**：
  1. 普通构建成功，下载地址含版本号且无占位符残留
  2. `--strict` 缺少当前版本 dmg 时退出码为 1 并指出文件名
  3. dmg 存在时退出码为 0

### UT-website_contract-009: 触控板一扫只翻一章，力度大小与惯性长短都不影响

- **关联功能点**：`FP-website_contract-09`（一次手势翻一章）
- **目标符号**：`website/js/gesture.js :: createGesture`
- **场景类型**：`normal`
- **输入（Given / When）**：送入五种力度的一扫与反向一扫
- **预期结果与断言（Then）**：
  1. 每次只翻一章，方向正确

### UT-website_contract-010: 惯性未停时再甩或反向，各只多翻一章

- **关联功能点**：`FP-website_contract-09`（一次手势翻一章）
- **目标符号**：`website/js/gesture.js :: createGesture`
- **场景类型**：`boundary`
- **输入（Given / When）**：在惯性第 50 个事件后接第二次手势
- **预期结果与断言（Then）**：
  1. 再甩得到两次同向翻章
  2. 反向得到一次向前一次向后

### UT-website_contract-011: 滚轮拨一格即翻，连续快拨仍只翻一章，停顿后再拨才继续

- **关联功能点**：`FP-website_contract-09`（一次手势翻一章）
- **目标符号**：`website/js/gesture.js :: createGesture`
- **场景类型**：`normal`
- **输入（Given / When）**：拨一格、连拨十格、间隔 620ms 连拨三次
- **预期结果与断言（Then）**：
  1. 分别翻 1、1、3 章

### UT-website_contract-012: 手指轻碰不翻章，慢速拖动累计到位后翻一章

- **关联功能点**：`FP-website_contract-09`（一次手势翻一章）
- **目标符号**：`website/js/gesture.js :: createGesture`
- **场景类型**：`boundary`
- **输入（Given / When）**：累计 5px 的轻碰与每次 2px 的慢拖
- **预期结果与断言（Then）**：
  1. 轻碰不翻章
  2. 慢拖累计 22px 后翻一章
