# 变更与核验卡池 (change/)

> **created**: 2026-09-23 ｜ **last-change**: 2026-12-15 ｜ **status**: active

## 1. 简介

C 卡承载缺陷修复、功能回调、参数或契约调整及重构，记录原因、前后差异、影响范围和验证证据。阶段能力建设按 [T 任务轨](../task/README.md) 执行。

日常直接使用本项目的模板和工具。共同路径、授权、校验结果与修复边界见 [文档中心](../../README.md)。

## 2. 索引

| 入口 | 用途 | 维护时机 |
|---|---|---|
| [变更卡模板](../../standards/change-template.json) | 由 A6 生成真实 C 卡 | 建卡时替换示例字段 |
| [index.json](index.json) | `cards` 保存活跃卡路由，`topics` 关联设计主题 | 建卡、转状态、闭环时；归档时移出本批次登记 |
| [设计中心](../design/README.md) | 定位具体设计正文与主题 | 建卡前及规则回写时 |
| [待办池](../todo/README.md) | 接收尚未入轨事项 | 建卡登记后移出对应行 |
| [归档库](../../archive/README.md) | 本批次发布封箱；历史卡经批次总账或 `--topic` 查询 | 卡片 `closed` 或 `cancelled` 且满足发布条件后 |

## 3. 建卡与状态规则

