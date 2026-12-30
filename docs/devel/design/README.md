# 系统设计中心 (design/)

> **created**: 2026-09-23 ｜ **last-change**: 2026-12-29 ｜ **status**: active

## 1. 简介

本目录保存总体设计与模块设计，描述业务规则、边界、接口和验收依据。已批准设计作为现行基线；尚未实现的能力由 T 卡记录，实际交付以代码和验收证据为准。

**本 README 只提供导航与编写大纲，不能填入任何卡片或索引的 `design_doc` / `design.doc`。** 全局架构挂接总体设计，模块变动挂接具体模块正文。

## 2. 索引

### 2.1 文档组织

| 文档 | 命名 | 职责 |
|---|---|---|
| 总体设计 | `00-系统总体设计.md` | 系统边界、架构分层、模块矩阵和跨模块规则 |
| 模块设计 | `01~99-[模块中文名].md` | 独立领域的需求、契约和业务规则 |
| 执行记录 | [变更总账](../change/index.json) / [任务总账](../task/index.json) | 规则变化、能力交付、验证与依赖 |

### 方案清单索引（功能模块矩阵）

| 文档名称 | 对应 Topic | 文档 ID | 核心职责概述 | 状态 | 最后更新 |
|---|---|---|---|---|---|
| [00-系统总体设计.md](00-系统总体设计.md) | `SystemOverview` | `DESIGN-SYS` | 系统宏观架构全景、分层定义与功能矩阵 | 现行基线 | 2026-12-29 |
| [01-数据采集与多模型计费引擎.md](01-数据采集与多模型计费引擎.md) | `TokenUsage` | `DESIGN-COLLECTOR` | 11 个 Agent 扫描（含 dsh zstd 与 Antigravity 双根会话源）、增量缓存、用量历史台账（含 T51 时区一致性与迁移自愈）、macOS 宿主防 `TZ` 污染（T52）、模型定价与 Token 费用核算 | 现行基线 | 2026-12-29 |
| [02-订阅额度与凭据安全存储.md](02-订阅额度与凭据安全存储.md) | `SubscriptionQuota` | `DESIGN-SUBSCRIPTION` | 14 家 Provider 额度适配（含 Google One AI 官方 CLI 身份/查额、本机凭据快照与人工一键切号，M32；C298/C299 修订）、CodeBuddy 本机 CLI 登录态零配置跟随与积分窗口（M33）、Claude `A\` 图标拆分（C297）、DeepSeek 充值/赠金双列数据契约与展示规范（C305/C306）、POSIX 0600 凭据存储与设置中心 A3 分栏 | 现行基线 | 2026-12-29 |
| [03-菜单栏状态与多风格原生渲染.md](03-菜单栏状态与多风格原生渲染.md) | `MenuBarIndicator` | `DESIGN-DASHBOARD` | 赛博精密环形仪表、看板四主题、订阅卡并列版式与长按浮出排序、Google One AI `D2-B` 同行切池 / `SW-A` 行尾切号（C299 恢复）及全局 5h 优先与单行最多 3 账号收起态（M32）、DeepSeek 余额段充值/赠金双列（C305，规则 37） | 现行基线 | 2026-12-29 |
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

只登记已生成且有真实来源的设计，同时在 [研发索引](../index.json) 登记其路由；空项目保持清单为空。状态如实区分草稿与已批准基线，不把示例登记成项目能力。

## 3. 设计维护规则

- **主题稳定**：模块正文标注 `<!-- @topic: TopicName -->`，卡片的 `target.design_topic` 与其完全一致。总体设计承载跨模块主题，模块设计承载所属领域主题。
- **路径明确**：卡片以项目根目录相对路径挂接正文；设计使用 `[变更总账 (TopicName)](../change/index.json#TopicName)` 提供历史入口。查阅 JSON 时按 `topics[TopicName]` 定位，片段名是主题提示。
- **机器路由**：每份现行设计同时登记到 [研发索引](../index.json) 的 `subsystems[design].designs`，条目为 `{"file": "docs/devel/design/01-模块.md", "topic": "TopicName", "status": "baseline", "title": "模块名"}`；`file` 与 `topic` 必须和正文锚标一致。旧项目没有 `designs` 键时保持只读兼容，校验器仅在声明该键后报告 `DESIGN_ROUTE_DRIFT`（ADVISORY）。
- **规则与历史分开**：正文保持现行规则自洽，演进表仅记编号、类型、简介和规则变化。历史卡的位置由总账维护，设计不直接链接会随归档移动的卡片。
- **决策可追溯**：可能被重新提出的否决方案记入决策记录，写明决策、约束、否决方案和重议条件。只记会改变后续判断的决策，不复述讨论过程；约束失效时按重议条件重新讨论，不静默推翻。
- **变动与证据一致**：C 卡涉及规则变化时，核对 `design.rule_diff` 并回写对应正文；只修实现以符合原规则时，不制造设计变更。新领域先在总体设计登记，再新增模块设计并拆解 T 卡。
- **版本从简**：遵循 [共同元数据约定](../../README.md)，维护 `last-change`，不独立递增设计小版本。未确认内容保持 `draft` 并说明来源或待确认问题；不得填造性能指标、批准记录和验收结果。

## 4. 设计正文大纲

设计正文采用四个顶层章节；旧大纲中的需求、架构、详细设计、扩展与参考资料合并到相应小节。按项目规模填写适用内容，简单模块无需扩展成大型架构方案。

以下为编写大纲，方括号内容需换成真实内容。文档 ID、所属总体等辅助信息放在正文；总体设计省略指向自身的链接。

```markdown
# [模块名称] 设计方案

> **created**: 2026-10-22 ｜ **last-change**: 2026-10-22 ｜ **status**: draft

## 1. 简介

说明背景、模块定位、设计来源及批准情况。

## 2. 索引

- 文档 ID：DESIGN-[MODULE]
- 所属总体：[系统总体设计](00-系统总体设计.md)
- 对应主题：TopicName
- 执行记录：[变更总账 (TopicName)](../change/index.json#TopicName)

## 3. 规范

说明目标与非目标、功能需求、已确认的非功能约束、输入输出与失败条件。
契约写清前置条件和边界；尚未确定的指标说明缺少什么依据。

## 4. 设计详情

### 4.1 架构与行为

说明模块关系、数据流与核心流程；按需要使用 Mermaid 图。

### 4.2 核心业务规则

<!-- @topic: TopicName -->

描述领域模型、算法、接口契约与边界处理。
存储、网络、安全和容灾等仅在本模块涉及时展开。

### 4.3 验证与实现情况

说明如何判定规则成立，列明关联 T 卡、已实现能力和尚未交付项。
来源冲突与未验证结论如实记录，避免把计划写成事实。

### 4.4 规则演进

| 编号 | 类型 | 简介 | 规则演进 |
|---|---|---|---|

### 4.5 决策记录

只记可能被重新提出的否决方案；没有则省略本节。

| 决策 | 约束 | 否决方案 | 重议条件 |
|---|---|---|---|

### 4.6 参考资料

列出实际使用的需求、源码位置、协议或设计材料及其适用范围。
```

## 讨论与建卡输入

先查现有规则再向用户提出取舍。按共同目的、独立验收和回退边界拆合，所有实施改动归卡。新增或修改的规则逐条写成 `- **R1.1** 只导出筛选结果`，避免一条多个要求。明确并发、半途失败、接口数据、范围、原型与验收样例。用户批准后提交设计，再建卡。

T 卡、重大 C 和改变规则或有讨论的 C 卡复用设计正文中按主题唯一的一行记录。下例仅示格式，必须按真实问答填写，工具无法证明对话真实性。L3 另填字符串 architecture、interfaces、failure、acceptance。无编号的老设计可省略 rules。范围变化重新讨论并更新记录。

```markdown
<!-- @grill: {"topic":"Export","level":"L2","question":"导出哪些行？","decision":"当前筛选","approval":"按当前筛选导出","rules":["R1.1"]} -->
```

更多字段用 `--batch FILE`，单张也传数组。C 的 lane 选 micro（微型）、light（轻量）、standard（默认）、major（重大），T 选 single（单点）、standard（默认）、stage（阶段）。微型与轻量同样核对改动、实测和累计行数。单卡 `--light` 仍有效。L0 由标题或 why 说明原因；改变规则在 fields 填 rule_change=true，其他已讨论的 C 填 discussed=true。

```json
[{"track":"task","lane":"single","title":"导出筛选结果","design_topic":"Export","milestone":"M1","card_version":"1.0.0","fields":{"implements":["R1.1"],"checks":[{"rule":"R1.1","item":"筛选后剩 12 条","true_if":"导出 12 行"}]}}]
```

有编号的 T 设计按同一正文汇总分配，暂不实施的编号列入 fields.deferred。检查 rule 可为单个编号或数组，免查理由用 fields.unchecked 按编号登记。计划读取真实分支，需隔离时指定 branch。实施前核对实际分支、适用规范和完整验收条件。

---

## 附：项目既有约定（升级保留）

> 本节为 Bruce 项目在 ad-flow 早期版本下积累的项目级约定，规范升级时逐字保留；其余受管章节已同步至 v1.10.0。

4. **历史资产统一归档隔离**：
   - 所有历史设计原型（HTML Demo）与旧版开发过程记录，一律归档于 `_adflow_backup/original_docs/` 妥善留存；
   - `docs/` 根树下严格仅保留现行微设计基线，杜绝散落历史废弃文档。
