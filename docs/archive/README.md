# 版本与阶段归档库 (archive/)

> **created**: 2026-09-23 ｜ **last-change**: 2026-12-29 ｜ **status**: active

## 1. 简介

本目录用于封存已发布版本或已收口阶段的 C/T 卡片。卡片按真实发布批次归档后，其正文、状态与批次路由一并冻结：现行总账只保留活跃卡片，历史卡片统一通过所在批次的总账检索，依赖校验也经批次总账完成。

归档属于已授权的发版或阶段收口操作；卡片本身进入终态并不会自动触发打 Tag、推送或部署。现行设计文档继续留在 `docs/devel/design/` 下维护。

## 2. 目录导航

| 路径或入口 | 保存内容 | 维护方式 |
|---|---|---|
| [变更现行总账](../devel/change/index.json) | 活跃 C 卡、主题及对应设计正文 | 建卡与状态流转时维护；归档时迁出本批次条目 |
| [任务现行总账](../devel/task/index.json) | 活跃 T 卡、里程碑与依赖 | 建卡与状态流转时维护；归档时迁出本批次条目 |
| `<version>/index.json` | 批次总账（`adflow-archive-batch-v1`），记录本批次 C/T 路由与主题归属 | 归档时新建；后续仅在补入已发布批次时追加 |
| `<version>/change/` | 本批次已 `closed` 或 `cancelled` 的 C 卡 | 归档后只读 |
| `<version>/task/` | 本批次已 `completed` 或 `cancelled` 的 T 卡 | 归档后只读 |

### 归档批次清单

