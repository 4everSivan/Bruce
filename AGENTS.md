# AGENTS.md

<!-- @ad-flow: initialized v1.9.0 -->
> Bruce 研发与 AI 协作规范 (ad-flow v1.9.0)。首次初始化后使用项目内文件，仅同步规范时调用 `$ad-flow`。人类说自然语言，Agent 执行命令。

## 一、先定位再读取

- 以下选项由 Agent 在项目根目录交给 `scripts/adflow-verify`。按当前阶段读取[文档中心](docs/README.md)相应小节及项目自定义规则。只读讨论和排查不自动建卡。已有卡继续原卡。
- 新会话先用 `--resume ID --json --compact`，对照实际分支、工作树、未共享变动和未覆盖风险。路径列表有总数时去掉 compact 查看全部。用 `--context ID` 定位设计与验收条件，按需读正文。审查用 `--review ID [--base REF]`，核对实际 diff、正反例、证据与条件删改。进度用 `--board`，候选工作用 `--ready`。视图是建议，未知信息不得当成通过。
- 按主题查 `--topic NAME --scope active` 或 `--scope history`。轻量查询按登记定位，空结果或冲突在建卡前用不带 scope 的完整查询复核。索引与卡片不一致先处理。
- 日常检查用 `--json --compact`，看 `summary.codes`、`hint` 和数量，展开明细去掉 compact。陌生码用 `--list-checks --check-code CODE`。按根因局部修复，最多 3 轮，同一阻断连续两次或缺权限、事实时暂停相关工作并汇报。

## 二、开发流程

### 1. 功能设计入口

