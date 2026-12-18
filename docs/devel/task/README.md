# 阶段任务卡池 (task/)

> **created**: 2026-09-23 ｜ **last-change**: 2026-12-15 ｜ **status**: active

## 1. 简介

T 卡把已批准设计拆成可执行、可验收的能力单元，用 `depends_on` 表达先后依赖。卡片记录尚未交付与已完成能力，避免把设计批准误当成实现完成；具体缺陷修复按 [C 变更轨](../change/README.md) 执行。

共同路径、授权、校验结果与修复边界见 [文档中心](../../README.md)。日常无需访问 ad-flow 技能源目录。

## 2. 索引

| 入口 | 用途 | 维护时机 |
|---|---|---|
| [任务卡模板](../../standards/task-template.json) | 由 A6 生成真实 T 卡 | 阶段拆解与建卡时 |
| [index.json](index.json) | `tasks` 保存活跃卡路由，`milestones` 和 `topics` 聚合事项 | 建卡、转状态时；归档时移出本批次登记 |
| [设计中心](../design/README.md) | 明确设计正文、主题及能力边界 | 任务拆解前 |
| [待办池](../todo/README.md) | 暂存尚未入轨的需求方向 | 建卡登记后移出对应行 |
| [归档库](../../archive/README.md) | 查询历史完成任务、发布封箱 | 依赖核对或阶段发版时 |

已有项目若使用 `cards` 作为任务登记字段，沿用现有结构，不为本次规范同步迁移历史数据。

## 3. 建卡与依赖规则

### Grill-me

用户提出按 T 卡推进后，围绕提案与用户完成至少一轮对抗性讨论。结合现行设计、代码和已有任务，主动找出可能遗漏且足以改变方案的假设、边界或失败场景。提出你的判断和理由，请用户修正或确认方案。提问方式随提案和讨论进展调整。同一提案的多张卡共用讨论结论。按独立验收、交付与回退边界拆分，必须等待上游交付的事项才设硬依赖。把讨论结论用于设计、任务拆解、依赖和验收定义。被否决且可能被重提的方案，连同约束与重议条件写入设计的决策记录。

### 只读建卡计划（A6）