| 项目版本或阶段 | 归档路径 | 归档日期 | 范围说明 |
|---|---|---|---|
| v0.21.0 | `docs/archive/0.21.0/` | 2026-12-29 | C277–C328（52 张：51 张 closed、C296 cancelled——订阅设置与账号表单改版、AGY 切号与额度修复、设置页重排、模型归并与图标、性能与代码治理 C310–C323、移除 Windows 版与文档对齐 C324–C327、测试偶发失败 C328）+ T41–T67（27 张：25 张 completed、T42 与 T48 cancelled——Ollama、Google One AI 与 CodeBuddy 接入、请求日志汇总、三套新主题、台账时区、长按排序、Coding Plan 与月度账单、引导重构、官网重做）；0.20.1 与 0.22.0 未单独发布，C277 与 C310–C323 随本批次归档，卡内 version 原样保留；T01–T04 未声明 version，留在活跃区 |
| v0.20.0 | `docs/archive/0.20.0/` | 2026-12-09 | C268–C270、C274–C276（6 张 closed：Swift 价卡/软件更新决策切换共享策略 FFI 与跨端映射收敛、Rust 工作区/重复实现收口与模块拆分、macOS Harness testTarget 迁移、深浅色渐变过渡、面板 380pt、Tab 顶栏精简）+ T40（1 张 completed：Grok Bot 独立 PKCE OAuth 在线查额）；T01–T04 未声明 version，留在活跃区；0.19.0 拆出的 C268–C270 随本批次完成 |
| v0.19.0 | `docs/archive/0.19.0/` | 2026-11-26 | C248–C267、C271、C272、C273（23 张 closed：请求日志模块与工作台、Windows 适配与加固批次、采集/调度热路径、跨端共享策略首批、依赖与死代码治理、Schema 契约与 Universal 2 打包、官网同步、Nothing 收敛、请求日志重放标记加固与内容签名）+ T34–T39（6 张 completed：Antigravity 接入、请求粒度台账 T35–T38、Grok Bot 订阅周用量）；T01–T04 未声明 version，留在活跃区；C268–C270 待办卡归入下一批次 0.20.0，留在活跃区 |
| v0.18.0 | `docs/archive/0.18.0/` | 2026-11-18 | C226–C247（22 张 closed：0.17.1 批次——总账瘦身、DST/采集与测试治理、面板高度与快捷键、订阅卡收起摘要、出口探测退避与分类、官网版式与动效、订阅失败问题卡、官网 GitHub Pages 入口）+ T28–T33（6 张 completed：订阅额度预警四层重构 T28–T32、官网移动端适配 T33）；T01–T04 未声明 version，留在活跃区；0.17.1 未单独发布，其终态卡经人工决定随本批次归档，卡内 version 原样保留 |
| v0.17.0 | `docs/archive/0.17.0/` | 2026-11-06 | C190–C225（36 张 closed：采集口径与台账健壮性修复 C190–C201、热力图/订阅卡与预警配置 C202–C209、面板交互与主题视觉 C210–C225）+ T26（1 张 completed：用量历史聚合台账）+ T27（1 张 completed：官方网站落地主仓与 Pages 发布）；T01–T04 未声明 version，留在活跃区；2026-11-06 补入 C179–C189（11 张 closed）+ T22–T25（4 张 completed）：0.16.1 未单独发布，其 `sync.commit` 均已包含于 v0.17.0 tag，卡内 `version` 原样保留 |
| v0.16.0 | `docs/archive/0.16.0/` | 2026-11-02 | C157–C178（22 张 closed：订阅卡空态与动效、额度预警气泡、刷新间隔失焦保存、时序趋势图、品牌徽章、打包资源清单、额度轮询门禁、GPT-6.1 价卡、CI 依赖，以及 C171–C178 对抗审查修复批次）+ T19–T21（3 张 completed：模型价格表远端同步与维护页）；T01–T04 未声明 version，留在活跃区 |
| v0.15.0 | `docs/archive/0.15.0/` | 2026-10-29 | C130–C140、C143–C156（25 张 closed：技术债批次、设置窗口侧栏比例/配置项行序/按钮样式/凭据存储面板、面板高度失步修复）+ T18（1 张 completed：订阅多账号命名）；T01–T04 未声明 version，留在活跃区 |
| v0.14.0 | `docs/archive/0.14.0/` | 2026-10-27 | C104–C129（26 张 closed）+ T12–T17（6 张 completed：T12 Windows 托盘预览，T13–T17 M8-跨端共享策略核心）；原 0.13.1 批次统一并入 0.14.0；T01–T04 未声明 version，留在活跃区 |
| v0.13.0 | `docs/archive/0.13.0/` | 2026-10-26 | C081–C103（23 张 closed）+ T09/T10/T11（3 张 completed，M6-软件更新）；T01–T04 已 completed 但未声明 version，留在活跃区 |
| （跨批次·账实修复） | [`ERRATUM.md`](ERRATUM.md) | 2026-10-23 | 历史批次账实修复：v0.9.0–v0.12.2 共 28 张已交付卡（C001–C065 区间）人工口径补收为 `closed` 并归档；同批收拢 8 张正常收口卡（C005–C009/C013/C048/C053） |
| v0.12.2 | `docs/archive/0.12.2/` | 2026-10-22 | C066–C080（15 张 closed）+ T07/T08（2 张 completed）；2026-10-23 补入 C063–C065 |
| v0.12.1 | `docs/archive/0.12.1/` | 2026-10-23 | C058–C062（5 张 closed，账实修复归档） |
| v0.12.0 | `docs/archive/0.12.0/` | 2026-10-16 | C015–C041 + C056/C057（29 张 closed）+ T05/T06（2 张 completed）；2026-10-23 补入 C042–C055 与 C048/C053 |
| v0.11.2 | `docs/archive/0.11.2/` | 2026-10-23 | C014（1 张 closed，账实修复归档） |
| v0.11.1 | `docs/archive/0.11.1/` | 2026-10-23 | C013（1 张 closed） |
| v0.11.0 | `docs/archive/0.11.0/` | 2026-10-23 | C010–C012（3 张 closed，账实修复归档） |
| v0.10.0 | `docs/archive/0.10.0/` | 2026-10-23 | C005–C009（5 张 closed） |
| v0.9.0 | `docs/archive/0.9.0/` | 2026-10-23 | C001–C004（4 张 closed，账实修复归档） |

完成实际归档后在此登记；空项目不预填示例版本或示例卡片。

## 3. 归档规则

