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

先查设计、代码和已有任务，主动说明级别及理由。L0 仅限预期明确且无新决定的修复或微调。新能力、改规则、重构有取舍时明示 Grill-me，提出会改变方案的问题、推荐和理由，等待用户回应。L1 至少一轮，L2 深入澄清行为与失败边界，L3 分阶段讨论需求、架构、接口、异常与验收。按[设计中心](../design/README.md)记录决定、否决原因和重议条件。同一提案多卡复用，范围变化只暂停相关项并升级讨论。

### 只读建卡计划（A6）

讨论后，运行 `scripts/adflow-verify --scaffold new-card --plan --track task --design-topic <主题> --title <标题> --card-version <批次> --branch <分支> --milestone <里程碑> [--todo <待办文本>] --json`，按[写入与交接](../../README.md#建卡)核对并落盘，禁止手抄模板或手写登记。命令由 Agent 执行，人类只需用自然语言提出需求。

卡号由计划给出（口径同 `--next-id task`），覆盖现行总账、归档、本机其他工作树和本地/远端跟踪分支中的最大编号，跨版本不重置，但不是原子预占。合入主干前须在合并结果上校验（见 [AGENTS.md](../../../AGENTS.md) 五.1）；改号时同步卡内子任务编号、索引和依赖引用，不覆盖已有事项。

| 字段组 | 建卡时写什么 | 完成时补什么 |
|---|---|---|
| 身份与计划 | `id`、`title`、真实发布批次 `version`、`milestone`、`branch` | 与总账保持一致 |
| `target` / `goal` | 具体设计正文、匹配主题及交付边界 | 按实际交付校正描述 |
| `tasks[]` / `depends_on` | 能力单元、初始 `done: false` 及前置任务 | 如实记录各项完成情况 |
| `implements` / `not_doing` | 实现的规则编号，以及不做什么、归哪张卡 | 按实际交付校正 |
| `shared` / `prototype` / `decisions` / `related` | 共用接口、原型、用户决定、相关卡，没有则删去 | — |
| `acceptance` | 预定义各项 `true_if`，可选 `false_if`，结果先留 `null` | 真实 `evidence`、`run_id`、结果（接受的缺口写 `gap`）、人工原话、`signoff` 与 `signoff_run_id` |
| `sync` / `gate` | 保留模板默认值 | 真实 `sync.commit` 及工具记录的门禁结果 |

`target.design_doc` 使用项目根目录相对路径，指向含匹配 `<!-- @topic: TopicName -->` 的具体设计正文，不能指向 README。`tasks[].capability` 描述能力、数据契约或接口，不用源码文件清单代替交付目标。

| 状态 | 含义 | 执行条件 |
|---|---|---|
| `pending` | 等待开工 | 目标、设计与验收定义已登记 |
| `in_progress` | 正在交付 | 所有前置任务已 `completed`，执行范围已明确 |
| `completed` | 能力验收、人工确认及完成预检通过 | 业务验收满足、人工已确认、提交可追溯，卡片与索引同步 |
| `cancelled` | 用户决定不再推进 | 保留卡号、理由与原话；按[写入与交接](../../README.md#5-写入与交接)取消，依赖它的卡先调整依赖 |

由现行总账或归档批次总账（`docs/archive/<version>/index.json`）的 `file` 定位依赖卡，核对文件、卡号和状态；归档依赖同样可用。归档卡只读解析身份与状态，不按当前规则重新验收或回写 `gate`。依赖缺失、未完成或成环时应先澄清，不假定任务已就绪。

## 4. 执行与完成

绑定实测、人工确认、已知缺口与收口条件的规则见[写入与交接](../../README.md#5-写入与交接)，此处只列顺序。

1. **讨论、设计与建卡**：按 [Grill-me](#grill-me) 讨论提案，再确认对应设计，按阶段或里程碑拆解 T 卡并登记，不因仅完成设计就丢失执行事项。
2. **选择就绪任务**：按 `--ready` 领取，执行范围限于 dependency_plan 的 ready_steps。旧 depends_on 仍等待 completed。分步条件及调度见[研发目录](../README.md)。
3. **核对与实现**：先核对能力是否已存在。已实现时记录证据并跳过重复编码，仍做验收；否则完成能力实现与对应测试。旧卡的 `precheck` 照旧执行。
4. **逐项验收与确认**：核对 `tasks[].done` 与 `acceptance.checks`，保存真实命令、输出和 `run_id`，随即绑定实测。取回执呈报并请求确认，人工明确确认后摘录真实 `acceptance.user_quote`、`signoff` 与 `signoff_run_id`，填写总结果 `result`，不得用测试输出代替确认。
5. **完成并合入**：核对已实测的实现提交 `sync.commit`，在本卡分支预检并同步 `completed`，再取回执。验收通过即授权将该范围合入本地主干。

以 `T01` 为例，命令均在项目根目录运行：

```bash
scripts/adflow-verify --card T01 --to completed --sync    # 内置预检、同步状态并直接返回回执（也可先 --record 仅写 gate）
scripts/adflow-verify --card T01 --receipt                # 可选：随时只读重取回执（多卡用逗号分隔），按 AGENTS.md 二.3 转交
```

预检通过不证明能力已交付，`ADVISORY`（如 `TASK_SIGNOFF_MISSING`、`TASKS_NOT_ALL_DONE`）也不代替业务判断。失败时按 [共同校验规则](../../README.md#4-校验与收口) 补证或修复，不手改 gate、验收条件或依赖来绕过失败。

6. **阶段发布**：本阶段任务完成后，按项目要求完成集成、构建和发布验收；运行 `scripts/adflow-verify --release <version>` 取得 Exit 0 后，在发布已获授权时按 [归档操作](../../archive/README.md) 封箱本批次卡片、定稿根目录 CHANGELOG，复核后提交并在该提交上打 Tag。任务 `completed` 不自动触发发版、部署或推送。
