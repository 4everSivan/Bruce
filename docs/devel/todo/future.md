# 远期特性与技术债池 (future.md)

> **性质**: 跨版本远期池 ｜ **发版约定**: 每次版本发版前必须联合评审本表事项（立项/推迟/废弃）

---

## 1. 远期特性规划 (Future Features)

| 规划编号 | 业务领域 | 方向概述 | 期望版本 | 状态 |
|---|---|---|---|---|
| F-001 | Windows 版 | 整体重建 Windows 版。2026-12-28 决定当前版本不适配 Windows，旧实现已于 2026-12-29 移除；共享接口与重建清单见 [design/05](../design/05-Windows平台适配.md) §3、§5。原 TD-014 至 TD-023 的逐项差距已并入该清单 | 待定 | 待立项 |
| F-002 | Google One AI 订阅额度 | 支持不切号手动刷新非活跃账号额度及探索非 CLI 查额替代方案。现状受限于官方 `agy` CLI 单活跃账号模型与 [design/02](../design/02-订阅额度与凭据安全存储.md) 规则 22 红线（不直连私有 `v1internal` 控制面、不硬编码 Google OAuth `client_secret`），非活跃账号仅展示旧快照。远期评估三条路径：(1) 参照 [Antigravity-Manager 调研](../design/16-Antigravity-Manager调研.md)，仅限人工手动触发直连 `loadCodeAssist` + `retrieveUserQuotaSummary`（需评估 OAuth 续期与 Google `403 TOS_VIOLATION` 风控敞口）；(2) 探测本机运行中 Antigravity `language_server` 的 loopback `GetUserStatus`（需提取 `--csrf_token`，低延迟但依赖客户端运行且仅覆盖当前活跃号）；(3) 验证官方 `agy` 是否支持隔离目录/凭据文件而不命中主 Keychain | 待定 | 待立项 |

---

## 2. 技术债务排查 (Technical Debts)

| 债务编号 | 模块 | 债务风险说明 | 发现日期 | 建议处置方案 |
|---|---|---|---|---|
| TD-013 | docs/official、docs/assets/km | 文档生成工具的产物入库：`docs/official/.staging/`、`docs/official/.cards/` 与 `docs/assets/km/.staging/` 被 Git 跟踪；其中 `.cards/` 是 `km` 知识库的确认清单、卡片与图定义（状态库），`.staging/` 是候选稿；未发布候选（网络出口校验、价格表远端同步）只存在于暂存目录 | 2026-10-31 | **已决 (2026-11-24)**：维护者确认 km 生成物需同步进仓库，**不移出索引、不 ignore**；由维护者后续重新生成并更新内容。不再按“212 个中间产物”口径清理。 |