- **范围明确**：按卡片 `version` 与本次发布范围筛选归档对象，确认本批次 C 卡均已 `closed`、T 卡均已 `completed`（不再推进的已由用户取消）；其他批次及未完成事项留在活跃区。
- **前提齐备**：先运行 `scripts/adflow-verify --release <version>` 确认本批次所有活跃卡均已进入终态并取得 Exit 0（日常校验 Exit 0 不代表批次已全部终态）。未填 `version` 的活跃卡应先划定批次；若预检提示 `RELEASE_STRANDED`（早于本次发布但仍留在活跃区的终态卡），由人工决定是否随本批次一并归档，卡片原有 `version` 保持不变。发版前还应完成相关构建、测试、发布验收与待办评审。
- **冻结历史**：移动卡片时不修改其状态、验收记录、提交号或 `gate`，唯一允许的补充是在第 3 步随归档提交填写 `sync.tag`。后续修正通过现行设计或新卡记录，不改写历史卡。
- **先提交再打 Tag**：Git Tag 指向的提交必须已包含归档文件移动、总账更新与定稿后的 `CHANGELOG.md`，避免 Tag 与发布记录脱节。
- **分层路由**：本批次条目与主题归属迁入 `<version>/index.json` 并冻结，现行总账删除这些条目但保留 `topics[*].design_doc`，设计正文中的总账链接无需修改。卡号跨版本不复用，新卡号由 `--next-id` 覆盖全部批次计算。旧项目若仍在现行总账中保留历史条目依然有效（仅提示 `LEDGER_ARCHIVED_ENTRIES`），可按第 6 节择机瘦身。
- **不覆盖目标**：移动前逐一检查目的路径，遇到同名文件先查明冲突，禁止直接覆盖。归档动作本身不要求修改设计正文或重新编号。

## 4. 发版归档步骤

预检 JSON 中的 `members` 会列出正文或总账版本命中的所有卡号（含已归档卡片）。请对照预期发布范围核查 `version_conflicts`，冲突未解决前暂缓发版；移动后复核同一批次集合、实际路径与终态。Exit 0 后仍须核对业务证据与发布授权。

以下路径均相对于项目根目录，`<version>` 替换为真实版本号：

1. **核定范围并创建目录**：列明本次归档的卡号与原路径，运行批次预检取得 Exit 0，确认目标路径无冲突后创建 `docs/archive/<version>/change/` 和 `task/`，不移动其他批次文件。

```bash
scripts/adflow-verify --release <version> --json
```

2. **移动终态卡片**：将核定的 C/T 卡移入对应轨道目录，核对文件数量与内容完整，不覆盖已有文件。
3. **建立批次总账并定稿 CHANGELOG**：
   - 新建 `docs/archive/<version>/index.json`，声明 `"$schema": "adflow-archive-batch-v1"` 并填写 `release`、`archived_at`。
   - 将本批次卡片的登记条目原样迁入 `cards` / `tasks`，把 `file` 改为归档路径（如 `docs/archive/<version>/task/T01.json`），并将对应主题归属迁入同名主题。
   - 从现行总账删除已迁出的条目与主题引用，保留 `topics[*].design_doc`，并在第 2 节「归档批次清单」登记本次归档。
   - 按第 7 节定稿根目录 `CHANGELOG.md`：将 `[Unreleased]` 改为 `[<version>] - <发布日期>` 并新建空的 `[Unreleased]`，将本批次卡号链接改指归档路径，同步更新文末对比链接；使用 `sync.tag` 的项目同时为本批次 C 卡填好即将打出的 Tag 名。
4. **复核、提交并打 Tag**：运行普通校验，并用 `scripts/adflow-verify --topic <主题>` 验证能从设计主题定位到归档卡，确认无新增 `ARCHIVE_UNREGISTERED`，且除 `sync.tag` 外未改动任何卡片或设计正文。若归档区出现非终态卡，会触发 `ARCHIVE_NON_TERMINAL`（Exit 4），必须移回活跃区或先走完收口流程，禁止直接手改状态。确认 Exit 0 后提交归档、总账与 CHANGELOG 变更，在获得发布授权后于该提交上打 Tag（推送至远端另须授权）。

```bash
scripts/adflow-verify --json
git tag -a <version> -m "Release <version>"
```

后续任务可通过批次总账只读引用归档依赖的 `completed` 状态。校验器会检查归档文件的存在性、身份、状态一致性及终态要求；未经总账登记直接放入归档目录的卡片同样受检，并以 `ARCHIVE_UNREGISTERED` 提示补登。校验器不按当前规则重验或回写归档卡的 `gate` 与证据字段，归档后的 Exit 0 也不替代归档前的业务验收。

