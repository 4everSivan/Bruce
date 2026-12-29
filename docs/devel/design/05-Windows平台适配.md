# Windows 平台适配设计方案

<!-- @topic: WindowsCompat -->
> **文档ID**: DESIGN-WINDOWS ｜ **状态**: 现行基线（Windows 端已移除，接口保留）
> **最后更新**: 2026-12-29 ｜ **所属总体**: [00-系统总体设计.md](00-系统总体设计.md) ｜ **对应 Topic**: `WindowsCompat`
> 📌 **变更总账**: 参见 [变更总账 (WindowsCompat)](../change/index.json#WindowsCompat)

---

## 1. 现状

自 v0.21.0 起，Bruce 只提供 macOS 版。仓库不再包含 Windows 应用，CI 不构建、不测试、不发布 Windows 产物。Windows 版以后会整体重建，共享代码里的接口因此保留。

| 项 | 事实 |
|---|---|
| 决定 | 2026-12-28 维护者决定当前版本不适配 Windows，后续全量重构；2026-12-29 要求移除 Windows 端内容、保留代码接口（C324） |
| 最后一个 Windows 发布版 | v0.20.0（`Bruce_0.20.0_x64-setup.exe`，仍可在该版本的 Release 页下载） |
| 最后一个含 Windows 源码的提交 | `46890a6e`。取回源码：`git checkout 46890a6e -- apps/win` |
| 原设计全文 | `git show 46890a6e:docs/devel/design/05-Windows平台适配.md`，含界面与运行时规则、托盘预览卡规格和打包纪律 |
| 已安装的 Windows 旧版 | 可以继续使用，但收不到更新。`latest.json` 不再含 Windows 条目，手动检查更新会提示更新信息无效，自动检查静默失败 |

### 1.1 已移除的内容（C324）

- `apps/win/`：Tauri 2 应用、WebView2 前端、`viewmodel` crate 与交互 demo。
- `scripts/build-win-app.ps1`、`scripts/upload-win-release.ps1`、`scripts/check-win-frontend.mjs`、`scripts/check-cargo-lock-parity.mjs` 及其测试。
- CI 的 `verify-windows` 与 `release-windows` 作业。原来由 `release-windows` 完成的更新包签名、`latest.json` 生成和正式发布，改由 macOS 的 `release` 作业完成，见 [07-软件更新.md](07-软件更新.md) R1.3。
- 只被 Windows 使用的夹具与测试：`tests/fixtures/geometry-parity/`、`agent-usage-valid.preview.json`、`pricing_presentation` 系列。

---

## 2. 保留规则

<!-- @topic: WindowsCompat -->

**R1 接口保留**：§3 列出的接口不得以「仓库内没有调用方」为由删除。确需改动时，同一张卡更新 §3，并保证 macOS 行为不变。

**R2 不新增 Windows 实现**：重建立项之前，新功能只交付 macOS，不再为 Windows 登记逐项对齐的待办。重建时以当时的 macOS 行为为准。

**R3 共享层保持平台中立**：采集、策略、计费与 Bridge 不得依赖 AppKit 等 macOS 框架。平台差异只放在 `cfg` 分支或 `apps/` 下的应用层。

**R4 未编译的分支如实标注**：移除 Windows CI 后，`cfg(windows)` 分支在仓库内不再被编译或测试。最后一次通过 Windows CI 的提交是 `46890a6e`（2026-12-29），之后的改动没有 Windows 验证。重建的第一步是恢复 `windows-latest` 上的 `cargo fmt / test / clippy`。

---

## 3. 保留的接口

| 接口 | 位置 | 用途 |
|---|---|---|
| 会话目录解析 | `collector-application/src/paths.rs` | OpenCode、Kimi Work、Orca 等来源的 `%APPDATA%` / `%LOCALAPPDATA%` 候选路径；其余来源的 `~/.xxx` 布局在 Windows 上解析为 `%USERPROFILE%\.xxx` |
| 自有数据库路径 | `collector-application/src/paths.rs` | 历史用量、请求日志与计费台账落在 `%LOCALAPPDATA%\Bruce\` |
| 缓存根目录 | `collector-domain` 的 `default_cache_root` / `windows_cache_root` | `%LOCALAPPDATA%\Bruce\collector-cache-v1`；环境变量为空白时回退到主目录下的 `AppData\Local` |
| SQLite 文件身份 | `collector-local/src/sqlite_cache.rs` | Windows 上的文件身份取值，用于增量缓存判定 |
| 进程内采集入口 | `collector-bridge` 的 `run_request_panic_safe` | Rust 客户端不经 stdio，直接以类型化请求调用采集 |
| 凭据字段白名单 | `collector-bridge` 的 `ALLOWED_CREDENTIAL_FIELDS` | 客户端可注入的凭据字段集合 |
| 共享策略核心 | `collector-policy`（纯函数）与 `collector-policy-ffi`（C ABI） | 额度门禁、刷新退避、预警判定与计费展示。Rust 客户端直接依赖 crate，其他语言走 C ABI。`annotate_provider`、`merge_round` 目前只有测试调用 |
| 网络出口检测 | `collector-provider` 与 `collector-application/src/egress.rs` | 出口国家两级检测 |
| 模型价格表 | `collector-domain` 的价格表读取与覆盖函数、`config/pricing-catalog.json` | 基准价与远端同步 |
| 套餐与品牌配置 | `config/*.json` | Coding Plan、供应商品牌、模型品牌的声明式数据 |
| 品牌图形数据 | `scripts/gen-provider-glyphs.mjs --dump-json`、`scripts/gen-brand-registry.mjs` | 导出图形与色板，供非 Swift 客户端生成代码 |
| 对拍夹具 | `tests/fixtures/*-parity/`、`tests/fixtures/viewmodel-parity/` | 现作 macOS 回归基线；新客户端须在同样输入下得到同样输出 |
| 更新清单的 Windows 条目 | `scripts/generate-update-manifest.mjs` 的 `--win-setup` / `--win-sig` | 两个参数成对传入时写出 `windows-x86_64` 条目，不传则只含 macOS |

---

## 4. 重建时可直接使用的事实

- **技术路线**：旧版采用 Tauri 2（Rust 后端 + WebView2），以 Rust 库方式在进程内调用采集器，不经 stdio。重建时可以重新选型。
- **目录布局**：2026-10-23 维护者在 Windows 真机核验过 Claude Code、Codex、Grok、Pi、ZCode、CodeBuddy、OpenCode 的会话目录，与 `paths.rs` 的预期一致。之后接入的 Antigravity 没有做过 Windows 真机核验。
- **应用数据**：设置与凭据在 `%APPDATA%\Bruce\`，缓存与数据库在 `%LOCALAPPDATA%\Bruce\`。凭据文件的 ACL 只允许当前用户访问，内容再用 DPAPI 加密（`BRUCE-DPAPI-V1\n` 前缀加密文，C252）；写入用临时文件加重命名，收权失败时拒绝写入。
- **Claude 登录态**：依次只读 `%USERPROFILE%\.claude\.credentials.json` 与 `.claude.json`，读取失败时静默跳过，不回写外部文件。
- **更新签名**：Windows 与 macOS 共用同一对 minisign 密钥（key ID `3C89880C672D7C33`），重建时沿用公钥，不得重新生成。`tauri-plugin-updater` 要求清单里每个平台条目都带 `url` 与 `signature`，缺一个就会让整份清单解析失败。
- **踩过的坑**（细节见原设计全文）：
  - 含网络请求的 Tauri 命令必须异步执行，同步命令会卡住托盘与窗口。
  - 设置窗口须预先声明，运行期在工作线程动态创建会跨线程死锁。
  - 按窗口授权的事件监听漏配时会静默失效。
  - 双击启动必须直接弹出看板，因为新装应用的托盘图标默认收在溢出区。

---

## 5. 重建清单

重建按新能力走[功能设计入口](../task/README.md#grill-me)，先讨论再定稿。下列能力在移除前就没有在 Windows 上实现，原登记为 TD-014 至 TD-023，2026-12-28 决定不再逐项对齐，统一并入重建：

| 能力 | macOS 现行设计 |
|---|---|
| 请求日志：速度异常上限与来源文案、前台自动刷新、旧库迁移验证 | [14](14-Agent请求日志.md) §4.2 |
| 请求日志：供应商 / 模型汇总页签 | [17](17-请求日志供应商与模型汇总.md) |
| 订阅卡并列版式、账号级失败原因、原生 / 石墨 / 松绿主题、DeepSeek 充值 / 赠金双列 | [03](03-菜单栏状态与多风格原生渲染.md) 规则 32、33、37 |
| 订阅卡长按拖拽排序 | [03](03-菜单栏状态与多风格原生渲染.md) 规则 34、[04](04-设置中心与价格校准交互.md) 规则 13 |
| Token 用量卡与用量工作台重设计 | [03](03-菜单栏状态与多风格原生渲染.md) 规则 35、[06](06-Agent用量分析与Token统计工作台.md) §4.4 |
| 月度账单、Coding Plan 与模型单价三页签 | [18](18-模型计费与CodingPlan月度账单.md) |
| Agent 用量卡重设计 | [03](03-菜单栏状态与多风格原生渲染.md) 规则 36 |
| 首次启动向导极简版 | [10](10-首次启动欢迎与引导向导.md) R7 |
| 纵向级联收起态、数值原位更新动效与主题底纹 | [03](03-菜单栏状态与多风格原生渲染.md) 规则 13、26、32–34 |
| Google One AI 额度入口、账号切换与多账号收起态 | [02](02-订阅额度与凭据安全存储.md) 规则 22、[03](03-菜单栏状态与多风格原生渲染.md) 规则 32 |
| Ollama 与 Grok Bot 的设置入口、凭据存储和注入 | [02](02-订阅额度与凭据安全存储.md) |

重建时还要恢复：`windows-latest` 上的 CI 验证、安装包构建与签名、`latest.json` 的 Windows 条目、README 与部署指南的 Windows 章节。

---

## 6. 变更与演进记录

移除之前的变更均在[变更总账](../change/index.json#WindowsCompat)与各版本[归档](../../archive/README.md)中，本表只记录移除及之后的变更。

| 变更编号 | 类型 | 核心要点 |
|---|---|---|
| `C324` | Refactor | 移除 Windows 应用、脚本与 CI 作业，签名与清单迁入 macOS 发布作业；保留 §3 所列接口，原设计正文改写为本页 |
