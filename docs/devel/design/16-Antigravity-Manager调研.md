# Antigravity-Manager 额度获取与账号切换调研

> **created**: 2026-12-16 ｜ **last-change**: 2026-12-26 ｜ **status**: draft

## 1. 简介

本文调研开源项目 [`lbjlaq/Antigravity-Manager`](https://github.com/lbjlaq/Antigravity-Manager)（v5.0.6，提交 `d013b91d`，2026-12-12）如何获取 Antigravity 账号的订阅额度、以及如何切换账号，为 Bruce 设计 15 的 P3「Antigravity 订阅额度」提供参考。

**调研对象定位**：Antigravity-Manager 是一个 Tauri 桌面应用 + 本地代理（OpenAI / Claude / Gemini 兼容入口）+ 多账号池管理器。它自身不托管云端服务，账号凭据与配额快照落在本机，直接携带用户 Google OAuth access token 调用上游私有控制面接口拉取额度。

**调研结论摘要**：

1. **额度不是靠 CLI 解析，而是直连三个 `v1internal` 控制面接口**：`loadCodeAssist`（project + 订阅档位）、`fetchAvailableModels`（模型目录 + 模型级配额）、`retrieveUserQuotaSummary`（分组 5h / weekly 桶配额）。另有 `generateContent` 封禁探针用于区分「TOS 封禁」与普通 403。
2. **额度刷新有多条触发链路**：手动单账号、批量、启动刷新、定时自动刷新，以及每周重置后的预热调度；所有链路汇聚到同一套 `fetch_quota_with_retry` → `update_account_quota_internal` → `TokenManager.reload_*`。
3. **「切换账号」有三类完全不同的含义**：
   - **客户端切号**（真正替换 Antigravity 客户端登录态）：改 Keychain / `state.vscdb` / `~/.gemini/*` 文件凭据，热杀 `language_server` 子进程或重启客户端；
   - **经典款自动热切换**：额度刷新后判定当前经典款账号耗尽，按档位 + 配额 + LRU 评分选候选并执行客户端切号；
   - **代理池请求级轮换**：不改客户端登录态，只在本地代理选号时按优先级、配额、粘性会话、P2C、限流与错误码换用池内其他账号。
4. **对 Bruce 的参考边界**：Antigravity-Manager 在源码内硬编码了 Google OAuth client id/secret，并主动写入 Keychain / 客户端数据库，这违反 Bruce 设计 15 P3 的「不在 Bruce 内硬编码 OAuth client secret、不写 Keychain、不读写 Antigravity 凭据」约束。Bruce 只能借鉴其额度口径与协议字段，不能照搬其凭据与切号实现（详见 4.5）。

**来源与许可**：本文仅做源码级静态分析，未在本机对 Antigravity 上游做任何联网查询或写入。原仓库许可证为 CC BY-NC-SA 4.0，本文为原创摘要与流程梳理，不复制原代码。

## 2. 索引

- 文档 ID：`RESEARCH-ANTIGRAVITY-MANAGER`
- 所属总体：[00-系统总体设计.md](00-系统总体设计.md)
- 对应主题：`AntigravityManagerQuota`
- 关联设计：
  - [15-Antigravity接入.md](15-Antigravity接入.md)：`4.2.12 订阅额度（P3，暂不实施）`
  - [02-订阅额度与凭据安全存储.md](02-订阅额度与凭据安全存储.md)：Bruce 订阅额度适配规范
- 调研对象：`https://github.com/lbjlaq/Antigravity-Manager`，浅克隆提交 `d013b91d7df1976fc216011f954c80c1fe7e8d84`（2026-12-12，v5.0.6），分析完成后本地克隆已删除。

## 3. 规范

### 3.1 调研范围

- **在范围内**：
  - Antigravity 账号 OAuth 凭据获取/刷新；
  - 额度接口、请求载荷、鉴权方式、端点回退；
  - 响应解析、档位识别、5h/weekly 桶与模型级配额合成；
  - 额度刷新触发时机、并发控制与落盘结构；
  - 客户端切号（手动/CLI/自动热切）与代理池请求级轮换。
- **不在范围内**：
  - 未运行 Antigravity-Manager，未对其上游接口做实测（遵守 Bruce「严禁官网实测与外源滞留」约定）；
  - 不涉及 Bruce 侧代码实现，不把本调研当作已批准设计；P3 仍需单独评审与建卡。

### 3.2 术语

| 术语 | 含义 |
|---|---|
| classic | Antigravity 原生桌面客户端（2.0 前后实现不同：2.0+ 用系统 Keyring，旧版用 SQLite `state.vscdb`） |
| IDE | Antigravity IDE（VS Code 架构），凭据落 SQLite + Keyring + 文件三处 |
| agy / CLI | Antigravity CLI（`agy`），独立文件凭据 `~/.gemini/antigravity-cli/antigravity-oauth-token` |
| ACP | Antigravity IDE Plugin，目录 `~/.gemini/antigravity-acp/` |
| Manager 账号池 | Antigravity-Manager 自己维护的本地账号集合（`~/.antigravity_tools/accounts/`），不等同于客户端当前登录账号 |

## 4. 设计详情

<!-- @topic: AntigravityManagerQuota -->

### 4.1 总体架构与两条独立链路

```text
                 ┌──────────────────────── Antigravity-Manager ────────────────────────┐
                 │                                                                    │
  用户 Google 登录 │  OAuth：oauth2.googleapis.com/token                                │
  ──────────────►│  → TokenData(access/refresh/expiry/project_id/id_token/...)         │
                 │  → ~/.antigravity_tools/accounts/<uuid>.json + accounts.json       │
                 │                                                                    │
                 │  ┌── 控制面额度链路（定时/手动/启动） ─────────────────────────┐    │
                 │  │ loadCodeAssist → fetchAvailableModels → retrieveUserQuotaSummary │
                 │  │ → QuotaData 写回账号 JSON → TokenManager 重载 + UI/代理消费       │
                 │  └──────────────────────────────────────────────────────────┘    │
                 │                                                                    │
                 │  ┌── 客户端切号链路（手动/CLI/自动热切） ──────────────────────┐    │
                 │  │ 刷新 access token → 解析目标客户端 → 写 Keychain/SQLite/文件   │    │
                 │  │ → 热杀 language_server 或重启客户端 → 更新 current_* 索引      │    │
                 │  └──────────────────────────────────────────────────────────┘    │
                 │                                                                    │
                 │  ┌── 本地代理请求调度（数据面） ──────────────────────────────┐    │
                 │  │ 每个请求从账号池按 优先级/配额/粘性/P2C 选一个账号 → 失败轮换   │    │
                 │  │ 不改客户端登录态，只决定本次转发用哪个账号的 token             │    │
                 │  └──────────────────────────────────────────────────────────┘    │
                 └────────────────────────────────────────────────────────────────────┘
```

**关键认识**：额度刷新与账号切换在 Antigravity-Manager 里是两套机制。额度快照只驱动展示、配额保护和自动热切换决策；本地代理转发会按请求独立选号，并不要求切换 Antigravity 客户端登录。

### 4.2 额度获取流程

#### 4.2.1 凭据来源与 OAuth 刷新

- **OAuth 端点**：授权 `https://accounts.google.com/o/oauth2/v2/auth`，换取/刷新 `https://oauth2.googleapis.com/token`，用户信息 `https://www.googleapis.com/oauth2/v2/userinfo`（`src-tauri/src/modules/oauth.rs:18-22`）。
- **scope**：`openid`、`cloud-platform`、`userinfo.email`、`userinfo.profile`、`cclog`、`experimentsandconfigs`、`aicode`（`oauth.rs:375-382`）。其中 `aicode` 是近期官方 AGY CLI 版本要求（`oauth.rs:383-385`）。
- **内置客户端**：源码内置 personal 与 GCP enterprise 两套 `client_id/client_secret`，并支持环境变量/自定义客户端 key（`oauth.rs:6-16`、`oauth.rs:104-165`）。**注意：这是硬编码凭据，Bruce 不得照搬。**
- **TokenData 字段**（`src-tauri/src/models/token.rs:7-24`）：`access_token`、`refresh_token`、`expires_in`、`expiry_timestamp`、`token_type`、`email`、`project_id`、`oauth_client_key`、`session_id`、`is_gcp_tos`、`id_token`。
- **刷新时机**：
  - 额度刷新前 `ensure_fresh_token`：剩余有效期 ≤ 900 秒（`TOKEN_REFRESH_SKEW_SECONDS`）时刷新（`oauth.rs:888-940`）；
  - 额度接口返回 401 时：强制刷新一次并重试（`src-tauri/src/modules/account.rs:6608-6740` 附近）；
  - 代理请求热路径：剩余 ≤ 300 秒时刷新，单次限时 3.5 秒，失败则换下一个账号（`src-tauri/src/proxy/token_manager.rs:5530-5580` 附近）。
- **invalid_grant**：刷新失败且错误文本含 `invalid_grant` 时，把账号 `disabled=true`、记录 `disabled_reason`、落盘并触发代理账号池重载（`account.rs:6358-6366`、`account.rs:6654-6662`）。

#### 4.2.2 四类上游端点

| 接口 | 方法 / URL（回退顺序） | 鉴权与请求体 | 用途与关键响应字段 |
|---|---|---|---|
| `loadCodeAssist` | `POST https://daily-cloudcode-pa.googleapis.com/v1internal:loadCodeAssist` → `daily-cloudcode-pa.sandbox.googleapis.com` → `cloudcode-pa.googleapis.com` | `Authorization: Bearer <access_token>`，`{"metadata":{"ideType":"ANTIGRAVITY"}}` | 返回 `cloudaicompanionProject`、`currentTier`、`paidTier`、`allowedTiers`、`ineligibleTiers`。**每次额度刷新都调用**，是订阅档位的唯一权威来源（`quota.rs:342-469`） |
| `fetchAvailableModels` | `POST https://daily-cloudcode-pa.googleapis.com/v1internal:fetchAvailableModels` → `daily-cloudcode-pa.sandbox.googleapis.com` | `Bearer` + `{"project": "<project_id>"}`（无 project 时 `{}`） | 返回 `models`（每模型含 `displayName`、`model`、`recommended`、`supports*`、`maxTokens`、`disabled`、`quotaInfo{remainingFraction, resetTime}`）、`deprecatedModelIds`、`agentModelSorts`、`imageGenerationModelIds`、`tieredModelIds`。同时用于模型目录与模型级配额（`quota.rs:34-38`、`quota.rs:660-760`） |
| `retrieveUserQuotaSummary` | `POST https://daily-cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary` → `daily-cloudcode-pa.sandbox.googleapis.com` | `Bearer` + `{"project": "<project_id>"}` | 返回 `groups[]`：`displayName`、`description`、`buckets[]`（`bucketId`、`window`、`remainingFraction`、`resetTime`、`displayName`、`description`）。这是 5h 与 weekly 双窗口分组配额的主来源（`quota.rs:40-43`、`quota.rs:1214-1325`） |
| `generateContent`（封禁探针） | `POST https://daily-cloudcode-pa.googleapis.com/v1internal:generateContent` → `https://cloudcode-pa.googleapis.com/v1internal:generateContent` | `Bearer` + 经官方 `wrap_request` 包装的最小推理请求；`Connection: close` | 控制面接口对 TOS 封禁账号仍可能返回 200，只有推理端点会在鉴权层返回 `403` + `TOS_VIOLATION`。用于判定账号封禁/解封（`quota.rs:225-320`） |

**端点选择要点**：

- 配额两个接口（`fetchAvailableModels` / `retrieveUserQuotaSummary`）的回退顺序是 **Daily → Sandbox**，故意**不含 Prod**（`cloudcode-pa.googleapis.com`）。源码注释说明：Prod 与 Daily/Sandbox 对同一账号返回的 Gemini 配额不一致（耗尽账号报 100%、可用账号报 0%），曾导致账号页额度跳变（`quota.rs:24-43`）。
- 额度端点使用独立 `EndpointHealthTracker`（观察期 60s），与推理网关的健康追踪解耦，避免后台配额轮询污染推理主端点（`quota.rs:10-21`）。
- 请求统一带 `User-Agent: current_egress_user_agent()`（随官方版本指纹更新），单次超时 15s（`quota.rs:535-560`、`quota.rs:320-340`）。
- 字段来自 `OfficialModelInfo`/`OfficialQuotaInfo`（`src-tauri/src/models/official_model.rs:10-100`）与 `QuotaSummaryResponse` 反序列化结构（`quota.rs:76-116`）。

#### 4.2.3 档位与 project 解析（`loadCodeAssist`）

代码从响应里按优先级取原始档位：

1. `paidTier.id`（或 `paidTier.name`）；
2. `currentTier.id`（或 `currentTier.name`）；
3. `allowedTiers` 中 `id == "free-tier"` 或 `is_default == true` 的项；
4. 都没有时按 `free-tier` 兜底。

随后 `normalize_subscription_tier` 归一化为五档（`src-tauri/src/models/quota.rs:313-360`）：

| 原始值特征 | 归一等价档 |
|---|---|
| 含 `ultra` / `helium` | `ULTRA`（`helium` 是 Ultra 内部代号） |
| 含 `free` / `starter` | `FREE` |
| 含 `pro` / `premium` / `advanced` | `PRO`（`g1-pro-tier`、`Google AI Pro` 等） |
| 含 `plus` | `PLUS`（`g1-plus-tier`） |
| 含 `enterprise` / `standard` / `business` / `gcp_` / `vertex` | `ENTERPRISE` |

**重要规则**：`resolve_subscription_tier` 不再用模型列表推断档位。源码注释实测 `fetchAvailableModels` 对免费号和 Pro 号返回完全相同的静态目录（含 Claude/GPT 条目），曾导致所有免费号被误判成 Pro；现在无法识别时一律回落 `FREE`（`models/quota.rs:363-374`）。

`cloudaicompanionProject` 会写回 `account.token.project_id`（仅当上游返回且与旧值不同时）。`loadCodeAssist` 失败/返回空时，配额请求仍会用缓存的 `project_id` 兜底，空则发 `{}`（`quota.rs:489-530`、`account.rs:6575-6588`）。

#### 4.2.4 一次额度刷新的完整时序

入口：`fetch_quota_with_retry_ext`（`account.rs:6347`）。

1. **Token 有效性**：`ensure_fresh_token`；过期/临期则刷新并写回账号；`invalid_grant` 直接禁用账号并返回错误。
2. **补全昵称**（可选）：`account.name` 为空时用 `userinfo` 拉取并落盘（`account.rs:6390-6435`）。
3. **补 project 上下文**：取 `token.project_id`；没有则调用 `quota::resolve_project_id`（内部走 `loadCodeAssist`）给封禁探针用。
4. **数据面封禁探针（按冷却策略）**：
   - 强制模式（单账号手动刷新、添加/导入账号）：无条件执行；
   - 已封禁账号：每 1 小时探测一次；
   - 正常账号：每 6 小时探测一次；
   - 探测结果：
     - `Banned`：写 `banned` 状态 + 返回带 `is_forbidden` 的配额；
     - `NotBanned`：若原为 `banned` 则解封并清除账号级 403 锁；**只有 NotBanned 才落盘 `last_ban_probed_at`**（避免失败探测消耗冷却窗口）；
     - `Unknown`：保留现状；已封禁账号继续阻断，不被配额 200 洗白（`account.rs:6437-6610`）。
5. **拉取配额**：调用 `fetch_quota_with_cache(access_token, email, cached_project_id, account_id)`（`quota.rs:489`）：
   - 每次先调 `loadCodeAssist` 拿最新 project 与 tier（上游值优先，空则用旧值兜底）；
   - 调 `fetchAvailableModels` 拿模型目录、模型级 `quotaInfo`、`deprecatedModelIds`、`agentModelSorts`/`imageGenerationModelIds`/`tieredModelIds`；同步在线模型目录；
   - 调 `retrieveUserQuotaSummary` 拿分组桶配额（失败/不支持时降级为无分组，不算整体失败；但 403 属于验证挑战/封禁则直接中止并标记受限）；
   - 合并模型级与分组级额度，构造 `QuotaData`；
   - 403 处理优先级：地区不支持 403（不锁号）→ 高置信 TOS 封禁（`banned`）→ `VALIDATION_REQUIRED`（10 分钟验证锁 + `validation_url`）→ `not eligible`（账号级 forbidden）→ 其他通用 403（交给上层）。
6. **处理结果**：
   - 成功更新 `project_id`；
   - 401：强制刷新 token 并重试一次；重试仍 403 则返回 forbidden；
   - 限流/临时错误：尝试 `recover_cached_quota_on_rate_limit` 用缓存配额兜底并打验证锁，不把旧数据抹掉；
   - 返回 `QuotaData` 给调用方 `update_account_quota_internal` 落盘（`account.rs:5089`）。

#### 4.2.5 响应解析与额度口径

**1）分组桶（`retrieveUserQuotaSummary`）**

- 结构：`groups[].buckets[]`，`window` 为 `"5h"` / `"weekly"`（也兼容 `7d`、`hour` 识别），`bucket_id` 如 `gemini-5h`、`gemini-weekly`、`gemini-argon-wtu-weekly`、`3p-5h`、`3p-weekly`。
- **proto3 零值缺省**：已耗尽桶会省略 `remainingFraction`，只保留 `resetTime`/`bucketId`/`window`。此时还原为 `0.0`，不能当作缺失丢弃（`parse_quota_summary_bucket`，`quota.rs:2065-2092`）；`remainingFraction` 统一 clamp 到 `0..1`。
- 每个桶记录 `observed_at`（毫秒）；账号合并更新时，新快照缺失的旧桶若未过期会被保留，并保留 `observed_at`（`Account::update_quota`，`models/account.rs:1060` 起）。
- 桶 `is_expired(now)` 依据 `reset_time` 是否已过。

**2）模型级配额 → 分组配额 → 最终展示百分比**

`fetch_quota_with_cache` 逐模型计算（`quota.rs:760-900`）：

1. **模型级 `quotaInfo`**：有 `remainingFraction` 则 `round(fraction*100)`；只有 `resetTime` 无 `remainingFraction` 按 0%（proto3 省略）；都无则未知。`model_quota_percentage`（`quota.rs:2094-2105`）。
2. **分组匹配**：按模型名归类：
   - Claude/GPT 开头 → `is_third_party` 分组（3P 池）；
   - 名称含 Gemini 4+ 代号（`argon` / `hydrogen` / `carbon` 等）→ 优先匹配专属分组；其中 **Argon 对非 Ultra 账号是硬门禁**（无专属组时 `SkipUnauthorized`），其余 4+ 代号无专属组时回落通用 Gemini 池（`match_quota_group_for_model_with_codenames`，`quota.rs:2001-2041`）；
   - 其他标准 Gemini → 非专属、非 3P 的通用 Gemini 组。
3. **桶选择**：在匹配组内找 5h 与 weekly 两个桶：
   - weekly 余量 ≤ 0.001（0.1%）时强制选 weekly（耗尽优先）；
   - 否则选两者中余量更小的；
   - 相等时优先带 `reset_time` 的桶；
   - 只有单窗口就用单窗口。
4. **合并模型级与分组级**：
   - 两者都有：模型级 ≤ 0 → 0；否则取两者较小值（更严格），重置时间取对应来源；
   - 只有其一：用其一；
   - 都无：保留模型记录，百分比缺省 100，但不虚构重置时间（允许调度，最终由上游鉴权）。
5. **合成模型条目**：账号有 Argon 专属组或 Ultra 档时补 `gemini-4-argon-*` / Orchestrator 条目；Pro/Ultra/Enterprise 或有 Carbon 组时补 `gemini-4-carbon-*` 条目（`quota.rs:940-1120`）。
6. **3P 隔离**：若账号可用模型中没有任何 Claude/GPT，删除上游统一返回的虚假 3P 分组（`quota.rs:1118-1130`）。
7. **模型目录过滤**：跳过 `disabled: true`、名字带 `-disabled`/`_disabled`、`gemini-flash-worker-agy`；仅保留官方 `agentModelSorts`/`imageGenerationModelIds`/`tieredModelIds` 声明支持且符合基线过滤的模型。

**3）`QuotaData` 存储结构**（`models/quota.rs:225-276`）

```json
{
  "models": [
    {"name": "gemini-4-argon-high", "percentage": 78, "reset_time": "2026-12-16T08:00:00Z", "...": "..."}
  ],
  "last_updated": 1797400000,
  "is_forbidden": false,
  "forbidden_reason": null,
  "subscription_tier": "PRO",
  "raw_tier": "g1-pro-tier",
  "model_forwarding_rules": {"旧模型ID": "新模型ID"},
  "quota_groups": [
    {
      "display_name": "Gemini Models",
      "buckets": [
        {"bucket_id": "gemini-5h", "window": "5h", "remaining_fraction": 0.78, "reset_time": "...", "observed_at": 1797400000000},
        {"bucket_id": "gemini-weekly", "window": "weekly", "remaining_fraction": 0.92, "reset_time": "...", "observed_at": 1797400000000}
      ]
    }
  ]
}
```

落盘位置：`~/.antigravity_tools/accounts/<uuid>.json` 的 `quota` 字段（数据目录常量见 `account.rs:2634-2639`，支持 `ABV_DATA_DIR` / location pointer 重定向）。

#### 4.2.6 刷新触发与调度

| 触发方式 | 入口 | 行为 |
|---|---|---|
| 添加/导入账号 | `AccountService::add_account_with_options`、`batch_import_accounts_logic` | `fetch_quota_with_retry_forced`（强制封禁探针） |
| 单账号手动刷新 | Tauri `fetch_account_quota`（`commands/mod.rs:350`） | 强制刷新 → `update_account_quota` → 运行中的 `TokenManager.reload_account`；若模型仍 0% 合并限流重置时间 |
| 批量/手动全部刷新 | `refresh_all_quotas`（`commands/mod.rs:435`）→ `refresh_all_quotas_internal`（`commands/mod.rs:402`） | `refresh_all_quotas_logic` → 对所有账号滑动窗口刷新 → 重载 TokenManager → 发 `accounts://refreshed` → 托盘 → 检查经典款自动热切换 |
| 启动刷新 | `spawn_startup_quota_refresh`（`startup_refresh.rs:24`） | 受 `startup_refresh` 配置（默认 true）控制；启动 1s 后等账号索引就绪（最多 60s，2s 轮询），再执行一次批量刷新；静默模式跳过 |
| 定时自动刷新 | `start_auto_refresh`（`auto_refresh.rs:79`） | 启动后延迟 5s，每 10s 检查 `auto_refresh`（默认 true）与 `refresh_interval`（分钟，默认 10）；用时间戳 + 互斥锁防重入；静默模式跳过；失败后 60s 重试锚点 |
| 每周重置预热调度 | `start_scheduler`（`scheduler.rs:182`） | 每 5 分钟扫描 `scheduled_warmup.enabled`（默认 false）账号；拉一次配额，发现某 weekly 桶 `remaining_fraction >= 0.999` 且同一 cycle 未在 6 天内处理 → 挑模型经本地代理 `/internal/warmup` 发一次预热，成功后记录历史并再批量刷新 |

批量刷新细节（`refresh_quotas_internal`，`account.rs:6856-7065`）：

- 过滤：只跳过「验证封锁仍在有效期内」的账号（`is_validation_block_active`），禁用/代理禁用账号也允许重拉以便恢复；
- 并发：`refresh_concurrency`（默认 5，clamp 1–20）滑动窗口 + `refresh_slide_delay_secs`（默认 0.2s，clamp 0–10）+ 抖动；首个并发槽位 250ms 错峰；
- 每个账号完成后 `update_account_quota_internal(..., sync_index=false)`，全部完成后统一写一次 `accounts.json`（减少 I/O），再触发 `check_and_auto_switch_classic`；
- 刷新后异步触发 `check_and_trigger_warmup_for_recovered_models`（已恢复模型的预热）。

#### 4.2.7 额度在运行时的消费

1. **配额保护（`quota_protection`）**：配置默认关闭，阈值默认 10%，默认监控 `claude`、`gemini-3.1-pro-high`、`gemini-3.8-flash`、`gemini-3.1-flash-image`（`models/config.rs:134-171`）。更新配额时按「标准模型 ID 聚合组内最大百分比」判断：低于阈值则把标准 ID 写入 `protected_models`，回升则移出；关闭功能时清空（`account.rs:5089-5250`、`token_manager.rs:2788-2940`）。`TokenManager` 选号时会过滤这些模型的受保护账号。
2. **自动热切换判定**：见 4.3.5。
3. **代理池准入与排序**：见 4.3.6。
4. **模型能力/授权集合**：`fetchAvailableModels` 下发的模型名（含基名）构成 `available_models`，用于按账号实际授权过滤可路由模型，避免把高阶模型路由给未开通账号（`token_manager.rs:4700-4850`）。

### 4.3 账号切换流程

#### 4.3.1 账号模型与本地存储

- **数据目录**：默认 `~/.antigravity_tools/`，含 `accounts.json`（索引）与 `accounts/<uuid>.json`（每账号全量文件）；目录权限 0700。支持 `ABV_DATA_DIR` 与 `~/.antigravity_tools_location` 指针重定位（`account.rs:2634-2995`）。
- **`accounts.json` 索引**（`AccountIndex`，`models/account.rs:1172-1201`）：`version: "2.0"`、`accounts` 摘要列表、`current_account_id`、`current_target_ide`，以及按客户端的当前账号：`current_classic_account_id`、`current_ide_account_id`、`current_agy_account_id`、`current_acp_account_id`。
- **单账号 `Account`**（`models/account.rs:743-855`）：`id`、`email`、`name`、`priority`（1–100，默认 50）、`model_priorities`、`model_access` 规则（All/Allow/Deny）、`token`、`device_profile`/`device_history`、`quota`、`disabled*`、`manual_proxy_disabled`、`proxy_disabled*`、`protected_models`、`forbidden_models`、`live_limited_models`、`validation_blocked*`/`validation_url`、`banned*`/`last_ban_probed_at`、`last_used`、`proxy_id` 等。
- **写并发**：`ACCOUNT_INDEX_LOCK` + 账号级锁 + 原子写盘；`upsert_account` 按邮箱（忽略大小写）幂等复用已有 ID，并用新 token 自动解除旧 `disabled`（`account.rs:3597-3688`）。

**「客户端当前实际账号」探测（`detect_active_clients_status`，`account.rs:4464-4680`）**

Manager 不只依赖自己的索引，还会读取各客户端真实凭据与索引中的 `refresh_token` 匹配：

| 客户端 | 探测来源 |
|---|---|
| IDE | `state.vscdb` 中 `antigravityUnifiedStateSync.oauthToken` 解出的 refresh_token |
| classic 2.0+ | 系统凭据库 `gemini:antigravity`（被动读取：单飞 + TTL 缓存 + 拒绝冷却 + 文件回退） |
| classic < 2.0 | 旧 SQLite `state.vscdb` |
| agy CLI | `~/.gemini/antigravity-cli/antigravity-oauth-token` 文件 |
| ACP | `~/.gemini/antigravity-acp/acp_token.json`（或 macOS Keychain `gemini` / `antigravity-acp`） |

#### 4.3.2 手动切换主链路

**入口**：Tauri 命令 `switch_account`（`commands/mod.rs:264`）→ `AccountService::switch_account` → `modules::account::switch_account`（`account.rs:3834`）；另有 HTTP 管理接口 `POST /accounts/switch`（`proxy/server.rs:799`）与 CLI `antigravity-tools switch`（见 4.3.4）。

**核心步骤**（`account.rs:3834-3915`）：

1. 校验 `account_id` 存在于索引；
2. 加载账号文件；
3. `oauth::ensure_fresh_token`：临期则刷新，新 token 写回文件；失败时区分验证/访问阻断原因，标记验证锁并返回提示；
4. `ensure_enterprise_project_ready`：若使用企业/GCP 客户端且 `project_id` 缺失，尝试先解析 project，失败仅警告不阻断；
5. 若无 `device_profile`，自动生成一份并绑定（`auto_generated`）；
6. 调用 `integration.on_account_switch(&account, target_ide)` 执行平台与客户端侧操作（4.3.3）；
7. `set_current_account_id_with_target` 更新索引（`current_account_id`、`current_target_ide` 及对应客户端 `current_*` 字段，`account.rs:4436-4461`）；
8. 更新 `last_used` 并落盘；
9. Windows 上对未被 integration 覆盖的目标（agy/ACP）兜底执行 WSL 凭据同步；
10. UI 命令随后调用 `reload_proxy_accounts`：清空陈旧会话绑定并重载 `TokenManager`（`commands/proxy.rs:911-930`）。

#### 4.3.3 凭据写入与进程处理（DesktopIntegration）

**目标客户端解析**（`resolve_effective_target`，`integration.rs:1307-1360`）：

- `target_ide == "ide"` → IDE；`"classic"` → classic；
- 未指定时：classic 正在运行 → classic；否则 IDE 正在运行 → IDE；否则 classic 可执行文件存在 → classic；否则 IDE 可执行文件存在 → IDE；都没有默认 classic。

**特例：`target_ide == "agy"`（CLI）**（`integration.rs:1615-1660`）：

1. 写系统凭据库（`sync_shared_file=false`，不写 jetski/oauth_creds 等共享文件，避免反向污染经典版/Hub 登录态）；
2. 写 `~/.gemini/antigravity-cli/antigravity-oauth-token`（`write_agy_cli_credentials`，0600）；
3. 从系统凭据库读回并校验 `refresh_token` 匹配；
4. 写设备指纹；不杀进程（提示运行中的 `agy` 会话仍可能回写旧凭据）。

**特例：`target_ide == "acp"`（IDE 插件）**（`integration.rs:1662-1685`、`2884`、`3146`）：

1. 写 `~/.gemini/antigravity-acp/acp_token.json`（含 access/refresh/project_id/email 等）与 `settings.json`（`auth.type="oauth-personal"`，保留其他键）；macOS 同时写 Keychain `service=gemini, account=antigravity-acp`；
2. 杀掉运行中的 `agy_acp_server` 进程；
3. 再写一次凭据（避免被杀进程的回写覆盖竞态）；
4. 读回校验 `refresh_token` 匹配。

**classic / IDE 凭据注入**（`apply_account_credentials`，`integration.rs:1362-1606`）：

| 目标 | 写入内容 |
|---|---|
| **系统凭据库** | macOS Keychain：service `gemini`、account `antigravity`，值格式 `go-keyring-base64:<base64(JSON)>`；Windows Credential Manager：target `gemini:antigravity`、user `antigravity`、原始 JSON；Linux Secret Service：`secret-tool store service gemini username antigravity`（同时写 `login` 与默认集合）。JSON 结构：`{token:{access_token, token_type:"Bearer", refresh_token, expiry:RFC3339微秒, expires_in}, auth_method:"consumer", id_token_email, id_token}`（`integration.rs:1925-2199`） |
| **SQLite `state.vscdb`** | 备份 `.vscdb.backup` 后注入 token（protobuf 结构 `antigravityUnifiedStateSync.oauthToken` 及 `oauthTokenInfoSentinelKey`），同步 `jetski.onboarding.lastLoginUsername` 等；写入设备指纹 `mac_machine_id`（`modules/db.rs:85-340`） |
| **设备指纹 / 协议状态** | `storage.json` 写设备 profile；同步 `app_storage.json` 的 Onboarding/TOS 状态（避免切号后弹二次确认） |
| **文件凭据回退** | `~/.gemini/jetski-standalone-oauth-token`、`~/.gemini/antigravity/antigravity-oauth-token`（仅目录已存在时）、`~/.gemini/oauth_creds.json`、`~/.gemini/google_accounts.json`（0600）；仅当 `sync_agy_cli=true` 时额外写 `~/.gemini/antigravity-cli/antigravity-oauth-token`（`integration.rs:2300-2470`） |

**IDE 与旧版 classic 差异**：

- IDE（VS Code 架构）：SQLite 注入 + Keyring + 文件回退**三写**（`integration.rs:1380-1450`）；
- classic：读版本号；≥ 2.0 走 Keyring（若同时存在 SQLite 也双写）；< 2.0 必须成功注入 SQLite；Keyring 写失败但有 SQLite 成功时允许继续，两处都失败才报错（`integration.rs:1452-1606`）。

**进程热切号 vs 完整重启**（`execute_desktop_account_switch`，`integration.rs:1608-1883`）：

1. 预先快照运行中客户端的可执行文件路径与启动参数（防止杀进程后找不到启动路径）；
2. **热切号**（目标客户端运行中）：
   - 先写凭据（`apply_account_credentials`）；
   - 确保 `~/.gemini/jetski-standalone-oauth-token` 已落盘可读（最多重试 100ms）；
   - 杀 `language_server` / `agy` 子进程并拿到 PID；
   - 若有 PID：再写一次凭据（best-effort，覆盖旧子进程回写竞态）；等待 supervisor 15s 内拉起新 `language_server`；超时则降级为完整重启；成功则结束（主窗口保留）；
3. **完整重启**（未运行 / 未找到语言服务子进程 / 热切失败）：
   - 关闭客户端（20s 超时）→ 写凭据 → 用预快照路径与参数重启；
   - 若切号前客户端未运行且找不到可执行文件（纯代理/无头环境），视为凭据已写入成功，不报错；
4. Windows 重启前有界同步 WSL 凭据（5s 超时）；
5. 更新托盘。

**系统集成实现**：桌面端 `DesktopIntegration`、无头 `HeadlessIntegration`（只做内存/ACP 文件写，不支持 agy）、CLI `CliIntegration`（写 Keyring + SQLite + 文件，用于离线 `switch` 命令）（`integration.rs:1884-1900`、`3174-3350`）。

#### 4.3.4 CLI 切号（`antigravity-tools switch`）

`src-tauri/src/modules/cli_handler.rs`：

- 参数：`switch [account]`；`--target` 支持 `agy`（默认）/`acp`/`ide`/`classic`；`-c/--continue`、`-r/--conversation` 仅对 agy 生效并可在切换后继续会话（`cli_handler.rs:430-540`）。
- 不传账号时**环形轮换**（`resolve_switch_candidate_round_robin`）：
  - 以各客户端实际活跃账号为基准，从下一个账号起按索引顺序遍历；
  - 分层：Fresh / ResetReady（过期可重置的耗尽账号）/ Depleted / ProxyDisabled / ExpiredValidation；
  - 在线预检（有探测次数与总时长预算）：跳过禁用、验证中、403、封禁账号；若候选实时耗尽则继续下一个，保留一个耗尽降级候选；
  - 预检网络失败/超时则按本地状态放行，不阻断离线切换（`cli_handler.rs:1254-1630`）。
- 执行：优先 POST 到本地运行中的管理 API `/api/accounts/switch`（同步管理端全量状态）；不可用时降级 `account::switch_account` + `CliIntegration`（`cli_handler.rs:1606-1620`、`2024-2085`）。

#### 4.3.5 经典款自动热切换（额度耗尽触发）

`src-tauri/src/modules/auto_switch.rs`：

- **配置**：`classic_auto_switch.{enabled, threshold_percentage(0-99, 默认 0), monitored_models(默认 ["gemini","claude"])}`（`models/config.rs:173-197`）；兼容旧布尔字段 `auto_switch_classic_depleted`。
- **触发**：每次全量额度刷新结束后调 `check_and_auto_switch_classic`（`commands/mod.rs:424`）。
- **流程**（`auto_switch.rs:353-491`）：
  1. 配置未启用直接返回；
  2. 冷却检查：距上次自动切换 < 120 秒则跳过（防震荡）；
  3. 仅当经典款正在运行（`process::is_antigravity_running(None)`）时执行；
  4. 从 `detect_active_clients_status` 取当前 classic 账号；找不到则视为耗尽；
  5. 判定当前账号是否耗尽（`is_account_depleted`，`auto_switch.rs:200-268`）：
     - `disabled` / `banned` / 有效验证锁 → 耗尽；
     - 无 quota 数据 → 不盲判耗尽；
     - `quota.is_forbidden` → 耗尽；
     - 模型级 403：仅当所有监控模型都被冻结才整号耗尽；
     - 指定监控模型时：任一监控模型百分比 ≤ 阈值即耗尽；
     - 未指定时默认检查所有 Gemini 核心模型：全部 ≤ 阈值才耗尽（并支持按 `quota_groups` 回退，`get_category_percentage` 中 weekly ≤ 5% 直接视为 0，否则取 5h 百分比）。
  6. 选候选（`find_best_candidate`）：排除当前账号/禁用/封禁/验证锁/耗尽；评分 `calculate_candidate_score` = 档位分（ULTRA +2000、PRO/ENTERPRISE +1000、PLUS +500）+ 监控模型平均百分比（或模型最大百分比/分类百分比）+ LRU 破局（`min(闲置小时,100)`）；取最高分；无候选则熔断返回；
  7. 调 `switch_account(candidate.id, Some("classic"), integration)` 执行真正的客户端切号；
  8. 记冷却、重载代理 `TokenManager`、发 `accounts://switched`、更新托盘并向用户发通知。

#### 4.3.6 代理池请求级选号与轮换（数据面）

> 这不是「切换 Antigravity 客户端登录」，而是本地代理对每个请求从账号池挑一个账号携带其 token 转发。它是第三类「切换」，也是 Antigravity-Manager 多账号并发的核心。

**1）账号加载**（`TokenManager::load_accounts`，`token_manager.rs:1079-1225`；`load_single_account`，`1927+`）

- 读 `accounts.json` 索引做白名单；跳过不在索引中的孤儿文件、`disabled`、系统锁定的 `proxy_disabled`（403/封禁/验证），`quota_protection` 交给保护逻辑；存在文件与环境不一致时以实体文件为准；
- 构建 `ProxyToken`（`token_manager.rs:181-225`）：`access_token`、`refresh_token`、`expires_in`、`timestamp`（过期时间）、`email`、`account_path`、`project_id`、`subscription_tier`、`raw_tier`、`is_gcp_tos`、`priority`、`model_priorities`、`model_access`、`remaining_quota`、`protected_models`、`forbidden_models`、`validation_blocked*`、`model_quotas`（标准 ID + 原名/小写/基名）、`available_models`、`model_limits`、`model_metadata`、`model_reset_times`/`model_weekly_reset_times`、`model_quota_windows`（含 5h/weekly 窗口快照）；
- 两阶段原子替换内存池，不中途清空；清空模型级 900s 临时熔断缓存；每个账号文件有独立锁防并发写冲突。

**2）选号过滤链**（`get_token_internal`，`token_manager.rs:4598-5900`）

按顺序：

1. 去掉有效验证锁账号、`excluded_accounts`、不在 `allowed_accounts` 的账号；
2. 账号级模型访问规则 `allows_model(target_model)`；
3. 模型-账号绑定规则 `find_best_model_binding`：`Exclusive` 只允许绑定账号；`Priority` 优先子集健康时收敛到子集，否则回落全池；
4. 能力过滤：优先保留实际 `available_models` 含该模型的账号；若池中有能力账号且只出现在付费档则收敛；无明确目录时按模型特征（opus/ultra/pro/非 flash/lite 或 Claude 5+/Gemini 4+）回退到 PLUS/PRO/ULTRA/ENTERPRISE/PAYGO 账号；
5. 排除目标模型被 `forbidden_models` 冻结的账号；
6. 动态模型授权：
   - 有账号已加载 `available_models`：精确匹配 → 基名匹配 → `token_supports_advanced_model` → 归一化桶兜底；
   - 全池冷启动（都没加载）：退回 `model_quotas` 归一化桶；
7. 排序（优先级从高到低）：
   - 生效优先级 `effective_priority`：精确模型 → 去档位后缀基名/图片变体 → 归一化标准 ID → 模型族（`gemini`/`claude`）→ 账号默认 `priority`；数值越小越优先；
   - 高阶灰度模型：具备能力的账号排前；
   - 订阅档位：`tier_priority`（ULTRA 0 < PRO/ENTERPRISE 1 < PLUS 2 < FREE 3）；
   - EDF 临期优先：模型对应周桶在 24h 内重置且余量 > 10% 的账号优先消耗（防止周额度作废）；
   - 剩余配额更高者优先；重置时间更早者优先；最后 `account_id` 稳定排序。

**3）固定账号模式**（`preferred_account_id`，FIX #820）

配置固定账号后且本次不是 `force_rotate`：若该账号在池中、磁盘启用、未限流、未配额保护、未验证锁、非调度饱和、且不是「0% 配额而池中有健康替代」→ 直接使用；否则自动回落轮询并清标记。

**4）粘性会话（Sticky Session）**（`sticky_config.rs:5-168`、`token_manager.rs:5200-5470`）

- 模式：
  - `CacheFirst`：尽量锁定账号，限流时在 `max_wait_seconds` 内原地等待，保护 KV Cache；
  - `Balance`（默认）：锁定账号，限流时立即换备选；
  - `PerformanceFirst`：跳过粘性与 60s 锁定，纯轮询；
- 绑定维度：默认 `Session`（会话 ID），可配 `ApiKey`（按客户端 API Key 强粘性，防 Agent 频繁换 session）；
- 绑定表 TTL 6 小时、上限 10,000；
- 重新绑定/解绑条件：
  - 绑定账号有效且未限流、未配额保护、未验证锁、未调度饱和、未 QoS 小黑屋 → 复用；
  - 验证锁 / 额外尝试已失败 / 账号不在候选池 → 解绑；
  - 0% 配额且池内有健康替代 → 解绑并迁移；
  - 配额保护 → 解绑；
  - QoS 小黑屋：CacheFirst 原地等待并 `promote_to_half_open` 复用；Balance 解绑；
  - 限流：剩余冷却 ≤ `max_wait_seconds`（支持 Balance/CacheFirst）原地等待后复用；超过则解绑；
- 无 session 的无状态请求：60 秒全局锁定上一次使用账号（非 PerformanceFirst），带健康检查避免锁定坏账号。

**5）P2C 与并发感知选择**（`select_with_p2c_for_model`，`token_manager.rs:3850-4100`）

- 过滤已尝试、配额保护、QoS 小黑屋/探测中；优先只选 QoS Healthy 组；
- `max_spillover_accounts`（默认 0 不限制）：先按「生效优先级 → 在途请求数 → account_id」取前 N 个账号参与本次并发分流；
- **配额准入**：若候选中有目标模型正配额账号，先剔除 0% 账号（避免优先级 1 的 0% 账号导致饥饿死锁）；若全池 0%，直接拦截不发上游（防打爆 Google 429）；
- 优先级收敛 + 并发外溢：最高优先级组有空闲（in-flight=0）账号则只从该组选；若都忙，允许外溢到下一个优先级的空闲账号组；都忙则选最小在途并发、再按优先级；
- 最后在候选中随机抽 2 个（P2C），比较：在途更少者优先 → 同等时 EDF 临期优先 → 同等时剩余配额高者优先。

**6）请求路径刷新与失败换号**

- 选到账号后：若 token 距过期 ≤ 300 秒，热路径刷新（3.5s 超时，失败则记入 attempted 换下一个账号，并解绑会话）；随后解析 `project_id`（同样 3.5s 超时）；
- 上游返回非 2xx 时由四协议适配器共用 `pipeline/rotation.rs` 裁决：
  - `should_rotate_account`（`rotation.rs:781-799`）：429 / 401 / 403 / 500 / 503 / 529 可轮换；400 且策略为 50ms 快速退避（地区不支持）也轮换；404 不在此列（模型不存在是终态，走模型门禁熔断单模型，不轮换）；
  - `GraceRetry`：原地小等待，不换号（CacheFirst 常态允许；Balance 仅单账号允许；PerformanceFirst 不允许，`rotation.rs:369-383`）；
  - 最大尝试次数：单账号 3 次，多账号 `(pool_size*2).clamp(4,12)`（`rotation.rs:385-391`）；
  - `max_wait_seconds` 内可原地等；超时或硬配额 429（`is_hard_quota_429` 基于结构化 `QuotaFailure`/RetryInfo 信号或关键词）快速切号；
  - 每次失败把账号加入 `attempted_accounts`，`force_rotate=true` 时跳过粘性/锁定重新走 P2C；
  - `RateLimitTracker` 记录账号/模型级冷却时间（解析 `Retry-After`/`retryDelay`/quota reset 延迟），选号时过滤；`QoSGuardian` 对慢速/异常账号分级（Suspicious / Jailed / Probing / HalfOpen / Healthy），小黑屋期间选号跳过，阶梯探测恢复；
  - 缓存优先模式（CacheFirst）对 500/503/529 与可恢复 429 优先同账号等待重试，只有硬配额或超 `max_wait_seconds` 才解绑换号以保 KV 缓存（`plan_http_retry`，`rotation.rs:113-330`）。

#### 4.3.7 三类「切换」对照

| 维度 | 客户端手动/CLI 切号 | 经典款自动热切换 | 代理池请求级轮换 |
|---|---|---|---|
| 改变什么 | 改 Antigravity 客户端登录态（Keyring/SQLite/文件） | 同左（调用手动切号核心） | 不改客户端登录，只改本次代理转发账号 |
| 触发 | 用户在 UI/CLI/API 点切换 | 批量额度刷新后当前 classic 耗尽 | 每个代理请求选号 / 遇错重试 |
| 决策依据 | 用户选择或 CLI 环形轮询 | 配额阈值 + 监控模型 + 档位/LRU 评分 | 优先级、配额、能力、粘性、P2C、限流、QoS |
| 生效范围 | 整个客户端（需热杀语言服务或重启） | 同左 | 单个请求 / 单个会话绑定 |
| 代价/风险 | 改系统凭据库与客户端库，可能杀进程 | 周期性自动改客户端登录态 | 纯内存/账号 JSON 状态，无客户端侵入 |

### 4.4 核心业务规则

1. **额度接口回退顺序**：`loadCodeAssist` 用 Daily → Sandbox → Prod；配额两接口只用 Daily → Sandbox；Prod 的配额数字与 Daily/Sandbox 不一致，不作为配额源。
2. **`loadCodeAssist` 每次必调**：作为档位唯一权威；缓存 project_id 只用于失败兜底，不作为跳过理由（`quota.rs:497-512`）。
3. **模型列表不用于推断档位**：`fetchAvailableModels` 对免费与付费返回同一静态目录；无法识别一律 `FREE`。
4. **proto3 零值语义**：桶与模型 `quotaInfo` 缺省 `remainingFraction` 且带 `resetTime` 时按 0% 处理，不能当作未知或丢弃。
5. **双窗口取严**：模型展示百分比同时受模型级与分组级约束，取更小值；周桶耗尽优先（≤0.1% 直接选周桶）。
6. **封禁判定只信数据面**：控制面配额接口 200 不能解除 `banned`；只有 `generateContent` 探针 2xx 才能解封；403 验证挑战（`VALIDATION_REQUIRED`）与封禁分级处理，验证锁默认 10 分钟（`account.rs:6347+`、`quota.rs:1165-1205`）。
7. **刷新写回保持旧桶**：新快照缺失且旧桶未过期则保留；高置信硬锁与封禁不被配额 200 冲刷（`Account::update_quota`，`models/account.rs:1060-1160`）。
8. **自动热切换防震荡**：120 秒冷却、仅在 classic 运行中、无可用候选即熔断。
9. **代理选号不跨授权池**：以 `fetchAvailableModels` 的 `available_models` 为准，模型-账号绑定与账号访问规则优先于通用池。
10. **请求重试有界**：多账号最多轮换 2 轮（4–12 次）；404 模型不存在为终态不重试；404/403 模型级问题只冻结单模型，不连坐整号。

### 4.5 与 Bruce 现有 P3 设计的对比与参考

Bruce 设计 15 §4.2.12 当前 P3 方案是调用本机 `agy --print /usage --output-format json`，读取 `command.data.groups[].buckets[]`，并把 `remaining_fraction` 换算为 `used% = 1 - remaining`，同时明确「不在 Bruce 内硬编码 OAuth client secret，不写 Keychain」。

与 Antigravity-Manager 对比：

| 维度 | Bruce 设计 15 P3 现方案 | Antigravity-Manager 实际方案 |
|---|---|---|
| 数据通道 | 本机 `agy` CLI 子进程 | 直接 HTTPS 调 `v1internal` 控制面接口 |
| 凭据来源 | 由 `agy` 自己管理登录态，Bruce 不接触凭据 | Manager 自己持有 OAuth access/refresh token，并在 `oauth.rs` 硬编码 client id/secret |
| 档位/project | P3 方案未涉及 | 每次 `loadCodeAssist` 取 project 与 tier |
| 额度结构 | groups/buckets 的 `remaining_fraction` | 相同概念（`bucketId`/`window`/`remainingFraction`/`resetTime`）+ 模型级 `quotaInfo` + 合并规则 |
| 账号切换 | 不涉及（Bruce 是只读监控） | 写 Keychain/SQLite/文件、杀语言服务/重启客户端、代理池选号 |

**可借鉴点（仅协议口径与规则，不涉及凭据写入）**：

1. `remainingFraction` 语义是「剩余比例」，耗尽时 proto3 可能省略字段而只带 `resetTime`，解析时必须按 0 处理；
2. 桶的 `window` 可能是 `5h`、`weekly`/`7d`，以及专属代号桶（如 `gemini-argon-wtu-weekly`、`3p-weekly`）；模型展示需结合分组与模型级取更严格值；
3. 档位（`FREE/PLUS/PRO/ULTRA/ENTERPRISE`）来自 `loadCodeAssist` 的 `paidTier/currentTier/allowedTiers`，不能用模型目录推断；
4. `loadCodeAssist` 的 `project` 是调用 quota 接口的上下文；配额接口有 Daily → Sandbox 回退，Prod 配额数字不可信；
5. 403 要区分地区不支持 / 验证挑战（`VALIDATION_REQUIRED` + `validation_url`）/ TOS 封禁 / 账号不合格，不能一律按「额度不可用」吞掉。

**不照搬的部分**：

- 硬编码 OAuth client secret、自己换取/刷新 Google token 并写 Keychain/SQLite/客户端文件——违反设计 15 P3 的安全与只读约束，需维持「不接触凭据、由官方 CLI 或用户显式输入 token」的边界；
- 客户端切号与代理池请求级轮换属于 Antigravity-Manager 的托管代理产品能力，Bruce 不做；若未来要消费「多账号」，需单独立项评审，不在 P3 范围内。

**待确认问题（留给 P3 设计评审）**：

1. Bruce 是否需要多账号/多桶（5h + weekly）展示，还是先只做单账号总额度；
2. 若 `agy --print /usage` 输出可用，是否仍需补 `loadCodeAssist` 取档位（当前 P3 仅提到 `agy` 输出）；
3. 对 403 验证/封禁/地区限制，Bruce 侧展示是否沿用现有订阅失败段内问题卡（design 02）口径。

### 4.6 验证与实现情况

- **状态**：调研草稿，未批准，未实现任何 Bruce 代码或设计变更。
- **验证方式**：只读静态阅读 Antigravity-Manager 仓库源码（v5.0.6 `d013b91d`），核对模块、调用链、默认配置与单元测试中的示例 JSON；未启动该应用，未联网请求其上游接口，未在本机读写任何 Antigravity 凭据。
- **未覆盖/待实测**：
  - 未验证上游接口当前线上真实响应字段是否与源码结构一致（字段漂移需 P3 实施时实测/对照 `agy` 输出）；
  - 未运行 Antigravity-Manager 测试套件；
  - 未验证其 Windows/Linux Keyring 实机行为。

### 4.7 规则演进

| 编号 | 类型 | 简介 | 规则演进 |
|---|---|---|---|
| 本调研 | Draft | Antigravity-Manager 额度获取与账号切换流程梳理 | 2026-12-16 新建待评审草稿；不改动现有设计基线 |
| 增量复核 | Draft | 补充 `Antigravity-Manager` v5.0.8 (`0d7ccaf6`) 与 `cc-switch` (`edb2bfd3`) 对比：2.40+ 统一会话槽 `gemini:antigravity-unified`、`X-Aicode-Account-Track: consumer` 头、`agy >= 1.5.28` `--no-browser` 探测与零弹窗 `/usr/bin/security -i` 切号范式 | 2026-12-26 正式采纳并定稿写入 `design/02` 规则 22、`design/03` 规则 32 与 `design/15` §3.1/§4.2.12（M32），本调研继续保留为参考草稿 |

### 4.8 决策记录

| 决策 | 约束 | 否决方案 | 重议条件 |
|---|---|---|---|
| 本调研先以 `docs/devel/design/16-*.md` 草稿 落库，不直接改写设计 15 基线 | 设计 15 为已批准现行基线，P3 尚未评审 | 直接回写设计 15 P3 小节 | P3 评审通过并立项时，把确认后的规则合并到设计 15 或新建设计并登记基线 |

### 4.9 参考资料

**原仓库（Antigravity-Manager v5.0.6，commit `d013b91d`，CC BY-NC-SA 4.0）关键源码锚点**：

- `src-tauri/src/modules/oauth.rs`：OAuth 端点/scope（18-22、375-382）、内置客户端（6-16）、token 刷新（642-735）、`ensure_fresh_token`（888-940）。
- `src-tauri/src/models/token.rs`：`TokenData` 字段（7-24）。
- `src-tauri/src/models/quota.rs`：`QuotaBucket`/`QuotaGroup`/`ModelQuota`/`QuotaData`（5-276）、档位归一化与优先级（313-390）。
- `src-tauri/src/modules/quota.rs`：配额端点与回退（34-43）、封禁探针（225-320）、`loadCodeAssist`/`fetch_project_id`（342-469）、`fetch_quota_with_cache`（489-1140）、`fetch_quota_summary`（1214-1325）、403 分类（1165-1205）、分组匹配（2001-2041）、桶解析/模型百分比（2065-2105）。
- `src-tauri/src/modules/account.rs`：数据目录常量（2634-2639）、`switch_account`（3834-3915）、当前账号设置与活跃探测（4436-4680）、`update_account_quota_internal`（5089-5270）、`fetch_quota_with_retry_ext`（6347-6843）、批量刷新（6856-7065）。
- `src-tauri/src/modules/integration.rs`：目标解析（1307-1360）、凭据注入（1362-1606）、桌面切号执行（1608-1883）、Keyring 写入（1925-2199）、agy token 文件（2200-2298）、文件凭据（2300-2470）、ACP 写入/切换（2884-3146）。
- `src-tauri/src/modules/db.rs`：`state.vscdb` 候选路径（8-97）、`inject_token`（99-340）。
- `src-tauri/src/modules/auto_switch.rs`：分类百分比（15-105）、模型百分比（117-198）、耗尽判定（200-268）、候选评分（272-350）、自动热切换主流程（353-491）。
- `src-tauri/src/modules/auto_refresh.rs`：自动刷新调度（40-196）。
- `src-tauri/src/modules/startup_refresh.rs`：启动刷新（24-105）。
- `src-tauri/src/modules/scheduler.rs`：每周预热调度（182-470）。
- `src-tauri/src/modules/cli_handler.rs`：切号参数与轮询候选（430-1630）、本地 API 调用（2024-2085）。
- `src-tauri/src/commands/mod.rs`：切号/手动刷新/批量刷新命令（264-450）。
- `src-tauri/src/proxy/token_manager.rs`：`ProxyToken`（181-225）、加载账号池（1079-1225、1927+）、配额保护（2788-3450）、P2C 选择（3850-4100）、`get_token_internal`（4598-5900）。
- `src-tauri/src/proxy/pipeline/rotation.rs`：重试/轮换裁决（113-330、716-800）、尝试次数与 Grace 策略（369-391）。
- `src-tauri/src/proxy/sticky_config.rs`：调度模式与粘性配置（5-168）。
- `src-tauri/src/models/config.rs`：配额保护（134-171）、经典款自动切换（173-197）、自动刷新默认值（285-312）。
- `src-tauri/src/models/account.rs`：`Account`（743-855）、`AccountIndex`（1172-1201）、`ActiveClientsStatus`（1190-1200）、`update_quota`（1060-1167）。

**Bruce 侧参考**：

- [15-Antigravity接入.md](15-Antigravity接入.md) §4.2.12：P3 额度方案与安全约束。
- [02-订阅额度与凭据安全存储.md](02-订阅额度与凭据安全存储.md)：订阅额度查询与失败问题卡口径。