明确的直接需求无需先写待办再删除。运行 `scripts/adflow-verify --scaffold new-card --plan --track change --design-topic <主题> --title <标题> --card-version <批次> --branch <分支> [--todo <待办行文本>] --json`，按[写入与交接](../../README.md#建卡)核对并落盘，禁止手抄模板或手写登记。命令由 Agent 执行，人类只需用自然语言提出需求。

卡号由计划给出（口径同 `--next-id change`），覆盖现行总账、归档、本机其他工作树和本地/远端跟踪分支中的最大编号，跨版本不重置，但不是原子预占。合入主干前须在合并结果上校验（见 [AGENTS.md](../../../AGENTS.md) 五.1），撞号先修正卡号及引用，不得覆盖另一事项。

| 字段组 | 建卡时写什么 | 收口时补什么 |
|---|---|---|
| 身份与上下文 | `id`、`title`、真实发布批次 `version`、执行分支 `branch` | 与总账保持一致 |
| `target` / `design` | 模块、具体设计正文及匹配主题，是否改变设计规则；设计版本由工具填写 | 必要时回写正文及 `rule_diff` |
| `why` / `changes` / `not_doing` | 原因、前后差异和影响，以及不做什么 | 以实际修复校正描述 |
| `symptom` / `reproduce` / `root_cause` | 仅缺陷：现象与来源、复现、根因 | 补 `regression_test` |
| `implements` / `related` | 规则编号、相关卡，没有则删去 | — |
| `verification` | 预定义各项 `true_if` / `false_if`，结果先留 `null` | 真实 `evidence`、`run_id`、结果（接受的缺口写 `gap`）、人工原话、`signoff` 与 `signoff_run_id` |
| `sync` / `gate` | 保留模板默认值 | 真实提交、回写情况及工具记录的门禁结果 |

`target.design_doc` 使用项目根目录相对路径，指向具体设计正文，不能指向 README；主题与正文的 `<!-- @topic: TopicName -->` 一致。命令使用必要路径不违反源码影响范围脱钩规则。

| 状态 | 含义 |
|---|---|
| `draft` / `pending` | 正在定义或等待执行 |
| `in_progress` | 正在修复与取证 |
| `rejected` | 人工明确驳回，保留审计并同卡返工 |
| `verified` | 业务核验与人工确认完成，目标状态预检通过 |
| `closed` | 实现已提交，必要设计回写及 CHANGELOG 记账完成，关闭预检通过；合入另需授权 |
| `cancelled` | 用户决定不再推进，保留卡号、理由与原话 |

### 轻量卡

不改变设计规则、不是故障抢修、一项实测即可说明结果的小改动可用 `--light` 建卡，例如文案、注释或依赖的补丁版本，省去设计挂接与单独签收。拿不准时用标准 C 卡。

轻量卡只记 `why`、`changes`（改动前后）、一项 `verification.checks`、`run_id` 与 `sync.commit`。流程为建卡、领取、实现并提交、实测后用 `--checkpoint` 绑定、`--to closed --record`、`--to closed --sync`、回执，不经过 `verified`。用户要求先看结果时，绑定后停下来呈报回执，确认后再关闭。CHANGELOG 如需登记，在实测前写好。合入仍须授权。

关闭时工具按领取以来本卡的提交核对范围，越界报 `LIGHT_SCOPE`：改动了设计正文就取消本卡另建标准 C 卡；超过 100 行（不计 CHANGELOG 与锁文件，同分支未签收的轻量卡合并计算）须请用户看过回执后确认。凡有确认，都记录 `user_quote`、`signoff` 与 `signoff_run_id`。

## 4. 执行与收口

绑定实测、人工确认、已知缺口与收口条件的规则见[写入与交接](../../README.md#5-写入与交接)，此处只列顺序。

1. **建卡登记**：按计划生成卡片，动手前写好目标和各项 `true_if` / `false_if`。
2. **重现与修复**：按 `reproduce` 重现问题。若已修复，保存证据并跳过重复编码，仍执行后续核验；否则修复并补针对性回归。旧卡的 `precheck` 照旧执行。
3. **实测与确认**：逐项比对验收条件，记录命令、实际输出及 `local-YYYYMMDD-HHMMSS` 或纯数字 `run_id`，随即绑定实测。取回执呈报并请求确认，人工明确确认后摘录真实 `user_quote`、`signoff` 与 `signoff_run_id`，填写总结果 `result`，不得用测试输出代替确认。
4. **同步 `verified`**：预检 Exit 0 且核对验收后同步，再取回执。
5. **回写与提交**：仍在本卡分支上，设计规则变化时回写正文，更新根目录 CHANGELOG 的 `[Unreleased]` 条目及总账主题关联，如实更新 `sync.design_pinned`。提交后把包含实测实现的提交号填入 `sync.commit`。
6. **同步 `closed`**：用 `--resume` 核对 `closure_matches=true` 后预检并同步，再取回执。`sync.tag` 收口时留空，发版归档时填写（见 [归档库](../../archive/README.md)）。
7. **合入**：提交已关闭的卡片与总账，取得合入授权后，在合并结果上运行完整校验再合入（见 [AGENTS.md](../../../AGENTS.md) 五.1）。

以 `C001` 为例，命令均在项目根目录运行：

```bash
scripts/adflow-verify --card C001 --to verified --record  # 预检；Exit 0 且核对后，同参数换成 --sync
scripts/adflow-verify --card C001 --to closed --record    # 回填 sync.commit 后预检；同样换成 --sync
scripts/adflow-verify --card C001 --receipt               # 每次同步后取回执，按 AGENTS.md 二.3 转交
```

结构通过仍需人工核对业务证据。失败处理沿用 [共同校验规则](../../README.md#4-校验与收口)，不手改 gate 消除失败。

**驳回**：人工明确驳回后，同步卡片与索引为 `rejected`，在 `rejections` 追加日期、`reason` 和返工动作，清空旧的 `user_quote`、`signoff` 与 `sync.commit`（残留或沿用旧原话会报 `SIGNOFF_STALE`），取回执确认驳回已登记。继续同卡修复，用新流水重新取证并取得新的人工确认，然后直接预检并同步 `verified`，不占新号或退回 todo。

**取消**：用户决定不再推进时，按[写入与交接](../../README.md#收口与合入)取消，不删卡、不改写为 `closed`。

**Hotfix**：S1/P0 故障可在明确授权范围内先修后补，保留 `is_hotfix: true`。本卡的 `HOTFIX_OPEN` 允许领取、交接与交还，Exit 6 时检查 `updated`。故障恢复后 24 小时内补齐卡片、核验、必要设计回写与 CHANGELOG。紧急性不扩大部署、推送或代签权限。

---

## 附：项目既有约定（升级保留）

> 本节为 Bruce 项目在 ad-flow 早期版本下积累的项目级约定，规范升级时逐字保留；其余受管章节已同步至 v1.10.0。

### 3.1 `topics[].changes` 语义（TD-011 定稿，2026-10-16）

`index.json` 的每个 topic 是**一篇现行设计文档的变更总账**：

- **下限（机器可校验，强制）**：该数组**必须包含所有以该设计文档为 `design.doc`（即卡片 `topic` 字段所指）的卡**。此不变式由 `scripts/check-change-ledger.mjs` 在每次 `verify-local.sh` 中校验，违反即门禁失败。
- **上限（人工维护，可选）**：允许把**非主卡归属、但确实改过该设计文档**的卡一并登记，使该文档的总账完整可读（跨文档多归属）。判定依据以 git 历史或卡内证据为准，不做机器强校验。
- **卡片自身只有一个 `topic` 字段**：它表示主卡归属，因此「数组 ⊋ 主卡归属集合」是合法且预期的（例如 C055 主卡归属为 `TokenUsage`，同时因改写了 design/04 而登记在 `PricingEngine`）。
- **历史缺口**：该语义此前未写明，导致 C039/C040/C041 声明了 `topic` 却未登记进数组，且 design/04 回链的 `PricingEngine` topic 在总账中根本不存在（均已于 C055 修复）。