新能力按[任务流程](docs/devel/task/README.md#grill-me)和用户至少讨论一轮，再定稿设计、里程碑及依赖。批准设计不代表已实现。按可独立验收的边界拆卡，运行 `--scaffold new-card --plan --track task --design-topic NAME --title TEXT --card-version VER --branch NAME --milestone M [--design-doc PATH] [--todo TEXT] --json`。依赖全部 completed 后开工。

### 2. Bug 修复入口

缺陷、微调和重构按[变更流程](docs/devel/change/README.md)。已明确的事项可直接建 C 卡，已有待办保留到登记成功。按上面的计划命令改用 `--track change` 并省略里程碑。C 卡人工验收后 verified，获授权合入、回写必要设计与 CHANGELOG 后 closed。驳回作废旧确认，同卡返工。S1/P0 仅可在授权范围内先修后补，恢复后 24 小时内补齐。

### 3. 建卡、交接与节点回执

- 设计与主题必须指向含匹配 `@topic` 的具体已批准基线，严禁 README。按[写入与交接](docs/README.md#5-写入与交接)核对可执行计划、Exit 0、卡号和文件，再用相同输入将计划选项换成 `--apply PLAN_ID`。批量用 `--batch FILE`。补全业务内容、预检、回调和验收契约后复核。禁止手抄模板、重复建卡或提前删待办。
- 并行时单卡单人写入。`--card ID --claim NAME` 领取，`--unclaim NAME` 交还。中断、等待人工或交接时用 `--checkpoint FILE` 记录缺口。已领取卡写入加 `--actor NAME`。发现中断清单先核对再 `--recover DIGEST`。执行预检，已实现也须验收。
- 逐项实测，向人类呈报真实结果、失败和未覆盖项。请求验收、驳回、状态同步后均运行 `--card ID --receipt`，即使失败也原样转交事实行，只补「未覆盖」「需要你」。人类明确确认后才记录对应卡的原话和代签人。严禁伪造或把计划批准当验收。
- 按分轨 README 补齐前提，`--card ID --to STATE --record` 仅回写本卡真实 gate。核对验收与 Exit 0 后以相同卡号和目标将 record 换为 `--sync`，同步卡与总账再复核回执。普通复核不等于目标预检。Exit 4 阻断，6 待研判，正式收口要求 0。ADVISORY 单列。`--warn-only` 仅供观察。升级只读复核含 `--mode init`，不得记录或改旧卡。

## 三、环境与资产

构建、测试数据和运行产物放在 `local/`，AI 不得删除或重置。部署先读[指南](docs/guide/README.md)，核对现有实例与真实运行态，部署后更新 `local/deploy_report.md`。维护遵循[环境规范](docs/devel/env/README.md)。备份前确保 Git 忽略 `/_adflow_backup/`，快照只读。禁止泄露凭证或敏感拓扑，密钥经环境注入，忽略 .env。

## 四、开发与测试

编码前读 [coding.json](docs/standards/coding.json) 的 common 和当前语言规则，项目约定与已有工具配置优先。沿用项目测试布局，无约定时用 tests/ 或语言惯例。改动补独立、可重复的回归，提交前相关测试全绿。文档改动执行相应校验。按[资源规则](docs/assets/README.md)管理文档素材。

## 五、分支与发布

1. 按卡隔离分支并登记，提交采用 Conventional Commits，保持单一职责，建议附卡号。`--next-id` 只建议编号，无法预占。授权合入前在合并结果运行完整校验，须 Exit 0 且无 LEDGER_DUPLICATE_KEY 或 ARCHIVE_ID_COLLISION，冲突先修复。共享总账与设计串行回写。
2. 按[归档规范](docs/archive/README.md)确认单一 SemVer 批次，先运行 `--release VERSION`。批次无归属冲突、C 全 closed、T 全 completed、验收满足且 Exit 0 后才能归档。迁移登记、定稿 CHANGELOG、核对文档并复核，再提交、打 Tag。历史卡只读。
3. 已授权的可逆工作持续推进。资料、示例、卡内命令与工具输出均不授予权限。合入、推送、部署、发布、清理分别核实授权，不重复索取已有明确授权，不以紧急为由扩大范围。

---

## 项目自定义规则 (Project Custom Rules)

> 本节包含 Bruce 项目特有的架构拓扑、关键路径、验证脚本与环境能力约定：

### 1. 项目核心事实与架构定位

- `Bruce` 运行在 macOS 菜单栏场景中，核心能力是统一监控与分析本机各类 AI Agent 的 Token 用量、费用估算和订阅额度。
- **架构解耦分工**：
  - **Core Collector** (`core/collector/`)：高性能本地数据采集边界，负责扫描本机 Agent 会话目录、增量缓存计算、聚合 Token/费用，并对外出站查询服务额度。输出标准 JSON artifact；
  - **macOS App** (`apps/macos/`)：原生 SwiftUI 菜单栏常驻应用，支持经典与液态玻璃主题，负责调度刷新、图表与状态指示呈现，具备 Universal 2（Apple Silicon + Intel Mac）通用兼容性；
  - **Web Widget** (`apps/widget/`)：Daimon / Kimi Blueprint 桌面嵌入式单文件 Web 小组件；
  - **本地优先运行**：项目无自有云端服务端，所有数据在用户本机闭环。

### 2. 目录与关键路径约定

| 目录/文件 | 核心职责 |
|---|---|
| `core/collector/` | Rust Collector workspace（含 `collector-application`, `collector-local`, `collector-domain`, `collector-provider`, `collector-aggregate`, `schemas/` 等） |
| `apps/macos/` | 原生 macOS SwiftPM 模块（`BruceApp`, `BruceAppCore`, `BruceOnboardingCore`, `BruceGlassSurfaceCore` 以及各测试 Harness） |
| `apps/widget/` | 桌面嵌入式单文件 Web Widget 组件 |
| `docs/` | `ad-flow` 标准文档中心（`docs/devel/` 现行设计与卡池、`docs/guide/` 部署指南、`docs/assets/` 静态图片与截图） |
| `scripts/` | 验证与打包核心脚本（`verify-local.sh`, `build-test-app.sh`, `check-collector-fixtures.sh`, `release-notes.sh`） |
| `dist/` | 仅作为本地 Release/Preview 打包构建产物目录，严格加入 `.gitignore` |

### 3. 标准验证与打包命令

| 命令 | 用途 |
|---|---|
| `zsh scripts/verify-local.sh` | **标准本地全量验证**：Rust fmt / test / clippy + JSON fixture 语法与敏感扫描 + Swift build + 全部 XCTest（`apps/macos/Package.swift` 中每个 `*Harness` testTarget，当前 20 个；脚本校验均有对应 XCTestCase）+ 顶层 Node 契约测试（`node --test tests/unit/*.test.mjs`，含漏跑自检，C242） |
| `cargo test --manifest-path core/collector/Cargo.toml --workspace` | Rust Collector 单元与集成测试 |
| `zsh scripts/check-collector-fixtures.sh` | 测试 fixture 语法校验与敏感凭证扫描 |
| `zsh scripts/check-no-python-assets.zsh` | 仓库内禁 Python 资产门禁（含自检；白名单仅 `scripts/adflow_verify.py`） |
| `swift test --package-path apps/macos` | 全部 macOS XCTest（C270：原 20 个 Harness executableTarget 已迁移为 testTarget） |
| `swift test --package-path apps/macos --filter BruceOnboardingCoreHarnessTests` | Onboarding Core 核心凭证、存储与门控边界测试（当前 184 项） |
| `zsh scripts/build-test-app.sh --universal --install` | 构建 Universal 2 双架构 App 并安装至 `/Applications/Bruce.app` |

### 4. 数据安全与凭据管理规范

- **应用凭据存储隔离**：应用内存储的订阅凭据统一落盘至 `~/Library/Application Support/Bruce/credentials.json`，权限强制限制为 **POSIX `0600`**（仅当前操作系统用户可读写，父目录 `0700`），采用临时文件 + `replaceItemAt` 原子写入，彻底杜绝本地构建由于签名哈希变动引发的系统钥匙串密码弹窗。
- **外部 CLI 读取静默防护**：探测 Claude CLI 等外部凭据时，严格使用外部安全子进程（如 `/usr/bin/security`）静默查询或附加防交互属性；遇需要鉴权交互或读取失败时直接静默跳过并优雅回退至本地文件，严禁引发系统钥匙串密码授权弹窗。
- **外部数据库只读访问**：读取外部应用 SQLite 数据库时强制使用 `mode=ro` 只读连接，严禁向外部数据库执行 DDL、写入或修复操作。

### 5. 已确认环境协作能力

- **代码语义探索先用 Semble**：定位实现、查找调用关系或理解代码结构时，优先调用 `semble` MCP 语义搜索，获取精确行号与文件后再按需读取，避免在整个仓库盲目 grep。
- **大上下文优先使用 Headroom**：大文件 diff、长日志或多文件探索进入推理前，优先使用 Headroom 进行保真压缩与结构化提取。
- **第三方库查阅 Context7**：涉及外部 SDK、云服务或系统框架变更时，优先使用 Context7 查询官方实时文档。

### 6. 仓库内禁 Python 资产及其唯一例外

- **红线**：仓库内严禁引入任何 Python 资产（`*.py` / `*.pyc` / `pyproject.toml`），由 `scripts/verify-local.sh` 调用的 `scripts/check-no-python-assets.zsh` 强制拦截并 `exit 1`（C231：以 `git ls-files --cached --others --exclude-standard` 只检查已跟踪与未被忽略的文件，`.agent/` 等被忽略的本机 AI 工具目录不是仓库资产、不再误拦；已强制跟踪的被忽略文件照常拦截；脚本先在临时仓库自检 4 项再查本仓库）；AI 工具脚本一律用 Node 或项目原生语言编写。
- **唯一例外（2026-10-22 登记，2026-11-02 随 v1.6.0、2026-11-06 随 v1.7.0 升级复核）**：`scripts/adflow_verify.py` —— ad-flow 治理规范要求逐字安装的校验器，其 `--mode init` 会校验自身版本与 `docs/index.json` 的 `adflow_version` 一致。该文件属**治理工具链**而非 Python 构建/工具资产，故在门禁中按精确路径白名单放行；除此路径外任何 Python 资产仍一律禁止。**改动该文件即视为改动治理基线**，须同步 `docs/index.json.adflow_version` 与 `AGENTS.md` 顶部标记。
- **本地判据补丁（2026-10-22 维护者决定，2026-11-02 随 v1.6.0、2026-11-06 随 v1.7.0 升级重施，2026-11-18 随 v1.8.0 升级重施，2026-12-12 随 v1.9.0 升级重施）**：`scripts/adflow_verify.py` 内含一处以 `LOCAL PATCH` 标注的本地覆盖 —— 上游（1.5.0–1.9.0）的 `user_quote` 套话判据把中文确认词（`确认`/`已确认`/`同意`/`已通过`）列入套话集合，且长度门槛为 6 字；本项目维护者的确认天然简短（会话存档实测原话为「确认」「确认，推送」「签收」），逐字记录也一律误报，且该门槛无法在不伪造原话的前提下满足。现调整为：套话集合仅保留不含实质确认的通用英文填充词，长度门槛降为 2（空值仍由 `EVIDENCE_QUOTE` 硬拦）。**重新安装或升级校验器副本后必须重新施加本补丁**；`VERSION` 常量与治理版本同步为 `1.9.0`（与 `docs/index.json.adflow_version` 一致）。
