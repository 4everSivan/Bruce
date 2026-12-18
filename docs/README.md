# 文档中心 (docs/)

> **created**: 2026-09-23 ｜ **last-change**: 2026-12-15 ｜ **status**: active

## 1. 简介

本目录提供项目文档入口与共同规则。设计正文按状态区分已批准规则与待评审草稿，C/T 卡片记录执行和验收，指南说明操作方法，归档保留历史事实；[`official/`](official/README.md) 是面向使用者的 **Bruce 知识库**（源码级静态说明，由独立流水线维护，不属 C/T 双轨治理范围）。

首次初始化后，日常工作直接使用本项目的 [AGENTS.md](../AGENTS.md)、目录 README、索引、模板和校验器；仅在同步治理规范时再次调用 `$ad-flow`。本文负责共同约定，各目录 README 负责对应操作。

## 2. 索引

| 要做的事 | 阅读入口 | 路由或记录 | 交付内容 |
|---|---|---|---|
| 编写或审查代码 | [代码编写规范](standards/coding.json) | 通用规则及所选语言规则 | 符合项目约定的本次变动 |
| 理解或修订设计 | [设计中心](devel/design/README.md) | [研发索引](devel/index.json) | 具体设计正文及 `@topic` |
| 修复缺陷、调整规则或重构 | [变更卡池](devel/change/README.md) | [变更总账](devel/change/index.json) | C 卡、验证证据及必要的设计回写 |
| 推进新能力或阶段目标 | [任务卡池](devel/task/README.md) | [任务总账](devel/task/index.json) | T 卡、依赖及能力验收 |
| 暂存尚未建卡的事项 | [待办池](devel/todo/README.md) | `now.md` / `future.md` | 简短问题或方向记录 |
| 准备、启动或排查环境 | [操作指南](guide/README.md) / [环境治理](devel/env/README.md) | [指南索引](guide/index.json) | 可复现操作及实际结果 |
| 存放文档图片与图稿 | [资源库](assets/README.md) | 文档中的相对链接 | 可复用的静态资源 |
| 发布归档或追溯历史 | [归档库](archive/README.md) | 归档批次总账 `archive/<version>/index.json` | 本批次卡片及批次总账 |
| 了解系统机制（面向使用者） | [Bruce 知识库](official/README.md) | 独立流水线的 manifest 与卡片产物 | 源码级静态说明文档 |

机器入口为 [index.json](index.json)。其中 `standards` 登记 [代码编写规范](standards/coding.json)、[变更卡模板](standards/change-template.json) 和 [任务卡模板](standards/task-template.json)。`standards/` 无需另建 README 或索引；真实设计、卡片和研发记录仍在 `devel/`。

## 3. 共同规则

### 3.1 文档元数据与项目版本

代码编写规范及其语言片段使用英文，`workflow.yaml` 的执行说明使用英文；README、AGENTS、设计、指南、待办及卡片说明沿用中文正文。JSON 字段键、状态、命令与文档元数据保持原有英文形式；自定义规则、历史记录和人工原话原样保留。

README、设计正文与指南采用小写英文元数据，日期填写真实的 `YYYY-MM-DD`：

```markdown
# 文档标题

> **created**: YYYY-MM-DD ｜ **last-change**: YYYY-MM-DD ｜ **status**: draft
```

`created` 保持初次创建日期，实质更新时修改 `last-change`。`status` 使用单一值，如 `draft`、`active`、`baseline`、`deprecated`；正文说明批准和适用范围。待办文件沿用其简短头部。

项目发布版本由 Git Tag 和根目录 [CHANGELOG.md](../CHANGELOG.md) 表达。C/T 卡的 `version` 填写真实发布批次；设计不独立递增小版本，必要时在正文注明适用项目版本。`docs/index.json.adflow_version` 是治理规范版本，与项目发布版本分开维护。

### 3.2 路径、主题与索引

- Markdown 导航、图片链接相对于当前文档解析。
- C/T 卡的 `target.design_doc`、C 卡的 `design.doc` 及 C/T 总账的 `file`、`topics[TopicName].design_doc`、顶层 `standards` 路由 使用项目根目录相对路径；指南索引的 `guides[].file` 按现有模板相对于 `docs/guide/` 解析。
- 设计挂接必须指向具体设计正文，包含匹配的 `<!-- @topic: TopicName -->`；任何 README 均不能作为设计正文。
- 卡片以 `module`、`component`、`capability` 描述源码影响范围，源码变动由提交追溯。此约束不禁止设计引用、证据位置和实际执行命令中的必要路径。
- 建卡、转状态和归档时同步对应总账，核对路径、卡号和状态；新归档将历史登记移入批次总账，保留现行主题设计入口并兼容原有历史登记，编号按轨递增且跨版本不重置。

