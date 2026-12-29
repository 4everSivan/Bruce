# `website_contract` 模块功能点与测试草稿

> **module**: website_contract ｜ **type**: draft ｜ **updated_at**: 2026-12-29 ｜ **status**: active

## 1. 来源与模块边界

- **源文档路径**：`docs/devel/design/13-官方网站.md`（R1–R7 与 §4 契约）
- **目标源码路径**：`website/`、`scripts/build-site.mjs`
- **模块职责边界**：官网静态源码的门禁级契约。整站重做（T67）后，旧版手绘面板、分析工作台与响应式断点的功能点已随源码退役。不覆盖 Pages 部署、像素级截图比对与移动端。

## 2. 功能点拆解清单 (Functional Points)

| 功能点 ID | 功能名称 | 触发与输入约束 | 预期行为与输出 | 边界与异常规则 | 来源定位 |
|---|---|---|---|---|---|
| `FP-website_contract-01` | 数据源名录与图标完整 | `website/js/data.js` 的 `AGENTS` 与 `PLANS` | 11 种本机工具、14 家订阅；引用的图标文件都存在；标题中的数量等于名录条数 | 名录缺行、重名或缺图标即失败 | design/13 R2、R6 |
| `FP-website_contract-02` | 标题、关键元素与下载入口 | `website/index.html` | 九条标题与设计逐字一致；两个下载按钮都指向当前版本的 dmg；唯一占位符为 `{{VERSION}}` | 出现 Windows 入口或文案、其他占位符即失败 | design/13 R1、R2、R6 |
| `FP-website_contract-03` | 标题数字与素材清单一致 | `website/assets/panel/manifest.json` 与渲染图 | 「下午三点」「96.8%」等于清单中的峰值小时与缓存命中率；四套主题 × 深浅色的画面齐全 | 素材总量超过 6 MB 即失败 | design/13 R2、R3 |
| `FP-website_contract-04` | 动效强制播放与零外部依赖 | `website/` 的 HTML、CSS、JS | 不读取 `prefers-reduced-motion`；不载入外部脚本、样式、字体与图片 | 出现任一外部资源即失败 | design/13 R1、R5；C245 |
| `FP-website_contract-05` | 个人站点链接 | 作者菜单与页脚 | 两处都链接 `https://4eversivan.github.io/` | 缺任一处即失败 | C247 |
| `FP-website_contract-06` | 标题字体不缺字 | `website/assets/fonts/song.woff2` 的字符表 | 覆盖全部标题与主题名用字，并附带 OFL 许可文本 | 缺任一字即失败，不能只看字体是否加载成功 | design/13 R4、§6.2 |
| `FP-website_contract-07` | 样式与脚本共用的尺寸 | `chapters.css`、`desktop.css`、`scroll.js`、`panel.js` 与清单坐标 | 滚动距离等于章数 × 每章高度；面板宽 380px；切口递增并覆盖整张面板 | 两侧数值不一致即失败 | design/13 R4、R5 |
| `FP-website_contract-08` | 构建与发布校验 | `scripts/build-site.mjs` | 版本号注入下载地址，产物无占位符残留 | `--strict` 下 Release 缺少当前版本的 dmg 时退出码为 1 | design/13 R6、§4.1 |
| `FP-website_contract-09` | 一次手势翻一章 | `website/js/gesture.js` 的 `createGesture` | 触控板一扫、滚轮快拨都只翻一章；惯性中再甩或反向各多翻一章 | 轻碰不翻章；慢速拖动累计到位后翻一章 | design/13 R5 |

## 3. 性能基准候选 (`b_`)

| 候选编号 | 关联功能点 | 性能热点原因 | 计划负载规模 | 关注指标 |
|---|---|---|---|---|
| `CAND-B-01` | `FP-website_contract-02` | 每次门禁与构建前都要读取并校验页面与名录 | `index.html` + `data.js` × 2,000 轮校验 | `ops/sec`, `us/op` |

## 4. 待确认与实现差异 (Gaps)

| 差异编号 | 涉及功能点 | 差异类型 | 详细说明与处置方式 |
|---|---|---|---|
| `GAP-website_contract-01` | `FP-website_contract-08` | `missing_data` | 真实 Release 是否含 dmg 只能在联网构建时确认，由 `site.yml` 的 `--strict` 构建负责 |
| `GAP-website_contract-02` | `FP-website_contract-09` | `missing_data` | 手势用例使用合成事件，真实触控板的手感须人工确认 |