若归档中途中断，保留已完成移动与现有记录，按实际路径补齐剩余路由即可，不要批量重复移动。构建产物、运行数据与临时报告仍留在 `local/`，不要借归档清理 `local/` 或 `_adflow_backup/`。

### 补入已发布的批次

发版后发现有终态卡漏归档，或 `RELEASE_STRANDED` 提示的卡片实际已随某个已发布版本交付时，经用户确认后可补入对应批次，不新建批次、也不移动已有 Tag：

1. **核对交付版本**：逐卡运行 `git merge-base --is-ancestor <sync.commit> <Tag>`，退出码为 0 说明属于该版本（多个 Tag 同时满足时取最早的一个）。不属于已发版本的卡留在活跃区随下一批次归档；缺少 `sync.commit` 的卡由用户指定去向。
2. **移动并追加登记**：按上文第 2、3 步移动卡片，把条目与主题归属追加到该批次现有的 `index.json`，并从现行总账删除。保留已有条目、`release` 与 `archived_at` 不变，卡片 `version` 保持原值，使用 `sync.tag` 的项目补填该 Tag 名。遇到同名文件或同号条目时先停止核查。
3. **更新记录并复核**：在「归档批次清单」的范围说明中注明补入日期与卡号，把 `CHANGELOG.md` 中对应卡号链接改为归档路径。确认普通校验与 `--release <version>` 均返回 Exit 0 且不再提示这些卡片后，作为新提交保存。

## 5. 历史批次账实修复

升级到新版治理规范后，历史归档区中原本就存在的非终态卡会被普通校验识别为 `ARCHIVE_NON_TERMINAL`（Exit 4）。这是对既有归档前置条件的机器核查，并非升级本身引入的故障；**任何改写归档卡状态的操作都必须由人工定口径，AI 不得代办**：

1. **盘点事实**：运行 `scripts/adflow-verify --json` 列出全部问题，逐卡对照 Git Tag、`CHANGELOG.md`、Git 历史与运行事实，确认工作是否已随该版本实际交付。
2. **人工定口径**（每卡三选一）：
   - **补收**（已交付）：状态改为 `closed` / `completed`，卡内追加 `closure` 豁免说明人工依据与佐证；严禁伪造 `user_quote`、`signoff`、`gate` 或 `sync.commit`，缺失字段留空即可。
   - **回迁**（未完成且仍有效）：移回活跃卡池，按正常流程推进并通过真实门禁。
   - **废弃**（未完成且不再需要）：人工判定后置为终态并写明废弃依据。
3. **对齐派生记录**：同步修正总账或批次总账中的状态字段、里程碑状态及 `topics` 登记。
4. **登记勘误**：在该批次归档目录建立勘误记录（如 `ERRATUM.md`）并登记到第 2 节批次清单，写明事故原因、涉及卡号、处置口径、日期与审计声明（明确该版本验收以 Tag、CHANGELOG 与运行事实为准，卡片状态系人工补正）。
5. **建议建卡留痕**：本次治理修复可按正常变更流建一张 C 卡走完 `verified` → `closed`，以人工定口径的对话原话作为合规 `user_quote`。
6. **复核收口**：确认普通校验与 `--mode init` 均通过，并在 `CHANGELOG.md` 记录本次治理修复。

## 6. 现行总账瘦身

早期规范在现行总账中保留了全部历史条目，会导致总账随卡片增多而不断膨胀。升级后校验器会以 `LEDGER_ARCHIVED_ENTRIES` 汇总提示仍留在现行总账中的归档记录；旧布局依然兼容，升级不会自动迁移。需要瘦身时经人工授权一次性完成，**不修改、不移动任何卡片文件**：