讨论后，运行 `scripts/adflow-verify --scaffold new-card --plan --track task --design-topic <主题> --title <标题> --card-version <批次> --branch <分支> --milestone <里程碑> [--todo <待办文本>] --json`；`executable` 为 true 后按[写入与交接](../../README.md#5-写入与交接)核对计划，用 `--apply` 落盘，禁止手抄模板或手写登记；为 false 时先补齐 `missing` 输入再重跑。这些命令由 Agent 执行，人类只需用自然语言提出需求。

卡号由计划给出（口径同 `scripts/adflow-verify --next-id task`），如 `T01`：它覆盖现行总账、各归档批次总账与归档目录，以及本机其他工作树和本地/远端跟踪分支中的最大编号，跨版本不重置。该结果不提供原子预占，合入主干前须在合并结果上校验（见 [AGENTS.md](../../../AGENTS.md) 五.1），核对重复号与 Git 冲突；改号时同步卡内子任务编号、索引和依赖引用，不覆盖已有事项。

| 字段组 | 建卡时写什么 | 完成时补什么 |
|---|---|---|
| 身份与计划 | `id`、`title`、真实发布批次 `version`、`milestone`、`branch` | 与总账保持一致 |
| `target` / `goal` | 具体设计正文、匹配主题及交付边界 | 按实际交付校正描述 |
| `tasks[]` / `depends_on` | 能力单元、初始 `done: false` 及前置任务 | 如实记录各项完成情况 |
| `precheck` / `callback` | 实际适用的完成性预检与前后回调 | 保存结果，按授权执行回调 |
| `acceptance` | 预定义各项 `true_if` / `false_if`，结果先留 `null` | 真实 `evidence`、`run_id`、验收结果、人工原话、`signoff` 及本轮确认对应的 `signoff_run_id` |
| `sync` / `gate` | 保留模板默认值 | 真实 `sync.commit` 及工具记录的门禁结果 |

`target.design_doc` 使用项目根目录相对路径，指向含匹配 `<!-- @topic: TopicName -->` 的具体设计正文，不能指向 README。`tasks[].capability` 描述能力、数据契约或接口，不用源码文件清单代替交付目标。

| 状态 | 含义 | 执行条件 |
|---|---|---|
| `pending` | 等待开工 | 目标、设计与验收定义已登记 |
| `in_progress` | 正在交付 | 所有前置任务已 `completed`，执行范围已明确 |
| `completed` | 能力验收、人工确认及完成预检通过 | 业务验收满足、人工已确认、提交可追溯，卡片与索引同步 |

由现行总账或归档批次总账（`docs/archive/<version>/index.json`）的 `file` 定位依赖卡，核对文件、卡号和状态；归档依赖同样可用。归档卡只读解析身份与状态，不按当前规则重新验收或回写 `gate`。依赖缺失、未完成或成环时应先澄清，不假定任务已就绪。

## 4. 执行与完成

1. **讨论、设计与建卡**：按 [Grill-me](#grill-me) 讨论提案，再确认对应设计，按阶段或里程碑拆解 T 卡，在总账登记。来自 todo 的事项在建卡登记后同步删除原行，不因仅完成设计就丢失执行事项。
2. **选择就绪任务**：从 `pending` 卡中筛选所有依赖均已 `completed` 的任务，同步卡片与索引为 `in_progress`；不跨过未完成依赖。
3. **预检与实现**：运行授权范围内的 `precheck.command`。已实现时记录证据并跳过重复编码，仍做验收；否则执行适用回调、能力实现与对应测试。
4. **逐项验收与确认**：核对 `tasks[].done` 与 `acceptance.checks`，保存真实命令、输出和 `run_id`，随即按[写入与交接](../../README.md#5-写入与交接)用 `--checkpoint` 的同值 `evidence_run_id` 绑定当前实现和验收项。`completed` 同步要求绑定为 match。实现、条件或证据变化后须使用新流水重测。业务验收项须全部满足后运行 `scripts/adflow-verify --card <卡号> --receipt`，以节点回执汇报并请求确认；人工明确确认后摘录真实 `acceptance.user_quote` 与 `signoff`，并把本轮确认对应的流水号写入 `signoff_run_id`（换绑新流水后须重新确认，原话可相同），不得用测试输出代替确认。工具的 `ADVISORY`（如 `TASK_SIGNOFF_MISSING`、`TASKS_NOT_ALL_DONE`）不代替业务判断，也不新增硬门槛。
5. **完成预检**：提交已实测的实现，回填该提交号到 `sync.commit`（不用 HEAD、分支或标签），核对其为当前 HEAD 祖先且提交树与实测快照一致（否则提示 `COMMIT_EVIDENCE_GAP`）；保持当前状态，运行以下命令。Exit 0 后同步卡片与索引为 `completed`，再以节点回执复核。

以下以 `T01` 为例，执行时使用真实卡号；命令均在项目根目录运行：

```bash
scripts/adflow-verify --card T01 --to completed --record
```

预检 Exit 0 且核对验收后，用 `--card T01 --to completed --sync` 同步状态再运行下列命令复核，并把输出的节点回执按 [AGENTS.md](../../../AGENTS.md) 二.3 的格式转交人类（只填「未覆盖」「需要你」两行）。`--record` 仅记录本卡真实门禁结果，不更新状态，也不证明能力已交付。失败时按 [共同校验规则](../../README.md#4-校验与收口) 补证或修复，不手改 gate、验收条件或依赖来绕过失败。

```bash
scripts/adflow-verify --card T01 --receipt
```

6. **阶段发布**：本阶段任务完成后，按项目要求完成集成、构建和发布验收；运行 `scripts/adflow-verify --release <version>` 取得 Exit 0 后，在发布已获授权时按 [归档操作](../../archive/README.md) 封箱本批次卡片、定稿根目录 CHANGELOG，复核后提交并在该提交上打 Tag。任务 `completed` 不自动触发发版、部署或推送。