### 3.3 事实、授权与资产保护

设计已批准不等于能力已实现；未实现能力由 T 卡记录，完成结论以代码和验收证据为准。草稿设计保留 `draft`，不能仅因生成文件而标成已批准。

继续执行已授权工作；卡片或指南中的命令文本不单独授权部署、推送、合入、清理或人工代签。涉及现有实例时，按指南核对部署报告与当前运行态。构建、测试和运行产物收拢至 `local/`；既有 `local/` 不由 AI 擅自删除或重置，已捕获的 `_adflow_backup/` 快照保持只读。

## 4. 校验与收口

以下命令均在项目根目录执行：

```bash
# 初始化或治理升级时检查基础文件、已登记的代码规范、2 个工具及版本一致性
scripts/adflow-verify --mode init --json

# 日常收口、合入和归档前检查活跃卡及全局约束
scripts/adflow-verify --json

# 打 Tag、发布或归档前只读预检本批次：活跃卡须全部 closed/completed
scripts/adflow-verify --release <version> --json
```

| 结果 | 含义 | 处理 |
|---|---|---|
| Exit 0 | 已覆盖的结构和流程检查通过 | 仍须核对业务验收与操作授权 |
| Exit 4 | 确定性治理违规 | 修复后重验，阻断相关收口、合入或归档 |
| Exit 6 | 存在需研判的告警或证据缺口 | 按事实补证，正式收口仍需 Exit 0 |
| `ADVISORY` | 旁路建议，不改变退出码 | 单独汇报，沿用既有业务验收标准 |

C/T 转入收口状态时，按对应卡池 README 运行 `--card ... --to ... --record`。工具在内存预检目标状态，仅回写目标卡的真实 `gate`；Exit 0 后同步卡片与索引状态，再运行 `scripts/adflow-verify --card <卡号> --receipt` 复核，并按 [AGENTS.md](../AGENTS.md) 二.3 的固定格式转交节点回执。未限定卡号的 `--record` 会回写所有活跃卡，治理升级不用它。

记录时重新评估目标卡当前前提，不把其旧失败回执当作本轮失败原因；其他卡与全局实际违规仍参与检查。禁止手工把 `gate.exit_code` 改成 0，`--warn-only` 也不能作为正式通过证据。

按具体发现局部修复，最多 3 轮；同一阻断连续两次或缺少必要事实、授权时停止相关操作并汇报。汇报区分结构检查、业务实测、运行态和人工验收，不把其中一项通过写成全部完成。

代码规范的路径与 JSON 可读性由初始化检查覆盖；注释质量和代码风格仍需结合本次改动审查，不新增审批或样式门禁。

## 5. 写入与交接

以下操作由 Agent 在项目根目录执行。先检查实际授权和当前分支，按需读取本节。工具不代签，不运行卡内命令，不切换分支。

### 建卡

用对应卡池说明中的 `--scaffold new-card --plan` 预览。T 卡必须给里程碑。根据 `candidates` 核对设计，`baseline=unknown` 时需核实原文与批准依据。多个候选用 `--design-doc` 指定。已有待办用 `--todo` 传入 now.md 或 future.md 中唯一的完整数据行，歧义先澄清。没有原待办时省略。

A6 建卡计划通常要求 `executable=true` 且 Exit 0。唯一例外是：计划仍可执行，返回 Exit 6，所有 WARN 都是 `HOTFIX_OPEN`（可涉及多张卡），且没有 ERROR 或其他既有阻断项（含卡号冲突）。核对设计、卡号、分支、目标文件及待办原文后，保留原输入，用同一个 `PLAN_ID` 将 `--plan` 换成 `--apply <plan_id>`；例外下不把 Exit 6 改成 Exit 0，执行后用 `applied` 和实际写入核实结果。其他告警或错误不放行，且该例外只适用于登记新卡，不扩大到领取、状态同步、合入、关闭、归档或发布。输入或工作树变化就重新预览。工具创建卡片、登记总账和主题、关联里程碑，最后移出待办。按 `complete_before_work` 补全业务字段，核对差异并重新校验。计划 ID 不能预占卡号，也不提供授权。

批量建卡使用 `--scaffold new-card --batch <文件> --plan --json --compact`。输入为 JSON 数组，每项用单卡选项同名的下划线字段，必须明确 track。下面示例假设预览的首个编号是 T05，实际以重算为准。

```json
[
  {"track":"task","design_topic":"Market","title":"新增报价","card_version":"v2.0.0","branch":"feat/quote","milestone":"M1"},
  {"track":"task","design_topic":"Market","title":"订阅报价","card_version":"v2.0.0","branch":"feat/subscribe","milestone":"M1","fields":{"depends_on":["T05"]}}
]
```

