<div align="center">
  <img src="docs/assets/app-icon-rounded.png" width="120" height="120" alt="Bruce" />
  <h1>Bruce</h1>
  <p><strong>macOS 菜单栏里的 AI Agent 用量与订阅额度看板</strong></p>
  <p>一条帮你看住每个 token 的本地小狗 🐶</p>
  <p>
    <a href="https://github.com/4everSivan/Bruce/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/4everSivan/Bruce/ci.yml?branch=main&amp;style=flat-square&amp;label=CI%2FCD" alt="CI/CD" /></a>
    <a href="https://github.com/4everSivan/Bruce/releases"><img src="https://img.shields.io/badge/version-v0.21.0-0A7EA4?style=flat-square" alt="Version v0.21.0" /></a>
    <a href="#环境要求"><img src="https://img.shields.io/badge/macOS-14%2B-000000?style=flat-square&amp;logo=apple&amp;logoColor=white" alt="macOS 14+" /></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-4CBB17?style=flat-square" alt="MIT License" /></a>
    <a href="apps/macos/Package.swift"><img src="https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&amp;logo=swift&amp;logoColor=white" alt="Swift 6.2" /></a>
    <a href="core/collector/Cargo.toml"><img src="https://img.shields.io/badge/Rust-2021-000000?style=flat-square&amp;logo=rust&amp;logoColor=white" alt="Rust 2021" /></a>
    <a href="https://linux.do/"><img src="https://img.shields.io/badge/LINUX-DO-FFB003?style=flat-square" alt="LINUX DO" /></a>
  </p>
</div>

Bruce 把本机 AI Agent 的 token 用量、成本估算和订阅额度集中到一个原生 macOS 菜单栏应用里。原生层负责依赖扫描、授权门控、凭证管理、定时刷新与故障恢复，Rust Collector 负责采集，弹出面板以原生 SwiftUI 渲染。**全程本地优先，没有自有服务端。**

