# 模型计费与 Coding Plan 月度账单设计方案

> **created**: 2026-12-25 ｜ **last-change**: 2026-12-25 ｜ **status**: baseline

<!-- @topic: MonthlyBilling -->
> **文档ID**: DESIGN-MONTHLY-BILLING ｜ **状态**: 现行基线（2026-12-25 维护者确认高保真原型 `local/model-pricing-monthly-billing-demo.html` 与五项架构边界后批准定稿，拆解为 M29：T56–T59；仅实施共享核心层与 macOS 端，Windows 对齐登记 `TD-019`）
> **所属总体**: [00-系统总体设计.md](00-系统总体设计.md) ｜ **对应 Topic**: `MonthlyBilling`
> 📌 **关联设计**: [01-数据采集与多模型计费引擎.md](01-数据采集与多模型计费引擎.md)（Token 桶、分时/长上下文 `rate_splits` 与 `usage-history-v1.sqlite`）｜ [02-订阅额度与凭据安全存储.md](02-订阅额度与凭据安全存储.md)（`SubscriptionProviderID` 与多账号额度查询）｜ [04-设置中心与价格校准交互.md](04-设置中心与价格校准交互.md)（Fluent 设置窗口、侧栏比例锁定 C152、18pt 无框图标与文案消噪 C281；原手动校准条目退役迁移至本文）｜ [08-跨端共享策略核心.md](08-跨端共享策略核心.md)（`collector-policy` 纯策略与契约夹具纪律）｜ [09-模型价格表远端同步.md](09-模型价格表远端同步.md)（`config/pricing-catalog.json` GitHub Raw 热同步与防倒退机制）

---

## 1. 简介

现有设置中心「模型计费」页（`ModelPricingSettingsView.swift`）仅承载「单模型手工校准表（`pricingOverrides`）+ 底部 `onboarding-v1.json` 预览」。在实际研发场景中，开发者同时使用包月 Coding Plan（Claude、Codex、Z.ai、Kimi、火山引擎、StepFun、OpenCode Go、ClinePass、Ollama Cloud、Grok 及阿里云百炼、MiniMax、腾讯云、Copilot、Cursor、Google AI 等）与余额按量扣费服务（如 DeepSeek 官方余额），面临三类痛点：

1. **缺乏真实的月度支出视图**：无法在同一账单里看清每月实付总额、各服务占比、6 个月支出走势，也无法拿实付金额与本机真实 Token 的「等价 API 价值」对比回本倍数与缓存省费；
2. **手动校准单价反成维护负担**：模型基准价已支持从 GitHub 热同步（design/09），保留逐模型手工改价与底部 JSON 预览既增加界面噪音，也容易让历史手工覆盖遮蔽最新同步价格；
3. **新供应商接入高度分散**：此前新增一家供应商需要手改 `pricing-catalog.json` 自由文本 `vendor`、`brand-registry.json`、`ProviderBrandPalette.swift` 硬编码 `switch`、`ModelNormalizer` 子串猜测、`gen-provider-glyphs.mjs` 与设置页代码，极易出现模型单价、品牌图标、月度归因与订阅服务脱节。

本方案以 Bruce 既有架构原则（Local-First、Monorepo 核心与呈现解耦、`config/` 单一事实源 + `scripts/gen-*.mjs --check` 门禁、`collector-sqlite` C286 与 `C053` 单文件内聚红线）为基础，一次性完成**三表正交配置目录、声明式供应商匹配归因引擎、独立财务台账 `billing-ledger-v1.sqlite`、Bridge `module = "billing"` 聚合协议、移除 macOS 手动改价、以及三页签高保真「模型计费」工作台**的完整设计。

**批准情况**：2026-12-25 维护者确认高保真原型（`local/model-pricing-monthly-billing-demo.html`）以及全部架构与业务口径决策（三表事实源保持 `pricing-catalog.json` 向前兼容、独立 `billing-ledger-v1.sqlite`、1 厂商 1 行并底层支持多账号汇总、方案 1 取消计费 + 撤销、移除 macOS 手动改价、M29 四卡分层实施），本文作为现行基线生效。能力交付进度以 M29 卡片（T56–T59）及代码实测验收为准。

---

## 2. 索引