1. **保存基线**：在干净工作区运行 `scripts/adflow-verify --json`、`--next-id change`、`--next-id task`，以及各主题的 `--topic <主题> --json`，留存输出作为对照。
2. **补建批次总账**：按现行条目 `file` 所在的归档目录分组，为各批次新建 `docs/archive/<version>/index.json`（格式同第 4 节第 3 步，`release` 取目录名，`archived_at` 取第 2 节批次清单日期）。将登记条目原样迁入，并把对应 `topics` 归属移入同名主题。目标文件已存在时先核查，禁止覆盖；项目自建的历史快照（如 `<version>/change/index.json`）保持原样。
3. **清理现行总账**：删除已迁移的条目与主题引用，保留 `topics[*].design_doc`、`milestones` 以及所有活跃条目。
4. **等价复核**：重跑第 1 步全部命令——除 `LEDGER_ARCHIVED_ENTRIES` 消失外，其余发现、退出码、`--next-id` 与各主题 `--topic` 结果必须完全一致，且无新增 `ARCHIVE_UNREGISTERED`。若存在差异，立即停止并撤回改动，不放宽检查。
5. **建议建卡留痕**：本次瘦身可按正常变更流建一张 C 卡走完 `verified` → `closed`，并记入 `CHANGELOG.md`。

## 7. CHANGELOG 编写规范

### 7.1 基础标准

