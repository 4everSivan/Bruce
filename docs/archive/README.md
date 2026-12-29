# 版本与阶段归档库 (archive/)

> **created**: 2026-09-23 ｜ **last-change**: 2026-12-29 ｜ **status**: active

## 1. 简介

本目录封存已发布版本或已收口阶段的 C/T 卡片。按真实发布批次归档，卡片内容、状态与本批次路由一起冻结：现行总账只登记活跃卡，归档卡由所在批次的批次总账路由，历史与依赖查询经批次总账完成。

归档属于已授权的发版或阶段收口操作；卡片完成不会自动授权打 Tag、推送或部署。现行设计继续在 `docs/devel/design/` 维护。

## 2. 索引

| 入口或位置 | 保存内容 | 维护方式 |
|---|---|---|
| [变更现行总账](../devel/change/index.json) | 活跃 C 卡、Topic 与设计正文的对应 | 建卡与转状态时维护；归档时移出本批次登记 |
| [任务现行总账](../devel/task/index.json) | 活跃 T 卡、阶段与依赖 | 建卡与转状态时维护；归档时移出本批次登记 |
| `<version>/index.json` | 本批次总账（`adflow-archive-batch-v1`）：C/T 卡路由与主题归属 | 归档时新建；之后只按「补入已发布的批次」追加 |
| `<version>/change/` | 本批次 `closed` 或 `cancelled` C 卡 | 归档后只读 |
| `<version>/task/` | 本批次 `completed` 或 `cancelled` T 卡 | 归档后只读 |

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

完成实际归档后登记本表；空项目不预建示例版本或填入示例卡片。

## 3. 归档规则

- **范围明确**：按卡片 `version` 和本次发布范围选择卡片，确认本批次 C 卡均 `closed`、T 卡均 `completed`，不再推进的已由用户取消；其他批次卡和未完成事项留在活跃区。
- **前提齐备**：以 `scripts/adflow-verify --release <version>` 核定本批次全部活跃卡为终态并取得 Exit 0（普通校验 Exit 0 本身不证明批次终态——非终态活跃卡没有状态前置要求）；未填 `version` 的未收口卡先划定批次；预检以 `RELEASE_STRANDED` 提示批次早于本次发布、仍滞留活跃区的终态卡，由人工决定是否随本批次归档（卡片 `version` 保持原值）。相关构建、测试及项目要求的发布验收完成，todo 已评审。
- **冻结内容**：移动卡片不改写其状态、验收、提交或 `gate`；唯一例外是第 3 步随归档提交填写的 `sync.tag`。后续补充与修正使用现行设计或新卡表达，不重写历史卡。
- **Tag 最后打**：Tag 指向的提交必须已包含归档移动、总账更新与定稿的 CHANGELOG；先打 Tag 再补归档或 CHANGELOG 会让 Tag 与发布记录不一致。
- **分层路由**：本批次卡片的登记条目与主题归属随卡片迁入 `<version>/index.json` 并冻结，现行总账删除这些登记，`topics[*].design_doc` 继续保留，设计正文的总账链接不变。卡号不复用，新卡号以 `scripts/adflow-verify --next-id change|task` 覆盖全部批次计算。旧项目在现行总账中保留归档登记仍然有效（`LEDGER_ARCHIVED_ENTRIES` 旁路提示），可按第 6 节瘦身。
- **保护目的地**：移动前核对每个目的路径；已有同名文件时先查明冲突，禁止覆盖。归档动作本身不要求改动设计正文或重编号。

## 4. 发版归档四步

预检 JSON 的 `members` 包含正文或登记版本命中的卡号，含已归档事项。对照预期范围检查 `version_conflicts`，冲突未消解时暂缓发布。移动后复核同一批次集合、实际路径与终态。Exit 0 仍须核对业务证据和人工授权。

所有路径相对于项目根目录；`<version>` 替换为真实发布批次。

1. **核定范围并建立目录**：列明本次卡号与原路径，运行批次预检取得 Exit 0，检查目的路径后建立 `docs/archive/<version>/change/` 和 `task/`；不移动其他批次内容。

```bash
scripts/adflow-verify --release <version> --json
```

2. **移动终态卡片**：将核定的 C/T 卡移动到对应轨道目录，核对文件数量与内容完整性，不覆盖现有文件。
3. **写入批次总账、更新现行总账并定稿 CHANGELOG**：新建 `docs/archive/<version>/index.json`，声明 `"$schema": "adflow-archive-batch-v1"` 并填写 `release`、`archived_at`；把本批次卡片的登记条目原样移入其 `cards` / `tasks`，`file` 改为实际归档路径（如 `docs/archive/<version>/task/T01.json`），把各卡在现行 `topics` 中的归属移入清单同名主题。随后从现行总账删除这些登记与主题引用，保留 `topics[*].design_doc`，完成后登记第 2 节「归档批次清单」表。根目录 CHANGELOG 的 `[Unreleased]` 改为 `[<version>] - <发布日期>` 并新建空的 `[Unreleased]`，本批次卡片链接改指归档路径；项目使用 `sync.tag` 时为本批次 C 卡填写即将打出的 Tag 名。
4. **复核、提交并打 Tag**：再次运行普通校验，以 `scripts/adflow-verify --topic <主题>` 从设计主题定位归档卡，核对路径、卡号、状态与依赖可达，且没有新增 `ARCHIVE_UNREGISTERED`；确认本次归档未改变设计正文或除 `sync.tag` 外的卡片内容。归档区出现非终态卡将被判 `ARCHIVE_NON_TERMINAL` 确定性违规（Exit 4），必须移回活跃区或先完成收口，禁止以改状态方式静默"补票"。Exit 0 后提交本次归档、总账与 CHANGELOG 变更，在发布已获授权时于该提交上打 Tag；推送另需授权。

