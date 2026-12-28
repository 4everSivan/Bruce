# 远期特性与技术债池 (future.md)

> **性质**: 跨版本远期池 ｜ **发版约定**: 每次版本发版前必须联合评审本表事项（立项/推迟/废弃）

---

## 1. 远期特性规划 (Future Features)

| 规划编号 | 业务领域 | 方向概述 | 期望版本 | 状态 |
|---|---|---|---|---|

---

## 2. 技术债务排查 (Technical Debts)

| 债务编号 | 模块 | 债务风险说明 | 发现日期 | 建议处置方案 |
|---|---|---|---|---|
| TD-013 | docs/official、docs/assets/km | 文档生成工具的产物入库：`docs/official/.staging/`、`docs/official/.cards/` 与 `docs/assets/km/.staging/` 被 Git 跟踪；其中 `.cards/` 是 `km` 知识库的确认清单、卡片与图定义（状态库），`.staging/` 是候选稿；未发布候选（网络出口校验、价格表远端同步）只存在于暂存目录 | 2026-10-31 | **已决 (2026-11-24)**：维护者确认 km 生成物需同步进仓库，**不移出索引、不 ignore**；由维护者后续重新生成并更新内容。不再按“212 个中间产物”口径清理。 |
| TD-014 | apps/win、core/collector、docs/devel/design/14-Agent请求日志.md | Windows 端请求日志设计未对齐 2026-12-22 修订版（design/14 §4.2.11）：① 共享 collector 新增 Claude/Codex/ZCode 计时与 `timing_source` 后，Windows 现有 `speedText` 会直接显示这些来源的速度但缺少 10,000 tok/s 异常上限且无 `timingSource` 来源文案，可能裸露荒诞数值；② 页面刷新仍为手动/初始化查询，无前台本机观测节奏；③ 旧库兼容与 v1/v2 schema 迁移需在 Windows 统一验证 | 2026-12-22 | **已决 (2026-12-28)**：当前版本不适配 Windows，关闭现有 Windows 相关任务；后续将全量重构 Windows 版本，届时统一覆盖，不再逐项对齐。 |
| TD-015 | apps/win、core/collector、docs/devel/design/17-请求日志供应商与模型汇总.md | Windows 端请求日志未对齐 2026-12-22 供应商/模型汇总基线（design/17）：共享 collector/Bridge 已落地 `provider_id` 采集、请求库 schema v3、`stats` 聚合响应与聚合/速度契约夹具，且 Claude/Codex/ZCode 缓存与重放版本已升级；Windows 现有请求日志页面仍只有明细列表，无供应商/模型页签、排序与首字来源/未计价展示，schema v3 迁移与旧库兼容需在 Windows 统一验证 | 2026-12-22 | **已决 (2026-12-28)**：当前版本不适配 Windows，关闭现有 Windows 相关任务；后续将全量重构 Windows 版本，届时统一覆盖，不再逐项对齐。 |
| TD-016 | apps/win、docs/devel/design/03-菜单栏状态与多风格原生渲染.md | Windows 看板未对齐 2026-12-23 修订：① 订阅用量卡仍为单列窗口行与独立问题卡，没有并列版式、账号级失败原因与多服务网络异常合并（design/03 规则 32）；② 没有原生 / 石墨 / 松绿主题（规则 33） | 2026-12-23 | **已决 (2026-12-28)**：当前版本不适配 Windows，关闭现有 Windows 相关任务；后续将全量重构 Windows 版本，届时统一覆盖，不再逐项对齐。 |
| TD-017 | apps/win、docs/devel/design/03-菜单栏状态与多风格原生渲染.md、docs/devel/design/04-设置中心与价格校准交互.md | Windows 端未对齐 2026-12-24 订阅卡片排序迁移（design/03 规则 34、design/04 规则 13）：① Windows 仪表盘订阅卡尚不支持长按浮出拖拽排序、中展跟移插入线与两侧 `10px × 0.7ⁿ` / `24ms × n` 阶梯避让及多主题动效色板；② 因看板侧尚未提供排序入口，Windows 设置页（`apps/win/src/settings-subscription.js`）暂保留既有 `.drag-handle` 与 `reorderProviders`，与 macOS 侧形成平台差异 | 2026-12-24 | **已决 (2026-12-28)**：当前版本不适配 Windows，关闭现有 Windows 相关任务；后续将全量重构 Windows 版本，届时统一覆盖，不再逐项对齐。 |
| TD-018 | apps/win、docs/devel/design/03-菜单栏状态与多风格原生渲染.md、docs/devel/design/06-Agent用量分析与Token统计工作台.md | Windows 端未对齐 2026-12-25 Token 用量卡与设置工作台重设计（design/03 规则 35、design/06 §4.4）：① Windows 看板仍只有 Nothing 主题且 Token 卡保留卡内模型排行、可点击月卡与全静态热力图，无 Space Grotesk/H1/T1 升温色板与热力图悬停详情/波浪动效；② Windows 设置页「模型用量」仍为单列排布与 12 行纵向探针列表，未切换 L1 双栏融合与 S3 折叠摘要条 | 2026-12-25 | **已决 (2026-12-28)**：当前版本不适配 Windows，关闭现有 Windows 相关任务；后续将全量重构 Windows 版本，届时统一覆盖，不再逐项对齐。 |
| TD-019 | apps/win、core/collector、docs/devel/design/18-模型计费与CodingPlan月度账单.md | Windows 端未对齐 2026-12-25 模型计费与 Coding Plan 月度账单架构基线（design/18）：① 共享 `config/coding-plans.json`、`collector-billing`（`billing-ledger-v1.sqlite`）与 Bridge `module="billing"` 已按双端共享口径规划并保持 `pricing-catalog.json` v1 / `pricingOverrides` 向后兼容；② Windows 设置页（`apps/win/src/settings-pricing.js`）仍为旧版单模型手动校准表 + 覆盖弹窗，未迁移至三页签（月度账单 / Coding Plan / 模型单价）、双表热同步、余额台账流水与移除手动改价 | 2026-12-25 | **已决 (2026-12-28)**：当前版本不适配 Windows，关闭现有 Windows 相关任务；后续将全量重构 Windows 版本，届时统一覆盖，不再逐项对齐。 |
| TD-020 | apps/win、docs/devel/design/03-菜单栏状态与多风格原生渲染.md | Windows 看板未对齐 2026-12-26 Agent 用量卡重设计（design/03 规则 36）：Windows 端 Agent 用量卡仍沿用 14 日堆叠柱 + 逐行独立 Y 轴 24 点折线 + 窄列展开占比条，未升级至纯图标相连文件夹页签（C）+ 单 Agent C3 三区平铺 + 全部总览 A1 + 统一四级字阶与 Top-3 芯片收起态 | 2026-12-26 | **已决 (2026-12-28)**：当前版本不适配 Windows，关闭现有 Windows 相关任务；后续将全量重构 Windows 版本，届时统一覆盖，不再逐项对齐。 |
| TD-021 | apps/win、docs/devel/design/10-首次启动欢迎与引导向导.md | Windows 端首次启动欢迎向导未对齐 2026-12-26 方案 B 极简去噪重构（design/10 R7）：Windows `settings-welcome.js` 仍沿用 `780 × 540` 旧版左窄导航 + 右表单布局，未升级至左控右活体实景看板、Step 2 原地配置 12 家不断流、四主题可视化选卡与浅/深色切换 | 2026-12-26 | **已决 (2026-12-28)**：当前版本不适配 Windows，关闭现有 Windows 相关任务；后续将全量重构 Windows 版本，届时统一覆盖，不再逐项对齐。 |
| TD-022 | apps/win、docs/devel/design/03-菜单栏状态与多风格原生渲染.md | Windows 看板纵向级联未对齐 2026-12-26 方案 A 收起态、同款长按浮出排序、Token 全字段原位数据更新动效、四主题精细材质底纹与顶栏去噪（design/03 规则 13 / 26 / 32 / 33 / 34）：Windows 仍使用旧版 Token A4 单行收起摘要、订阅单行迷你条、旧版拖拽柄排序、顶栏运行中 Agent 描述及单一 Nothing 点阵底纹，未升级至 Token Hero+4格收起与全字段原位更新动效、订阅今日三信号活跃 Top-2 收起态与右对齐最多 3 个堆叠微缩图标（保持 20/13/42 分段量条与同行重置时间、展开恢复用户排序）、整卡无闪烁点击展开/收缩与收起态常显箭头、双层防冲突 120Hz 长按浮出/FLIP 排序与四主题专属精细材质底纹 | 2026-12-26 | **已决 (2026-12-28)**：当前版本不适配 Windows，关闭现有 Windows 相关任务；后续将全量重构 Windows 版本，届时统一覆盖，不再逐项对齐。 |
| TD-023 | apps/win、docs/devel/design/02-订阅额度与凭据安全存储.md、docs/devel/design/03-菜单栏状态与多风格原生渲染.md | Windows 端未对齐 2026-12-26 Google One AI 订阅额度交互与多账号收起态新规（design/02 规则 22、design/03 规则 32）：① 共享 Rust Hybrid 采集层（`GoogleOneProvider` / `googleOneQuotaAccounts`）、四色 SVG 品牌数据导出（`provider-brand.js`）、`config/coding-plans.json` 关联及 Claude `A\` 与 `claude-code` 菊花纹图标拆分已在共享层与 Windows 同步；② Windows 端尚缺 Google One AI 设置入口、基于 `CredWriteW`（超 2560B 裁剪 `id_token` 为 `id_token_email`）的 2.40+ 统一凭据管理槽安全切号、本机未收录账号虚线卡、看板 `D2-B` 同行 `[✦ \| A\]` 切池与 `SW-A` 展开态行尾 `⇄` 切号，以及全局多账号收起态「5h 优先 + 最多单行 3 账号 + 首项活跃」升级 | 2026-12-26 | **已决 (2026-12-28)**：当前版本不适配 Windows，关闭现有 Windows 相关任务；后续将全量重构 Windows 版本，届时统一覆盖，不再逐项对齐。 |