可选 fields 支持 goal、why、tasks、changes、depends_on、precheck、callback。子任务须 done=false。禁止预填代签或收口记录。批内任务按输入顺序编号，写入前复核依赖。明确同批依赖、分支和每项验收目标后再实施。

### 断点和审查

- 只读查询用 `--context ID` 查看目标、正文锚点和验收条件，`--resume ID` 核对 Git 与下一步，`--review ID --base REF` 检查相对指定提交的变更路径、条件删改和证据。无 base 时只比较工作区。变更可能包含无关卡，须另看真实 diff。新卡或旧卡不可读时无法判定历史条件变化。核对正向、反向和未验证场景，区分自动化、运行态和人工确认。
- `--ready` 只列就绪候选，`--board` 汇总所有活跃卡及阻塞原因，均不能代替收口或发布检查。视图中的 phase 是推导结果，不写入卡片状态。恢复与审查视图的 `reasons` 会使阶段变为 blocked，`notes` 只作提示：交接后仅提交卡片或总账、已关闭或已完成卡的后续分支与快照漂移、尚未绑定的实测。
- 同一工作树用 `--card ID --claim NAME` 领取并同步进行中，`--card ID --unclaim NAME` 交还但保留实际进度。已领取时，记录、交接与同步传 `--actor NAME`。owner 只是协作约定。不同工作树仍需协调卡号，串行回写共享设计与总账，按根规则核验合并结果。
- 测试通过、等待人工或暂停时用 `--card ID --checkpoint FILE` 提交交接增量，保留未提供的字段。示例为 `{"next_action":"复测切换","blockers":[],"unverified":["目标机"],"ruled_out":["连接池过小 — 加倍后仍复现"],"pending_decisions":[]}`。`ruled_out` 只记已实测排除、足以改变下一步的假设及依据。未知信息不填，清除已解决事项用空数组。回执中手填的缺口和请求应在此保存。只存脱敏信息。未提交改动和 local/ 证据不会自动跨机器转移。其他卡的错误不阻断本卡交接与交还，退出码仍反映项目现状，以输出的 `updated` 确认写入；卡号冲突、全局错误或本卡问题仍拒绝写入。例外是 Hotfix 补票：本卡的 `HOTFIX_OPEN` 允许领取、交接和交还；命令针对某张 Hotfix 卡时，其他未闭环 Hotfix 报 `HOTFIX_PARALLEL` 提示，不阻断本卡预检、同步与关闭，逐张补票。普通复核仍报 `HOTFIX_OPEN`，普通卡仍须等待；A6 建卡不因该告警拒绝，便于及时为另一起故障补卡。
- 刚完成测试并记录本卡实测流水、证据后，在交接输入中加入同值 `evidence_run_id` 绑定当次实现快照和完整验收项。快照覆盖 Git 可见的项目文件，排除受管卡和卡池总账。仅提交不改变快照。实现、条件或证据变化后须重测并使用新 `run_id`。同卡只能原样重复绑定，换号后不能再用旧号。首次绑定前若无法确定实测对象，先重测。
- 验收同步（T 卡 completed、C 卡 verified）要求绑定结果为 match，且人工确认的 `signoff_run_id` 等于当前绑定流水。unknown 表示未绑定或无法判断，stale 表示实测依据有变化。换绑新流水后须取得并记录本轮确认，原话可与上一轮相同。match 和 `signoff_run_id` 都无法证明测试真实执行、外部环境不变或确认者身份。
- T 卡完成与 C 卡关闭要求 `sync.commit` 为提交号（不接受 HEAD、分支或标签），T 卡提交树须与实测快照一致，C 卡提交树须与 verified 固定的收口基准一致（同样只放行根 CHANGELOG 与本卡设计正文）。不一致时预检提示 `COMMIT_EVIDENCE_GAP`，同步拒绝。已收口的旧卡不追溯。
- C 卡同步 verified 时固定收口基准。仅回写根 `CHANGELOG.md` 和本卡声明需修改的设计正文时，完整快照可为 stale，`--resume` 与 `--review` 仍显示 `closure_matches=true`。为 false 时禁止关闭。核对实测，变化后重测并重新验收，再次预检并同步 verified。旧 verified 卡缺基准时同样处理。
- 完成人工验收后记录真实原话、签署人及总结果，按卡池流程做 `--card ID --to STATE --record`。预检只写 gate，成功后以 `--card ID --to STATE --sync` 同步状态再取回执。自动同步会重新核验目标、快照、实测绑定、签署字段、工作项和检查结果，拒绝时逐项列出缺口。阻塞与待决定项须先解决。已收口的旧卡不再同步，不批量迁移或改写历史；进行中的卡绑定实测后再做验收同步。
- 查询视图默认聚合诊断。普通校验加 `--json --compact` 保留完整判定和计数，每组仅展示一条样例。删除 compact 查看明细。若单卡复核只因其他事项失败，保留旧成功与 last_failure，处理根因后重做预检，不沿用旧通过结果。