> **当前版本 v0.21.0**。最低支持 macOS 14。发布 Universal 2 通用二进制，Apple Silicon 与 Intel Mac 均原生运行。安装包在 [Releases](https://github.com/4everSivan/Bruce/releases) 下载，已安装的应用可在设置中心直接升级。发布包未经 Developer ID 签名与公证，首次打开需在「系统设置 → 隐私与安全性」中点「仍要打开」。

## 核心特性

- **菜单栏看板**：常驻菜单栏，原生状态项加 SwiftUI 弹出面板，宽 380pt，高度随内容自适应。Token、订阅、Agent 三张卡片可收起、可长按拖动排序，也可改为页签显示。
- **Token 用量卡**：今日总量与估算费用，输入 / 输出 / 缓存读取 / 缓存命中率四格细分，近六个月合计，26 周热力图与模型排行。
- **Agent 用量卡**：各 Agent 的用量、费用、缓存命中率与占比，24 小时与 14 天分布，可切入单个 Agent 查看模型与项目明细。
- **订阅用量卡**：每个服务的额度窗口、已用比例与重置时间，支持 Codex 等多账号；DeepSeek 这类按余额计费的服务显示充值与赠金余额。服务可长按拖动排序。
- **额度告警**：自动刷新发现额度跨过阈值时，在菜单栏下方弹出气泡，不使用系统通知。
- **菜单栏指示器**：额度环加最多三项指标，也可只显示图标；指标可拖动排序，设置中心提供实时预览。
- **模型用量**：设置中心内的分析页，提供今日 / 近 7 天 / 近 30 天 / 本月 / 全部历史五档跨度、时序趋势、模型排行与 Agent 表现，可导出 CSV 与 JSON。同一模型在不同渠道的名称会归并统计。
- **模型计费**：内置主流模型价格表与 16 家 Coding Plan 套餐目录，每天联网同步一次。月度账单把 API 折算费用与订阅支出放在一起，按月对比。
- **请求日志**：保留近 30 天的逐条请求，含模型、Token、费用、耗时与速度，可按供应商和模型汇总。
- **出口国家校验**：为订阅服务指定允许的出口国家，不符时不发出查询。
- **凭证存储**：订阅凭证保存在本机 `credentials.json`（权限 `0600`，父目录 `0700`，原子写入并重读校验），读取外部 CLI 登录态时不弹授权框。只有手动切换 Google One AI 账号时，才会改写 Antigravity 自己的登录信息。
- **软件更新**：启动后与每 24 小时检查一次，下载后校验签名、SHA256 与包内版本再替换，失败自动回滚。
- **主题**：Nothing（默认）、原生、石墨、松绿四套，各有浅色与深色。原生主题在 macOS 26 及以上使用系统玻璃材质。
- **刷新与容错**：默认每 30 分钟刷新，可设为 1 至 1440 分钟，支持手动刷新与唤醒补采。始终显示最后一次成功的结果，单个来源失败不影响其他来源。
- **授权与隐私**：首次启动引导说明要读取的内容，确认前不启动采集。诊断包只含白名单字段。支持键盘导航、VoiceOver 与「减少动态效果」。

## 支持的数据源

| 类别 | 覆盖 |
|---|---|
| 本机会话（11 种） | Claude Code、Codex（含 Orca 内置会话）、Kimi Work / Kimi Code、Grok、OpenCode、Pi、ZCode、CodeBuddy、Antigravity、DeepSeek Harness (dsh) |
| 订阅额度（14 家） | Claude、ChatGPT（Codex 多账号）、Kimi、DeepSeek、火山引擎、Z.ai（智谱 GLM）、Grok、Grok Bot、OpenCode、阶跃星辰 StepFun、Cline / ClinePass、Ollama、Google One AI、CodeBuddy |

> Cline 的 5 小时 / 7 天 / 30 天三窗口直读服务端权威端点，不在本地为窗口建模。`apps/widget/` 下的单文件 Widget 仅服务 Daimon / Kimi Work Blueprint 场景，不属于 App 组成部分。

## 界面预览

以下画面由应用界面直接渲染，数据为示例。更多主题与页面见 [官网](https://4eversivan.github.io/Bruce/)。

| Token 用量 | 订阅用量 | Agent 用量 |
|---|---|---|
| <img src="website/assets/panel/token-nothing-light-24.webp" width="260" alt="Token 用量卡，Nothing 浅色主题" /> | <img src="website/assets/panel/plan-nothing-light-00.webp" width="260" alt="订阅用量卡，Nothing 浅色主题" /> | <img src="website/assets/panel/agent-nothing-light-24.webp" width="260" alt="Agent 用量卡，Nothing 浅色主题" /> |

<img src="website/assets/windows/usage.webp" width="820" alt="设置中心的模型用量页" />

## 快速开始

### 环境要求

- macOS 14 或更高。
- Swift 6.2 工具链（`swift-tools-version: 6.2`）；仅装 Command Line Tools 即可完成 SwiftPM 构建。
- Rust 工具链（rustc / cargo）；构建通用二进制另需 `rustup target add x86_64-apple-darwin`。
- 运行完整验证另需 Node.js 与 ripgrep。
- Agent 用量模块需要至少一个受支持的本机会话数据源。
- Developer ID 签名与公证需要完整 Xcode 与证书。

### 构建并运行

```bash
zsh scripts/build-policy-ffi.sh   # 共享策略 Rust 静态库，首次构建及改动 core/collector 策略后运行
swift build --package-path apps/macos
swift run   --package-path apps/macos BruceApp
```

首次启动会打开欢迎向导，依次扫描本机 Agent、连接订阅服务、选择外观。订阅这一步可以跳过，此时只统计本机用量。之后可在设置中心随时增减服务或撤销授权。

真实账号访问与外部请求只应在个人 Mac 上、经用户明确授权后执行。

### 构建与发布

```bash
zsh scripts/build-test-app.sh --install              # 本机部署测试：仅本机架构（不打 x86_64）并安装到 /Applications/Bruce.app
zsh scripts/build-test-app.sh                        # 仅产出本机架构 local/dist/Bruce.app 与 local/dist/Bruce.zip
zsh scripts/build-test-app.sh --universal --dmg      # Universal 2 双架构与 DMG，与 CI 发布包相同
zsh scripts/release-notes.sh                         # 从 CHANGELOG 提取当前版本的发布说明
zsh scripts/build-release-app.sh v0.21.0             # 手工正式版：Developer ID 签名、Hardened Runtime 与公证
```

在 macOS 27 配合菜单栏管理器使用时，请从 `/Applications/Bruce.app` 启动。直接运行 `local/dist/Bruce.app` 可能没有稳定的 LaunchServices 注册，菜单栏重排后会被系统隐藏。

推送 `v*` tag 后，CI 会构建、签名更新包、生成更新清单并直接公开 Release，没有草稿环节。`build-release-app.sh` 未接入 CI，缺少证书、公证密钥或匹配的 tag 时会在对应阶段失败，不产出半成品。

## 应用架构

```text
macOS 菜单栏应用 (LSUIElement, 最低 macOS 14)
  ├─ 欢迎向导 + 设置中心
  │    ├─ 本机只读依赖扫描
  │    └─ 订阅凭证 (credentials.json, POSIX 0600)
  ├─ RefreshScheduler (默认 30 分钟 / 手动 / 唤醒补采)
  │    └─ CollectorRunner
  │         └─ Rust Collector (stdin/stdout JSON)
  │              └─ 本机会话扫描 + 订阅额度出站查询
  └─ ArtifactStore (最后成功快照 + previous)
       └─ AppModel + PanelViewModelMapper
            └─ 原生状态项 + AppKit/SwiftUI 看板 (Nothing / 原生 / 石墨 / 松绿)
```

原生层按 Onboarding 结果与用户授权决定允许启动的模块，由 Scheduler 为每个模块创建受控任务，经 Bridge 的 stdin 传入最小 context 与凭证；Collector 返回 `{"artifact": ...}`，Bridge 校验 schema、错误语义与凭证更新后由 ArtifactStore 原子保存最后成功快照，同一份 Artifact 分别映射为面板 view model（SwiftUI 卡片）与 `DaimonWidget.data.main`（Widget 场景）。可测试业务逻辑位于 `BruceAppCore` library target，`BruceApp` executable 只保留入口、界面装配与 `Views/` 卡片组件；Collector 另保留独立 CLI 入口，用于开发与故障排查。

```text
Bruce/
├── apps/
│   ├── macos/                   # SwiftPM 原生菜单栏应用
│   │   ├── Sources/BruceApp/             # 入口、状态项、设置中心、Views/ 卡片
│   │   ├── Sources/BruceAppCore/         # AppModel、调度、PanelViewModel 映射
│   │   ├── Sources/BruceOnboardingCore/  # 扫描、授权、Gate、凭证、主题解析
│   │   ├── Sources/BruceGlassSurfaceCore/# 主题色板与系统玻璃材质
│   │   ├── Sources/BrucePolicyFFI/       # 共享策略 Rust 静态库的 C 接口
│   │   ├── Assets/                       # 应用图标、字体与 Agent 图标
│   │   └── Tests/                        # 22 个 XCTest 测试目标
│   └── widget/                  # Daimon / Kimi Blueprint 单文件 Widget
├── core/collector/              # Rust Collector workspace (15 个 crate + Bruce-collector 二进制 + schemas)
├── config/                      # 模型价格表、Coding Plan 目录与品牌注册表
├── website/                     # 官网源码
├── docs/                        # ad-flow 文档中心 (guide / devel / assets / archive)
├── scripts/                     # 验证、打包、发布与代码生成脚本
├── tests/                       # JSON fixture、契约测试、渲染基线与基准
└── local/                       # 构建产物、打包输出与运行数据（不入库）
```

关键入口：应用 `apps/macos/Sources/BruceApp/BruceApp.swift`；卡片组件 `apps/macos/Sources/BruceApp/Views/`；Collector `core/collector/bin/Bruce-collector/src/main.rs`；协议字段参考 `core/collector/schemas/`（运行时强制力在 collector-bridge 的白名单与 `BRIDGE_SCHEMA_VERSION` 比对）；Widget 源文件 `apps/widget/index.html`。

## 数据与隐私

应用自有数据都在 `~/Library/Application Support/Bruce/` 下：

| 路径 | 内容 |
|---|---|
| `config/onboarding-v1.json` | 非敏感配置与授权版本 |
| `credentials.json` | 订阅凭证（权限 `0600`，父目录 `0700`） |
| `snapshots/` | 当前与上一次的采集结果 |
| `metadata/` | 各模块最近成功与尝试时间、错误分类、额度告警状态 |
| `usage-history-v1.sqlite` | 每日用量历史 |
| `request-log-v1.sqlite` | 近 30 天请求日志 |
| `billing-ledger-v1.sqlite` | 余额变动与历月账单 |
| `collector-cache-v1/` | 采集缓存，可再生 |
| `updates/` | 更新下载包与替换时的旧版本备份 |

- 本地优先，无项目自有服务端，不默认同步活动数据。
- 凭证经 Bridge stdin 的单次请求传递，不进入命令行参数、Artifact 或日志。
- 凭证文件损坏时读路径保留现场副本并显式报错，不会静默清空；写入走临时文件 + 原子替换 + 重读校验。
- Collector 不写 Keychain、不写第三方认证文件，令牌轮换仅经 `credentialUpdates` 写回应用自有存储。
- 读取外部应用 SQLite 强制 `mode=ro` 只读连接，扫描目录零写入。
- 诊断包采用白名单字段，生成后解压复核文件清单并再次扫描敏感形态；菜单栏指标仅显示聚合数字，不含账号或 token 明细。

**清理**：先在设置中心撤销授权以停止采集；需要完全重置时，再通过 Finder 删除 `~/Library/Application Support/Bruce/`。删除后凭证、用量历史、请求日志与账单都无法恢复；其中原始会话已被清理的历史用量也不能重新统计。出现回归时可先撤销受影响模块并继续使用其他模块；回退到兼容 Bridge v1 / Artifact v1 的旧构建不会改写第三方数据库。**不要通过修改 CC Switch 数据库来修复 Bruce。**

## 开发与验证

```bash
zsh scripts/verify-local.sh   # 标准全量验证（推荐入口）
zsh scripts/verify-rust.sh    # 仅 Rust：fixture 扫描 + fmt + test + clippy
```

`verify-local.sh` 覆盖 Rust 的 fmt / test / clippy、fixture 语法与敏感信息扫描、发布流水线契约、Swift 构建与全部 XCTest（含看板与设置页的渲染基线）、Widget 动画性能、官网与仓库事实源同步、顶层 Node 契约测试，以及价格表、套餐目录与品牌图形等生成产物的一致性校验。集成测试只在临时 HOME 中运行 Collector，不访问真实账号、凭证或第三方数据库。

按需运行子集：

```bash
cargo test --manifest-path core/collector/Cargo.toml --workspace
zsh scripts/check-collector-fixtures.sh
zsh scripts/build-policy-ffi.sh   # 运行 Swift 测试前需要共享策略静态库
swift test --package-path apps/macos
swift test --package-path apps/macos --filter BruceOnboardingCoreHarnessTests
node --test tests/unit/*.test.mjs
```

CI（`.github/workflows/ci.yml`）在推送 main 与 PR 时于 macOS 上运行 `verify-local.sh` 并构建通用二进制 App 与 DMG。推送 `v*` tag 时另外生成校验和与发布说明、签名更新包、生成 `latest.json` 并公开 Release。`site.yml` 负责官网部署。真实账号查询与 Gatekeeper 校验不在自动测试范围内。

## 当前限制

- 只提供 macOS 版。Windows 版在 v0.20.0 之后停止更新，计划重新开发。
- 发布包未经 Developer ID 签名与公证。
- 各订阅服务的真实登录与查询依赖服务商接口，接口变动时对应服务会显示失败，其他服务不受影响。
- 长时间运行、睡眠唤醒、VoiceOver、增加对比度与全键盘操作仍以人工验收为准。

## 更多文档

- [文档中心](docs/README.md) — 全库结构、编写契约与机器索引
- [系统总体设计](docs/devel/design/00-系统总体设计.md) — 现行设计基线 00~18
- [变更总账](docs/devel/change/index.json) — 全量变更卡与 Topic 映射
- [本地部署指南](docs/guide/01-本地部署指南.md) — 环境准备、构建与联调
- [设计资源库](docs/assets/README.md) — 架构图、截图与视觉素材
- [正式文档](docs/official/README.md) — 按主题整理的实现说明

## 社区与致谢

感谢 [LINUX DO](https://linux.do/) 社区为开发者交流和开源分享提供平台。

## License

[MIT](LICENSE)