- 文档 ID：`DESIGN-MONTHLY-BILLING`
- 所属总体：[系统总体设计](00-系统总体设计.md)
- 对应主题：`MonthlyBilling`
- 执行记录：[任务总账](../task/index.json)（M29：T56–T59）、[变更总账 (MonthlyBilling)](../change/index.json#MonthlyBilling)
- 跨端待办：[future.md](../todo/future.md)（TD-019：Windows 端对齐待评审）
- 定稿原型：`local/model-pricing-monthly-billing-demo.html`（本地高保真交互规格基准，仅作设计参考不入库）

---

## 3. 规范

### 3.1 目标

| 编号 | 目标 |
|---|---|
| G1 | **单一事实源与高可拓展性**：引入声明式 `config/coding-plans.json`（与 `config/pricing-catalog.json`、`docs/assets/provider-icons/` 正交协同），新增供应商（无论纯套餐、按量余额或全接入额度）无需改写 UI 业务分支，模型单价、月度归因、档位自动识别与品牌视觉自动匹配 |
| G2 | **向前兼容零破坏**：保持 `config/pricing-catalog.json` (`schemaVersion: 1`) 与 `CatalogModel`（`deny_unknown_fields`）字段结构不变，确保已发布的 v0.20.0 与 Windows 客户端远端同步零报错 |
| G3 | **真实财务台账与历史不可变**：新建独立 `billing-ledger-v1.sqlite`（复用 `collector-sqlite` C286），通用支持所有 `kind == "balance"` 服务的余额差分与充值识别、手动补录充值、以及不可变历史月份套餐快照，与可重建的会话缓存彻底隔离 |
| G4 | **统一月度使用分析**：通过 `collector-bridge` 新增 `module = "billing"` 单次聚合近 6 个月真实支出、服务占比、等价 API 价值、净省金额、综合回本、百万 Token 实付、缓存省费与日均花费，不区分「订阅 vs DeepSeek」、不做预算与优化建议、绝不伪造历史数据 |
| G5 | **退役手动模型改价**：macOS 端移除手动调价 UI、校准弹窗、`onboarding-v1.json` 预览与 `context.pricingOverrides` 注入，统一以 GitHub 同步价格表（兜底编译期内置基线）作为唯一单价依据，同时对旧配置键静默兼容 |
| G6 | **高保真原生体验与结构内聚**：1:1 落地定稿原型的 `1000 × 680` 全高铺满三页签、悬停显现品牌胶囊、方案 1 零常驻控件取消计费 + 撤销、实时消耗动态滚数动效，并按 C053 拆分子模块，单文件 ≤ 1,500 行 |

### 3.2 非目标

1. **不接入外部实时汇率或银行账单 API**：汇率作为 `config/coding-plans.json` 顶层参考配置随 GitHub 同步，遵循 Local-First，不引入第三方外汇网络依赖。
2. **严禁爬取厂商官网（尤其 Claude 官方域）**：任何价格更新均由维护者核验后提交至仓库 `config/`；Claude 套餐定价**严格禁止**访问、抓取或引用 `anthropic.com` / `claude.ai` / `claude.com`，仅采自第三方公开比价渠道。
3. **不做月预算追踪、超支预警与「优化建议」模块**：已由用户明确否决，不在设置页或仪表盘引入预算设置或套餐推荐建议。
4. **不改造 Windows 端 UI**：本批次仅交付共享核心层（`config/`、`docs/assets/provider-icons/`、`core/collector/`）与 macOS 端（`apps/macos/`），Windows 端保持编译与协议兼容，UI 对齐登记 `TD-019`。
5. **不改造 `usage-history-v1.sqlite` 或 `request-log-v1.sqlite` 表结构**：复读 `usage-history` 既有 `agent_month_model` 与 `agent_day`，避免引入跨库迁移耦合。

### 3.3 非功能约束

1. **安全与权限**：`billing-ledger-v1.sqlite` 沿用 `collector-sqlite`（C286）私有目录 `0700`、主库与 WAL sidecar `0600`、RAII `BEGIN IMMEDIATE` 迁移与 `busy_timeout = 3s`；远端同步仅允许 `https://` 白名单主机，超时 10s、响应上限 512 KB，`0600` 原子替换；库内不存任何凭证或会话文本。
2. **查询性能**：`module = "billing"` 的 `queryMonthly` 单次只读查询覆盖近 6 个月全部指标，在各自只读事务快照内一次拉取 `agent_month_model`（月区间查询）与 `billing-ledger`（月区间查询），严禁按月/按供应商 N+1 查库或多次拉起子进程；客户端 Tab 切换与搜索筛选为纯内存操作（< 16ms）。
3. **动效与无障碍**：所有滚动数字、滑动分段器、柱高插值与悬停胶囊严格读取 Bruce「界面动效」偏好与系统 `accessibilityReduceMotion`，关闭动效时零动画瞬时到位。
4. **工程纪律**：Rust 新增 crate 声明 `#![deny(unsafe_code)]`，遵守 `cargo clippy --workspace --all-targets -- -D warnings`；仓库不引入任何 Python 资产；全部生成产物由 `scripts/verify-local.sh` 的 `--check` 门禁守护。

### 3.4 输入输出与失败条件

- **配置与同步输入**：
  - `config/pricing-catalog.json`（本地同步副本 `~/Library/Application Support/Bruce/config/pricing-catalog.json` > 编译期内置）
  - `config/coding-plans.json`（本地同步副本 `~/Library/Application Support/Bruce/config/coding-plans.json` > 编译期内置）
  - `~/Library/Application Support/Bruce/config/onboarding-v1.json` 中的 `billingPreferences`
- **台账存储路径**：
  - macOS：`~/Library/Application Support/Bruce/billing-ledger-v1.sqlite`
  - Windows（共享核心路径约定，待 TD-019 启用）：`%LOCALAPPDATA%\Bruce\billing-ledger-v1.sqlite`
- **失败条件（Fail-Closed）**：
  - 远端 `coding-plans.json` 校验失败或版本早于编译期内置基线（`updatedAt < builtin.updatedAt`）时，拒绝覆写本地副本并保留当前生效目录；
  - `billing-ledger-v1.sqlite` 遇未知更高 `user_version` 时返回结构化错误，不删除或覆写未知版本数据库；
  - `agent-usage` 轮次中旁路写入余额快照失败时，只附加非阻断诊断，绝不丢弃本轮已采集的 `agent-usage` 快照。

---

## 4. 设计详情

### 4.1 架构与行为

#### 4.1.1 总体分层与数据流

```mermaid
flowchart TB
  subgraph SOT["仓库顶层单一事实源 · GitHub Raw 热同步"]
    PC["config/pricing-catalog.json<br/>模型基准单价 (schemaVersion=1 兼容旧端)"]
    CP["config/coding-plans.json<br/>供应商套餐 + 归因规则 + 品牌色 + 参考汇率"]
    IC["docs/assets/provider-icons/*.svg<br/>+ SOURCES.json (18pt 无框品牌图形)"]
  end

  subgraph GEN["编译期生成 + verify-local --check 门禁"]
    G1["gen-pricing-catalog.mjs"]
    G2["gen-coding-plans.mjs"]
    G3["gen-provider-glyphs.mjs"]
  end

  subgraph CORE["Rust Core Collector (core/collector/)"]
    DOM["collector-domain<br/>CatalogFile + CodingPlanCatalogFile<br/>+ VendorAttributionMatcher"]
    POL["collector-policy<br/>双表校验/防倒退 + resolve_plan_tier<br/>+ compute_monthly_bill 纯聚合"]
    BIL["collector-billing (基于 collector-sqlite)<br/>billing-ledger-v1.sqlite<br/>balance_snapshots / ledger_events / plan_snapshots"]
    HIS["collector-history<br/>usage-history-v1.sqlite (agent_month_model)"]
    APP["collector-application & collector-bridge<br/>1) agent-usage 旁路写余额快照<br/>2) module='billing' 单次聚合/补录/快照"]
  end

  subgraph MAC["macOS App (apps/macos/)"]
    OB["BruceOnboardingCore<br/>BuiltinCodingPlanCatalog + BillingUserPreferences<br/>(移除手动改价写接口, 宽容读旧 pricingOverrides)"]
    AC["BruceAppCore<br/>PricingCatalogSyncService (双表同步)<br/>MonthlyBillingStore + ProviderBrandPalette"]
    UI["BruceApp/Settings/ModelPricing/ (C053 拆分)<br/>外壳 + MonthlyBillView + CodingPlanMatrixView + ModelRateTableView"]
  end

  PC --> G1 --> OB
  CP --> G2 --> OB
  IC --> G3 --> AC
  PC --> DOM
  CP --> DOM
  DOM --> POL --> APP
  BIL --> APP
  HIS --> APP
  APP <-->|"Bridge JSON over stdio (module=billing)"| AC
  OB --> AC --> UI
```

#### 4.1.2 核心时序：日常刷新与实时动态金额更新

```mermaid
sequenceDiagram
    participant App as AppModel / Scheduler
    participant Col as Rust Collector (agent-usage)
    participant Led as billing-ledger-v1.sqlite
    participant Store as MonthlyBillingStore
    participant View as MonthlyBillView

    App->>Col: 1. 触发刷新 (不再注入 pricingOverrides)
    Col->>Col: 2. 扫描本地会话写 usage-history + 查询各 Provider 额度/余额
    Col->>Led: 3. 旁路写入 kind=="balance" 最新快照，自动生成 spend / topup 流水
    Col-->>App: 4. 返回 agent-usage artifact (含各 Provider plan 与 balance)
    App->>Store: 5. 通知 artifactRevision 变更；同步自动识别的 plan tier 到当月快照
    Store->>Col: 6. 调用 module="billing" (operation="queryMonthly", months=6)
    Col-->>Store: 7. 一次返回近 6 月按供应商拆分实付、等价 API、缓存省费、余额流水
    Store->>Store: 8. 计算与上一快照的实付增量 deltaCny / 等价增量
    Store-->>View: 9. 驱动 numericText 滚数、柱高平滑过渡；delta > 0 时浮现 +¥x.xx 飘标
```

---

### 4.2 核心业务规则

<!-- @topic: MonthlyBilling -->

#### R1 三表正交单一事实源与新供应商扩展契约

- **R1.1 · `config/pricing-catalog.json` 向前兼容守恒**
  - `config/pricing-catalog.json` 维持 `schemaVersion == 1` 与 `CatalogModel` 既有字段集合（含 `#[serde(deny_unknown_fields)]`），不向 `models[]` 添加破坏旧端反序列化的新键。
  - 模型与计费供应商的归属关系由 `config/coding-plans.json` 反向声明，彻底解耦模型价卡同步与账单目录演进。

- **R1.2 · `config/coding-plans.json` Schema 契约**
  - 仓库顶层新增 `config/coding-plans.json`，结构如下：
    ```json
    {
      "$comment": "Bruce 供应商 Coding Plan 与账单目录唯一事实源；Claude 价目仅采自第三方公开比价。",
      "schemaVersion": 1,
      "updatedAt": "2026-12-25.1",
      "fxRates": {
        "USD_CNY": 7.20
      },
      "vendors": [
        {
          "id": "claude",
          "displayName": "Claude",
          "region": "overseas",
          "currency": "USD",
          "billingKind": "subscription",
          "integratedProviderId": "claude",
          "brandIconId": "claude",
          "brandColor": { "light": "#d97757", "dark": "#d97757" },
          "modelMatching": {
            "vendors": ["Anthropic"],
            "modelPrefixes": ["claude-"],
            "agentIds": ["claude-code"]
          },
          "planAliases": {
            "pro": ["pro", "claude_pro"],
            "max": ["max", "max_5x", "max 5x"],
            "ultra": ["ultra", "max_20x", "max 20x"]
          },
          "quotaRule": "5h 滚动 + 周上限（Ultra 认证免 5h 限）",
          "priceSource": "第三方公开比价（agentcat / suprmind / dupple / codingplan.org）",
          "tiers": [
            { "id": "pro", "name": "Pro", "monthly": 20, "annualMonthly": 17, "note": "1× 基线 · Claude Code + Sonnet/Opus" }
          ]
        }
      ]
    }
    ```
  - **字段约束**：
    - `schemaVersion == 1`；`updatedAt` 匹配 `^\d{4}-\d{2}-\d{2}(\.\d+)?$`；
    - `fxRates.USD_CNY` 必须为有限正数（`> 0`）；
    - `vendors` 非空且上限 200 条，`id` 去空白小写唯一；
    - `region` 仅允许 `"domestic"` 或 `"overseas"`；`currency` 仅允许 `"CNY"` 或 `"USD"`；`billingKind` 仅允许 `"subscription"` 或 `"balance"`；
    - `billingKind == "subscription"` 时 `tiers` 非空且 `tier.id` 在厂商内唯一，`monthly`、`annualMonthly` 为有限非负数；`billingKind == "balance"` 时 `tiers` 允许为空数组（如 DeepSeek 仅参与余额消耗归因与月度账单，不在 Coding Plan 套餐矩阵单列）；
    - `integratedProviderId` 若非空，表示该厂商已接入 Bruce「订阅服务」额度/余额查询，否则为未接入额度监控的纯账单/参考厂商；
    - 首批覆盖 **16 家 Coding Plan 厂商**（国内 7 家：`zhipu`、`kimi`、`volcengine`、`stepfun`、`bailian`、`minimax`、`tencent`；国外 9 家：`claude`、`codex`、`opencodeGo`、`cline`、`ollama`、`grok`、`copilot`、`cursor`、`google_ai`）+ **1 家余额型厂商**（`deepseek`，`billingKind: "balance"`、`region: "domestic"`）。

- **R1.3 · 双表协同 GitHub Raw 同步与防倒退**
  - `PricingCatalogSyncService` 扩展为**双表协同同步**：远端同步 `config/pricing-catalog.json` 与 `config/coding-plans.json`（主干直链 `https://raw.githubusercontent.com/4everSivan/Bruce/main/config/coding-plans.json`），两份文件共用同一 `https://` 主机白名单、10s 超时、512 KB 上限与 `0600` 原子替换；
  - 本地落盘路径：`~/Library/Application Support/Bruce/config/coding-plans.json`；
  - 防倒退（Anti-Rollback）由 `collector-policy::coding_plans::validate_catalog` 统一裁决：`synced.updatedAt < builtin.updatedAt` 时自动回退并静默清理过期同步副本；
  - 双表容错解耦：若 `pricing-catalog.json` 同步成功而 `coding-plans.json` 瞬时网络失败（或尚未就绪），不阻断模型单价表更新，并保留本地已生效的 `coding-plans.json`。

- **R1.4 · 编译期生成、品牌资产补齐与门禁**
  - 新增 `scripts/gen-coding-plans.mjs`，从 `config/coding-plans.json` 生成 `apps/macos/Sources/BruceOnboardingCore/BuiltinCodingPlanCatalog+Data.swift`，并在 `scripts/verify-local.sh` 接入 `node scripts/gen-coding-plans.mjs --check`；
  - 补齐 5 家缺失的官方矢量图标并登记至 `docs/assets/provider-icons/` 与 `SOURCES.json`：
    - `bailian.svg`（阿里云百炼，LobeHub Static SVG）
    - `minimax.svg`（MiniMax，theSVG / LobeHub Static SVG）
    - `tencentcloud.svg`（腾讯云，LobeHub Static SVG）
    - `githubcopilot.svg`（GitHub Copilot，Simple Icons CC0-1.0）
    - `cursor.svg`（Cursor，Simple Icons CC0-1.0）
    - 连同仓库已有的 `ollama.svg`、`gemini.svg` 及既有 10 家图标，接入 `scripts/gen-provider-glyphs.mjs`（支持 `fill-rule="evenodd"` 归一化保留或路径展开校验）与 `ProviderBrandPalette`；
  - **动态新供应商图标兜底**：当通过 GitHub 同步进来一家尚未编译内置 SVG 的新供应商时，`ProviderBrandBadge` 优先取 `brandIconId` 对应矢量图形，缺失时自动取 `coding-plans.json` 声明的 `brandColor`（区分深/浅色）+ 名称首字符字标渲染，不白屏、不回落单调灰。

- **R1.5 · 新供应商接入标准契约（Zero-Scatter Extensibility）**
  - 后续接入任何新供应商，按能力层级严格遵循以下最小改动面，**严禁在视图层或统计逻辑中增加硬编码厂商 `switch`**：
    1. **仅接入新模型单价**：只改 `config/pricing-catalog.json`（确认 `vendor` 与目标厂商的 `modelMatching.vendors` 一致或模型名前缀命中 `modelPrefixes`）→ 推送 `main` 即热生效（发版时跑 `gen-pricing-catalog.mjs`）。
    2. **新增纯 Coding Plan 供应商**：在 `config/coding-plans.json` 追加一条 `vendors[]` 记录（填好 `region`、`currency`、`billingKind: "subscription"`、`brandColor`、`modelMatching`、`tiers`）；可选补 SVG 到 `docs/assets/provider-icons/` 并运行 `gen-provider-glyphs.mjs`。月度账单、分类筛选、占比条、柱图、等价 API 归因、导出月报全部自动接入。
    3. **新增余额按量扣费供应商**：在 `config/coding-plans.json` 追加 `billingKind: "balance"` + `integratedProviderId`，并在 `collector-provider` 产出标准 `kind: "balance"`（货币单位非 `"credits"`）快照；`collector-billing` 的余额差分、充值识别、手动补录与明细流水抽屉**零改代码自动接管**。
    4. **新供应商升级接入额度监控**：在 `SubscriptionProviderID` / `ProviderRegistry` / `collector-provider` 完成额度适配后，仅需在 `config/coding-plans.json` 填入 `integratedProviderId` 与 `planAliases`，该厂商即自动进入「已接入」筛选、支持从「订阅服务」自动加载并自动匹配档位。

- **R1.6 · Claude 价格来源合规红线**
  - 维护 `config/coding-plans.json` 中 Claude 套餐价目时，**严禁访问、抓取或引用 Anthropic / Claude 官方域名**（`anthropic.com`、`claude.ai`、`claude.com`）；只允许参考第三方公开比价渠道，且在 `priceSource` 明确标注第三方出处。测试门禁断言 `config/coding-plans.json` 不含上述官方域名。

---

#### R2 声明式跨模块匹配与归因引擎

- **R2.1 · `VendorAttributionMatcher`（模型/Agent → 计费供应商唯一匹配器）**
  - 实现在 `collector-domain::coding_plans` 并经 `collector-policy` 暴露为纯函数，输入 `(agent_id, raw_model_name, pricing_catalog, coding_plan_catalog, active_vendor_ids)`，按确定性四级优先级归因：
    1. **专属/聚合 Agent 优先（仅当该 Agent 绑定的 Coding Plan 在当月处于活跃计费态）**：若某活跃 `subscription` 厂商在 `modelMatching.agentIds` 声明了该 `agent_id` 且模型本身不是另一家活跃厂商的专属模型（或该厂商为聚合路由型如 `opencodeGo` / `cline`），优先归入该活跃套餐；
    2. **价卡 `vendor` 精确匹配**：先用 `PricingTable::resolve_with_key`（配合规范键与 `aliasOf`）定位 `CatalogModel.vendor`，匹配 `coding-plans.json` 中 `modelMatching.vendors`（大小写不敏感）；
    3. **模型前缀兜底**：对尚未入 `pricing-catalog.json` 或跨渠道变体模型，按 `modelMatching.modelPrefixes` 最长前缀匹配（同长取 `vendor.id` 字典序最小）；
    4. **未归属模型**：三步均未命中时归入 `unattributed`，其等价 API 价值与 Token 照常计入当月**总等价 API / 缓存省费 / 命中率**，但不强行挂到任何套餐上虚增单项回本倍数。
- **R2.2 · API 套餐名自动匹配（`resolve_plan_tier`）**
  - 给定 `vendor` 定义与 `ServiceQuotaSnapshot.plan` 字符串：去除首尾空白、转小写并将 `-`/` ` 统一为 `_` 后，依次匹配 `tiers[].id` 精确命中 → `planAliases[tierId]` 精确命中 → 词边界包含匹配（长别名优先）。
  - 命中时标记该账号套餐为 `autoDetected = true`（Coding Plan 胶囊呈绿色自动识别态）；`plan == null`（Claude、Kimi、OpenCode Go）或未命中时返回 `None`，由用户选档或回落默认档位（蓝色手选态）。
- **R2.3 · 跨端契约夹具守护**
  - 新增黄金测试夹具 `tests/fixtures/coding-plan-billing-parity/cases.json`，锁定：① `CodingPlanCatalogFile` 校验与防倒退用例；② `VendorAttributionMatcher` 跨模型/聚合 Agent/未归属用例；③ `resolve_plan_tier` 7 家自动识别与 3 家空值用例；④ 余额差分与跨月快照计算用例。

---

#### R3 通用余额消耗台账与月度快照库（`collector-billing`）

- **R3.1 · 独立持久化与隔离边界**
  - 新建 Rust crate `core/collector/crates/collector-billing`（`#![deny(unsafe_code)]`，仅依赖 `collector-sqlite`、`collector-domain`、`collector-secure-fs`、`rusqlite`、`serde`、`serde_json`、`chrono`）。
  - 物理路径：`~/Library/Application Support/Bruce/billing-ledger-v1.sqlite`。通过 `collector_sqlite::open_owned_wal` 与 `run_immediate_migration`（`PRAGMA user_version = 1`）管理连接与迁移。
  - **清理隔离**：设置中心「维护 → 清理用量缓存」仅删除 `snapshots/` 与 `collector-cache-v1/`，**绝对不得删除 `billing-ledger-v1.sqlite`**。

- **R3.2 · SQLite Schema v1（通用多账号多供应商模型）**
  ```sql
  CREATE TABLE IF NOT EXISTS balance_snapshots (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      provider_id TEXT NOT NULL,
      account_id TEXT NOT NULL,
      observed_at TEXT NOT NULL,
      month TEXT NOT NULL,            -- 本地自然月 YYYY-MM
      balance REAL NOT NULL,
      currency TEXT NOT NULL,         -- CNY / USD (严格过滤 credits)
      UNIQUE(provider_id, account_id, observed_at)
  );
  CREATE INDEX IF NOT EXISTS idx_balance_snap_lookup
      ON balance_snapshots (provider_id, account_id, observed_at DESC);

  CREATE TABLE IF NOT EXISTS balance_ledger_events (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      provider_id TEXT NOT NULL,
      account_id TEXT NOT NULL,
      occurred_at TEXT NOT NULL,
      month TEXT NOT NULL,            -- 本地自然月 YYYY-MM
      kind TEXT NOT NULL,             -- 'spend' | 'topup' | 'manual_topup'
      delta REAL NOT NULL,            -- spend 为负, topup / manual_topup 为正
      balance_after REAL,             -- manual_topup 可空或记补录后参考余额
      currency TEXT NOT NULL,
      note TEXT NOT NULL DEFAULT '',
      source TEXT NOT NULL            -- 'auto_diff' | 'manual'
  );
  CREATE INDEX IF NOT EXISTS idx_balance_events_month
      ON balance_ledger_events (month, provider_id, occurred_at DESC);

  CREATE TABLE IF NOT EXISTS monthly_plan_snapshots (
      month TEXT NOT NULL,            -- YYYY-MM
      vendor_id TEXT NOT NULL,
      tier_id TEXT NOT NULL,
      cycle TEXT NOT NULL,            -- 'monthly' | 'annual' | 'custom'
      account_count INTEGER NOT NULL DEFAULT 1,
      unit_price REAL NOT NULL,       -- 单份原币月费 (cycle='custom' 时为实付总额)
      currency TEXT NOT NULL,
      included INTEGER NOT NULL,      -- 1 = 计入当月账单, 0 = 排除
      auto_detected INTEGER NOT NULL DEFAULT 0,
      updated_at TEXT NOT NULL,
      PRIMARY KEY (month, vendor_id)
  );
  ```

- **R3.3 · 通用余额差分与充值识别算法**
  - 每次 `agent-usage` 采集产出 `services[]`，`collector-application` 筛选所有满足 `status == "ok"`、`kind == "balance"`、存在有限非负 `balance` 且 `currency` 属于真实货币（`"CNY"` / `"USD"`，**显式排除 `"credits"`** 等非货币积分）的条目；
  - 读取同一 `(provider_id, account_id)` 的上一条 `balance_snapshots`：
    - 若无历史快照：仅写入首条基线快照，**不产生虚构消耗或充值事件**；
    - 若货币变更：重新建立新币种基线，不跨币种相减；
    - 若 `|curr - prev| < 0.005`（浮点/分以下抖动）：仅刷新最新观测或不重复写噪音事件；
    - 若 `curr < prev`：写入新快照并追加 `kind = "spend"`、`delta = -(prev - curr)`、`source = "auto_diff"`；
    - 若 `curr > prev`：写入新快照并追加 `kind = "topup"`、`delta = +(curr - prev)`、`note = "自动识别充值"`、`source = "auto_diff"`，绝不抵扣已有消耗或产生负消费。
  - 同一月度内，某余额厂商的当月实际消费 = `Σ |delta|`（仅汇总 `kind == "spend"`）；当月实时余额 = 该厂商下所有启用账号最新快照余额之和（按币种换算汇总）。

- **R3.4 · 手动补录充值（`manual_topup`）**
  - 用户在余额厂商明细抽屉点击 `+ 补录充值` 时，写入 `kind = "manual_topup"`、`delta = +amount`（有限正数）、`source = "manual"`、用户填写的 `occurred_at`（归属对应 `month`）与 `note`。
  - 若用户在两次自动轮询之间发生「先充值 `T` 再消费 `S` 导致净余额上升 `T - S`」的区间合并情况，系统将用户补录的 `manual_topup` 与同日 `auto_diff` 充值展示在流水中；本版本不自动改写已有 `auto_diff` 行，保持原始观测可审计。

- **R3.5 · 历史月份套餐不可变快照**
  - 当前自然月（`YYYY-MM`）在应用启动同步、套餐切换、取消计费、恢复计费或调整实付弹窗保存时，同步 upsert 该月 `monthly_plan_snapshots`；
  - 过去已结账月份的 `monthly_plan_snapshots` **不随当前月修改而变动**；
  - 对于尚未记录过任何快照的安装前历史月份，月度账单只展示真实存在的 `usage-history` 指标与已有余额事件，实付套餐部分如实为空或 `0`（不倒推猜测历史套餐）。

---

#### R4 Bridge 账单协议（`module = "billing"`）与月度聚合引擎

- **R4.1 · `agent-usage` 旁路余额落库**
  - `collector-application::assemble` 在额度采集产出 `quota.services` 后，调用 `collector_billing::record_balance_observations(&db_path, &quota.services, &window)`；
  - 若 `billing-ledger-v1.sqlite` 写锁超时或不可写，仅追加一条 `category = "storage"` 非致命诊断，不阻塞 `agent-usage` 主快照产出。

- **R4.2 · Bridge `module = "billing"` 契约**
  - `collector-bridge` 扩展 `module` 白名单支持 `"billing"`（与现有 `"agent-usage"`、`"request-log"` 并列），同步更新 `core/collector/schemas/request-v1.schema.json` 与 `collector-bridge/tests/schema_contract.rs`；
  - `ALLOWED_CONTEXT_FIELDS` 增补可选账单字段：`months`（查询月数 1–12，默认 6）、`codingPlans`（已同步的 `CodingPlanCatalogFile` JSON，未传回落内置）、`billingMonth`、`billingPayload`（用于 `syncMonthSnapshot` / `recordManualTopup`）；
  - 三项 `operation`：
    1. **`queryMonthly`（只读）**：输入 `home`、`timezone`、`now`、`months`（默认 6）、可选 `pricingCatalog`、`codingPlans`、`paths`；在各自只读快照中读取 `usage-history-v1.sqlite`（`agent_month_model` + `agent_day`）与 `billing-ledger-v1.sqlite`（`monthly_plan_snapshots` + `balance_snapshots` + `balance_ledger_events`），一次性返回近 `months` 个自然月结构化汇总：
       - 每月含：`month`、`daysElapsed`、`totalDays`、`isCurrentMonth`、`totalActualCny`、`fixedSubscriptionCny`、`balanceSpendCny`、`equivApiCny`、`netSavedCny`、`roiRatio`、`blendedPer1MCny`、`apiPer1MCny`、`cacheSavingsCny`、`cacheHitRate`、`totalTokens`、`dailySpendCny`、`projectedMonthCny`、`fxUsdCny`、`entries[]`（按当月实付降序，每项含 `vendorId`、`displayName`、`tierName`、`accountCount`、`billingKind`、`actualCny`、`sharePercent`、`equivApiCny`、`tokens`、`roiRatio`、`currentBalanceCny`、`ledgerEvents[]`）。
    2. **`syncMonthSnapshot`（写）**：将当前月的有效 `BillingUserPreferences` + 活跃订阅识别结果写入 `monthly_plan_snapshots`，返回最新快照摘要。
    3. **`recordManualTopup`（写）**：校验金额有限且 `> 0`、币种合法、日期合法后写入 `balance_ledger_events`（`kind = "manual_topup"`），返回插入后的最新月流水。

- **R4.3 · 聚合指标精确公式与空值语义**
  - 统一以 CNY 作为内部聚合基准（`USD` 乘以生效 `coding-plans.json` 的 `fxRates.USD_CNY`），UI 切换 `¥ CNY` / `$ USD` 时纯呈现层按同一 `fxUsdCny` 折算，杜绝来回舍入漂移；
  - 核心指标公式：
    - `totalActualCny = Σ entry.actualCny`（包含全部当月已计入的 `subscription` 套餐月费与 `balance` 余额消耗，**统一平铺、不割裂分组**）；
    - `equivApiCny = Σ PricingTable.calculate_cost(model, bucket) × fxUsdCny`（读取 `agent_month_model` 含峰谷/长上下文 `rate_splits`）；
    - `cacheSavingsCny = Σ PricingTable.calculate_cache_savings(model, bucket) × fxUsdCny`；
    - `cacheHitRate = total_cache_read / (total_input + total_cache_read + total_cache_creation)`（分母为 0 时返回 `null`）；
    - `netSavedCny = max(0, equivApiCny - totalActualCny)`；
    - `roiRatio = totalActualCny > 0 ? equivApiCny / totalActualCny : null`；
    - `blendedPer1MCny = totalTokens > 0 ? totalActualCny / (totalTokens / 1e6) : null`；
    - `apiPer1MCny = totalTokens > 0 ? equivApiCny / (totalTokens / 1e6) : null`；
    - `dailySpendCny = daysElapsed > 0 ? totalActualCny / daysElapsed : null`；
    - `projectedMonthCny = isCurrentMonth ? fixedSubscriptionCny + (balanceSpendCny / max(1, daysElapsed)) × totalDays : totalActualCny`。
  - 任意分母为 0 或数据源缺失时返回 `null`，界面渲染 `—`，严禁展示 `NaN`/`Infinity` 或估算补值。

---

#### R5 移除手动模型改价（`pricingOverrides` 退役）与向后兼容

- **R5.1 · macOS 端彻底退役手动调价**
  - `ModelPricingSettingsView` 及其子视图彻底删除：`ModelPricingCalibrationSheet`、「已校准」筛选胶囊、表格行尾「编辑」/「恢复」按钮、底部 `onboarding-v1.json` 配置文件预览卡及「恢复默认」全量重置弹窗；
  - `CollectorRunInput.swift` 不再构造或发送 `context.pricingOverrides`，采集计费与模型单价展示统一按 **Tier 1：本地已同步 GitHub 价格表 (`config/pricing-catalog.json`) > Tier 2：编译期内置基线** 两层生效；
  - `OnboardingCoordinator` 移除 `setPricingOverride`、`removePricingOverride`、`resetAllPricingOverrides` 与 `@Published var pricingOverrides`；
  - `BuiltinModelPricingCatalog.resolveAll()` 默认无覆盖直出基准价卡（`EffectiveModelPricing.isCustom` 恒为 `false` 或使用纯只读 `BuiltinModelPricing`）。
- **R5.2 · 历史配置与共享协议兼容**
  - `OnboardingConfiguration` 反序列化时宽容忽略既有 `onboarding-v1.json` 中的 `pricingOverrides` 字段（避免升级后配置解析失败），写盘时不再输出该键；
  - `core/collector`（`collector-bridge` 白名单、`collector-domain::PricingTable`）暂保留 `pricingOverrides` 字段解析以维持未改造的 Windows 端与历史协议测试兼容，待 Windows 对齐（`TD-019`）时一并评估退役。

---

#### R6 订阅服务自动加载、计费解耦与多账号汇总

- **R6.1 · 用户计费偏好持久化（`BillingUserPreferences`）**
  - 在 `OnboardingConfiguration` 新增可选字段 `billingPreferences: BillingUserPreferences?`（落盘于 `config/onboarding-v1.json`，`0600` 原子写盘）：
    - `displayCurrency`: `"CNY"` | `"USD"`（默认 `"CNY"`）
    - `codingPlanCycleView`: `"monthly"` | `"annual"`（Coding Plan 列表默认展示周期）
    - `vendorSelections`: `[String: CodingPlanVendorSelection]`（键为 `vendor.id`）：
      - `included: Bool`（是否计入月度账单）
      - `selectedTierId: String?`（用户手动选择的档位；自动识别命中且未手动改档时优先取自动识别档）
      - `billingCycle: "monthly" | "annual" | "custom"`
      - `accountCount: Int`（默认 1；订阅服务有多账号时自动同步为活跃账号数，允许用户在弹窗覆盖）
      - `customMonthlyPrice: Double?`（当 `billingCycle == "custom"` 时的该厂商原币实付月费总额）
      - `userExcludedExplicitly: Bool`（标记用户曾在 Coding Plan 主动取消计费，避免下次采集刷新时被「订阅服务已启用」自动覆盖重新拉回）
- **R6.2 · 与「订阅服务」单向自动加载与解耦契约**
  - 首次进入或用户在「订阅服务」新启用某 `SubscriptionProviderID` 时，按 `integratedProviderId` 匹配 `coding-plans.json` 自动将其 `included` 置 `true`（若已有 `ServiceQuotaSnapshot.plan` 且命中 `planAliases`，自动锁定对应档位；否则默认选中该厂商基础档或等待用户轻点切换）；
  - 当用户在「订阅服务」彻底关闭某 Provider 时，同步将其 `included` 置 `false`；
  - **核心解耦**：当用户在 **Coding Plan 页** 取消某厂商计费时，仅置 `included = false` 且 `userExcludedExplicitly = true`，**绝不修改 `OnboardingConfiguration.subscriptionProviders` 中的启用开关**，不影响菜单栏/仪表盘的额度监控与刷新。
- **R6.3 · 多账号同厂商汇总口径**
  - Coding Plan 矩阵恒保持**「1 厂商 1 行」**的极简视觉；
  - **余额类厂商（`billingKind == "balance"`，如 DeepSeek）**：自动汇总「订阅服务」中该厂商下全部启用账号的当前余额、当月消耗与流水记录（流水标注账号名以便多账号区分）；
  - **订阅类厂商（`billingKind == "subscription"`）**：若「订阅服务」中该厂商存在 `N > 1` 个活跃账号，默认按 `N` 份计算该厂商月费（月费旁轻标 `×N`），或允许用户点击月费在弹窗中直接修改份数或填写该厂商实付总额（`customMonthlyPrice` 优先级最高）。

---

#### R7 macOS 设置页「模型计费」高保真交互、视觉与动效规格

> 完整像素级交互基准见 `local/model-pricing-monthly-billing-demo.html`。所有视图遵守 Fluent 设置中心视觉（不跟随看板主题）、侧栏 `17.6%` 比例锁定（C152）、18pt 无框品牌徽章（design/04 规则 11）与文案消噪（C281）。

- **R7.1 · 页面外壳与默认 `1000 × 680` 全高铺满**
  - 单行顶栏：`模型计费` 标题（左） + Fluent 滑动浮岛分段器 `[月度账单 | Coding Plan | 模型单价]`（中右，SwiftUI `@Namespace` `matchedGeometryEffect` 平滑滑动） + `¥ CNY / $ USD` 切换钮（最右）；
  - 右侧主视口采用全高 `VStack`（不套外层 `ScrollView` 造成双滚动条与底部留白），确保在默认 `1000 × 680` 及任意缩放窗口下三个 Tab 均 100% 铺满内容区高度，仅在各 Tab 内部列表/表格区域独立滚动并保持滚动位置。

- **R7.2 · Tab 1「月度账单」**
  - **Hero 总支出卡**：
    - 顶行：左侧等宽加粗总支出金额（`30pt`）+ 环比涨跌幅（`↑/↓ x.x%`）；右侧紧凑月份步进器 `< YYYY年M月 >`（当前月带呼吸绿点）+ `导出` 按钮（打开 Markdown 月报 Sheet，支持一键复制）。**不设预算条、不设优化建议**；
    - 中部占比条：`7pt` 高圆角分段品牌色进度条，按当月实付降序铺排全部活跃服务（订阅与余额统一平铺，不割裂分组）；**进度条下方零常驻品牌文字**，指针悬停任意色段时该段平滑抬高并就地浮现磨砂品牌胶囊（`[18pt 图标] 品牌 · 金额 · 占比%`），横向滑过不同色段时胶囊平滑跟随，移开后自动消隐；点击色段定位高亮对应明细行（余额类同步展开/收起流水抽屉）；
    - 底行单行摘要：`等价 API 金额 (Token总量)`、`净省 +金额`、右侧 `月底预测 金额`（历史月显示 `当月已结账`）。
  - **4 格 KPI 瓷砖**：`综合回本`（`x.xx×` / 活跃服务数）、`百万 Token 实付`（附 API 均价）、`缓存省费`（附命中率）、`日均花费`（附当月天数进度）。
  - **`57:43` 主分析双栏（自动撑满剩余高度）**：
    - 左卡「近 6 个月」：按服务品牌色堆叠柱图，支持点击切换月份、悬停浮卡展示当月各服务明细与占比；右上角提供 `API 等价` 复选框（默认不勾选，勾选后叠绘绿色虚线等价折线并自动调整 Y 轴整数步进刻度）；
    - 右卡「当月明细」：按实付降序统一列出全部活跃服务（18pt 无框品牌徽章 + 名称 + 金额 + 占比% + 3pt 品牌色占比条 + 等价/回本或余额/流水入口）；与 Hero 进度条及 6 月柱图双向悬停高亮联动；余额类行点击原地平滑展开最近流水列表与 `+ 补录充值` 弹窗入口。

- **R7.3 · Tab 2「Coding Plan」**
  - **顶栏工具条**：左侧 4 分类筛选胶囊 **`全部` · `已接入` · `国内` · `国外`**（默认 `全部`，彻底去掉「其他」分类）；右侧 `月付 / 年付折月` 切换与动态滚数月费合计；
  - **空间分组矩阵**：固定列头（`厂商 | 档位 | 月费`）+ 内部全高滚动体，自动分为 `已计入（N）` 与 `未计入（M）` 两段，**不放「订阅服务 ›」跳转入口**；
  - **方案 1 极简取消计费（零常驻控件）**：
    - 每行左侧 18pt 无框官方矢量品牌徽章 + 厂商名，中间档位胶囊（绿色 = 订阅服务自动识别，蓝色 = 手动选档；悬停展示配额规则/年付价/来源浮窗；悬停当前已选胶囊轻柔泛淡红提示可取消），右侧仅显示右对齐月费（点击打开月付/年付/优惠实付/份数调整 Sheet）；
    - **两种一键取消**：① 再次点击当前高亮的档位胶囊；② 指针悬停该行时月费轻左移、行末平滑浮现 `×` 按钮，点击直接移出计费（移开即消隐）；取消后仅停算月费、不关闭「订阅服务」监控，并在顶部悬浮 Toast（C111）给出 4 秒一键「撤销」；
  - **底栏**：左侧 `GitHub · <updatedAt>` + `同步` 链接（一次触发双表同步），右侧极简标注 `Claude 价目采自第三方`。

- **R7.4 · Tab 3「模型单价」**
  - 顶部搜索框 + `[全部 | 有用量 | 分档]` 筛选胶囊；
  - 中间全高吸顶表头只读表格（`模型 | 用量 | 输入 | 输出 | 缓存 | 分档 | 等价`），点击行原地展开中文名与峰谷/长上下文/缓存写倍率详情；无「编辑」列、无校准弹窗、无底部配置文件 JSON 预览；
  - 底栏：`GitHub · <updatedAt>` + `同步` 链接、右侧 `USD / 1M Tokens`。

- **R7.5 · 动效与动态滚数契约**
  - 数字变动（采集刷新新消耗、切换月份、切换币种、选档/取消计费）使用 SwiftUI `.contentTransition(.numericText(value:))` 搭配平滑缓动；
  - 当新一轮 `agent-usage` / `billing` 刷新检测到当月实付增量 `delta > 0` 时，Hero 总支出旁浮现向上淡出的 `+¥x.xx` 增量浮标、主金额短暂高亮并使明细对应行轻闪一次脉冲，同时 12 月堆叠柱高与占比条宽度原地平滑增长，不打断用户悬停与滚动；
  - 通用页关闭「界面动效」或系统开启 `accessibilityReduceMotion` 时，全部过渡退化为 `.none` 瞬时刷新。

---

#### R8 模块拆分与单文件内聚纪律（C053）

为防止代码堆叠退化，实施阶段强制按以下目录与职责边界切分：

| 层级 | 目录 / 文件 | 核心职责 |
|---|---|---|
| 顶层配置与脚本 | `config/coding-plans.json`、`scripts/gen-coding-plans.mjs`、`docs/assets/provider-icons/{bailian,minimax,tencentcloud,githubcopilot,cursor}.svg` | 声明式供应商套餐事实源、代码生成与漂移守门、官方矢量图标 |
| Rust 领域与策略 | `core/collector/crates/collector-domain/src/coding_plans.rs`、`core/collector/crates/collector-policy/src/coding_plans.rs`、`billing.rs` | 双表模型、严格校验、防倒退、`VendorAttributionMatcher`、`resolve_plan_tier`、纯月账单聚合 |
| Rust 财务台账 | `core/collector/crates/collector-billing/src/{lib,schema,store,ledger,aggregate,tests}.rs` | 独立 `billing-ledger-v1.sqlite`（复用 `collector-sqlite`）、余额差分/充值/补录/月度快照 |
| Rust 编排与协议 | `collector-application/src/billing.rs`、`collector-bridge/src/lib.rs`、`core/collector/schemas/request-v1.schema.json` | `agent-usage` 旁路余额写库、`module = "billing"` 分发与协议白名单锁定 |
| macOS 核心层 | `BruceOnboardingCore/BuiltinCodingPlanCatalog{,+Data}.swift`、`BillingUserPreferences.swift`；`BruceAppCore/MonthlyBillingStore.swift`、`BillingPresentationPolicy.swift`、`PricingCatalogSyncService.swift`、`ProviderBrandPalette.swift` | 双表同步、本地选档与解耦策略、Bridge 账单调用、增量脉冲判定与导出格式化 |
| macOS 视图层 | `BruceApp/Settings/ModelPricing/{ModelPricingSettingsView,MonthlyBillView,CodingPlanMatrixView,ModelRateTableView,ModelPricingSheets}.swift` | 顶栏滑动分段外壳 + 三页签独立子视图 + 实付/补录/导出 Sheet（单文件均 ≤ 500 行） |

---

#### R9 跨端边界与验证门禁

1. **平台边界**：本设计在 M29 仅落地共享核心层与 macOS 端；Windows 端保持 `pricing-catalog.json`、`collector-bridge` 与 `apps/win` 构建零破坏，Windows 前端三页签与计费台账对齐项记入 `docs/devel/todo/future.md`（`TD-019`）。
2. **门禁与回归**：
   - `zsh scripts/verify-local.sh` 必须 Exit 0，并新增 `node scripts/gen-coding-plans.mjs --check` 与 `tests/unit/u_coding_plans_contract.test.mjs`（校验 Claude 官方域名禁止、全部供应商字段完整性与图标/色板覆盖）；
   - 新增 macOS XCTest 套件 `MonthlyBillingHarness`（覆盖双表同步、防倒退、归因匹配、余额差分、多账号汇总、方案 1 取消/撤销与旧 `pricingOverrides` 兼容）与 `collector-billing` Rust 单元/并发/迁移测试。

---

### 4.3 验证与实现情况

- **实现情况**：设计已批准定稿，尚未开始编码实现；全部能力按里程碑 **`M29-模型计费与CodingPlan月度账单`**（批次 `0.21.0`）拆分为 4 张独立可验收 T 卡按 DAG 推进：

| 卡号 | 标题 | 前置依赖 | 交付边界（摘要） |
|---|---|---|---|
| **T56** | 供应商 Coding Plan 目录契约、品牌图标资产与双表热同步基座 | 无 | `config/coding-plans.json` + `gen-coding-plans.mjs --check` + 5 家官方 SVG/色板 + `collector-domain`/`collector-policy` 校验/防倒退/归因匹配器 + `PricingCatalogSyncService` 双表同步 + 契约夹具与域名红线单测 |
| **T57** | 通用余额消耗台账 `collector-billing` 与 Bridge 月度账单聚合引擎 | `T56` | 新建 `collector-billing` crate 与 `billing-ledger-v1.sqlite`（余额自动差分/充值识别/补录/月度快照）+ `collector-application` 旁路落库 + `collector-bridge` `module="billing"` 协议与 schema 锁定 |
| **T58** | macOS 计费协调层、多账号汇总与退役手动改价 `pricingOverrides` | `T56`, `T57` | 移除 macOS 手动改价写接口与 `CollectorRunInput` 覆盖注入（宽容读旧配置）+ `BillingUserPreferences` 与订阅服务解耦联动/多账号汇总 + `MonthlyBillingStore`（实时增量脉冲、币种折算、Markdown 导出） |
| **T59** | macOS 设置页「模型计费」三页签高保真原生实现与全量回归 | `T58` | 按 C053 拆分子视图 1:1 落地默认 `1000×680` 全高铺满三页签、悬停品牌胶囊、方案 1 取消+撤销、60fps 滚数/柱图动效与减弱动效适配 + `MonthlyBillingHarness` + `verify-local.sh` 全绿 |

---

### 4.4 规则演进

| 编号 | 类型 | 简介 | 规则演进 |
|---|---|---|---|
| 2026-12-25 | 基线定稿 | 新建「模型计费与 Coding Plan 月度账单」架构设计 | 确立三表正交事实源、独立 `billing-ledger-v1.sqlite`、通用余额差分、退役 macOS 手动改价、1 厂商 1 行 + 多账号汇总、方案 1 极简取消计费及三页签全高铺满规格（拆解为 M29：T56–T59） |

---

### 4.5 决策记录

| 决策 | 约束 | 否决方案 | 重议条件 |
|---|---|---|---|
| 独立新增 `config/coding-plans.json` 而非向 `pricing-catalog.json` 的 `models[]` 加字段 | `CatalogModel` 带 `#[serde(deny_unknown_fields)]`，已发版 v0.20.0 与 Windows 端会自动拉取 `main/config/pricing-catalog.json` | 直接修改 `pricing-catalog.json` 结构或升级 `schemaVersion: 2` | 当旧版客户端全部淘汰且确需统一为单份 v2 价卡格式时 |
| 余额消耗与历史月套餐快照独立落盘 `billing-ledger-v1.sqlite` | `usage-history-v1.sqlite` 属可重建会话缓存，受时区重基与缓存清理影响；财务流水与历史套餐快照不可随缓存重建丢失 | 将余额表塞入 `usage-history-v1.sqlite` 或仅靠 `snapshots/agent-usage.json` 内存估算 | 若未来引入端到端加密本地财务备份导出需求，可在此库之上扩展 |
| 月度账单统一平铺全部活跃服务，去掉「订阅 vs DeepSeek」分栏、月预算与优化建议 | 用户明确要求消噪，避免次要标签与无效建议干扰；所有活跃服务用品牌色占比条与明细行统一表达 | 独立 DeepSeek 余额卡、双栏拆分订阅与余额、月预算进度条、自动优化建议卡 | 当用户明确提出需要预算上限提醒或跨套餐推荐计算器时 |
| Hero 占比条下方零常驻品牌文字，仅悬停色段浮现磨砂品牌胶囊 | 保持 Hero 卡极简视觉密度，通过悬停交互按需呈现品牌/金额/占比 | 进度条下方常驻横向折行品牌图例 | 若触控屏或纯键盘用户需要无悬停的常驻图例模式时 |
| Coding Plan 取消计费采用「方案 1：再点已选档位 + 悬停行末 `×` + Toast 撤销」，并解耦「订阅服务」 | 静止态零常驻控件，同时支持一键取消且不关闭额度监控；误点可 4 秒撤销 | 每行常驻 macOS Toggle 开关 / 勾选框 / 必须跳回「订阅服务」关闭 | 若用户反馈悬停发现成本过高、要求显性常驻开关时 |
| Coding Plan 保持「1 厂商 1 行」，底层支持多账号余额汇总与订阅份数/实付总额 | 兼顾多账号真实场景（T18/T49）与列表高可读性 | 多账号展开为多行，或完全忽略多账号仅按单份计价 | 若用户需要按单个子账号分别核算独立 ROI 与分账报表时 |
| 仅实施共享核心层与 macOS 端，Windows 端暂不动 UI（登记 `TD-019`） | 沿用 2026-12-24 维护者「不做 win 端」与 `TD-014`~`TD-018` 一致口径，同时保证共享协议兼容不破 Windows 构建 | 本批次同步重写 Windows `settings-pricing.js` | 维护者统一启动 Windows 端补齐里程碑（合议 `TD-014`~`TD-019`）时 |

---

### 4.6 参考资料

- 定稿交互原型：`local/model-pricing-monthly-billing-demo.html`（1:1 Fluent `1000 × 680` 三页签规格基准）
- 模型基准价卡事实源：`config/pricing-catalog.json`、`core/collector/crates/collector-domain/src/pricing.rs`、`core/collector/crates/collector-policy/src/pricing.rs`
- 品牌注册表与图标管线：`config/brand-registry.json`、`docs/assets/provider-icons/SOURCES.json`、`scripts/gen-brand-registry.mjs`、`scripts/gen-provider-glyphs.mjs`
- 历史用量台账与 SQLite 原语：`core/collector/crates/collector-history/src/{schema,query}.rs`、`core/collector/crates/collector-sqlite/src/lib.rs`
- 额度与余额解析：`core/collector/crates/collector-provider/src/quota_parsers.rs`、`apps/macos/Sources/BruceOnboardingCore/ProviderRegistry.swift`
- 现行 macOS 价格同步与设置页：`apps/macos/Sources/BruceAppCore/PricingCatalogSyncService.swift`、`apps/macos/Sources/BruceApp/Settings/ModelPricingSettingsView.swift`