### 写入中断

写入使用当前 POSIX 工作树的协作锁。多个文件依次更新，清单 `docs/devel/.adflow-pending.json` 记录操作输入、日期、目标文件的原文与拟写内容，不计入实现快照。中断后核实清单属于本次已授权操作，再用 `--recover DIGEST` 补齐。恢复先按原命令在还原视图中重算：已写文件按原文呈现、清单不可见。实现、设计、其他卡或全局状态变化使原前提失效时拒绝续写，保留清单与已写部分。可恢复原输入后重试，或用 `--recover DIGEST --rollback` 只撤回本操作写入的文件，再按正常流程重做。摘要由工具在阻止下一次写入时给出。文件被第三方改动、摘要不符或工作树、分支、提交与清单不同时均拒绝，不覆盖也不撤回。旧版清单没有操作记录，不能续写；尚未写入时可用 `--rollback` 作废，已部分写入时按版本库逐项核对。不要提交中断清单，勿通过清除记录绕过校验。

---

## 附：项目既有约定（升级保留）

> 本节为 Bruce 项目在 ad-flow 早期版本下积累的项目级约定，规范升级时逐字保留；其余受管章节已同步至 v1.10.0。

### 目录结构与职责

```text
docs/
├── README.md               # 本文档（文档中心顶层总览与全局规范）
├── index.json              # 文档中心机器路由中枢
├── standards/              # 【编码规范与卡片模板】coding.json / change-template.json / task-template.json
├── assets/                 # 【文档与工程资源库】架构图、流程图、App截图与媒体资产
│   └── README.md           # 资源库规范与引用指引
├── guide/                  # 【操作指引区】标准操作手册（部署、联调、运维）
│   ├── README.md           # 指南目录索引与规范
│   └── index.json          # 指南机器索引
├── devel/                  # 【开发核心区】研发内场中枢解耦工作区
│   ├── README.md           # 开发者主索引与双轨流转总线
│   ├── index.json          # 研发内场机器总账路由
│   ├── design/             # 【设计中心】现行基线与标记状态的草稿（@topic 锚点）
│   ├── change/             # 【变更核验卡池】日常 Bug 修复与回调流
│   ├── task/               # 【阶段研发任务】Phase/Milestone 拆解流
│   ├── todo/               # 【待办缓冲池】未入轨需求与缺陷（零沉淀）
│   └── env/                # 【环境治理】环境盘点、依赖恢复与分级清理
├── official/               # 【Bruce 知识库】面向使用者的源码级静态说明（独立流水线维护）
│   └── README.md           # 知识库总入口与阅读路径
└── archive/                # 【历史归档区】版本发版打 Tag 后整体封存（只读冻结）
    └── README.md           # 归档库索引与发版封箱 SOP
```

### 2.2 顶层索引映射表

| 目录 | 机器索引 | 核心职责 | 适用角色 |
|---|---|---|---|
| **assets/** | [assets/README.md](assets/README.md) | 统一收拢存放文档引用的设计图、App 截图、视觉素材，杜绝根目录散落 | 开发者 / UI 设计 / Agent |
| **guide/** | [guide/index.json](guide/index.json) | 标准环境准备、服务启停、配置全表与健康检查 | 运维 / 联调者 / Agent |
| **devel/** | [devel/index.json](devel/index.json) | 系统设计真理、缺陷修复核验、特性任务推进与零沉淀待办 | 开发者 / 架构师 / Agent |
| **archive/** | *(随发版归档)* | 历史版本发版打 Tag 后的只读镜像，永久冻结 | 审计 / 追溯者 |
| **official/** | [official/README.md](official/README.md) | Bruce 知识库：面向使用者的源码级静态说明，由独立流水线维护 | 使用者 / 新成员 / Agent |
### 3.2 格式与标点红线
1. **键值分隔**：键名加粗，键值之间**强制采用半角冒号加单空格**（`**created**: 2026-09-23`）；
2. **字段分隔**：同一行内多个键值对之间**统一采用前后带空格的全角竖线**（` ｜ `）；
3. **瘦头原则（信息下沉）**：文档头部仅保留元数据概览，详细变更说明、日志长篇证据一律下沉至正文专门章节，避免阻断上下文；
4. **脱钩物理路径**：卡片与设计文档严禁硬编码相对路径，一律通过 Topic 映射与各目录 `index.json` 总账挂接。