```bash
scripts/adflow-verify --json
git tag -a <version> -m "Release <version>"
```

后续任务可经批次总账只读使用归档依赖的 `completed` 状态。校验器核对归档文件存在、身份、状态一致性，并要求归档区只含终态卡（非 `closed`/`completed`/`cancelled` 即 `ARCHIVE_NON_TERMINAL`）；未经现行总账或批次总账登记、直接放入归档目录的卡同样受检，并以 `ARCHIVE_UNREGISTERED` 提示补登路由。校验器不按当前业务规则重验或回写归档卡的 `gate` 与证据字段，归档后的 Exit 0 也不能替代归档前的业务验收。

中断时保留已完成移动及现有记录，按实际路径修复剩余路由，不批量重复移动。构建产物、运行数据和临时报告仍留在 `local/`，不以归档名义清理 `local/` 或 `_adflow_backup/`。

### 补入已发布的批次

发版后才发现终态卡漏归档，或 `RELEASE_STRANDED` 提示的卡其实已随某个已发布版本交付时，经用户确认后补入该版本的批次，不新建批次，不移动 Tag：

1. **核对交付版本**：逐卡运行 `git merge-base --is-ancestor <sync.commit> <Tag>`，退出码为 0 才属于该版本，有多个 Tag 满足时取最早的一个。其余卡留在活跃区随下一批次归档；没有 `sync.commit` 的卡由用户指定去向。
2. **移动并追加登记**：按上述第 2、3 步移动卡片，把登记与主题归属追加到该批次已有的 `index.json`，并从现行总账删除。已有条目、`release` 与 `archived_at` 不变，卡片 `version` 保持原值，使用 `sync.tag` 的项目填写该 Tag 名。同名文件或同号条目已存在时停止并查明。
3. **记录与复核**：在「归档批次清单」的范围说明中注明补入日期与卡号，把 CHANGELOG 中这些卡的链接改指归档路径。普通校验与 `--release <version>` 均为 Exit 0，且不再提示这些卡后，作为新提交保存。

## 5. 历史批次账实修复

升级到新版治理规范后，历史归档区中的非终态卡会被普通校验暴露为 `ARCHIVE_NON_TERMINAL`（Exit 4）。这是对既有归档前置条件的机器覆盖，属预期暴露而非升级引入的故障；**改写任何归档卡状态都必须由人工治理口径驱动，AI 不得代办**。流程：

1. **盘点**：运行 `scripts/adflow-verify --json` 列出全部发现，逐卡对照 Git Tag、CHANGELOG、git 历史与运行事实，核实该卡工作是否已随版本实际交付；
2. **人工定口径**（每卡三选一）：**补收**（已交付：状态改 `closed`/`completed`，卡内追加 `closure` 豁免标注注明人工决策依据与佐证，严禁伪造 `user_quote`/`signoff`/`gate`/`sync.commit`，缺失即留空由标注说明）；**回迁**（未完成且事项仍有效：移回活跃卡池按正常双轨流程推进，自然过门禁留真实 gate）；**废弃**（未完成且已无意义：人工判定后置终态并注明废弃依据）；
3. **修正派生矛盾**：总账或批次总账的状态字段与卡片同步，里程碑状态与成员卡对齐，topics 登记核对；
4. **勘误登记**：在本批次归档目录建勘误记录（如 `ERRATUM.md`）并登记上方批次清单：事故描述、涉及卡号、处置口径与日期、审计声明（该版本验收以 tag、CHANGELOG 与运行事实为准，卡片状态系人工口径修复，非当时真实收口）；
5. **（推荐）治理修复建卡**：本次修复本身按正常变更流建一张 C 卡走完 `verified`→`closed`，人工定口径的会话原话即合规 `user_quote`；
6. **复核收口**：普通校验恢复 Exit 0、`--mode init` 通过，CHANGELOG 记录本次治理修复。

## 6. 现行总账瘦身

旧版规范要求现行总账保留全部历史登记，现行总账因此随卡片总数线性膨胀。升级后校验器以聚合的 `LEDGER_ARCHIVED_ENTRIES` 旁路提示仍留在现行总账中的归档登记；旧布局继续有效，规范同步不自动迁移。需要瘦身时由人工授权一次性执行，**不改写、不移动任何卡片文件**：

1. **保存对照基线**：在干净工作区运行 `scripts/adflow-verify --json`、`--next-id change`、`--next-id task`，并对各主题运行 `--topic <主题> --json`，保存输出；
2. **建立批次总账**：按现行登记 `file` 所在的归档目录分组，为每个批次新建 `docs/archive/<version>/index.json`（同第 4 节第 3 步格式，`release` 取目录名，`archived_at` 取第 2 节「归档批次清单」表的日期）；登记条目原样移入，现行 `topics` 中指向这些卡的归属移入清单同名主题。目的文件已存在时先查明，禁止覆盖；项目自建的历史快照（如 `<version>/change/index.json`）保持原样；
3. **删除现行登记**：从现行总账删除已迁移的条目与主题引用，保留 `topics[*].design_doc`、`milestones` 与全部活跃登记；
4. **等价复核**：重跑第 1 步命令——除 `LEDGER_ARCHIVED_ENTRIES` 消失外，发现清单与退出码不变，`--next-id` 结果不变，各主题 `--topic` 结果不变，且无新增 `ARCHIVE_UNREGISTERED`。任一不等即停止并恢复本次改动，不放宽检查；
5. **（推荐）治理建卡**：本次瘦身按正常变更流建一张 C 卡走完 `verified`→`closed`，并在 CHANGELOG 记录。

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