- **格式与版本**：严格遵循 [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/) 与 [Semantic Versioning 2.0.0](https://semver.org/spec/v2.0.0.html)。
- **读者定位**：面向用户与维护者快速扫读，而不是研发实现报告或测试验收纪要。
- **版本块头**：未发布区固定为 `## [Unreleased]`；已发布版本固定为 `## [X.Y.Z] - YYYY-MM-DD`，不使用 `---` 分隔线。
- **底部对比链接**：文件末尾维护 `[Unreleased]` 及全部版本的仓库 Compare / Tag 参考链接；历史非常规 tag（如 `v0.1`）在标题使用 `0.1.0`、底部链接指向真实 tag。

### 7.2 分类与顺序

每个版本仅使用标准 6 类，并严格按以下顺序排列，**空分类一律省略**，禁止自创小节（如「已知限制」「其他」）：

1. `### Added`（新增用户可见能力）
2. `### Changed`（已有功能、交互、性能或流程的调整；破坏性变更需在标题注明「（破坏性变更）」）
3. `### Deprecated`（即将废弃的能力）
4. `### Removed`（正式移除的功能或平台）
5. `### Fixed`（缺陷修复与稳定性加固）
6. `### Security`（安全漏洞修复或权限加固）

### 7.3 单条写作模板与硬约束

每条必须严格遵循单一扁平结构：

```markdown
- **<变更了什么功能>**：<为什么改 / 解决了什么问题或带来什么效果>（[Cxxx](docs/devel/change/Cxxx.json)）。
```

- **一句话原则**：每条只写 **1 句**，常规条目正文控制在 **30–70 字**（不含链接），重大特性不超过 **100 字**。
- **禁止嵌套列表**：不允许使用缩进子要点（`  - `）。
- **必须保留加粗标题**：`- **标题**：` 结构便于快速扫读及项目发布脚本自动提取更新摘要，标题需简短、无技术缩写堆砌。
- **卡号与路径**：
  - 涉及的已闭环卡号统一放在句末中文括号内，以中文顿号分隔并附仓库相对路径链接，如 `（[T56](docs/devel/task/T56.json)、[T57](docs/devel/task/T57.json)）`。
  - 归档发版时，对应批次的卡号链接同步改指向 `docs/archive/<version>/...`。
- **同类项合并**：同一版本内的纯内部工程项（代码拆分、死代码清理、测试迁移、文档同步）合并为 **1–2 条** 概括说明，末尾集中挂载全部相关卡号，不与核心用户功能逐条平铺。

### 7.4 禁止写入的内容（已归档在卡片 JSON 中）

- 内部类名、函数名、私有字段名、数据库或存储 schema 版本号（除非直接影响用户配置或数据迁移）。
- 设计文档编号与规则号（如 `design/03 规则 36`）。
- 具体像素值、色值、动画毫秒数、贝塞尔曲线参数等界面实现细节。
- 单元测试/验证用例数量、具体排查过程、环境验收缺口说明（已知缺口按收口规则单独呈报）。

### 7.5 正反例对照

- **反例（禁止）**：
  - `**重构用量统计卡片（[C034](docs/devel/change/C034.json)）**：按 design/03 规则 12，主题统一无框图标，顶栏加 1pt 分隔线并改为 ThreeColumnLayout（15pt/11pt），从 local.db 回填字段，轮询退避改为 5s→10s→20s→30s，补 18 个单测……`
- **正例（推荐）**：
  - `**重构用量统计卡片与本地刷新退避**：统一各主题图标样式并改以速率列表呈现，同时为本地刷新启用更短的重试退避以加快恢复（[C034](docs/devel/change/C034.json)）。`

### 7.6 写入后自检

1. 所有条目均为单层 `- **标题**：说明（链接）。` 格式，无嵌套、无空分类、顺序符合标准。
2. 所有已闭环卡号均已出现且 Markdown 链接零断链（`scripts/adflow-verify` 退出码 0）。
3. 发版前通过项目自有的发布说明与流水线校验脚本（如有）；同步托管平台 Release（如 GitHub Release）时，将相对路径 `docs/...` 转为对应仓库的完整链接并在末尾附 `**Full Changelog**` 对比链接。

---

## 附：项目既有约定（升级保留）

> 本节为 Bruce 项目在 ad-flow 早期版本下积累的项目级约定，规范升级时逐字保留；其余受管章节已同步至 v1.10.0。

**归档实况（2026-11-26，随 v0.19.0 tag 封箱）**

| 项 | 实况 |
|---|---|
| 变更卡 | 23 张（C248–C267、C271、C272、C273），全部 `closed`；`sync.tag` 统一填写 `v0.19.0`；C272/C273 建卡批次原为 0.20.0，随本次发布归入 0.19.0（其修复直接改的是 0.19.0 代码）；C268–C270 待办卡版本 0.20.0，留在活跃区 |
| 任务卡 | 6 张（T34–T39：Antigravity 接入 T34、请求粒度台账 T35–T38、Grok Bot 订阅周用量 T39），全部 `completed`；T01–T04 未声明 version，留在活跃区 |
| 批次预检 | `scripts/adflow-verify --release 0.19.0` Exit 0；归档后普通校验与 `--release 0.19.0` 均 Exit 0（仅 T01 `TASKS_NOT_ALL_DONE` ADVISORY） |
| 版本纪律 | 根 `VERSION`、`website/VERSION`、`apps/win/src-tauri/tauri.conf.json`、README 徽章与正文版本行统一为 `0.19.0` |
| 卡片内容 | 迁移仅改物理位置与 C 卡 `sync.tag`，验收、`gate`、状态与 `version` 未改写 |
| 断链核验 | CHANGELOG 23 处批次卡链接已改写为 `docs/archive/0.19.0/...`，全仓无残留活跃路径引用 |
| 版本号修正 | 2026-11-26 首次以 v0.20.0 发布后，维护者指出 0.19.0 不应作为内部号缺失于发布页，遂将本次发布重编号为 v0.19.0：归档目录、C272/C273 的 `version`、`sync.tag`、CHANGELOG/README/VERSION 一并修正，C268–C270 回到 0.20.0 批次。v0.20.0 tag 与 Release 删除，v0.19.0 重新构建发布 |

**归档实况（2026-11-18，随 v0.18.0 tag 封箱）**

| 项 | 实况 |
|---|---|
| 变更卡 | 22 张（C226–C247），全部 `closed`；`sync.tag` 统一填写 `v0.18.0`；0.17.1 未单独发布，卡内 `version` 原样保留 |
| 任务卡 | 6 张（T28–T33：订阅额度预警四层重构 T28–T32、官网移动端适配 T33），全部 `completed`；T01–T04 未声明 version，留在活跃区 |
| 批次预检 | 归档前 `scripts/adflow-verify --release 0.18.0` Exit 0，以 `RELEASE_STRANDED` 报出 0.17.1 终态卡 22 张，人工决定随本批次归档；归档后普通校验与 `--release 0.18.0` 均 Exit 0（仅 T01 `TASKS_NOT_ALL_DONE` ADVISORY） |
| 版本纪律 | 根 `VERSION`、`website/VERSION`、`apps/win/src-tauri/tauri.conf.json`、README 徽章与正文版本行统一为 `0.18.0` |
| 卡片内容 | 迁移仅改物理位置与 `sync.tag`，验收、`gate`、状态与 `version` 未改写 |
| 断链核验 | CHANGELOG 批次卡链接、`tests/docs/README.md` 与 `design/03` 的对应 Markdown 链接已改写为 `docs/archive/0.18.0/...`，归档后无残留活跃路径引用 |

**归档实况（2026-11-06，随 v0.17.0 tag 封箱）**

| 项 | 实况 |
|---|---|
| 变更卡 | 36 张（C190–C225），全部 `closed`；`docs/devel/change/index.json` 的 `file` 映射已同步刷新为归档路径，并为本批 C 卡填写 `sync.tag = v0.17.0` |
| 任务卡 | 2 张（T26 用量历史聚合台账、T27 官方网站落地主仓与 Pages 发布），全部 `completed`；T27 的 T27-5 以 Pages 实际部署成功（run 42147769532）为证据收口 |
| 批次预检 | `scripts/adflow-verify --release 0.17.0` Exit 0（含 13 条 `CHECKS_NOT_ALL_TRUE` ADVISORY，均为实机项按惯例记 `false` 的既有卡） |
| 版本纪律 | 根 `VERSION`、`website/VERSION`、`apps/win/src-tauri/tauri.conf.json`、README 徽章与正文版本行统一为 `0.17.0`；`check-site-sync` 在 0.17.0 下通过 |
| 卡片内容 | 迁移仅改物理位置与 `sync.tag`，验收、`gate` 与状态未改写 |
| 断链核验 | 归档前 `design/03` 指向本批卡的 9 处链接改为归档路径，归档后 0 断链 |
| 补入（2026-11-06） | 0.16.1 滞留卡 C179–C189（closed）与 T22–T25（completed）：`scripts/adflow-verify --release 0.17.0` 以 `RELEASE_STRANDED` 报出 15 张、`--release 0.16.1` Exit 0；逐卡核实 `sync.commit` 均为 v0.17.0 tag 的祖先且 CHANGELOG 已记于 `[0.17.0]`，故并入本批次。卡片仅迁移位置并为 C 卡填写 `sync.tag = v0.17.0`，验收、`gate`、状态与 `version` 未改写；登记与主题归属写入本批次总账 `index.json`；仓内无 Markdown 链接指向原路径 |

**归档实况（2026-11-02，随 v0.16.0 tag 封箱）**

| 项 | 实况 |
|---|---|
| 变更卡 | 22 张（C157–C178），全部 `closed`；其中 C157/C158/C164–C168 由维护者以「确认」知情验收后收口（未执行的真机实测项按项目惯例记 `false`，产生 `CHECKS_NOT_ALL_TRUE` ADVISORY）；`docs/devel/change/index.json` 的 `file` 映射已同步刷新为归档路径 |
| 任务卡 | 3 张（T19–T21 模型价格表远端同步与维护页），全部 `completed`；T01–T04 未声明 version，留在 `docs/devel/task/` |
| 批次预检 | `scripts/adflow-verify --release 0.16.0` Exit 0（含 7 条 `CHECKS_NOT_ALL_TRUE` ADVISORY） |
| 卡片内容 | 迁移只改物理位置；C157/C158/C164–C168 的验收字段与 `gate` 在归档前按收口流程补齐，其余卡片一字未改；目录冻结只读 |
| 断链核验 | 归档前全仓指向本批卡的 Markdown 链接 5 处（`design/03` → C157/C158/C159，`design/04` → C161/C166），已同步改写为归档路径，归档后 0 断链 |

**归档实况（2026-10-27，随 v0.14.0 tag 封箱）**

| 项 | 实况 |
|---|---|
| 变更卡 | 26 张（C104–C129），全部 `closed`；`docs/devel/change/index.json` 的 `file` 映射已同步刷新为归档路径 |
| 任务卡 | 6 张（T12 Windows 托盘动态配额与亚克力预览卡、T13–T17 M8-跨端共享策略核心），全部 `completed`；T01–T04 未声明 version，留在 `docs/devel/task/` |
| 批次归属 | 原 0.13.1 批次（C104–C129）与 T12 统一并入 0.14.0，未单独发布 0.13.1；卡片自身的 `version` 已随批次统一更新 |
| 卡片内容 | 一字未改，仅迁移物理位置；目录冻结只读 |
| 断链核验 | 归档前全仓指向本批卡的 Markdown 链接 3 处（`design/04` → C108/C111/C112），已同步改写为归档路径，归档后 0 断链 |

**归档实况（2026-10-26，随 v0.13.0 tag 封箱）**

| 项 | 实况 |
|---|---|
| 变更卡 | 23 张（C081–C103），全部为 `closed` 状态；`docs/devel/change/index.json` 的 `file` 映射已同步刷新为归档路径 |
| 任务卡 | 3 张（T09 发版管线 latest.json 清单、T10 macOS 软件更新全链路、T11 Windows 软件更新全链路，同属 M6-软件更新），状态为 `completed`；T01–T04（M1-Windows适配）已 `completed` 但未声明 `version`，不属本批次，故留在 `docs/devel/task/` |
| 卡片内容 | 一字未改，仅迁移物理位置；目录冻结只读 |
| 断链核验 | 归档前全仓指向本批 26 张卡的 Markdown 链接共 4 处（`docs/devel/design/03-菜单栏状态与多风格原生渲染.md` 变更历史表 → C098/C100/C102/C103），已同步改写为归档路径，归档后 0 断链 |

**归档实况（2026-10-22，随 v0.12.2 tag 封箱）**

| 项 | 实况 |
|---|---|
| 变更卡 | 15 张（C066–C080），全部为 `closed` 状态；`docs/devel/change/index.json` 的 `file` 映射已同步刷新为归档路径 |
| 任务卡 | 2 张（T07 Agent 用量工作台、T08 Windows 视觉重塑与工作台对齐），状态为 `completed`；T01–T04 仍为 `in_progress`（待 Windows 真机验收），故留在 `docs/devel/task/` |
| 卡片内容 | 一字未改，仅迁移物理位置；目录冻结只读 |
| 断链核验 | 归档前全仓指向这 17 张卡的 Markdown 链接共 4 处（`docs/official/Windows应用设计.md` → C066；`docs/official/Windows用量工作台设计.md` ×2 与 `docs/official/Bruce设计文档.md` → T08），已同步改写为归档路径，归档后 0 断链 |
| 累积说明 | v0.12.1 发布时未执行归档 SOP，故本次一并收拢了 v0.12.0 封箱之后新闭环的 C066–C080（其 `version` 声明分别为 v0.12.1 / v0.12.2 周期，卡内原样保留） |

**归档实况（2026-10-16，随 v0.12.0 tag 封箱）**

| 项 | 实况 |
|---|---|
| 变更卡 | 29 张（C015–C041 + C056/C057），全部为 `closed` 状态；`docs/devel/change/index.json` 的 `file` 映射已同步刷新 |
| 任务卡 | 2 张（T05 Jev 适配、T06 ClinePass 适配），状态为 `completed`；T01–T04 仍为 `in_progress`（待 Windows 真机验收），故留在 `docs/devel/task/` |
| 卡片内容 | 一字未改，仅迁移物理位置；目录冻结只读 |
| 断链核验 | 全仓指向 `change/Cxxx.json` / `task/Txx.json` 的 Markdown 链接 6 条，全部指向仍留在 `docs/devel/` 的 C001–C004，归档后 0 断链 |
| 首次执行说明 | 本目录此前只有 README，16 个历史 tag 均未执行归档 SOP。本次为首度执行，故除本版本周期闭环的卡外，也一并收拢了此前已发版但未归档的 C015–C018（其自身 `version` 声明分别为 v0.11.3 / v0.11.4 / v0.11.5，卡内原样保留，未按发版版本重新归属）。C001–C014 虽已随 v0.9.0–v0.11.2 发布，但状态仍为 `verified` 而非 `closed`，按 SOP 第 2 步「仅迁移 closed 卡片」留在 `docs/devel/change/` |
| C056/C057 补充说明 | 这两张卡是 v0.12.0 发布**之后**核对产物时才发现的缺陷（Windows 安装包版本号脱源、macOS 产物退化为 arm64 单架构），当日修复并重跑流水线覆盖产物；由维护者在重打包指令中一并授权收尾，故随本次封箱一起归档，使其与 v0.12.0 的实际发布内容对齐 |
