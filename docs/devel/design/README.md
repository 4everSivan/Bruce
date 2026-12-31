# 系统设计中心 (design/)

> **created**: 2026-09-23 ｜ **last-change**: 2026-12-31 ｜ **status**: active

## 1. 简介

本目录存放项目的总体设计与模块设计，用来定义业务规则、系统边界、接口契约与验收依据。已批准的设计作为现行基线，尚未实现的能力由 T 卡持续跟踪，最终交付以实际代码和验收证据为准。

**本 README 仅提供目录导航和编写大纲，不能填入任何卡片或索引的 `design_doc` / `design.doc`。** 跨模块架构变动挂接总体设计，具体模块变动挂接对应模块正文。

## 2. 目录导航

### 2.1 文档组织

| 文档类型 | 命名方式 | 职责 |
|---|---|---|
| 总体设计 | `00-系统总体设计.md` | 定义系统边界、架构分层、模块矩阵和跨模块规则 |
| 模块设计 | `01~99-[模块中文名].md` | 描述单个独立领域的需求、接口契约与核心业务规则 |
| 执行记录 | [变更总账](../change/index.json) / [任务总账](../task/index.json) | 跟踪规则演进、能力交付、验证证据与依赖关系 |

### 方案清单索引（功能模块矩阵）

| 文档名称 | 对应 Topic | 文档 ID | 核心职责概述 | 状态 | 最后更新 |
|---|---|---|---|---|---|
| [00-系统总体设计.md](00-系统总体设计.md) | `SystemOverview` | `DESIGN-SYS` | 系统宏观架构全景、分层定义与功能矩阵 | 现行基线 | 2026-12-31 |
| [01-数据采集与多模型计费引擎.md](01-数据采集与多模型计费引擎.md) | `TokenUsage` | `DESIGN-COLLECTOR` | 11 个 Agent 扫描（含 dsh zstd 与 Antigravity 双根会话源）、增量缓存、用量历史台账（含 T51 时区一致性与迁移自愈）、macOS 宿主防 `TZ` 污染（T52）、模型定价与 Token 费用核算 | 现行基线 | 2026-12-31 |
| [02-订阅额度与凭据安全存储.md](02-订阅额度与凭据安全存储.md) | `SubscriptionQuota` | `DESIGN-SUBSCRIPTION` | 14 家 Provider 额度适配（含 Google One AI 官方 CLI 身份/查额、本机凭据快照与人工一键切号，M32；C298/C299 修订）、CodeBuddy 本机 CLI 登录态零配置跟随与积分窗口（M33）、Claude `A\` 图标拆分（C297）、DeepSeek 充值/赠金双列数据契约与展示规范（C305/C306）、POSIX 0600 凭据存储与设置中心 A3 分栏 | 现行基线 | 2026-12-29 |
| [03-菜单栏状态与多风格原生渲染.md](03-菜单栏状态与多风格原生渲染.md) | `MenuBarIndicator` | `DESIGN-DASHBOARD` | 赛博精密环形仪表、看板四主题、订阅卡并列版式与长按浮出排序、Google One AI `D2-B` 同行切池 / `SW-A` 行尾切号（C299 恢复）及全局 5h 优先与单行最多 3 账号收起态（M32）、DeepSeek 余额段充值/赠金双列（C305，规则 37） | 现行基线 | 2026-12-31 |
| [04-设置中心与价格校准交互.md](04-设置中心与价格校准交互.md) | `PricingEngine` | `DESIGN-SETTINGS` | 菜单栏实时预览条、全模型价格表与设置中心交互规则；2026-12-23 macOS 配置页品牌图标统一 18px 无框规格；2026-12-26 Claude `A\` 与 `claude-code` 菊花纹拆分（C297）；基础配置页 2×2 Bento（C293）与六分类侧栏（C307） | 现行基线 | 2026-12-29 |
| [05-Windows平台适配.md](05-Windows平台适配.md) | `WindowsCompat` | `DESIGN-WINDOWS` | Windows 端已移除（C324）：保留的共享接口、重建可用的事实与重建清单 | 现行基线 | 2026-12-29 |
| [06-Agent用量分析与Token统计工作台.md](06-Agent用量分析与Token统计工作台.md) | `AgentAnalytics` | `DESIGN-ANALYTICS` | 设置中心全景工作台、时序折线分析、多源模型自动归一化合并、多 Agent 横向对比与代码仓下钻；2026-12-23 macOS 徽章规格统一 18px 无框（T47） | 现行基线 | 2026-12-29 |
| [07-软件更新.md](07-软件更新.md) | `SoftwareUpdate` | `DESIGN-UPDATE` | 应用内检查更新与自动升级：latest.json 清单契约、来源签名、设置中心维护页更新卡（方案 B）、自替换安装器与单作业发布流程（C324） | 现行基线 | 2026-12-29 |
| [08-跨端共享策略核心.md](08-跨端共享策略核心.md) | `SharedPolicyCore` | `DESIGN-POLICY-CORE` | 额度门禁、回填、预警、刷新退避、价卡与更新判定等纯规则的唯一 Rust 实现，macOS 经静态库进程内调用 | 现行基线 | 2026-12-29 |
| [09-模型价格表远端同步.md](09-模型价格表远端同步.md) | `PricingCatalogSync` | `DESIGN-PRICING-SYNC` | 模型基准价格表抽离至 `config/pricing-catalog.json`、支持从 GitHub 在线同步热更新及设置中心「维护」页管理卡片；2026-12-25 与 `design/18` 的 `config/coding-plans.json` 协同双表同步（保持 `pricing-catalog.json` v1 向后兼容，M29） | 现行基线 | 2026-12-29 |
| [10-首次启动欢迎与引导向导.md](10-首次启动欢迎与引导向导.md) | `FirstLaunchWelcome` | `DESIGN-WELCOME` | 首次启动欢迎与三步引导向导；2026-12-26 macOS 端重构为方案 B 极简去噪版（`840 × 540` 左控 + 右静默活体 `380pt` 实景看板，Antigravity 探针聚合、Step 2 原地配置不断流、Step 3 四主题可视化选卡与单轨星规，M31/T61） | 现行基线 | 2026-12-29 |
| [11-网络出口国家校验.md](11-网络出口国家校验.md) | `NetworkEgressCountry` | `DESIGN-EGRESS-COUNTRY` | 订阅额度查询前本机网络出口校验：设置页双卡分立、Cloudflare Trace 两级检测（含国内 IP 快速熔断）、仪表盘 30pt 单行出口问题卡片与快照保护 | 现行基线 | 2026-12-29 |
| [12-开机自启动.md](12-开机自启动.md) | `LaunchAtLogin` | `DESIGN-LAUNCH-AT-LOGIN` | macOS 原生开机自启动（SMAppService API）、设置中心「通用」面板开关、首次启动向导可选联动与系统权限拦截引导 | 现行基线 | 2026-12-29 |
| [13-官方网站.md](13-官方网站.md) | `OfficialWebsite` | `DESIGN-WEBSITE` | 官网单页：整页一张 Mac 桌面、八章原地更替、应用真实渲染素材、竹影壁纸与宋体标题、VERSION 注入构建、站点同步门禁与 Pages 独立发布 | 现行基线 | 2026-12-29 |
| [14-Agent请求日志.md](14-Agent请求日志.md) | `RequestLog` | `DESIGN-REQUESTLOG` | 请求粒度用量台账：独立 SQLite、复用观测去重键、30 天明细、Bridge 查询模块；前端为侧栏分类 + 摘要条 + 表格 + 居中 Sheet；2026-12-22 补充多源计时/速度与页面刷新架构（T43）；2026-12-23 交互修订：去重计数、Agent 行内单选图标胶囊、固定 50 条/页居中分页、配置页图标统一 18px 无框（T47） | 现行基线 | 2026-12-29 |
| [15-Antigravity接入.md](15-Antigravity接入.md) | `AntigravityUsage` | `DESIGN-ANTIGRAVITY` | 第 11 个本机源：Antigravity CLI/IDE 双根、step 合并、Token 口径、模型继承与请求日志联动；2026-12-26 P3 Google One AI 订阅额度转入现行基线（M32，详规见 design/02 规则 22）；2026-12-27 C298/C299 修订为官方 CLI 身份/查额 + 人工一键切号 | 现行基线 | 2026-12-29 |
| [17-请求日志供应商与模型汇总.md](17-请求日志供应商与模型汇总.md) | `RequestLogStats` | `DESIGN-REQUESTLOG-STATS` | 请求日志页供应商/模型汇总增量基线：C053 模块拆分、schema v3 `provider_id`、单遍流式统计引擎、多源供应商提取与 mac 三页签（M23：T44–T46）；2026-12-23 页面交互修订（T47，与 design/14 §4.2.12 同步） | 现行基线 | 2026-12-29 |
| [18-模型计费与CodingPlan月度账单.md](18-模型计费与CodingPlan月度账单.md) | `MonthlyBilling` | `DESIGN-MONTHLY-BILLING` | 模型计费架构重构：声明式 `config/coding-plans.json` 与三表正交扩展契约、独立 `billing-ledger-v1.sqlite`（通用余额差分/充值识别/历史月快照）、Bridge `module="billing"` 聚合、退役 macOS 手动改价、1 厂商 1 行多账号汇总、方案 1 极简取消计费与三页签全高铺满工作台（M29：T56–T59 已实现） | 现行基线 | 2026-12-29 |

### 待评审草稿

| 文档 | 对应 Topic | 文档 ID | 来源 | 状态 | 最后更新 |
|---|---|---|---|---|---|
| [16-Antigravity-Manager调研.md](16-Antigravity-Manager调研.md) | `AntigravityManagerQuota` | `RESEARCH-ANTIGRAVITY-MANAGER` | 外部开源项目 Antigravity-Manager v5.0.6/v5.0.8 与 cc-switch 源码静态调研（核心方案已转入 M32） | 草稿 | 2026-12-26 |

新方向于此登记后由人机协同推进评审并转入现行基线。

草稿路由登记在 [研发索引](../index.json) 的 `subsystems` 中 `name=design` 项的 `draft_designs` 内，作为导航而非卡片的 `design_doc`；设计批准前不将草稿挂接为现行基线。

表中只登记已生成且有真实来源的设计文档，并同步写入 [研发索引](../index.json)；空项目保持清单为空。状态须如实区分 `draft` 与 `baseline`，不把模板示例登记为项目能力。

## 3. 设计维护规则

- **主题稳定**：每份模块正文必须包含 `<!-- @topic: TopicName -->` 锚点，且与卡片中的 `target.design_topic` 完全一致。总体设计承载跨模块主题，模块设计承载各自领域主题。
- **路径清晰**：卡片使用项目根目录相对路径挂接设计正文；设计正文中通过 `[变更总账 (TopicName)](../change/index.json#TopicName)` 提供历史变更入口（查阅 JSON 时按 `topics[TopicName]` 定位）。
- **机器路由**：每份现行设计须同步登记在 [研发索引](../index.json) 的 `subsystems[design].designs` 中，格式为 `{"file": "docs/devel/design/01-模块.md", "topic": "TopicName", "status": "baseline", "title": "模块名"}`，且 `file` 与 `topic` 必须与正文锚点一致。旧项目若未声明 `designs` 键则保持只读兼容；声明后校验器会在路由漂移时提示 `DESIGN_ROUTE_DRIFT`（ADVISORY）。
- **规则与历史解耦**：正文始终保持现行规则自洽，演进表只记录卡号、类型、简介和规则变化。历史卡片的实际路径由总账维护，设计正文不直接硬编码会随归档移动的卡片路径。
- **关键决策留痕**：日后可能被重新质疑的否决方案应写入决策记录，说明最终结论、约束条件、被否决方案及重议条件。只记会影响后续判断的关键取舍，不复述完整讨论过程；若约束失效，按重议条件重新讨论，不要静默推翻。
- **变动与证据同步**：当 C 卡改变了业务规则时，核对 `design.rule_diff` 并回写对应正文；如果只是修复代码使其符合原有规则，则不制造设计变更。新增业务领域时，先在总体设计中登记，再编写模块设计并拆解 T 卡。
- **版本从简**：遵循 [文档中心](../../README.md) 的元数据约定，更新 `last-change` 即可，不单独递增设计小版本。尚未确认的内容保持 `draft` 并注明来源或待决问题，不虚构性能指标、批准记录或验收结果。

## 4. 设计正文大纲

设计正文统一使用四个顶层章节；需求、架构、详细设计、扩展与参考资料归入相应小节。请结合项目规模按需删减，简单模块无需写成庞大的架构方案。

以下是标准大纲，使用时将方括号替换为实际内容（总体设计省略「所属总体」一行）：

```markdown
# [模块名称] 设计方案

> **created**: 2026-10-22 ｜ **last-change**: 2026-10-22 ｜ **status**: draft

## 1. 简介

说明背景、模块定位、设计来源及当前批准状态。

## 2. 索引

- 文档 ID：DESIGN-[MODULE]
- 所属总体：[系统总体设计](00-系统总体设计.md)
- 对应主题：TopicName
- 执行记录：[变更总账 (TopicName)](../change/index.json#TopicName)

## 3. 规范

说明目标与非目标、功能需求、已确认的非功能约束、输入输出及失败条件。
契约写清前置条件与边界；尚未确定的指标注明缺少哪些依据。

## 4. 设计详情

### 4.1 架构与行为

说明模块关系、数据流与核心流程，按需配 Mermaid 图。

### 4.2 核心业务规则

<!-- @topic: TopicName -->

描述领域模型、算法、接口契约与边界处理。
存储、网络、安全与容灾等内容仅在本模块涉及时展开。

### 4.3 验证与实现情况

说明如何验证规则成立，列出关联 T 卡、已实现能力与尚未交付项。
来源冲突或未验证结论如实写明，不把计划写成事实。

### 4.4 规则演进

| 编号 | 类型 | 简介 | 规则演进 |
|---|---|---|---|

### 4.5 决策记录

只记录可能被重新提出的否决方案；没有则省略本节。

| 决策 | 约束 | 否决方案 | 重议条件 |
|---|---|---|---|

### 4.6 参考资料

列出实际参考的需求、源码位置、协议或设计材料及其适用范围。
```

## 讨论与建卡输入

动手讨论前先查阅现有规则，再向用户提出关键取舍。拆合卡片时以“共同目的、独立验收、清晰回退边界”为原则，所有实施改动都应归属到具体卡片。

- **规则编号**：新增或修改的规则逐条写成 `- **R1.1** 只导出筛选结果`，避免一条混入多个独立要求。提前明确并发场景、半途失败处理、接口数据结构、改动范围、原型与验收样例；用户批准并提交设计后再建卡。
- **讨论留痕**：T 卡、重大 C 卡以及涉及规则变更或讨论的 C 卡，在设计正文中按主题维护唯一一行 `@grill` 记录（L3 级别额外补充 `architecture`、`interfaces`、`failure`、`acceptance` 字符串；无编号的老设计可省略 `rules`）。以下仅展示格式，实际必须按真实问答填写，范围变化时重新讨论并更新：

```markdown
<!-- @grill: {"topic":"Export","level":"L2","question":"导出哪些行？","decision":"当前筛选","approval":"按当前筛选导出","rules":["R1.1"]} -->
```

- **扩展字段与批量输入**：需要传入更多字段时使用 `--batch FILE`（单张卡也以 JSON 数组传入）。C 卡的 `lane` 可选 `micro`、`light`、`standard`（默认）、`major`；T 卡可选 `single`、`standard`（默认）、`stage`。微型与轻量卡同样须核对改动范围、实测证据与累计行数，单卡 `--light` 依然有效。L0 变更在标题或 `why` 中写明原因即可；改变规则的 C 卡在 `fields` 中填 `rule_change=true`，其他经过讨论的 C 卡填 `discussed=true`。

```json
[{"track":"task","lane":"single","title":"导出筛选结果","design_topic":"Export","milestone":"M1","card_version":"1.0.0","fields":{"implements":["R1.1"],"checks":[{"rule":"R1.1","item":"筛选后剩 12 条","true_if":"导出 12 行"}]}}]
```

- **规则分配与分支核对**：带规则编号的 T 设计按同一正文统一分配，暂不实施的编号记入 `fields.deferred`。验收项的 `rule` 可为单个编号或数组，无需检查的规则通过 `fields.unchecked` 按编号登记理由。建卡计划默认读取当前真实分支，需要隔离开发时请显式指定 `branch`；动工前核对实际分支、适用规范与完整验收条件。

---

## 附：项目既有约定（升级保留）

> 本节为 Bruce 项目在 ad-flow 早期版本下积累的项目级约定，规范升级时逐字保留；其余受管章节已同步至 v1.10.0。

4. **历史资产统一归档隔离**：
   - 所有历史设计原型（HTML Demo）与旧版开发过程记录，一律归档于 `_adflow_backup/original_docs/` 妥善留存；
   - `docs/` 根树下严格仅保留现行微设计基线，杜绝散落历史废弃文档。
