# 变更与核验卡池 (change/)

> **created**: 2026-09-23 ｜ **last-change**: 2026-12-15 ｜ **status**: active

## 1. 简介

C 卡用于跟踪缺陷修复、功能回调、参数或接口调整以及代码重构，完整记录变更原因、前后差异、影响范围和验证证据。阶段性的新能力建设请使用 [T 任务轨](../task/README.md)。

日常直接使用本项目的模板与校验工具即可。路径约定、操作授权、校验退出码与修复上限见 [文档中心](../../README.md)。

## 2. 目录导航

| 入口 | 用途 | 维护时机 |
|---|---|---|
| [变更卡模板](../../standards/change-template.json) | 由 A6 计划生成标准 C 卡 | 建卡时自动填充并替换示例字段 |
| [index.json](index.json) | `cards` 登记活跃卡，`topics` 关联设计主题 | 建卡、状态流转与闭环时更新；归档时迁出本批次条目 |
| [设计中心](../design/README.md) | 查找具体设计正文与主题锚点 | 建卡前与回写设计规则时 |
| [待办池](../todo/README.md) | 暂存尚未建卡的问题与想法 | 建卡登记后同步移出对应行 |
| [归档库](../../archive/README.md) | 发版封箱；历史卡通过批次总账或 `--topic` 查询 | 卡片 `closed` 或 `cancelled` 且满足发版条件后 |

## 3. 建卡与状态规则

目标明确的需求可以直接建卡，不必先写入待办再删除。建卡由 Agent 在项目根目录运行以下命令生成只读计划，人类只需用自然语言提出需求：

```bash
scripts/adflow-verify --scaffold new-card --plan --track change --design-topic <主题> --title <标题> --card-version <批次> --branch <分支> [--todo <待办行文本>] --json
```

具体核对与落盘步骤见 [写入与交接](../../README.md#建卡)，不要手工复制模板或手改总账。

计划给出的卡号（计算口径同 `--next-id change`）会综合现行总账、归档库、本机其他工作树及本地/远端跟踪分支的最大编号，跨版本递增且不重置，但不构成原子预占。合入主干前须在合并结果上重新校验（见 [AGENTS.md](../../../AGENTS.md) 第五节）；若发生撞号，先修正卡号及相关引用，不能覆盖已有事项。

### 字段填写说明

| 字段组 | 建卡时填写 | 收口时补充 |
|---|---|---|
| 基本信息 | `id`、`title`、真实发布批次 `version`、执行分支 `branch` | 保持与总账一致 |
| `target` / `design` | 所属模块、具体设计正文路径、匹配主题，以及是否修改设计规则（设计版本由工具自动记录） | 规则变化时回写正文并填写 `rule_diff` |
| `why` / `changes` / `not_doing` | 变更原因、前后行为差异、影响面与不做范围 | 按实际实现校正描述 |
| `symptom` / `reproduce` / `root_cause` | 仅缺陷类填写：现象与来源、复现步骤、根因分析 | 补充 `regression_test` |
| `implements` / `related` | 对应规则编号、关联卡号；不适用时删去 | — |
| `verification` | 预先写清各项 `true_if`（可选 `false_if`），结果先留 `null` | 填写实际 `evidence`、`run_id`、单项结果（已知缺口填 `gap`）、用户原话、`signoff` 与 `signoff_run_id` |
| `sync` / `gate` | 保留模板默认值 | 填写实际提交、回写状态及校验工具写入的门禁结果 |

`target.design_doc` 必须使用项目根目录相对路径，指向包含匹配 `<!-- @topic: TopicName -->` 锚点的具体设计正文，不能指向 README。执行命令中出现必要路径不违反源码范围解耦约束。

### 状态定义

| 状态 | 含义 |
|---|---|
| `draft` / `pending` | 正在定义范围或等待开始 |
| `in_progress` | 正在修复并收集验证证据 |
| `rejected` | 人工明确驳回，保留记录并在原卡返工 |
| `verified` | 业务验证与人工确认已完成，且目标预检通过 |
| `closed` | 实现已提交，必要的设计回写与 CHANGELOG 已完成，关闭预检通过，可按确认范围合入 |
| `cancelled` | 用户决定不再推进，保留卡号、理由与确认原话 |

### 轻量卡

不修改设计规则、非紧急抢修、且一项实测即可验证的小改动（如文案调整、注释修正或依赖补丁升级），可使用微型或轻量模式。建卡时加上 `--light` 即可省去设计挂接与单独签收；拿不准影响范围时，一律使用标准 C 卡。

- **记录范围**：轻量卡只需填写 `why`、`changes`（改动前后）、一项 `verification.checks`、`run_id` 与 `sync.commit`。
- **执行流程**：建卡 → 领取 → 实现并提交 → 实测后用 `--checkpoint` 绑定 → 执行 `--to closed --sync` 直接关闭（不经过 `verified`）。若用户要求先查看结果，绑定后先呈报回执，待确认后再关闭。若需要登记 CHANGELOG，请在实测前写好。分支上自动关闭不代表获得合入权限，主干直写与推送仍需对应授权。
- **越界检查**：关闭时工具会核对自领取以来的提交范围，越界时提示 `LIGHT_SCOPE`：若改动了设计正文，须取消本卡并改建标准 C 卡；若改动超过 100 行（不含 CHANGELOG 与锁文件，同分支未签收的轻量卡合并计算），须由用户看过回执后确认。凡涉及人工确认，均须记录 `user_quote`、`signoff` 与 `signoff_run_id`。

## 4. 执行与收口

实测绑定、人工确认、已知缺口与收口条件的细则见 [写入与交接](../../README.md#5-写入与交接)，日常按以下顺序推进：

1. **建卡登记**：通过计划生成卡片，动手修改前先写清目标及各项 `true_if`（可选 `false_if`）。
2. **重现与修复**：按 `reproduce` 复现问题。若确认问题已不存在，保留核查证据并跳过重复编码，但仍须走完后续核验；否则完成修复并补充针对性回归测试。旧卡中的 `precheck` 照常执行。
3. **实测与确认**：逐项核对验收条件，记录命令、实际输出及 `local-YYYYMMDD-HHMMSS` 或纯数字格式的 `run_id`，随即绑定实测。生成回执呈报给用户，获得明确确认后摘录真实 `user_quote`、`signoff` 与 `signoff_run_id`，并填写总结果 `result`，不得用测试日志代替人工确认。
4. **同步 `verified`**：目标预检通过（Exit 0）且确认验收无误后同步状态，并再次获取回执。
5. **回写与提交**：继续在本卡分支上处理收尾——若设计规则有变动则回写设计正文，按 [CHANGELOG 编写规范](../../archive/README.md#7-changelog-编写规范) 更新根目录 `CHANGELOG.md` 的 `[Unreleased]` 条目，核对总账主题关联并如实更新 `sync.design_pinned`。`sync.commit` 保持为实测对应的实现提交。
6. **同步 `closed`**：运行 `--resume` 确认 `closure_matches=true` 后，执行预检并同步关闭，再取一次回执。`sync.tag` 在收口时留空，发版归档时统一填写（见 [归档库](../../archive/README.md)）。
7. **合入主干**：提交已关闭的卡片与总账，在合并结果上运行全量校验通过后再合入（见 [AGENTS.md](../../../AGENTS.md) 第五节）。

以 `C001` 为例，常用命令如下（均在项目根目录执行）：

```bash
scripts/adflow-verify --card C001 --to verified --sync    # 预检、同步状态并返回回执（也可先 --record）
scripts/adflow-verify --card C001 --to closed --sync      # 核对 sync.commit 与 closure_matches 后关闭
scripts/adflow-verify --card C001 --receipt               # 只读重新获取回执
```

结构校验通过仍需人工核对业务证据。失败处理遵循 [校验与收口](../../README.md#4-校验与收口)，禁止手动修改 `gate` 绕过检查。

### 特殊情况处理

- **驳回**：用户明确驳回后，将卡片与总账同步为 `rejected`，在 `rejections` 中追加日期、`reason` 和返工计划，清空旧的 `user_quote`、`signoff` 与 `sync.commit`（残留或沿用旧原话会触发 `SIGNOFF_STALE`），再取回执确认已登记。返工完成后用新流水号重新取证并获取新一轮确认，直接预检并同步 `verified`，不要新开卡号或退回待办池。
- **取消**：用户决定不再推进时，按 [收口与合入](../../README.md#收口与合入) 执行取消，不要直接删除卡片，也不要改写成 `closed`。
- **紧急修复（Hotfix）**：遇到 S1/P0 故障时，可在明确授权范围内先修后补，卡片保留 `is_hotfix: true`。本卡处于 `HOTFIX_OPEN` 时仍允许领取、交接与交还，返回 Exit 6 时核对 `updated`。故障恢复后须在 24 小时内补齐卡片、验证证据、必要设计回写与 CHANGELOG；紧急性不扩大部署、推送或代签权限。

---

## 附：项目既有约定（升级保留）

> 本节为 Bruce 项目在 ad-flow 早期版本下积累的项目级约定，规范升级时逐字保留；其余受管章节已同步至 v1.10.0。

### 3.1 `topics[].changes` 语义（TD-011 定稿，2026-10-16）

`index.json` 的每个 topic 是**一篇现行设计文档的变更总账**：

- **下限（机器可校验，强制）**：该数组**必须包含所有以该设计文档为 `design.doc`（即卡片 `topic` 字段所指）的卡**。此不变式由 `scripts/check-change-ledger.mjs` 在每次 `verify-local.sh` 中校验，违反即门禁失败。
- **上限（人工维护，可选）**：允许把**非主卡归属、但确实改过该设计文档**的卡一并登记，使该文档的总账完整可读（跨文档多归属）。判定依据以 git 历史或卡内证据为准，不做机器强校验。
- **卡片自身只有一个 `topic` 字段**：它表示主卡归属，因此「数组 ⊋ 主卡归属集合」是合法且预期的（例如 C055 主卡归属为 `TokenUsage`，同时因改写了 design/04 而登记在 `PricingEngine`）。
- **历史缺口**：该语义此前未写明，导致 C039/C040/C041 声明了 `topic` 却未登记进数组，且 design/04 回链的 `PricingEngine` topic 在总账中根本不存在（均已于 C055 修复）。
