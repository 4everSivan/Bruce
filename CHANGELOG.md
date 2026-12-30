# 变更日志 (CHANGELOG)

所有对本项目的显著变更均记录于此文件。
格式遵循 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.0.0/)，版本号严格遵循 [语义化版本 (SemVer)](https://semver.org/lang/zh-CN/)。

## [Unreleased]

### Changed
- **更新官网看板与设置窗口渲染素材以对齐 Agent 用量卡重构（[C335](docs/devel/change/C335.json)）**：按 design/13 R3，在 `scripts/site-render/sample.mjs` 中为当日样例补全 `todayModels` 与按模型档位计算的确定性输出速率（`speedOutput` / `speedLatencyMs`，不含敏感键 `token`，保持峰值 15 时与缓存命中率 96.8% 零漂移），并以 `--app-version 0.22.0` 重跑真实应用渲染管线，更新四套主题深浅色面板切片（Agent 用量卡同步 C334 无框原色图标、S2 选卡与 M1 模型速率列表，订阅卡同步 C331 底栏间距）、三张设置窗口图（同步 C332「用量排行」）及 `website/assets/panel/manifest.json` 坐标清单（素材总量 4.69 MB ≤ 6 MB）。
- **重构 macOS 仪表盘 Agent 用量卡与纯本地刷新短退避（[C334](docs/devel/change/C334.json)）**：按 design/03 规则 36，四套主题（Nothing / 原生 / 石墨 / 松绿）统一使用与设置中心一致的无框原色 Agent 与模型厂商图标（去外层彩色环、Nothing 绿色与字母占位）；顶栏改为 S2 纯明暗图标选择条加单条 `1pt` 直线分隔线，身份行右侧接入与 Token 卡同款的「模型用量 →」设置页跳转入口；3-KPI 改为 `KPIColumnsLayout`（`15pt/11pt`、`1:1.22:84pt`）并移除命中率底部绿线；下方去除工作区项目分布、Agent 排行与 Token 构成，全盘与单 Agent 统一展示 M1 最多 10 种模型的单行列表（厂商图标 + 用量 + 无 `≈` 输出速度）；采集端将 `todayModels` 上限扩至 10 并从当日 `request-log.sqlite` 按同源达标门槛回填可选 `speedOutput` / `speedLatencyMs`（避开快照敏感键 `token` 拦截）；收紧今日暂无与无数据极简空态，全卡数值与柱条复用 C295 `AnimatedUsageMetric` 原位动效；纯本地 Agent 刷新（`localUsageOnly`）改用独立 `5s → 10s → 20s → 30s` 短退避并在自动重试期间保持本地限定，同时在发布与采集失败路径记录系统错误日志。
- **更新模型价格表至 2026-12-29（[C333](docs/devel/change/C333.json)）**：按 design/04 规则 0 将 `config/pricing-catalog.json` 升至 `2026-12-29.1`（126 条 / 117 listed）并同步生成 macOS 内置价卡，补全本机未定价的 `gpt-6.3-astra`（含 `>272K` 长上下文与 `[1.25, 2]` 缓存写倍率）、`glm-5.4`、`kimi-k3.2-flash`（`[1, 2]` 缓存写倍率）、`gpt-5.5`（含 `>272K` 长上下文）与 `hy4`（自动覆盖 `hy4-free`），并新增 `kimi-k3.1-pro` / `kimi-k3.1-pro-highspeed`、`gemini-helium`（配 `gemini-4-helium` 别名归并）、`qwen4-max`、`hy4-flash`、`grok-4.7`（含 `>200K` 长上下文）、`minimax-m4` 与 `mimo-v2.6-pro` / `mimo-v2.6-flash`。
- **调整 macOS 设置页「模型用量」排行卡片标题并统一时间切片（[C332](docs/devel/change/C332.json)）**：按 design/06 §4.4，右侧 `CanonicalModelAnalyticsCard` 标题由「模型用量排行」改为「用量排行」，移除卡片内「本月 / 近 3 月 / 近 6 月」独立周期分段选择器（保持 24pt 单行顶栏与左侧「时序趋势」齐平），改为直接复用工作台顶部 5 档时间切片（今日 / 近 7 天 / 近 30 天 / 本月 / 全部历史）对应的 `snapshot.models`，与 KPI、时序趋势、Agent 表现及 CSV 导出保持同口径联动；同步清理不再使用的 `WorkbenchModelRankingPeriod`、`WorkbenchAnalytics.modelRanking` 与 `AppModel.analyticsModelRanking`，并保留多来源「N ▾」展开下钻、L1 等高双栏与极细悬浮滚动条。

### Fixed
- **统一四套主题 Token 用量卡右侧仅显示估算金额（[C336](docs/devel/change/C336.json)）**：按 design/03 规则 26 / 35，将原生、石墨、松绿三套主题的 `UsageHeroCard` Hero 行右侧与 Nothing 主题对齐，统一为 `firstTextBaseline` 单行展示估算金额（`≈ ¥...`，无定价时省略），移除非 Nothing 主题右侧下行的较昨日环比与缓存省费胶囊（`↓N% · 省 ¥...`），同时保留 `UsageHeroViewModel.collapsedSummary` 对拍数据契约与设置中心缓存省费展示；新增 `NativeLifecycleHarness` 源码守卫并重录三套非 Nothing 主题的 `VisualBaseline` 渲染基线。
- **系统维护页发现新版本时整页高度抖动（[C329](docs/devel/change/C329.json)）**：按 design/04 规则 15 / design/07 R4 / design/09 R4，`FluentCardSlot` 改为固定 64pt 高度（上下内边距 8pt、内容区 48pt、溢出裁切）；软件更新卡「发现新版本」改为固定槽内两行紧凑横幅（标题 + 版本流 + 包体尺寸成组、动作行右端「更新说明」popover 展示完整说明，不再内联展开撑高），失败/待重启/跳过与模型价格表失败态均在槽内紧凑排版；卡片恒 232pt，右侧模型价格表卡与下排数据/诊断不再联动跳动。
- **浅色模式下设置页确认弹窗压暗页面（[C330](docs/devel/change/C330.json)）**：按 design/02 规则 19，新增共享自适应遮罩 `SettingsDemoTokens.modalScrim` / `SettingsModalScrim`（浅色 14% 黑、深色沿用 38% 黑）；订阅服务主页面与添加账号弹窗内确认层统一复用，不再写死 38% 黑遮罩，浅色下页面由 `#9B9B9B` 深灰回到 `#D7D7D7` 轻遮罩；原生 sheet / confirmationDialog / popover 保持系统外观不变。
- **仪表盘订阅卡末段 provider 底部多出留白（[C331](docs/devel/change/C331.json)）**：按 design/03 规则 32，移除 `SubscriptionFooterView` 分隔线上游额外 11pt 上边距，使末段（如 DeepSeek）正文底到分隔线为 10pt、与其它 provider 段一致；图例与最后更新时间行保持 10pt 顶距，订阅卡高度减少 11pt。

## [0.21.0] - 2026-12-29

### Added
- **模型计费重构、Coding Plan 16+1 声明式目录与月度账单分析（[T56](docs/archive/0.21.0/task/T56.json) / [T57](docs/archive/0.21.0/task/T57.json) / [T58](docs/archive/0.21.0/task/T58.json) / [T59](docs/archive/0.21.0/task/T59.json)）**：按 design/18 新增仓库单一事实源 `config/coding-plans.json`（16 家 Coding Plan 按国内 7 家 / 国外 9 家分类 + DeepSeek 余额声明，Claude 价格严格采自第三方公开比价并设三重域名红线守卫）与 `scripts/gen-coding-plans.mjs` 代码生成守门，补齐 `bailian` / `minimax` / `tencentcloud` / `githubcopilot` / `cursor` 5 家官方 SVG 图标、升级 `gen-provider-glyphs.mjs` 支持 SVG 紧凑圆弧与 `evenodd` 并新增远端新供应商 `brandColor` 动态品牌色回落；Rust `collector-domain` / `collector-policy` 新增声明式四级归因匹配与 `resolve_plan_tier` 档位识别 FFI 并扩展 `PricingCatalogSyncService` 一次协同热同步双表（防倒退、故障解耦、0600 原子落盘）。新增 `#![deny(unsafe_code)]` 财务台账 crate `collector-billing`（独立 `billing-ledger-v1.sqlite`，通用 `(provider_id, account_id, currency)` 余额差分/充值识别/`credits` 过滤/手动补录充值/历史月套餐快照冻结），`agent-usage` 旁路写库非致命降级，Bridge 新增 `module="billing"` 单次聚合近 6 个月账单全指标并锁定 `request-v1.schema.json`。macOS 端彻底退役手动改价 `pricingOverrides`（旧版 `onboarding-v1.json` 宽容读取且写盘不再回写），落地 `BillingUserPreferences`、`BillingPresentationPolicy` 与 `MonthlyBillingStore`（订阅服务单向自动加载、方案 1 取消计费与订阅监控完全解耦、多账号份数/实付总额优先、实时消耗增量脉冲与无漂移折算/Markdown 导出）；设置中心「模型计费」重构为 6 个 ≤500 行原生 SwiftUI 模块，在默认 `1000×680` 下全高铺满呈现「月度账单 / Coding Plan / 模型单价」三页签（Hero 无预算无建议、右上角月份步进器与导出、占比条悬停显现磨砂品牌胶囊、近 6 月品牌色堆叠柱图与当月明细联动/余额流水抽屉与补录充值、Coding Plan 4 分类与方案 1 取消+4 秒撤销 Toast、只读模型单价表与底栏双表同步，支持 `numericText` 滚数与 `motionSuppressed` 无障碍退化），并新增 `MonthlyBillingHarness` XCTest 回归套件。
- **macOS 仪表盘订阅卡片长按浮出拖拽排序与设置页排序入口退役（[T53](docs/archive/0.21.0/task/T53.json) / [T54](docs/archive/0.21.0/task/T54.json)）**：按 design/03 规则 34，订阅用量卡展开态纵向列表与收起态迷你摘要横向条统一接入长按 220ms 蓄力浮出排序——悬停手指 / 按下抓手光标、`380pt` 面板内原位虚影槽、独立瞬态无焦点子 `NSPanel` 浮出承载（不破坏原生玻璃圆角裁切）、中心展开无畸变端帽插入线与 `10pt × 0.7ⁿ` / `24ms × n` 阶梯避让、四套主题 × 深/浅动效色板（Nothing / 原生 / 石墨 / 松绿）及 `panelVisible` / `motionSuppressed` 门控，松手经 `SubscriptionReorderPolicy.mergedProviderOrder` 无损合并回写 `subscriptionProviderOrder` 并持久化，Esc / 拖离过远 / 失焦 / 关窗安全取消并恢复光标；段数 `≤ 1` 禁用，卡内刷新 / 多账号展开 / 告警操作 / `MeterBar` 明细与顶卡拖拽手柄零手势冲突。按 design/04 规则 13，macOS 设置中心「订阅额度」移除拖拽手柄与 `LiveReorderDropDelegate` 排序入口，列表按仪表盘顺序只读对齐；`LiveReorderDropDelegate` 继续服务菜单栏指标排序。
- **macOS 宿主启动防 `TZ` 环境变量污染与动态时区跟踪（[T52](docs/archive/0.21.0/task/T52.json)）**：按 design/01 规则 3 在 `BruceAppCore` 新增可单测的 `HostTimezoneGuard`，由 `BruceApp.init()` 最早阶段（早于 `OnboardingRunInputProvider` / `RefreshScheduler` / `AppModel` 与日期格式器初始化）调用：检测到意外继承的 `TZ` 环境变量且未设 `BRUCE_ALLOW_TZ_OVERRIDE=1` 时执行 `unsetenv("TZ")`、`tzset()` 并重置系统时区缓存（`CFTimeZoneResetSystem()` / `NSTimeZone.resetSystemTimeZone()`），使进程统一恢复 `/etc/localtime` 系统真实时区并以非阻断日志记录被拦截的原始 `TZ`；显式设置 `BRUCE_ALLOW_TZ_OVERRIDE=1` 时保留 `TZ` 覆盖供固定时区测试使用。`OnboardingRunInputProvider` 改用可注入的动态时区提供器（默认绑定 `TimeZone.autoupdatingCurrent`），`RequestLogFormat` 静态格式器同步绑定 `.autoupdatingCurrent`，确保系统时区变更后下一轮采集窗口、请求日志今日起点与 UI 时间展示一致生效。
- **用量历史台账时区一致性、跨时区窗口重基与迁移自愈（[T51](docs/archive/0.21.0/task/T51.json)）**：按 design/01 §7.3 将 `usage-history-v1.sqlite` 升至 `user_version = 3`（兼容 v1→v2→v3 顺序迁移，`agent_state` 新增 `timezone` 与 `needs_timezone_rebase`）。v2→v3 迁移自动扫描既有 `agent_day.updated_at` 的 UTC 偏移集合：含 ≥2 个偏移的多偏移混写来源置 `needs_timezone_rebase = 1` 并在首轮 `found = true` 时执行一次性 182 天窗口自愈；纯单偏移老库在同偏移首轮仅静默补录时区、零重算且保留既有历史。跨 IANA 时区西移/东移切换时复用窗口替换路径重写 182 天日桶、日×模型、窗口内整月模型与今日临时表（同步清理西移残留的未来日期/月份与陈旧小时行），窗口外（>182 天）历史不变，同一 IANA 时区夏令时切换不触发重基，同区后续轮次维持单调合并；`found = false` 异时区来源保留日/月历史（`status = "history"` 不丢、不提前改写 `timezone`）且 `load()` 跳过其今日临时表避免跨时区小时混写。重基轮次产出信息级诊断 `LOCAL_HISTORY_TIMEZONE_REBASED`（不降级 envelope 为 `partial`、不生成 `.agentIssue`），并同步锁定 `collector_domain::INFORMATIONAL_DIAGNOSTIC_CODES`、`tests/fixtures/bridge/informational-diagnostics.json` 与 macOS `BridgeDiagnostic.informationalCodes` 三处清单。
- **macOS 看板新增原生、石墨、松绿三套主题（[T50](docs/archive/0.21.0/task/T50.json)）**：按 design/03 规则 33，在现有布局上增加三套可选主题，数字统一使用 SF Mono；默认仍是 Nothing，外观与之前逐像素一致。原生主题在 macOS 26 及以上使用系统玻璃，更早的系统或开启「降低透明度」时改为不透明实色。设置中心「界面风格」与首次引导第三步均可四选一，点击即时生效并保存；以前选过的经典 / 液态玻璃仍显示为 Nothing。主题只改颜色、材质、圆角、字体与图形样式，由 `DashboardThemePalette` 取值表统一提供。菜单栏图标、额度预警气泡与设置窗口不随主题变化。
- **请求日志供应商与模型汇总（[T44](docs/archive/0.21.0/task/T44.json) / [T45](docs/archive/0.21.0/task/T45.json) / [T46](docs/archive/0.21.0/task/T46.json)）**：按 design/17 在请求日志页内新增「请求日志 / 供应商 / 模型」三页签与 7 列可排序汇总表（默认请求数降序、空值恒置底；`RequestLogFormat` 下沉 `BruceAppCore`，排序/供应商标签/命中率/速度/双首字中位数 tooltip 由 `RequestLogStatsPolicy` 统一，摘要条与汇总表全未定价统一显示「未计价」；汇总页签 `refreshInPlace()` 不受明细 `page == 0` 限制且保留页码/不触发行高亮；视图拆出 `RequestLogStatsTableView` / `RequestLogDetailSheet`）。共享 collector/domain 完成 C053 请求日志模块拆分、`normalize_provider_id` 隐私硬拦截与速度门槛单一事实源；请求库升至 schema v3（`provider_id`，v1/v2 只读兼容、`BEGIN IMMEDIATE` 迁移、强制重放与空轮守卫、非空覆盖/空值不清除）；`RequestLogStore::query` 在单 WAL 快照内以 3 条 SQL 单遍流式扫描产出 summary 与 `stats.providers` / `stats.models`（可加性不变量、有效计价模型键、u128 速度上限与原生/估算首字中位数分离）；Claude `api-request-route.provider`、Codex 无截断 `session_meta.payload.model_provider`、ZCode 可选 `provider_id` 列经 C176 文件级 providers 驻留表缓存并确定性合并（Antigravity 恒 `None`）；Bridge 增量输出 `providerId`、`pricedRequestCount`/`unpricedRequestCount`、`stats` 与 `request-log-v1.schema.json`，并新增 `request-log-stats-cases.json` 共享契约夹具。
- **请求日志四源计时/速度与 mac 前台刷新（[T43](docs/archive/0.21.0/task/T43.json)）**：按 design/14 §4.2.11 将请求计时升格为 `RequestTiming`（区分 `Native` / `Estimated`），`CollectionWindow::epoch_millis_from_iso` 专供计时推导并保持旧整秒时间戳与旧版 Codex 请求键不变；请求库 schema 升至 v2，事务内迁移 `timing_source`、只读兼容 v1、迁移强制重放、`COVERS` 守卫来源感知合并与 NULL-safe 守卫，Bridge 查询新增 `timingSource`。共享采集层为 ZCode（原生 `duration_ms`/`time_to_first_token_ms` 列探测与容错）、Antigravity（原生计时入缓存，签名未变不重开 native 库）、Codex（毫秒事件 RequestTimer、大行截断边界、等量副本优先保留计时）、Claude Code（`api-request`/对话链起点、修正首字公式、适配器私有尾部恢复上下文取代向后 seek、独立 parser version）补齐计时推导与缓存升级。mac 请求日志页新增 `RequestLogSpeedPolicy`（2xx / 200 token / 1000ms / 10,000 tok/s 上限）与 `timingSource` 来源文案，`RefreshScheduler` 新增正交 `observeLocalUsage`（不推进主排程、不触发告警/状态、遵守门禁、在途附着、单调周期号）及 `RequestLogRefreshCoordinator`（可见聚焦 60s / 可见失焦 120s、隐藏暂停、真防抖、手动失败仍查询），移除 30s 盲轮询与独立滚动定时器。
- **Ollama 订阅额度接入（macOS + 共享采集层，[T41](docs/archive/0.21.0/task/T41.json)）**：新增 `ollama` Provider，API Key 直连 `GET https://ollama.com/api/balance` 与 `POST https://ollama.com/api/me`；现行套餐输出「每月窗口 + 充值胶囊」，触碰进度条时 20 段量条淡至 18% 并在条内原位淡入「消耗 $x · 剩余 $y」（移出淡出，10pt 高不变），Pay-as-you-go 走余额型双槽，旧套餐映射「会话窗口 / 每周窗口」；`/api/me` 失败时 `plan` 置空且不影响余额。macOS 设置中心新增 API Key 配置弹窗与在线试查（200 通过 / 401 无效 / 403 停用 / 其余 fail-closed），多账号裸 key 写入 `ollamaQuotaAccounts` 并注入采集端；品牌图形采用 Simple Icons `ollama`（CC0-1.0，品牌色 `#000000`，深色品牌兜底），官网订阅源增至 12 家。

### Changed
- **App 体积减少一半以上（[C314](docs/archive/0.21.0/change/C314.json)）**：按 design/00 §3.3，打包时剥离本地符号，通用版主程序由约 55 MB 降到 23 MB，采集程序由 20.6 MB 降到 16.7 MB。每次打包同时保存对应的 dSYM，用于还原崩溃日志；dSYM 不进安装包，也不随 Release 发布。运行速度不变。
- **本机采集改用统一存储，没有新用量时的刷新时间降到约四分之一（[C317](docs/archive/0.21.0/change/C317.json)）**：按 design/01 §7.1，六种 JSON 派生缓存收敛为一个 SQLite 文件 `scan-store-v1.sqlite`。来源没有变化时直接取回上一轮结果，有变化时只重算该来源；请求日志在库内记录每个来源已写入的版本，不再每轮重放近 30 天的全部请求。本机真实数据实测（182 天窗口、四个主要来源）：无变化刷新由约 230 ms / 100 MB 降到约 52 ms / 8 MB。升级后首次刷新会完整重新读取一次会话，历史用量与请求日志不受影响。
- **文档与 0.21.0 的实现对齐（[C325](docs/archive/0.21.0/change/C325.json)）**：README、部署指南、设计文档与正式文档按现有代码核对更新，补齐三套新主题、月度账单、请求日志汇总、统一存储与单作业发布等内容，移除 Windows 版的说明；历史归档不变。
- **移除不再使用的看板截图（[C327](docs/archive/0.21.0/change/C327.json)）**：README 已换用新的界面渲染图，删除四张 2026-08 的旧截图。
- **更新包签名与发布改由 macOS 作业完成（[C324](docs/archive/0.21.0/change/C324.json)）**：按 design/07 R1.3，推送版本 tag 后，同一个作业依次生成校验和、签名、更新清单并公开发布，不再经过草稿。更新清单只含 macOS 条目，签名密钥不变，已安装的 macOS 版可以照常升级。
- **官网整站重做（[T67](docs/archive/0.21.0/task/T67.json)）**：按 design/13，官网改为一张 Mac 桌面，八章在同一画面里原地更替，结尾为页脚；看板与设置窗口使用应用界面渲染的真实画面，壁纸为实时绘制的竹影，标题改用思源宋体，文案全部重写。一次滑动或拨轮只翻一章，动效不受系统「减弱动态效果」影响。只提供 macOS 下载。画面与字体由 `scripts/site-render/` 生成，应用界面改版后重新运行即可更新；发布前会确认下载文件已经上传。随下一个版本上线。
- **拆分五个超过 1,500 行的源文件（[C321](docs/archive/0.21.0/change/C321.json)）**：按 design/00 §3.1，用量主卡、模型用量卡、订阅设置页、模型计价与 Antigravity 采集按职责拆开，拆分后最长的文件 1,333 行。只移动代码，界面、行为与公开接口不变。
- **订阅服务的接入规则集中为每家一份描述（[C320](docs/archive/0.21.0/change/C320.json)）**：15 家服务的名称、录入字段、凭证格式、校验与采集注入此前分散在 11 个文件的 166 行分支中，现集中到 `ProviderRegistry`，剩 20 行；九个保存函数合并为一个。改动前先记录各家服务的接入行为，改动后逐行一致。两处差异：DeepSeek 新账号写入后立即出现在列表，不再等在线校验结束；Jev 余额填入「inf」不再使应用崩溃。
- **两个额度合并器共用一套旧数据保留规则（[C319](docs/archive/0.21.0/change/C319.json)）**：Codex 四源合并与其他服务的定向合并此前各写一份「旧数据是否可用、失败时保留哪些字段、整体状态如何重算」，现集中到 `QuotaSnapshotRules`。用 6 万组随机快照比较新旧实现，结果完全一致；另修正定向合并遇到重复服务编号时会崩溃的问题。
- **看板卡片与订阅服务的长按排序共用一套实现（[C318](docs/archive/0.21.0/change/C318.json)）**：按 design/03 规则 34，两份约 1,300 行的重复代码合并为一个宿主加两份小规则，约 800 行。拖动、短点收放、取消与悬停的手感和外观不变，新增用真实鼠标与键盘事件驱动看板的用例锁定这些行为。
- **移除 macOS 欢迎向导从未显示的文案（[C313](docs/archive/0.21.0/change/C313.json)）**：按 design/10 R7，删除 38 个没有界面使用的文案常量及其断言，测试改为核对实际显示的标题与步骤名。向导外观与流程不变。
- **清理 macOS 端不再使用的代码（[C311](docs/archive/0.21.0/change/C311.json)）**：按编译器索引从应用入口逐层走查，删除从未显示的旧设置页视图和没有调用方的类型、方法约 2,300 行；测试替身移出正式应用。界面与行为不变，136 个基线画面逐像素一致。
- **看板与设置页新增渲染基线（[C310](docs/archive/0.21.0/change/C310.json)）**：全量验证会在屏幕外渲染四套主题 × 深浅色的看板与设置页共 136 个画面，并与入库图片逐像素比较，外观有任何意外变化都会失败并给出对照图。仅测试，应用本身不变。
- **采集测试改走实际发布的扫描入口（[C312](docs/archive/0.21.0/change/C312.json)）**：Claude Code、Kimi、Grok、Pi、OpenCode 与 ZCode 的用例此前以仅测试编译的旧扫描器为准，现全部调用发布入口并与固定期望值比较；删除旧扫描器约 520 行。采集结果不变。
- **有新请求时只写入变化的请求日志（[C315](docs/archive/0.21.0/change/C315.json)）**：按 design/14 §4.2.4，不再把近 30 天约 7.4 万条请求全部重新计价并合并，每日另做一次全量校准。本机实测新增一条请求后的整轮刷新：Claude Code 由 592 ms 降到 79 ms，Codex 由 612 ms 降到 108 ms，ZCode 由 629 ms 降到 53 ms。
- **ZCode 有新请求时只读新增部分（[C316](docs/archive/0.21.0/change/C316.json)）**：按 design/14 §4.2.3，不再重新查询近 30 天约 4.9 万行，也不再保存 18.8 MB 的请求行侧缓存。库被替换、行被删除或结构变化时自动改为全量读取，每日另有一次全量校准。同时修正：窗口内请求数已回到 5 万条以内时，不再沿用旧缓存里的「超过每源上限」说明。
- **macOS 订阅卡全局移除「上次成功」时间展示（[C308](docs/archive/0.21.0/change/C308.json)）**：按 design/03 规则 24 / 32 修订，macOS 仪表盘全部订阅卡的标题行、多账号展开账号行与账号摘要 tooltip 不再渲染「上次成功 HH:mm」文案；删除 `LastSuccessLabel` 与 `SubscriptionCardPolicy.headerLastSuccessText` 及其跨午夜单测；保留 `lastSuccessText` / `lastSuccessAt` 模型字段、对拍契约与旧数据外观（量条减淡 50% / 次级文字色）。
- **macOS 模型用量「Agent 表现」改为主从详情双栏布局（[C309](docs/archive/0.21.0/change/C309.json)）**：按 design/06 §2.1 第 4 条修订，Agent 表现由手风琴圆角行卡改为固定高度（主体 252pt）左 232pt 选择列表 + 右常驻详情板，移除「N 个活跃」计数胶囊、ok 状态胶囊、note 副标题、80pt 自归一彩条、蓝色圆钮与 emoji 下钻标题/chip 壳；左行以 18pt 无框徽章 + Token + 系列色份额条对比，选中浅底使用 railSelected（无左竖线），右栏集中呈现总量/费用/份额基线数字、与模型行同色同序且悬停双向高亮的 Top 3 模型份额堆叠条、纯文字输入/输出/缓存汇总行（无色块图例）、Top 3 模型配比及今日工程双列网格；history 保留无边框「历史」小字并淡化徽章，数据跳过告警收进琥珀点 tooltip；左栏原生粗滚动条永久压制为 0pt 占位，复用与排行卡共享的 SlimOverlayScrollSupport 3.5pt 极细悬浮滑块（默认隐藏、悬停或拖拽淡入），悬停卡片且左列表可滚动时纵向滚轮驱动 Agent 列表而不再冒泡带动整页滚动（列表无需滚动时不拦截页面滚轮）；topProjects 仍仅今日范围非空，18pt 无框徽章保持不变。
- **macOS 设置页基础配置更名、侧栏 S3 重排与系统维护页 Bento 布局（[C307](docs/archive/0.21.0/change/C307.json)）**：按 design/04 规则 15，macOS 设置侧栏改为 基础配置 / 订阅服务 / 模型用量 / 模型计费 / 请求日志 / 系统维护（「通用」更名「基础配置」，「维护」改为四字标题「系统维护」，欢迎引导路径同步为「设置 → 基础配置 → 授权与隐私」）；侧栏移除左缘 3pt accent 竖线，选中态改为 S3 淡蓝浮岛（accent 10%/18% 淡底 + 淡描边 + accent 文字/图标），未选中文字/图标加深（浅色 `#474E58` / `#5D6672`）提升浅色可读性；「系统维护」页由单列四段堆叠重构为与基础配置页同构的 2×2 Bento（上排软件更新 / 模型价格表等高常驻状态槽，下排数据 / 诊断等高动作卡 + 安全底注），移除全部行内副标题（24 小时周期收进 tooltip、上次同步与当前价格表日期为行尾 meta、上次检查在空闲状态槽展示），并修复半宽卡内「同步更新 / 恢复内置」按钮被压缩换行；官网保持原状。
- **同步 DeepSeek 余额段充值/赠金双列设计正文（[C306](docs/archive/0.21.0/change/C306.json)）**：按 C305 实现回写 `design/03`（新增规则 37、修订规则 25/32 适用范围）、与 `design/02` 规则 4，补齐 `/user/balance` 的 `toppedUpBalance` / `grantedBalance` / `isAvailable` 数据契约、26pt 等高双列版式、`is_available=false` 仅充值数字取 `warningInk`、旧快照与非 DeepSeek 纯余额型回退口径，以及官网旧双槽现状；未改实现代码与测试。
- **macOS DeepSeek 仪表盘余额段改为充值/赠金双列（[C305](docs/archive/0.21.0/change/C305.json)）**：采集端 `parse_deepseek_balance` 增补 `toppedUpBalance` / `grantedBalance` / `isAvailable`（缺省 null 兼容旧快照）并落入 artifact 契约；macOS `AgentServiceItem` / `BalanceRow` 透传并格式化充值/赠金文案（旧快照回退充值=总额、赠金=0），仪表盘纯余额段改为「充值 / 赠金」双列 13pt 粗体大数字（标签 10pt + 间距 2 + 数字 14pt = 26pt，与其他 provider 段等高），删除「订阅状态」列；`is_available=false` 仅充值数字取 `warningInk`（与量条警示文字同色），赠金保持常规主色；Ollama PAYG 等其余纯余额型沿用旧两列，刷新按钮与整圈动画链路不变；官网旧双槽保持现状。
- **Claude 订阅与模型图标切换为 Anthropic A\ 图形，菊花纹仅保留给 Claude Code（[C297](docs/archive/0.21.0/change/C297.json)）**：按 design/02 规则 8 与 design/04 规则 11，新增 Simple Icons `anthropic`（A\，CC0-1.0）并同步 `SOURCES.json`、macOS 生成图形与官网订阅源；Claude 订阅徽章与全部 Claude/Anthropic 模型（`claude` / `haiku` / `fable` / `mythos` / `anthropic`）改用 `#191919`（`isDarkBrand`，深色表面 `#EAE6DF`），`claude-code` Agent 保留 `#D97757` 菊花纹，品牌与 Agent 对拍夹具同步验证。
- **统一订阅服务添加账号的登录、导入和密钥表单（[C304](docs/archive/0.21.0/change/C304.json)）**：按 design/02 规则 19/21/22 抽取共用 `SubscriptionAccountFields` 与 `AddSubscriptionAccountSheet`，设置中心与首次引导统一弹窗按内容自适应定高、共用操作行与字段排布，保留 API Key / 本机 CLI / OAuth 入口、确认层、进度、取消与密钥校验语义。
- **macOS 纵向级联收起态重构、整卡可靠点击与同款 120Hz 长按浮出排序、Token 全字段原位数据更新动效、四主题精细材质底纹与顶栏去噪（[C295](docs/archive/0.21.0/change/C295.json)）**：按 design/03 规则 13 / 26 / 32 / 33 / 34 修订，仅 macOS 端重构纵向级联收起态与交互——`Token 用量` 收起态保留 Hero 行、分隔线与四格细分（仅折叠月度卡片与热力图，保留 `UsageHeroViewModel.collapsedSummary` 兼容契约）；`订阅用量` 保持既有 20/13/42 分段量条、完整/紧凑窗口标签与同行重置时间样式，收起态通过独立交换容器基于三类今日真实消费信号（实时短窗 ≤24h >0、`AppModel` 当日持久化额度增量差分 `TodayQuotaDeltaState`、当日本机关联 Agent/模型 Token）动态选取最多 2 个活跃服务按消耗降序展示（今日未用的历史周/月额服务如 Ollama 不再抢占，不足 2 家按用户顺序兜底），其余服务按用户原序在标题行右对齐以最多 3 个 `15pt` `.destinationOut` 镂空堆叠微缩品牌徽章 + `+N` 呈现，展开态与 Tab 模式恒定恢复用户自定义排序；`Agent 用量` 延续 T60 单行 Top-3 摘要；三卡收起态右上角箭头统一右齐常显，同时移除 Stack 模式全局顶栏最右侧「N 个 Agent 运行中 / 空闲」状态文案。彻底移除旧版左侧 2×3 `DashboardDragHandle` 与系统 `DashboardCardDropDelegate`，新增 `DashboardStackReorderInteraction` 复用 `SubscriptionReorderEngine` 120Hz 浮出/FLIP 引擎并引入 `180ms` 点击静默宽限期（总长按 `420ms` + `55ms` 满格确认）、单调递增 `sessionID` / `didSessionStayPureArming` 免疫 AppKit LIFO 事件监视器顺序竞态与 `cardFrames`/`verticalFrames` 动画帧实测回退，实现任意卡片非控件区 `<280ms ∧ ≤8pt` 稳定无闪烁点击展开/收起并与双层长按拖拽零冲突（订阅收起态禁用内层排序与行悬停高亮）。在 `BruceAppCore` 新增 `UsageMetricAnimator`，为 `UsageHeroCard` 全字段（Hero 大数字含 Nothing `4×4` 方形小数点与 T1 升温色、估算费用、H1 环比与省费胶囊、四格细分、半年汇总、按月卡片及 `HeatmapLayerView` 同日变更格）补齐受 `panelVisible && !motionSuppressed` 门控的 `@MainActor Animatable` 原位更新过渡（零首帧伪入场、零 Timer、零循环）；在 `BruceGlassSurfaceCore` 重构四套主题专属 Token 卡静态材质底纹与固定 sRGB 令牌（Nothing `16pt` 点阵 / 原生 `24pt` `0.5pt` 光学微格 / 石墨 `7pt` `0.5pt` 水平阳极拉丝微纹零彩噪 / 松绿 `16×7.5pt` 交错和纸亚麻微织纹，均无角落光斑并带左右缘羽化底部渐隐）；已完成全量本地验证与 macOS 真机 `/Applications/Bruce.app` 打包验收。
- **macOS 首次启动欢迎与引导向导重构（方案 B 极简去噪版 + 原生有限动效，[T61](docs/archive/0.21.0/task/T61.json)）**：按 design/10 R7 重构 macOS 独立欢迎向导（`WelcomeGate` 首启准入、存量老用户平滑免打扰与 `tests/fixtures/welcome-onboarding-parity/cases.json` 对拍零破坏）：窗口升级为 `840 × 540` 双屏结构（左侧 `396pt` 极简控制栏 + 右侧 `444pt` 静默活体预览画布），去除冗余副标题、过程说明与右侧解说条；Step 1 保留单列路径探测卡片（新增 `WelcomeLocalSourceNormalizer` 合并 Antigravity CLI/IDE 双根为单条 `Antigravity (CLI · IDE)` 并启用真彩品牌图标、杜绝空探针伪造 `.available` 兜底）+ 静默只读/0600 声明；Step 2 保留本机 CLI / CC Switch 凭据快导及 C287 `.optimisticRowFeedback` 失败回滚抖动，下区展示全部 12 家可用服务商并经 `WelcomeInlineProviderForm`（复用 `SubscriptionProviderConfigCatalog` 与既有 OAuth/错误视图）在左栏原地完成 API Key / AK-SK / 智谱站点 / 本机 CLI / Codex 设备码 / Grok Bot PKCE 配置，彻底移除跳出设置页关闭欢迎窗断流；Step 3 接入系统/浅色/深色切换、`2 × 2` 四主题色板可视化选卡（`InterfaceStylePreference.allCases` 经 `ThemeSpec` 驱动、零主题名分支）、抽离共用的 `C183` 单轨星规图标 `MenuBarOrbitGauge`（`@MainActor Animatable` 弧线与卫星圆周滑行）及四行单行常驻偏好（布局/仅显示图标/快捷键/开机自启动）；右侧静默画布直接复用真实 `PanelCardContainer` / `UsageHeroCard` / `SubscriptionCard` / `HourlyLineCard` / `ThemeSpec` 随主题、浅深色、布局、已连订阅与单卡页签实时联动；补齐 `motionSuppressed` 门控的有限动效（顶部 3 步 `matchedGeometryEffect` 滑动浮岛与完成对勾、定向水平步骤与原地钻入转场、Step 1 30ms 阶梯揭示与重扫复播、导入 460ms 订阅卡脉冲及按钮/网格悬停按压触感，零 `repeatForever`）；动效补充版真机沙盒目视确认随收口记为已知缺口（合并 `main` 后全量 `verify-local.sh` 通过，用户指令直接合并本地主分支、重新打包并清理工作区）。
- **macOS 设置页「通用」2×2 Bento 布局重设计与「授权与隐私」收拢去噪（[C293](docs/archive/0.21.0/change/C293.json)）**：按 design/04 规则 14 修订，仅 macOS 端移除侧栏独立「授权与隐私」分类（`SettingsCategory` 由 7 项精简为 6 项，首次引导 Step 1 撤回路径同步指向「设置 → 通用 → 授权与隐私」），并将「通用」页重构为对称 50/50、按行等高的 2×2 Bento 网格（`1000 × 680pt` 一屏零滚动）：上排等高（`292pt`）为「外观」（4 格微缩看板主题选卡 + 配色模式 + 界面动效 + 2 格线框布局示意卡，去副标题与装饰圆点）与「菜单栏」（模拟预览条 + `仅显示图标` 乐观开关 + 无序号拖拽已选列表 + 下方流式 `+` 待选胶囊，标题行右端显示 `N / 3`，纯图标模式下预览区平滑伸展保持底排零位移）；下排严格 `4 × 43pt` 等高贯通分隔线为「运行与快捷键」（刷新间隔自定义 `< 3` 分钟按需提示 `订阅≥3分`、开机自启动保留乐观回退反馈、`GlobalHotkeyRecorder` 升级为单个交互式快捷键录制胶囊、卡片快捷键就近配对 `⌘1 用量 / ⌘2 订阅 / ⌘3 Agent`）与「授权与隐私」（整合原独立授权页、C154 静默态凭据存储、升级为 `Claude / Grok` 行内切换胶囊的外部 CLI 来源并退役旧管理弹窗，底栏提供状态点、`ⓘ` 按需授权范围弹层与撤销/确认按钮）。真机 `Bruce.app` 安装态深/浅色视觉与交互目检随收口记为已知缺口（变基合入结果上全量 `verify-local.sh` 自动化校验通过，用户确认直接合入本地主分支）。
- **macOS 额度告警气泡精调尺寸/顶距、接入四套主题与柔落微浮动画（[C292](docs/archive/0.21.0/change/C292.json)）**：按 design/03 §14 & §33 修订，保留原有极简紧凑单卡骨架，在 `BruceAppCore` 新增 `QuotaAlertBubbleLayout` / `QuotaAlertBubbleMotion` / `QuotaAlertBubblePlacementResolver`，将品牌徽章由 `24pt` 放大至 `30pt`、弹窗宽度由 `280pt` 调宽至 `308pt`、距顶部菜单栏间隔由 `4pt` 拉大至 `10pt`（附 macOS 27 菜单栏锚点带校验与屏内夹取）；在 `BruceGlassSurfaceCore` 新增 `alertBubbleRadius`（`8/14/11/12pt`）与 `DashboardPanelSurfacePolicy.resolveAlertBubble`，`QuotaAlertBubblePanel` / `QuotaAlertBubbleView` 全面接入 Nothing / 原生（macOS 26+ `NSGlassEffectView` 系统玻璃及实色降级）/ 石墨 / 松绿四套主题（视图零主题名分支、图形色与文字色双分保障 ≥ 4.5 对比度、随主题切换系统窗口投影与分段/连续 5pt 量条、多条间增 1px 分隔线并收敛关闭按钮至首行右侧带悬停态）；补齐 220ms 柔落微浮入场（降落 `8pt` + `0.97→1.0` 微缩 + 淡入）与 180ms 轻收退场（上收 `6pt` 淡出）、接入 `motionSuppressed` 门控、增加代际号防显隐竞态并在离窗后卸载控制器确保 1s 读秒定时器零空转。
- **macOS 仪表盘 Agent 用量卡重设计（C+C3+A1，[T60](docs/archive/0.21.0/task/T60.json)）**：按 design/03 规则 36 重构 `HourlyLineCard` 与 `BruceAppCore` / `BruceGlassSurfaceCore` 映射与主题表（零改 Collector 采集与 `AgentUsageArtifact` 契约，全部新增模型字段带默认值保持 `PanelParityHarness` 黄金对拍零破坏）：采用单层卡片内嵌纯图标相连文件夹页签（左侧 `square.grid.2x2.fill` 代表「全部」，右侧各活跃 Agent `18pt` 图标 + 刷新入口；Nothing 顶栏图标去方框描边改为圆角系列实底并按 WCAG 对比度在 `#000000` / `#FFFFFF` 间自动取色恒 ≥ 4.58:1，视图层保持零主题名分支）、四级统一字阶与 3-KPI 同基线微卡（第 3 格贴底 2.5pt 缓存命中进度条）；「全部」页（A1）呈现同构 3-KPI、24 时/14 日全员堆叠趋势与悬停读数、全景多段占比与可点击 Agent 排行及跨 Agent 聚合 2×2 项目胶囊；单 Agent 页（C3）取消 3-Tab 改为 Token 构成带、模型全宽单行（含单模型费用）与项目 2×2 胶囊三区平铺控高；收起态改为 Top-3 活跃 Agent 紧凑芯片组并保留有/无历史今日空态；真机 `Bruce.app` 四套主题 × 深/浅视觉与交互目视确认随收口记为已知缺口（自动化全量校验通过，真机未重新打包目视）。
- **macOS 设置页「订阅服务」顶栏移除启用勾选框并协调按钮布局（[C291](docs/archive/0.21.0/change/C291.json)）**：移除服务详情顶栏最右侧蓝色启用勾选框及相关未用乐观切换状态；统一校验/移除无框图标为 `13pt`（对齐下方账号行操作按钮，`24×24pt`、间距 `3pt`）、调整分隔线左右视觉留白对称，并将出口路线胶囊升至 `24pt` 同高（`16pt` 同心圆形国旗 / `11.5pt` 直连文案）。
- **macOS 设置页「模型用量」L1 双栏重设计：时序趋势图内悬浮卡/面积图/单行零抖动顶栏与模型排行单行周期顶栏（[C290](docs/archive/0.21.0/change/C290.json)）**：按 design/06 §4.3–4.4 修订，`TimelineChartCard` 改为单行 `24pt` 齐平顶栏（标题 + 定宽缩放条 `[- 1.0x +]` 点击倍率复位 + 紧凑 4 维度分段器，980pt 最小窗宽零换行零抖动），移除折线/面积开关（默认固定 `.monotone` 面积图消除 0 基线下穿）、全维度图例条与底部悬停/均值条，将有数据绘区与空态统一锁定 `276pt` 恒高并将 `minimapIndicator` 改为 overlay 叠放（全维度/缩放/空态切换 0pt 高度跳动）；绘区右上角叠放半透明「时均 / 日均 / 月均」微标（浮卡碰撞时自动淡出）；新增 `BruceAppCore.TimelineHoverPresentation` 并在 `.chartOverlay` + `.onContinuousHover` 接入图内紧凑悬浮用量卡（左右智能避让翻转、绘区钳制、曲线交点高亮圆点、离开/拖拽即消失、当日降序/滤 0/模型「其他模型」核平/Token 缓存命中率/费用三行遥测、严守零估算）及模型曲线同色去重与浅色模式对比保护；`CanonicalModelAnalyticsCard` 移除「合并 / 原始」切换并将「本月 / 近 3 月 / 近 6 月」上移至单行 `24pt` 顶栏右侧与左卡齐平，保留多来源「`N ▾`」展开下钻与极细悬浮滚动条。
- **升级 `ModelNormalizer v2` 四阶段模型归并、`aliasOf` 显式别名与采集端计价同步（[C289](docs/archive/0.21.0/change/C289.json)）**：按 design/06 §4.1 修订，`ModelNormalizer.swift` 升级为确定性幂等四阶段归并管道——支持大小写/空格/下划线/修饰括号/云平台点前缀清洗（保留 `Orchestrator (Neon)` 等含身份词括号）、冒号参数规模与部署标签语义分类（`:cloud`/`:fast`/`:free`/`:1214-cloud`/`:0` 无论是否入目录均剥离，`:8b`/`:70b` 参数规模保留并收敛量化后缀）、从右向左迭代剥离日期快照与部署/路由/加速/推理强度修饰词（前置目录精确命中与短名护栏防误伤 `mistral-medium`）、目录最长连字符边界前缀锚定（带型号身份词与子版本防线兜底自定义渠道尾标且绝不吞并 `mini`/`lite`/`preview` 或未来子版本），以及未入目录新模型版本分隔符规范化（`claude-*` 保留 `-`，其余系列统一收敛为 `.`）；`config/pricing-catalog.json` 新增 `aliasOf` 可选字段并纳入 `pricingValidate` 校验（仅允许 `listed: false` 指向同目录 `listed` 目标，禁止链式引用），`deepseek-flash` 显式归并至 `deepseek-v4-flash`；采集端 `PricingTable` 同步升级前置清洗与边界防跨档错价，并刷新对拍 golden。
- **macOS 设置页「订阅服务」左右分栏改版、出口校验整合与账号配置页重构（[C288](docs/archive/0.21.0/change/C288.json)）**：仅 macOS 端将设置分类「订阅额度」更名为「订阅服务」，重构为方案 A3 精修版左右分栏单选工作台（策略事实源 `BruceAppCore.SubscriptionSettingsPolicy`）——取消左栏竖线改用柔和高亮底面与细内描边，由左栏单选三态（服务详情 / 「添加服务」3 列搜索图标网格 / 「出口校验」嵌入区）互斥驱动右侧视图，底部依次排布带叠层微图标的「添加服务」、细分隔线与带叠层圆标国旗的「出口校验」；服务顶栏去除角标与副标题，右侧按 `[校验] [移除] | [出口路线胶囊] [开关]` 统一 14pt 视觉中轴排列，路线采用 A3-a 顶栏纯净圆标国旗胶囊 + 轻量弹层（只选直连或已配置国家），左栏服务图标右下角 1:1 复用仪表盘圆标国旗与失败态橙底深墨 `!` 角标并在受影响服务顶部展示单行警示条直达出口校验；账号列表前置至服务详情主区并剥离重复 Provider 前缀，套餐标签归属具体账号，状态旁内联纯文字额度摘要（无进度条，窗口型按 50%/80% 阈值着色并悬停提示重置时间、余额型紧凑金额、出口拦截标「快照」）；「＋ 添加账号」收敛为精简表单（支持选填名称），「✎」直达完整「配置账号」页，经 `BruceOnboardingCore.AccountCredentialPreview` 只读回显脱敏密钥/站点/Workspace ID/CLI 与 OAuth 脱敏身份并支持留空保密钥原地编辑与单账号校验；出口校验嵌入工作区采用 24pt 圆标国旗、精简 22pt `PORT` 框、无框探测/删除与纯图标受保护服务列表，并同步回写 design/02 规则 7 / 21。
- **macOS 前端异步反馈与加载交互选择性优化（[C287](docs/archive/0.21.0/change/C287.json)）**：按 Spinner / Skeleton / Progress / Optimistic 四模式及推荐时间参数优化 macOS 前端交互体验：在 `BruceAppCore` 新增单一真源 `FeedbackMotionPolicy`（`300ms` 加载门槛 + `500ms` 最短保持、`640ms` 整圈停止、`1.2s` 扫光 / `40ms` 逐行替换、`0.5s` 进度显现 / `1s` 后 EMA 剩余时间估算、`±6px` 阻尼水平抖动），扩展 `AppModel` 四态 `settingsToast` 与看板手动刷新 `dashboardToast`，并为 `DiagnosticService` 新增后台分阶段导出 `exportWithProgress`。看板与设置中心全部短时刷新/同步/探测按钮统一接入零 `repeatForever` / 零 `Timer` 的 `FullTurnSpinningIcon`（按下即转、至少整圈 `640ms` 停在 `360°`），手动完成后由悬浮 Toast 轻量告知结果（菜单栏看板采用底栏正中空位 `DashboardFloatingToastPill`，不遮挡卡片且零高度抖动；替换工作台导出 Alert 与维护页撑高文案）；设置中心请求日志三页签用户查询接入 `300ms/500ms` 门控的同列宽 34pt 骨架屏（`1.2s` 扫光、`40ms` 逐行替换，后台刷新静默）；软件更新下载与诊断包导出接入 `0.5s` 延迟显现与 `1s` 剩余时间估算（不改 `UpdatePresentation.downloadMeta` 对拍口径）；订阅启用、开机自启动、仅显示图标及欢迎页一键导入采用乐观更新，失败自动回退、`6px` 整行轻抖并原地提供原因与「重试」；严守 `panelVisible` / `motionSuppressed` 门控与凭据/删除/OAuth/主题 fail-closed 安全边界。
- **macOS Token 用量卡重设计与设置中心「模型用量」L1 等高双栏 / S3 折叠探针升级（[T55](docs/archive/0.21.0/task/T55.json)）**：按 design/03 规则 35 / 15 与 design/06 §4.4，非 Nothing 主题（原生 / 石墨 / 松绿）Token 用量卡大数字改用已内置 `Space Grotesk`（零增包），启用 H1 平衡双栏（纵向栈与 Tab 双模式均移除左上「今日消耗」眉标，右侧双行费用 + 环比/省费胶囊）及 T1 主题专属 5 档升温色板（深浅全档位对比度均 `≥ 4.5:1`），Nothing 锁定 `Doto` 点阵与双层辉光回归基线不变；全主题热力图保留单 `CALayer` 宿主并新增 `NSTrackingArea` 悬停追踪、四边 `3.5pt` 安全留白防首末列悬停描边/光环裁切、P1 防裁切详细浮泡（真实聚合当日输入/输出/命中率/费用，零估算）、底部图例档位联动高亮及受 `panelVisible && !motionSuppressed` 门控的 A1 对角波浪入场与今日末格轻脉动；按月 6 格改为纯静态只读，移除卡内模型排行并在热力图右上提供「模型排行 →」深链直达设置页。设置中心「模型用量」重构为 L1 左右等高首屏双栏：左 `57%` `TimelineChartCard` 适配紧凑双行顶栏、多行 `WrappingFlowLayout` 折行图例、`B`/整数 `M` 紧凑 Y 轴、呈现层边缘锚定防碰撞 X 轴刻度与恒高底部摘要条；右 `43%` `CanonicalModelAnalyticsCard` 严格锁定同高并内置垂直滚动（独立 `本月 / 近 3 月 / 近 6 月` 切片，保留「合并 / 原始」与多渠道下钻，不改 `AnalyticsTimeRange.allCases` 保障对拍；永久压制原生粗滚动条并改为右侧留白槽 `3.5pt` 极细悬浮胶囊滑块，仅悬停卡片且溢出时淡入并支持拖拽，显隐零抖动）；底部 12 行会话探针压缩为 S3 折叠摘要条（常态单行叠层图标 + 异常自动展开 + 3 列紧凑微格矩阵并保留未安装置灰项）。
- **macOS 订阅卡出口国家样式调整为 40pt 品牌徽章右下角 14pt 柔化圆形国旗角标（[C284](docs/archive/0.21.0/change/C284.json)）**：按 design/11 §3.2 修订（方案 E：`flag_circle · br · soft`），移除 `SubscriptionProviderSectionView` 标题行裸国旗 Emoji，在 `BruceAppCore` 新增 `EgressFlagBadgePolicy` / `EgressFlagArtwork` 与 `BruceApp` `EgressFlagCornerBadge`——受保护且出口放行服务在 40pt 品牌徽章右下角以 `14pt` 柔化圆形国旗（饱和度 `0.68`、对比度 `0.93`、深/浅微压暗、`0.75pt` 微内描边）叠 `2pt` 同心 `destinationOut` 透空环呈现，26 个常用代理出口国家使用精绘矢量 Canvas，其余合法 ISO 国家自动回退圆形裁切柔化 Emoji，悬停保留脱敏 IP 提示且视图零主题名分支；存在出口阻断或刷新失败告警时，右下角由既有橙色 `!` 角标（`IssueBadge`）绝对优先接管，避免双角标重叠；未分组服务、预警微气泡 `badgeText` 与收起态迷你摘要保持不变。
- **macOS 订阅卡片拖拽视觉手感打磨、悬停刷新按钮、三进度条单行与量条平滑更新（[C283](docs/archive/0.21.0/change/C283.json)）**：按 design/03 规则 34 / 32 / 13 修订，订阅卡片采用外观 B 同心几何——浮出卡片与槽位统一左右 `10pt` 对称边距（浮出总宽 `356pt` 消除内容裁切、距外框侧距 `4pt`），新增严格同心 `slotCornerRadius = max(4, cardRadius - 4)`（Nothing 4 / 原生 8 / 石墨 6 / 松绿 7pt）、上下 `1.5pt` 内收、Tab 首项顶部外扩 `5pt` 与悬停自动淡隐紧邻 `1px` 分隔线；长按蓄力改为铺满槽位全宽的 `300ms` 左→右充能条（叠加底轨 `armTrack`、两端 `12%` 透明渐变羽化消除圆角缺口及 `55ms` 满格微闪停顿确认）；松手采用 `210/23` 柔韧位置弹簧、`230/19` 叠加 `-0.58` 初速的落槽微压回弹、兄弟 FLIP `220/24`、海拔 `175/22` 驱动阴影/高光/描边/底色平滑融回卡片表面，并在提交落定后触发 `360ms` 主题强调着陆微光（`motionSuppressed` 自动跳过停顿/微压/微光）。同步新增三项订阅卡体验优化：未触碰卡片且非刷新中时收拢隐藏定向刷新按钮（宽 0 零占位，使「上次成功」右对齐量条右缘；悬停卡片或刷新中展开且单段生效）；连续 3 个非 `ownRow` 周期窗口（如 OpenCode）压缩为单行 3 列紧凑排布（`8pt` 间距、短标签「5小时」+ tooltip 完整文案、分段量条 `13` 段等宽，5 窗口拆 `2+3`）；并在 `panelVisible && !motionSuppressed` 门控下恢复已挂载量条与百分比的轻量原位更新过渡（连续条 `0.38s` 零过冲滑动与档位色过渡、分段条增减格 `18ms` 阶梯点亮/熄灭、百分比 `0.36s` 同步过渡，保持零入场生长与零装饰循环）。
- **macOS 订阅用量卡改为并列版式，多账号与刷新失败样式重做（[T49](docs/archive/0.21.0/task/T49.json)）**：按 design/03 规则 32，每个服务改为 40pt 品牌徽章居左、额度两两并排；多账号收起时每个账号一格、显示各自用量最高的窗口（超过 4 个账号只留用量最高的 4 个），展开后账号平铺成行。刷新失败按影响范围分级：只坏一部分账号时仅标记失败账号并写明它自己的原因，整个服务失败时整段提示，至少 3 个且过半服务同时网络异常时合并为一条横幅并提供「全部重试」。旧数据的量条减淡并在标题行标注「上次成功」时间；收起条徽章放大到 20pt，失败服务带角标。判定下沉为 `BruceAppCore.SubscriptionCardPolicy`，多账号取最早成功时间改按真实时间比较（跨午夜不再选错）。Nothing 的字体、颜色与方角分段不变，Token 用量卡与 Agent 用量卡无变化。
- **请求日志页交互修订与 macOS 配置页品牌图标统一（[T47](docs/archive/0.21.0/task/T47.json)）**：按 design/14 §4.2.12 收敛请求日志页——摘要条「请求数」为唯一总数口径，移除页脚「共 N 条」、请求日志页签总数与供应商/模型页脚「共 N 个…」；页脚移除「50 条/页」选择器，固定每页 50 条并水平居中分页；Agent 筛选改为「全部 + 当前时间范围使用过的受支持 Agent 图标」行内单选胶囊（默认全部、点图标只看该 Agent、重复点击保持选中、范围切换/快照更新失效回落全部，无「未选 Agent」空态）；模型菜单只保留单箭头。同步在 `AgentBrandBadge` 增加配置页无框档（去 `seriesRing` 与 `tileBorder`）并统一 macOS 配置页徽章 18×18pt（Agent 用量 20/12/13→18、请求日志筛选/明细/汇总 18）；看板与首次引导保持原样。
- **设置中心文案消噪（[C281](docs/archive/0.21.0/change/C281.json)）**：按 coding.json 前端规则清理设置中心与标题/控件/数据重复的副标题、实现细节、营销式说明和开发向提示——通用页移除各行长说明、重复「敬请期待」与菜单栏预览口号；模型用量移除 4 张卡片副标题、探针重复形态说明并将隐私提示收敛为「仅本机分析」；模型计费摘要改为「今日费用预估」、配置卡去掉开发者操作说明、校准弹窗单位只在顶部出现一次（`单价单位：USD / 1M Tokens`）；请求日志范围行收敛为「本机会话日志 · 保留 30 天」（完整边界保留 tooltip）；订阅页去掉重复分组标题、添加服务副标题与底部长提示；授权页去掉重复标题、副标题与撤销提示（保留三条动态说明）；维护页压缩删除/导出/诊断行内说明与更新、价格表自动同步排期文案为「每 24 小时检查一次 / 同步一次」（启动 30 秒与失败静默行为不变）。同时移除与页标题重复的面包屑。新增 `tests/unit/u_settings_copy.test.mjs` 锁定已删文案不得回归，同步 `update-copy-parity` / `pricing-sync-parity` fixture 与 design/04 规则 12、design 07/09/11/12/14。
- **模型价卡更新至 2026-12-22（[C280](docs/archive/0.21.0/change/C280.json)）**：补入 Claude Fable 5.2 / Mythos 5.2（$8/$40/$0.20，Mythos 仅计费不单列）、Claude Opus 5.6（$4/$20/$0.20）与 Claude Sonnet 5.6（$2/$10/$0.10），均保留 Anthropic 缓存写入倍率 `[1.25, 2]`；`claude-sonnet-5-5` 缓存读取按 2026-10-07 官方调价修正为 $0.10；Gemini 4 Argon / Carbon 介绍价于 2026-11-30 到期，恢复标准价 $4/$20/$0.20；`config/pricing-catalog.json`（`updatedAt: 2026-12-22.1`）与 macOS 生成价卡同源更新，设计 01/04 与回归夹具同步。
- **官网 02 章数据源补充 Ollama 口径（[C279](docs/archive/0.21.0/change/C279.json)）**：仅在「02 数据源与隐私边界」补齐数据源口径——标题与双栏名录栏头改为「十一类本地会话 / 十二家云端订阅 / 11 类客户端 / 12 家服务商」，云端订阅栏说明补充 Ollama 每月额度与充值余额查询；其余章节、面板样张、订阅样例数据与脚本均不改动；设计 13 与官网契约测试（UT-website_contract-007）同步更新。
- **订阅额度配置交互统一与 StepFun 官方 API Key 迁移（[C278](docs/archive/0.21.0/change/C278.json)）**：订阅配置弹窗统一外包壳（API Key / 本机 CLI / OAuth 登录三类内容壳）、唯一账号区、当前弹窗内模态确认层与统一页脚状态机；移除服务/移除账号/CC Switch 导入/Codex 发现取消保留已填输入，保存并验证成功关闭、失败保留输入并就地报错，移除成功关闭/失败留窗重试，新添加未保存关闭回滚空条目，busy 禁用移除与账号操作；StepFun 切换官方 `GET https://api.stepfun.com/step_plan/v1/usage` 个人 API Key 在线校验与 `Credits`/`加油包 Credits` 窗口映射，旧 Oasis-Token 记录自动清理，并彻底删除网页登录视图与 Oasis 刷新链路。
- **官网看板样张对齐 380pt 收窄比例体系与极简顶栏（[C277](docs/archive/0.21.0/change/C277.json)）**：官网面板与首屏牌堆由 `440pt` 收敛至 `380pt`（牌堆自然宽 `716`，移动端缩略上限同步），卡片内距 `14/11`、卡片间距 `8`；Token 卡 Hero 数字 `44px / −0.88px`、单位 `10px`、费用 `15px`、四格细分 `9.5/12.5px` 与模型行 `112/28/56px`；订阅卡量条由 `24` 段改为 `20` 段、窗口行 `54/38/42px`；Agent 卡 14 日点阵由 `6px/2px` 改为 `5px/1.5px`、明细左缩进 `10px`；热力图改为全方角静态渲染并按 accent 透明度 `0.2–1.0` 取档（移除残留呼吸循环），移动端顶条标签改为卡片名 + Nothing；01 章文案、`website/spec` 两份规格、设计 13 与三张站点截图同步回写，`responsive-check` 顶条切换用例改用现有卡片标识。

### Removed
- **移除 Windows 版（[C324](docs/archive/0.21.0/change/C324.json)）**：Bruce 从这一版起只提供 macOS 版，Windows 版以后会重新开发。已安装的 Windows 版可以继续使用，但不再收到更新；最后一个 Windows 安装包在 v0.20.0 的发布页。共享的采集与策略接口全部保留。

### Fixed
- **应用内更新说明不再显示卡片链接（[C326](docs/archive/0.21.0/change/C326.json)）**：更新说明摘要取自本文件的条目标题，此前会带出卡片链接的原始写法，现在只保留文字。
- **切换时区不再清掉来源已读不到的历史用量（[C322](docs/archive/0.21.0/change/C322.json)）**：台账按新时区重算时，若某天的原始会话已被清理或归档，保留该天原有用量并在说明中写明天数；仍可读取的日期照常重算，月合计与日合计保持一致。
- **Codex 历史用量不再随自动压缩消失（[C323](docs/archive/0.21.0/change/C323.json)）**：Codex 会把约一周前的会话压缩为 `.jsonl.zst` 并归档，此前采集只读 `.jsonl`，这些会话对 Bruce 不可见。现在同时读取压缩与归档会话，流式解压、按会话去重；首次升级会自动补回仍在磁盘上的历史，历史很大时分多轮完成。
- **修复 AGY 切号后明确非活跃账号误报重新导入（[C300](docs/archive/0.21.0/change/C300.json)）**：按 design/02 规则 22 修订，Rust Collector 调度仅查询当前活跃账号，已知非活跃账号（`isCurrent == false` 的 `empty` 待用行）不参与调度与 `usage` 查询并保留同账号历史快照（无历史保留空行），不再计为凭据失败；macOS 看板同步按活跃账号结果汇总窗口与状态，身份未知、查询途中换号与活跃账号失败仍保持错误防护。
- **修正 AGY 设置页双池额度显示与添加账号弹窗布局（[C301](docs/archive/0.21.0/change/C301.json)）**：按 design/02 规则 21/22 修订，Google One AI 账号摘要按真实额度池（Gemini / Claude & GPT）分行对齐 `5h` 与 `每周` 完整展示四个窗口，不共用三项上限截断且缺项不补零；添加账号与重新授权表单按内容自适应定高，收紧多余留白并保留共用字段与入口。
- **修复旧同步目录导致 Google One AI 计费档位未关联（[C302](docs/archive/0.21.0/change/C302.json)）**：按 design/18 更新 `config/coding-plans.json` 同步目录版本并重新生成内置目录，旧版本同步目录拒绝加载且启用后重新识别真实目录的 `google_ai` Pro 别名与计费档位，保留手动选择与排除状态；模型计费定价图标同步使用原生分色，测试改在内存与临时目录完成。
- **修复 ChatGPT 已配置账号在冷启动及部分刷新后误显为空（[C303](docs/archive/0.21.0/change/C303.json)）**：按 design/02 规则 14/21，macOS 设置页按脱敏本地账号索引发布全部已配置账号并合并当前运行状态，覆盖冷启动与部分刷新时仅单账号状态快照的场景；移除后旧快照不复活，索引读取异常不误报未配置。
- **恢复 Google One AI 一键切号：凭据快照写回、官方 CLI 对齐与自动重启 Antigravity（[C299](docs/archive/0.21.0/change/C299.json)）**：按 design/02 规则 22（C299 修订）与 Antigravity-Manager v5.0.8 的切号方式恢复人工一键切号——账号库保存本机 OAuth 凭据快照（从 `gemini/antigravity-unified`、`gemini/antigravity` 钥匙串槽与 `~/.gemini/antigravity-cli/antigravity-oauth-token` 按邮箱读取，含嵌套 token 与 JWT 邮箱解析、启动自动补齐）；设置中心「切换」与看板 `SW-A` `⇄` 点击后经 `/usr/bin/security -i` 标准输入写回 unified/legacy 槽（保留既有 JSON 结构、凭据不进 argv、回读校验），同步 agy CLI/jetski 回退文件并清理 `credential-user-scope`，先用 `agy login --status` 复核新活跃身份（目标凭据过期/撤销或身份不符时自动回滚原双槽与文件并提示重新授权），通过后自动重启 Antigravity.app 并刷新活跃账号与配额；未收录现役凭据先 0600 暂存 `agy-login-stash.json`，失败保留 `switch_incomplete`；不写 `state.vscdb`、不硬编码 OAuth secret、不自动热切；**修复 Google One 校验入口**：服务顶栏校验按当前活跃身份与账号快照判定、「校验此账号」按本地快照完整性判定，校验失败不再停用服务（`preserveEnabled`）或清空账号列表；身份/查额继续由官方 CLI 提供（C298 的浏览器登录与共用表单保持不变）；design/02 规则 22、规则 21、§2.2、§4.1 矩阵与 design/03 规则 32、design/15 P3 同步回写。
- **修正 Google One AI 的 AGY 导入与查额边界：仅经官方 CLI 识别与查额、停用凭据切号（[C298](docs/archive/0.21.0/change/C298.json)）**：按 design/02 规则 22（C298 修订）移除 Antigravity OAuth 凭据复制、原生会话/钥匙串读写与显式切号（`GoogleOneAccountSwitchService` 退役，设置中心「切换」与看板 `SW-A` `⇄` 入口保留并统一提示在官方 Antigravity 客户端切换后重新导入）；多账号库仅保存身份元数据 `{"email"}`，所有身份与额度只经官方 `agy` CLI——能力探测 `login --help` 含 `--status` 与 `usage --help` 含 `--json`（旧版如 agy 1.3.2 提示升级并拒绝导入）、`login --status` 唯一邮箱核对、`usage --json` 解析 Gemini / Claude and GPT 两池 5h/weekly（proto3 零值缺省按 100% 已用还原）、查询前后身份校验且仅活跃账号查额、403 permission 后跳过自动刷新；设置中心与首次引导共用 `GoogleOneLoginFields` 浏览器登录表单（后台等待 `agy login` 180s，不捕获输出，成功后仅从 `login --status` 核对身份，失败/超时/取消/错号均不收录，重新授权必须匹配原账号）；design/03 规则 32 与 design/15 P3 同步回写；兼容版官方 CLI 真机验证因本机仅有 agy 1.3.2 保留为已知缺口。
- **修复 macOS Agent 用量卡未选中文件夹页签底线居中贯穿图标（[C294](docs/archive/0.21.0/change/C294.json)）**：为 `HourlyLineCard.folderTabBackground` 的 `ZStack` 补齐 `.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)`，消除未选中非悬停态 `1pt` 底线因 `.background(...)` 默认居中而横穿图标中部的渲染缺陷，并在 `NativeLifecycleHarness` 补充源码回归守卫。
- **抽离 `collector-sqlite` 基础 crate 根治 SQLite 并发 WAL 锁升级 `SQLITE_BUSY` 与迁移 TOCTOU（[C286](docs/archive/0.21.0/change/C286.json)）**：新增单一职责基础 crate `core/collector/crates/collector-sqlite`（`#![deny(unsafe_code)]`，仅依赖 `collector-secure-fs` 与工作区既有 `rusqlite`），统一提供 `open_owned_wal`（先读 `PRAGMA journal_mode` 快路径 + `DatabaseBusy`/`DatabaseLocked` 有界指数退避重试，消除并发首开非 WAL 库时 `SHARED → EXCLUSIVE` 锁升级死锁跳过 `busy_timeout`）、`open_in_memory`、`open_read_only`（统一 `SQLITE_OPEN_READ_ONLY | SQLITE_OPEN_NO_MUTEX`、禁用 `SQLITE_OPEN_URI` 与必设 `busy_timeout`）、`restrict_sidecar_files` 及 `run_immediate_migration`（有界重试获取 RAII `BEGIN IMMEDIATE` 事务并在写锁内读取 `PRAGMA user_version`）。`collector-request-log`、`collector-history` 与 `collector-local` 全部收敛复用（同步消除 `collector-history` 锁外读版本号的并发迁移 TOCTOU 与手写事务字符串），补充三处多线程 `Barrier` 并发首开/迁移压测并同步 `Cargo.lock`，design/00 §3.1 同步回写。
- **模型分布补齐 Google/Gemini 图标与冒号部署标签归一化（[C282](docs/archive/0.21.0/change/C282.json)）**：模型分布页 Gemini/Google 模型行不再退化字母字标——新增 Simple Icons `googlegemini` 图形 `gemini`（CC0-1.0），`AgentBrandPalette` 在 gpt 后登记 `gemini`/`google` 品牌徽章（白底 `#FFFFFF` + Google 蓝 `#1A73E8` + `G` 字标），并同步生成图形与对拍 fixture；`ModelNormalizer` 新增冒号部署/路由标签剥离：仅当冒号前精确命中价格目录模型名时截断（`deepseek-v4.1-flash:1214-cloud` → `deepseek-v4.1-flash`），目录外名称保持独立（`llama3:8b` / `llama3:70b` 不合并），设计 06 §4.1 同步回写。
- **价格表同步测试不再偶发失败（[C328](docs/archive/0.21.0/change/C328.json)）**：测试改为等两张表都拉取后再核对次数，应用行为不变。

### 已知限制

本版改动均通过自动化测试与界面渲染基线，但以下内容没有逐项在实机或真实账号上确认：看板与设置页各主题的悬停状态、弹出窗口与拖动手感，首次启动引导的动效，Google One AI、ChatGPT 与 CodeBuddy 的账号登录、导入和切换，以及订阅档位与计费金额的实际显示。

## [0.20.0] - 2026-12-09

### Added
- **macOS 浅色/深色模式切换自上而下柔边渐变过渡动画（[C274](docs/archive/0.20.0/change/C274.json)）**：新增 `AppearanceTransitionPolicy` 纯策略与 `AppearanceTransitionOverlay` Core Animation 合成过渡层；在菜单栏看板底栏按钮或设置中心「配色模式」切换且窗口有效明暗极性翻转时，各可见应用窗口（看板面板、设置窗口、欢迎向导）同步截取旧外观 Retina 快照并经 `18ms` 新外观首帧提交缓冲后，以单条 GPU `CABasicAnimation`（`0.42s`、三次贝塞尔 `(0.32, 0.08, 0.24, 1.0)`）驱动 `34%` 高度 smoothstep `CAGradientLayer` 遮罩自顶向下柔边扫过揭露新外观；覆层完全透传交互、连击/缩放/关窗安全取消回收、零录屏权限弹窗，严格遵循同极性跳过、`motionSuppressed` 与隐藏不播门控；`DashboardGlassPanelController` 同步改为原地刷新底板色不再拆装 `hostingController.view`；新增 `NativeLifecycleHarness` 策略、几何与真实离屏 `CAGradientLayer` 像素渲染回归用例，design/03 规则 13 / 30 同步回写。

### Changed
- **Swift 价卡/软件更新决策切换共享策略 FFI 与跨端映射收敛（[C268](docs/archive/0.20.0/change/C268.json)）**：macOS 价卡校验/防降级改经 `PricingPolicyClient` 调用共享 `pricingValidate`，软件更新可信判定、跳过恢复与本地追平改经 `UpdatePolicyClient` 调用 `updateDecide` / 新增 `updateCatchup`，删除 Swift 内的 `updatedAt` 比较、严格 SemVer / 下载域白名单与跳过版本重复实现；`updateDecide` 响应补 `newerThanLocal`，policy schemas 同步。`PolicyFFITransport` 与 `JSONValue` 下沉 `BruceOnboardingCore`。provider id 前缀归一、多账号分组展示名、状态码中文词表与采集/订阅灯色映射并入 `config/brand-registry.json` 生成链（新增 `collector-policy` 生成产物），mac / Windows viewmodel / Windows 前端 / 共享策略不再各持一份映射；`kimi2` 等未带边界后缀的 ID 不再误并到已知 provider。design/08 规则 7/9 与规则演进同步回写。
- **Rust 工作区收敛、跨模块重复实现收口与巨型模块拆分（[C269](docs/archive/0.20.0/change/C269.json)）**：不合并三份 Cargo workspace/lock（保留 collector、Windows viewmodel、Tauri 壳的独立构建图，避免 Universal 2 构建解析 Windows 壳依赖），新增 `scripts/check-cargo-lock-parity.mjs` 在 `verify-local` 锁定共享直接依赖的公共版本；Tauri 运行时由 2.11.6 升级至 **2.12.7**（`tauri-plugin-dialog` 因 2.9 要求 tauri ^2.13 而锁 2.8.0），mac 两种 feature 组合 clippy `-D warnings` 通过，Windows NSIS/updater 真机回归待在 Windows 侧完成。`file_identity` 收敛到 `cache_util` 单份；codex / dsh 缓存文件名带源根摘要，多根共用缓存目录不再互相覆盖；目录与 SQLite 权限收紧提取为 `collector-secure-fs`；时间戳解析收敛为 `collector-domain::parse_rfc3339_utc` / `parse_rfc3339_or_naive` / `parse_rfc3339_or_naive_utc`；`UsageAccumulator` 复用 `UsageContributionBuilder`；出口 Trace 解析与 IP 脱敏收敛到 `collector-provider::egress_trace`；恒 0 的 `retry_count` 指标删除、`credential_refresh_count` 按实际写回的凭据计数；`ShellExecuteW` 统一到 `platform::open_url`；欢迎向导判定统一为 `WelcomeGate`。`collector-history/src/lib.rs`、`OnboardingConfiguration.swift`、`SettingsView.swift` 与 Windows `src-tauri/src/lib.rs` 按单一职责拆分（公开 API 与命令路径不变）。design/00 §3.1 同步回写。
- **macOS Harness 迁移为 SwiftPM testTarget 并改造 verify-local（[C270](docs/archive/0.20.0/change/C270.json)）**：20 个 `*Harness` 从 `executableTarget` 迁移为 SwiftPM 标准 `testTarget`，每个 target 提供 `<Harness>Tests` XCTestCase（原 `run` 入口保留，仓库根与 Rust Collector 路径由测试进程注入），`swift test` 可一次运行全部套件并支持 `--filter <Target>Tests` 单独运行；`scripts/verify-local.sh` 改为 `swift test` 并保留漏接自检（每个 `*Harness` 必须有对应 XCTestCase），AGENTS.md 命令表与 design/00 §3.4 同步。**残余**：Harness 内部用例仍以一个 XCTest 方法承载，逐用例 `--filter` 尚未拆分为独立 XCTest 方法，记入 C270 验收记录。
- **仪表盘 Tab 顶栏精简（[C276](docs/archive/0.20.0/change/C276.json)）**：Tab 模式顶栏移除「Token 用量 / 订阅用量 / Agent 用量」页标题与 1px 分隔线，`DashboardCardID.pageTitle` 退役；右侧三枚页签图标取消最外层长方形发丝外框与容器内边距，直接以 `24×20` / 间距 `2` 平铺（顶栏内容高度 `24pt → 20pt`），选中图标变色与 ⌘1/2/3 映射不变。Windows `#hud-tabs` 同步去框并将按钮收敛 `24×20`；官网演示面板同步移除页标题与外框。design/03 规则 28 / FR-5 / 规则 18 与 design/05 同步回写。
- **仪表盘面板宽度收敛至 380pt（方案 A 精致收窄，双端对齐，[C275](docs/archive/0.20.0/change/C275.json)）**：主看板固定宽度由 `440pt` 收敛至 `380pt`（14 寸屏占宽约 25%）；macOS 在 `BruceAppCore.DashboardPanelSizingPolicy.panelWidth` 抽出唯一宽度真源，`MenuBarViews` 与 `MenuBarStatusItemController` 统一消费，卡片外边距 `8pt`、卡片内边距 `14/11pt`（内宽 `336pt`，拖拽手柄 `13pt <= 14pt` 不变式保持通过）、收起标题定宽 `76pt`；Token 用量卡 Hero Doto 调整为 `44pt`（带单行最小缩放防碰撞）+ 费用 `15pt`、四格细分等分铺满、模型名 `112pt` / 总量 `56pt`；订阅用量卡分段量条调整为 `20` 段、窗口行 `54/38/42pt`；Agent 用量卡 14 日点阵调整为 `5pt` 方格 / `1.5pt` 间距、明细名称 `80pt`。Windows 端同步 `tauri.conf.json`、`runtime_core::geometry.rs`（`380` 逻辑px）、`app.js`（20 段量条）、`styles.css`、`win-taskbar-interaction-demo.html`、`tests/fixtures/geometry-parity/cases.json` 及双端回归测试，design/03 规则 31 与 design/05 同步回写。
- **Grok Bot 升级为独立 PKCE OAuth 在线查额与自动刷新（[T40](docs/archive/0.20.0/task/T40.json)）**：彻底替换 T39 读取 Grok Bot 本机缓存分片（`sand-client-persistence`）的方案，不再需要启动 Grok Bot 客户端。macOS 与 Windows 设置页统一提供「登录新账号」独立 PKCE 浏览器 OAuth 授权流程（`cursor.com/loginDeepControl` + `api2.cursor.sh/auth/poll`，支持多账号与 T18 重命名，Windows 侧 `verifier` 仅留存后端内存）；共享 Collector 改用 `POST https://cursor.com/api/dashboard/get-sand-usage-status`（基于访问令牌 JWT `sub` 派生 `WorkosCursorSessionToken` Cookie，天然无需桌面端 `x-cursor-checksum`），支持到期前主动续期与 401/403 单次自动刷新（`POST https://api2.cursor.sh/oauth/token`）并通过 `credentialUpdates` 写回两端凭据存储；恢复 Grok Bot 的网络出口国家校验接入；仍严禁读取客户端 `sand-secrets.json`、系统钥匙串或浏览器 Cookie；T39 遗留的纯账号绑定记录在采集侧跳过并在设置页显式提示重新登录（同账号重登原位升级并保留自定义名称）。

### Fixed
- **跨平台构建与回环代理测试加固（C269）**：`collector-secure-fs` 在非 unix 平台不再导入未使用的 `std::fs`，修复 Windows `cargo clippy -D warnings`；macOS 回环代理测试在 `accept` 后显式恢复阻塞模式，消除 CI 高负载下 `WouldBlock` 偶发失败。

## [0.19.0] - 2026-11-26

### Added
- **Grok Bot 订阅周用量（[T39](docs/archive/0.19.0/task/T39.json)）**：共享 Collector 新增 `grok-bot` Provider，只读 Grok Bot 客户端本机缓存的周用量读数（`sand-client-persistence` 分片，schemaVersion 3），不发起网络请求、不读取加密会话与钥匙串（原客户端接口方案在 macOS 上必然触发「Grok Bot Safe Storage」钥匙串授权弹窗，经维护者改定）。X Subscription 统一套餐显示「共享每周用量」、旧版套餐显示「Grok Bot 每周用量」，带重置倒计时与套餐名；无内含额度、团队/企业池、试用期、读数早于本周期重置时显示空态，格式漂移按失败处理，读数超过 30 分钟未被客户端刷新标为陈旧。macOS 与 Windows 设置页新增「连接当前账号 / 重新连接」：只绑定客户端当前登录账号（服务 ID 为账号标识的 SHA-256 前缀，原始标识不进 artifact），客户端切换到其他账号时停止展示并提示重新连接；共享回填策略新增 `accountMismatch` 失败类型，该类失败不借用旧读数。两端仪表盘周窗口统一显示「每周」（artifact 保留共享池 `weekly_shared` 与旧版 `weekly` 语义），品牌徽章使用 Grok Bot 专属白色球形图标（Nothing 深色主题保持纯白 `#FFFFFF`）；macOS 定向刷新补齐 `context.home`，本机分片读取对客户端 `.tmp` 替换窗口做 15ms/40ms 有界短重试；Grok Bot 不经出站，出口保护设置不列出该 Provider。
- **Antigravity 本机用量源接入（第 11 个 Agent，T34）**：collector 新增 `antigravity` 源，统一扫描 CLI `~/.gemini/antigravity-cli/brain` 与 IDE `~/.gemini/antigravity/brain`；同 session 跨根按 `step_index` 合并、同 step 后写覆盖；`PLANNER_RESPONSE + DONE + 任一 Token>0` 才计量，input 不含缓存、output 已含思考、cache_write 单列；从 `Model Selection` 事件继承模型并归一化为基础 ID，Orchestrator/未知模型记 `unknown`；新增按文件 mtime/size 缓存与「CLI 旧版无 Token」可见说明；mac/Windows 增加品牌图标（官方 App 图标，指示性识别）、Sky 系列色与 Nothing 档位，欢迎向导探测双根。
- **请求日志页补齐速度列、自动刷新与 ZCode 明细（C248）**：实机验收后新增「速度」列，按 cc-switch 会话日志估算口径 `output ÷ 总耗时`（`output ≥ 200` 且 `总耗时 ≥ 1000ms`，显示 `≈N/s`；Antigravity 原生库提供总耗时，Claude/Codex 无计时显示「—」），详情 Sheet 增加性能段；模型列/详情/模型用量在归一化失败时回退展示原始标签（如 `Orchestrator (Neon)`），两者皆缺才显示「未标注模型」；补入 ZCode 逐请求行（扫描时只读查询本机 `model_usage` 近 30 天，按 rowid 生成稳定键，读取失败仅丢明细）；Agent 筛选改为自定义 popover 并显示品牌徽章，默认只勾选今日有用量的受支持 Agent、用户改选后不再自动覆盖，「全部 Agent」重复点击保持全选；表格列距调整为 6px，费用与工程不再相连；页面监听 agent-usage artifact 更新（250ms 防抖）并每 30s 兜底查询；后台刷新不清空/重建整表，只对新增请求行做强调色高亮并在 1.8s 后淡出，仅第 1 页自动刷新，保留筛选与页码。
- **模型价卡补入 Gemini 3.5–4 与 GPT-6.2（C248）**：按 cc-switch 2026-11 价表补入 Gemini 4 Argon / Carbon / Hydrogen / Neon、Gemini 3.8 / 3.7 / 3.6 / 3.5 Flash（含 3.5 Flash Lite）与 GPT-6.2 Sol / Astra、GPT-6 Astra；同步生成 macOS 内置价卡，采集端计费与设置页价卡同源。
- **请求粒度用量台账（T35–T38）**：新增独立 `request-log-v1.sqlite` 与 `collector-request-log` crate（schema v1、30 天保留、幂等 upsert、费用落库、筛选分页与 distinct models），不混入不可再生的 usage-history 台账；Claude Code / Codex / Antigravity 在现有观测流旁路产出 `RequestRecord`，复用原 dedupe key/step 键，无第二次会话解析；Bridge 新增 `module=request-log` 只读查询（31 天范围、分页/Agent/模型/状态校验），请求库故障仅输出信息级 `LOCAL_REQUEST_LOG_UNAVAILABLE`；mac 设置侧栏新增「请求日志」一级分类，落地摘要条 + 8 列表格 + 居中详情 Sheet（Agent 18px 品牌徽章、菜单 16px、Sheet 18px，含复制 request id、空/加载/错误态）。
- **Windows 端对齐网络出口国家校验、请求日志与采集隔离（[C264](docs/archive/0.19.0/change/C264.json)）**：设置页新增「网络出口国家校验」卡（国家组、本机回环代理端口、Provider 归属、经 Cloudflare Trace 脱敏回显的测试线路与解散），仪表盘阻断态显示单行问题卡与快照保护；设置侧栏新增「请求日志」页（今日 / 近 7 天 / 近 30 天、Agent 与模型筛选、汇总、分页与行详情）；采集改为租约 + 105s 看门狗，卡死线程不再锁死后续刷新，全量刷新遇定向 / 局部采集在途时排队等待；写快照前轮换 `snapshot.previous.json`，主文件损坏自动回退；采集超时预算对齐 mac 10s / 90s；锁屏期间抑制外部额度查询，睡眠唤醒 60s 去重。Windows 真机验收待完成。

### Changed
- **界面风格产品级收敛为 Nothing（[C271](docs/archive/0.19.0/change/C271.json)）**：经典（高斯云母）与液态玻璃产品级退役，mac 设置「界面风格」改为静态 `Nothing` + 禁用态「更多界面风格敬请期待」，旧 `classic` / `liquidGlass` / `glassStyle` 偏好加载后迁移为 Nothing；`NSGlassEffectView` / `NSVisualEffectView`、材质矩阵与视图内经典/液态玻璃渲染分支已删除，看板收敛为 Nothing 单路径。Windows 看板固定 `theme-nothing`，设置主题下拉与首次启动向导的风格选项退役为静态 Nothing + 「敬请期待」，旧 `theme` 值在加载侧迁移。Tab 模式顶栏按方案 B 增加「Bruce │ 当前页标题」，三张卡在 Tab 模式移除卡内标题行（栈模式不变）；Token 用量卡 Hero 数字增加静态双层 accent 辉光（无动画）。官网同步只展示 Nothing 单色平面，移除三材质样张、主题切换与相关宣传（不设「敬请期待」占位）。**破坏性**：经典 / 液态玻璃不可再选择或恢复；降级到 0.18.x 仍可读到旧设置，但新版本不再渲染这两种风格。
- **采集引擎热路径减负（[C260](docs/archive/0.19.0/change/C260.json)）**：历史台账改 `BETWEEN` 批量查询；Bridge 单次解析并为 Windows 提供强类型入口；回环代理按端口复用连接；稳态零写——jsonl manifest 仅在集合变化时落盘、内容一致的历史天跳过重写、请求日志在来源缓存与计价指纹均未变时跳过 30 天全量重放（指纹含计价逻辑探针，升级后计价代码变化会自动重放一次）、ZCode 请求行按库签名侧缓存；出口探针先于网络并发配额执行。
- **macOS 主线程减负（[C261](docs/archive/0.19.0/change/C261.json)）**：解码与工作台分析缓存改按单调 `artifactRevision` 判等，publish 直接交回已校验对象免二次解码；快照与元数据落盘（含 fsync）迁入后台串行队列，清理快照缓存与之同队列串行；SQLiteSchemaProbe 合并为单次 sqlite3 调用；菜单栏刷新动效帧只重绘图像；品牌图形 CGPath 与图标负缓存、模型目录键索引。
- **Windows 热路径 I/O 缓存与看板状态保活（[C262](docs/archive/0.19.0/change/C262.json)）**：设置 / 凭据 / 活动价卡 / 面板视图模型进程内缓存（按文件戳与代数失效），检查更新复用同一次清单响应；设置页去掉无效与重复 IPC；后台刷新保留卡片折叠、所选月份与展开态；跨窗口设置深链改为命令参数 + 事件，不再轮询 localStorage。
- **跨端单一事实源收敛（首批，[C263](docs/archive/0.19.0/change/C263.json)）**：`config/brand-registry.json` 代码生成三端 Nothing 色阶与 Agent 档位（修正 Windows 浅色杏色阶与 UTF-8 FNV-1a 漂移），删除 app.js 内联品牌图形；mac 三个策略客户端统一经 `PolicyFFITransport` 并做 C ABI 版本握手；`collector-policy` 新增价卡校验 / 防降级与软件更新纯决策（`pricingValidate` / `updateDecide`），Windows 价卡同步仅接受 HTTPS、更新严格三段 SemVer 与 github.com 下载白名单、安装失败提示保留到下一次操作。Swift 侧切换拆出 [C268](docs/archive/0.20.0/change/C268.json)。
- **依赖与死代码治理（首批，[C265](docs/archive/0.19.0/change/C265.json)）**：三份 Cargo manifest 去掉 `=` 精确钉版（版本仍由各自 Cargo.lock 锁定，tauri 保持 2.11.6）；删除 collector-credential 主机读取层、Windows 不可达命令与跨端死链（约 540 行）；`default_cache_root` 下沉 collector-domain，src-tauri 不再依赖 collector-local；基准工具退出生产二进制；collector-local 的 JSON 缓存统一经 `cache_util` 原子写。锁收敛、巨型模块拆分与重复实现收口拆出 [C269](docs/archive/0.20.0/change/C269.json)。
- **Schema 契约、Universal 2 打包与 CI（[C266](docs/archive/0.19.0/change/C266.json)）**：schemas 补齐 request-log 模块、context / 凭据字段、`runtime` 诊断分类与 `alertDecide`，由 `schema_contract.rs` 锁定；Preview / Release 共用 Universal 2 构建并断言双架构切片；打包产物统一收口 `local/dist/`；CI release 作业复用构建产物（tar 保留可执行位、解包前建目录并由流水线契约测试锁定），不再整轮重编；删除孤儿脚本。Harness 迁移 testTarget 拆出 [C270](docs/archive/0.20.0/change/C270.json)。
- **官网数据同步与仓库整理（[C267](docs/archive/0.19.0/change/C267.json)）**：官网同步 11 Agents / 11 Providers（补 Antigravity、Grok Bot，修正 Kimi 路径与 StepFun 计费类型）并开放 Windows 安装包下载，契约测试同步；km 产物（`.cards` / `.staging`）按维护者口径继续入库（TD-013 关闭）；清理 3 个无引用的 Windows 预览 demo。

### Fixed
- **请求日志重放跳过改用请求行内容签名（[C273](docs/archive/0.19.0/change/C273.json)）**：C272 之后 Windows CI 仍偶发失败，失败信息中的重放标记与本地完全一致，根因是 `request_log_sources_changed(scan_stats)` 把共享缓存目录上的瞬时读取失败 / 校验失败 / 删除误判为「来源已变化」。现 `source_signature` 改为逐请求行哈希 key / 时间 / 模型 / 工程 / 5 组 Token / 保真度 / 耗时（标记 schema 1→2，升级后重放一次），跳过判定只看内容签名与价卡指纹，不再依赖缓存事件计数；新增「行数不变但内容变化必须重放」回归用例，缓存噪声不再触发无谓重放。
- **请求日志重放标记读写加固（[C272](docs/archive/0.19.0/change/C272.json)）**：重放标记改为同目录临时文件 + `rename` 原子替换，读写遇 Windows Defender / 索引器瞬时占用时最多重试 3 次（15ms 退避，`NotFound` 立即判定），修复 Windows CI 上 `request_log_rows_are_idempotent_and_keep_aggregate_parity` 偶发失败（重放跳过指标 0≠1）；标记仍为性能提示，最终失败只导致下一轮重放，不产生诊断或数据错误。
- **请求日志模块评审收紧（[C249](docs/archive/0.19.0/change/C249.json)）**：
  - **查询调度**：Mac 请求日志页原以 `guard !isLoading` 丢弃并发查询，后台 30s / artifact 刷新进行中切换 Agent、模型、页码或页大小时新查询被静默丢弃，界面显示新筛选而表格仍是旧数据；改为按代次后发先至——用户查询总会发出并使旧结果作废，后台刷新在忙时跳过；总量收缩使当前页越界时回到最后一页再查。视图模型下沉到 `BruceAppCore`，`RequestLogHarness` 覆盖后发先至、忙时跳过与越界回退。
  - **模型菜单**：collector 的 `models` 改为不含模型条件的分面候选，选中模型后菜单不再只剩一项；计数与汇总合并为一次聚合查询；空库响应同样返回零值 `summary` 与空 `models`。
  - **写放大**：请求库 upsert 增加与合并规则逐项对应的 `WHERE` 守卫，重放未变行不再重写；本机 6.4 万行实测每轮刷新由 267–287 ms、约 3.9 MB WAL 降为 120–166 ms、0 行写入。
  - **来源范围**：新增 `REQUEST_LOG_AGENT_IDS`（Claude Code / Codex / Antigravity / ZCode）作为落库与查询 `agentIds` 的唯一门槛，CodeBuddy / DSH 不再写入 UI 不可见的请求行；Mac 支持集与之由 `tests/fixtures/bridge/request-log-agents.json` 双端锁定。
  - **ZCode 与请求键**：ZCode 聚合与请求行共用同一 Token 归一化与行映射（不再另写一套），请求行上限改为每源 5 万条；Codex / ZCode / Antigravity 请求键收敛为同一 helper，金值测试锁定已落库键不变。
  - **截断与可观测**：所有来源（含 ZCode）共用 `RequestRowCollector`，缓冲满时按时间压缩到最新 5 万条（不再按到达顺序丢弃较新行）并精确计数；首批来源有截断时给出 `LOCAL_SOURCE_NOTICE`「未记录较早的 N 条」；写入 / 清理 / 截断数量与合并耗时进入 collector 指标（`BRUCE_COLLECTOR_METRICS_PATH`）。
  - **空闲清理**：本轮没有首批来源请求行时，已存在的请求库照常清理 30 天前明细（不存在则不创建）。
  - **计价**：`pricing_model` 改记实际命中的价卡键（新增 `PricingTable::resolve_with_key`，与 `resolve` 同一匹配）并经 `pricingModel` 回传，详情 Sheet「计价模型」显示命中键、未命中显示「未计价」；重放行覆盖库内 Token 时费用随当前价卡重算（涨价、降价、改为未计价都跟随），与聚合 artifact 同口径，取代原「价格变更不回改历史行」。
  - **设计回写**：design/14 修正首批来源、合并与计价细则、查询路径、`models` 语义与可观测口径，§4.3 改为已实现并列出残余说明。
- **Windows CI 请求日志测试隔离（[C250](docs/archive/0.19.0/change/C250.json)）**：Windows 上 `resolve_request_log_path` 固定解析到 `%LOCALAPPDATA%\Bruce`，采集用例与 bridge 空库用例此前未注入 `paths.request_log_db`，`cargo test` 会把夹具请求行写进 runner/开发机的真实请求库，并使空库用例随后读到已存在的库而断言 `notice` 失败（CI run 44673267017）；现统一注入临时路径覆盖，bridge 用例显式指向不存在的库，产品路径解析与查询行为不变。
- **Windows 导出 ACL、预警死锁与设置并发写（[C251](docs/archive/0.19.0/change/C251.json)）**：导出 CSV / JSON / 诊断不再改写用户所选目录的 ACL（原会关闭继承并剥离 SYSTEM / Administrators）；应用私有目录 ACL 每进程只施放一次；预警投递前释放快照锁，消除与主线程的 AB-BA 死锁；清理用量缓存同步清空内存快照；settings.json 读改写进程内串行，设置页保存保留后台写入的同步 / 检查时间，看板排序基于最新设置；Agent 卡内连点刷新合并为一次后续执行。
- **Windows 凭据存储修复与加固（[C252](docs/archive/0.19.0/change/C252.json)）**：Codex 设备码登录写入与存储校验一致的过期时间；畸形历史账号原样保留且不阻断其他 Provider 写入；凭据文件改为 DPAPI 加密存储，旧明文文件启动时一次性迁移；智谱 / StepFun 域名与 Cookie 校验改为 https + 精确后缀匹配；StepFun 登录轮询移出主线程；claude_local 过期时间统一单位。**破坏性**：迁移为密文后，降级到 0.18.x 及更早版本会无法读取并在下次保存时覆盖已存凭据，降级需重新连接订阅。
- **采集器计费正确性（[C253](docs/archive/0.19.0/change/C253.json)）**：解析期间文件被追加时不写回缓存，追加段不再被重复计费；空或仅前缀的模型名不再命中价卡；动态注入的峰谷 / 长上下文分档按请求生效；$0 价卡模型按已计价处理；Codex 回退去重键补回 cache_creation。
- **Provider 额度重试与解析（[C254](docs/archive/0.19.0/change/C254.json)）**：额度重试遵守本地用量与能力门禁；ClinePass 阈值为空不再判为已授权；Claude / StepFun 主动刷新失败后不再二次刷新；VolcEngine 限流短路候选重试、空 Coding Plan 回退 AFP；Kimi 负剩余量钳位、StepFun 非正重置时间视为无；直连请求不再跟随重定向；时间戳解析接受小数并饱和极值。
- **macOS 进程探针与凭据并发（[C255](docs/archive/0.19.0/change/C255.json)）**：探针超时 / 取消后的 SIGTERM 宽限等待不再空转占满 CPU，只对有效 pid 发 SIGKILL；Claude 钥匙串读取与诊断打包移出主线程并并发排空管道；Codex 刷新在途时断开或重新登录的账号不会被迟到结果复活或覆盖；凭据文件 I/O 错误不再被当作损坏挪走，`.bak` 0600 原子写；StepFun 登录窗改为非持久化存储并精确校验域名；移除 Codex 真正清空配置。`.claudeCLI` 外部源门禁按 C060 设计保持不变。
- **macOS 运行时生命周期与调度器（[C256](docs/archive/0.19.0/change/C256.json)）**：全局热键随监视器释放反注册；CollectorRunner 的 stdin 写入移出主线程、输出有界读取；调度器挂起期间不覆盖用户开关与新意图，启用中的模块首次刷新被取消后可再次调度，stop 取消在途任务；价卡自动同步在途时不再并发手动同步且不显示同步中，大小写重复的模型名不再崩溃；取消更新下载后等在途写入退出再清理暂存；退出时停止更新与价卡同步；请求日志查询传播取消；玻璃面板补 addChild。
- **SQLite 并发与 FFI 边界（[C257](docs/archive/0.19.0/change/C257.json)）**：请求库写入改为 IMMEDIATE 事务、查询在同一读快照内完成；外部只读库补 busy_timeout，含 `?` / `#` 的路径不再按 URI 解析；ZCode 扫描透传取消；Mach CPU 时间按 timebase 换算；策略 FFI 先校验长度再解引用。
- **Antigravity 扫描与缓存（[C258](docs/archive/0.19.0/change/C258.json)）**：只存在一个根时不再报会话读取失败；只有 DONE 的 planner step 计为完成；空行不计畸形；缓存身份纳入时区 / 设备 / inode 并回收过期缓存；第二个根的原生库同样生效；热路径减少重复克隆与全表扫描。
- **Windows 界面缺陷与 Widget 转义（[C259](docs/archive/0.19.0/change/C259.json)）**：预警弹窗恢复品牌图标；价卡搜索只重绘表格、输入不丢焦点；欢迎页去掉破图并同步双端文案；关闭服务弹窗停止 Codex 轮询，连点移除只保留一个确认框，引导外链经系统浏览器打开；价格加载失败回退为空列表；无订阅时 Ctrl+2 可用；Widget 横轴日期转义、颜色表不再命中原型键。

## [0.18.0] - 2026-11-18

### Added
- **官网首屏牌堆手机端适配：三档响应式与纵向缩略叠放 (T33)**：
  - **三档断点**：`>1100px` 右侧横向三卡；`721–1100px` 保留三卡并整堆等比缩放（不再在 1100px 砍成单卡）；`≤720px` 三张纵向缩略叠放（当前卡展开、其余两张留顶条，点顶条切换），牌堆移到标题之后、导语之前，手机首屏可见；
  - **缩放与高度**：用定宽占位容器 + `transform: scale()` 替换非标准 `zoom`，移除固定 1004px 高度，统一由 `layoutDeck()` 按面板实测内容计算，修掉窄→宽 resize 后约 186px 死区；01 章看板卡同步适配，粗指针放大面板 tab 热区，热力图日期提示补点按显示、点空白关闭；
  - **窄屏细节**：`≤1100px` 放宽导语行宽；`≤360px` 双 CTA 改为整行堆叠，320px 不再裁切；
  - **验证**：新增 `website/tools/responsive-check.mjs`（本地工具、不入构建），Chromium + WebKit 在 320–1440 共 124 项断言；同步更新 `site-hero.png` / `site-mobile.png` 截图与 design/13 基线。

### Changed
- **官网顶栏右上角增加个人 GitHub Pages 图标链接 ([C247](docs/archive/0.18.0/change/C247.json))**：在版本徽标与仓库「GitHub ↗」文本链接之后新增 GitHub 图形图标链接，指向 `https://4eversivan.github.io/`，新窗口打开并带 `aria-label`/`title` 明示去向；图标采用 `currentColor` 内联 SVG，浅色与 04 章深色顶栏分别设置常态/悬停色，24pt 命中区不改变既有顶栏排布；新增 `UT-website-005` 契约断言，设计 13 §3.9 同步登记。
- **订阅刷新失败统一为段内问题卡并按 failureKind 输出人话标题（macOS）([C246](docs/archive/0.18.0/change/C246.json))**：
  - **现象**：订阅额度刷新失败时，macOS 仪表盘只在 provider 段最底部（多账号在账号子卡底部）输出一行 10pt 橙色小字，与出口 IP 校验不通过时的段内问题卡（图标 + 人话标题 + 说明 + 去设置/重测）形态不一致，失败原因靠下且无可操作入口；
  - **改法**：抽取通用 `ProviderIssueCard`，出口阻断与刷新失败共用同一单行问题卡（段头下方、正文之上），右侧「去设置 / 重试」；标题按 `failureKind` 映射为凭据失效 / 网络异常 / 请求被限流 / 服务端异常 / 数据格式异常 / 凭据读取失败 / 凭据存储异常 / 权限不足 / 登录已失效（缺省「刷新失败」），单账号 detail 为去掉「查询失败: 」前缀的原因，多账号聚合为「N/M 个账号刷新失败」并逐账号写入 tooltip；出口阻断优先，`status=empty` 不升级为问题卡；删除账号子卡底部错误小字；
  - **验证**：`PanelViewModelMapper` 新增 `failureIssue` 视图模型（含失败类型优先级与原因清洗纯策略），`PanelViewModelHarness` 新增单账号/多账号/出口优先/empty/标题表驱动用例（72 项全过），`PanelParityHarness` 五份对拍无 golden 变更；design/02 新增规则 17。
- **官方网站版式精修、去 AI 腔重构与连续动效编排 ([C244](docs/archive/0.18.0/change/C244.json))**：
  - **视觉纠偏与 1:1 状态条补齐**：提高桌面叠放态液态玻璃磨砂底板不透明度并清除叠牌半透明系数，消除底层 Nothing 数字透印重影；允许桌面点击后排卡片或底部主题切换条物理发牌前置；移除 Nothing 热力图图例行内绿色，改为 CSS 与琥珀色阶联动；按 `system-spec.md §1.3` 补充首屏及 01 章联动的 22pt 菜单栏配额环与实时状态条；02 章补充「本机会话只读扫描（10）」与「云端订阅额度查询（10）」双栏明细。
  - **去 AI 腔版式与样式表整理**：重写平实克制的工程事实文案与台账分栏章节头，清理对称口号、机翻隐喻、页脚自报纸色文字与装饰 Emoji；合并清理 `base.css` 与 `site.css` 历史冗余覆盖，修正混排拉丁字距与 `.skip-link` 越界显露。
  - **连续动效与持久化骨架**：引入 `--ease-silk` 与 `--ease-morph` 曲线，将首屏叠牌改为 `slotOrder` 物理发牌与切换器滑动指示器，01 章升级为双向层叠切换、量条/曲线渐进绘制与手风琴高度 RAF 跟踪，03 章补齐热力图波纹、台账滚入与滑动浮标，04/05 章重构为持久化 DOM 骨架 + `0fr↔1fr` 抽屉、弹窗缩放显隐、KPI 滚动插值与 120fps 原地十字准星（全部遵循 `prefers-reduced-motion: reduce`）。
  - **文档与测试**：同步更新 `docs/devel/design/13-官方网站.md`、`site-{hero,panel,install,mobile}.png` 四张截图，并新增 `tests/unit/u_website_contract.test.mjs`（`UT-website-001..004`）接入顶层单元测试。
- **顶层 `tests/unit` 契约测试接入本地门禁 ([C242](docs/archive/0.18.0/change/C242.json))**：`verify-local.sh` 新增 `node --test tests/unit/*.test.mjs`（22 项 artifact / 定价 / provider 品牌 / 额度策略契约，此前门禁与 CI 均未运行），运行前自检 `tests/unit` 下没有未被通配命中的测试文件；`tests/benchmark/` 定位为手动基准、不进门禁，产物由 `tests/tmp/` 改写到 `local/bench/`；设计 00 §3.4、AGENTS.md 命令表与 `tests/docs/README.md` 同步。
- **Token 用量卡收起态改用方案 A4 摘要（双端）([C235](docs/archive/0.18.0/change/C235.json))**：
  - **收起态右侧重排**：移除近 7 天迷你热力条（`collapsedWeekLevels` / `.mini-week`），保留左侧 17pt 今日总 Token；右侧主行显示「命中 XX% | ≈ ¥XX.XX」（缺值展示暗淡 `—`），次行以 `·` 分隔展示「较昨日 ↑N%/↓N%/持平 · 省 ¥XX.XX · 本月 XXX」，无数据子项自动省略，全空时整行隐藏；
  - **数据与视图契约**：新增 `UsageCollapsedSummary`（Rust `usage::make_collapsed_summary` 与 Swift `PanelViewModelMapper.makeCollapsedSummary` 1:1 对齐），`dailyModels` 仅累加今日缓存省费，`PanelFormat.cnyText` 拆为 `costText` 与省费文案共享格式器；
  - **验证与对拍**：更新 design/03 规则 15 / 新增规则 26、`PanelViewModelHarness`、`PanelParityHarness`（刷新三份 `agent-usage-*.panel.json`）、Rust `fixture_parity` 与 Windows 前端 DOM/CSS 用例。
- **看板只保留基础动效（双端）([C233](docs/archive/0.18.0/change/C233.json))**：
  - **背景**：看板动效过于复杂、部分场景卡顿；保留面板开合、卡片收放高度、Tab 定向滑动与刷新旋转，移除装饰性动效；
  - **标题不再移动**：收起态拖拽手柄移入卡片左边距，不再占标题行宽度，标题在收起 / 展开两态同一位置；收起摘要与状态件直接换位，不再接力淡入；
  - **数值直接落终值**：额度条、Nothing 分段、百分比与余额数字刷新后一步到位，移除弹簧滑动、右缘高光、扫光、入场生长与数字滚动；mac 删除 `MeterMotionPolicy`，Windows 删除渲染后补间层 `motion.js`；
  - **循环动画退役**：Nothing Hero 数字呼吸、顶部状态灯刷新脉冲、14 日柱逐列生长移除，状态灯刷新态保留静态光晕；
  - **回归守卫**：`NativeLifecycleHarness` 断言手柄不超过卡片左边距并以源码守卫拦截退役动效回流，Windows 前端测试新增对应断言；design/03 规则 11 / 13、design/05 规则 34 同步改写。

### Removed
- **移除重复跟踪的 `tests/benchmarks/` 历史基线 ([C243](docs/archive/0.18.0/change/C243.json))**：4 个 JSON 基线在测试目录重组时已落到 `tests/fixtures/legacy_benchmark_baselines/`，旧目录副本逐字节相同且无脚本读取，删除前再次 `cmp` 确认后以 `git rm` 移除，保留位置的 4 个文件 SHA-256 不变；`tests/docs/README.md` 迁移说明补注旧路径去向。

### Fixed
- **官网全站强制开启动画并移除首屏底部冗余切换按钮 ([C245](docs/archive/0.18.0/change/C245.json))**：
  - **强制开启动效**：移除 `website/css/{base,panel,site,settings}.css` 全部 `prefers-reduced-motion` 媒体查询（包括 `base.css` 全局 `0.001ms` 压缩与 `[data-reveal]` 禁用）以及 `website/js/{panel,site,analysis}.js` 中 14 处 `reduceMq` 跳过守卫，即使宿主机关闭系统动画仍完整播放全部过渡与动画；
  - **精简首屏底部栏**：移除 Hero 叠牌底部的三枚材质切换按钮及对应 `.deck-switcher__glider` / `syncSwitcher()` 冗余逻辑，保留极简细线与“点击任意面板提至前景 · 样例数据”提示，桌面端直接点击叠放面板即可切卡；
  - **验证与文档**：新增 `UT-website-002`/`004` 回归断言，在 Chromium `reducedMotion: "reduce"` 模拟与双内核响应式（320–1440px）全测通过；同步更新 `docs/devel/design/13-官方网站.md` 与 `docs/assets/screenshots/site-hero.png`。
- **「专用代理需要认证」不再按瞬态失败自动退避重试 ([C241](docs/archive/0.18.0/change/C241.json))**：
  - **现象**：探测层认定代理需认证重试无意义（不改用备用信标），但策略层与 mac 调度器的瞬态集合仍包含 `EGRESS_PROXY_AUTH`，一个必须由用户改配置才能恢复的问题仍触发 90/180/300 秒三次提前唤醒与重查，且不写 `quotaAttemptedAt`；
  - **修复**：`EGRESS_PROXY_AUTH` 移出 collector-policy `TRANSIENT_EGRESS_REASONS` 与 mac `EgressAlertEvaluator.transientProbeReasons`，与配置无效同类：写尝试时间戳、清除退避字段，按正常间隔或手动刷新重查；徽标「代理需认证」与阻断语义不变；
  - **验证**：新增策略层用例、`RefreshSchedulerHarness` 代理需认证不缩短周期用例，以及读取 `quota.rs` 字面量与 Swift 集合比对的一致性源码守卫（人为制造漂移时实测失败）；本机 407 回环端口实测：写 `quotaAttemptedAt`、无 `egressRetryAt`，按 3 分钟下限重查。
- **Token 用量卡收起态「本月」不再把上月总量当成本月（双端）([C240](docs/archive/0.18.0/change/C240.json))**：
  - **现象**：C235 收起态摘要取月份列表末位作为「本月」，而列表只含有数据的月份；月初当月尚无用量（或隔月未使用）时，上一个有数据月份的整月总量被标为「本月」；
  - **修复**：mac `PanelViewModelMapper` 与 Windows `usage.rs` 按注入 `now` 所在本地月份（`yyyy-MM`）匹配月份键，当月无数据时为空、次行省略该段；展开态月度柱与半年汇总不变；
  - **验证**：双端新增「当月无数据 / 当月有数据 / 跨年」用例（修复前两端均输出 11 月总量 311K），`PanelParityHarness` 三份对拍快照无需更新；design/03 规则 26 同步改写。
- **出口探测把真实超时误报为「专用代理不可达」 ([C239](docs/archive/0.18.0/change/C239.json))**：
  - **现象**：ureq 把读超时包成 `ErrorKind::Io`，C236 的分类把它与连接失败一并归为 `EGRESS_PROXY_UNREACHABLE`；代理正常、信标偶发超时（C236 立项场景）时看板显示「代理不可达」，把排查引向错误方向，`EGRESS_PROBE_TIMEOUT` 几乎不可达；出口放行后的额度接口超时也被记成「专用代理连接失败」；
  - **修复**：专用代理传输分类前沿错误 `source` 链查找 `io::Error`，`TimedOut` / `WouldBlock` 保留 `PROVIDER_TRANSPORT_ERROR`（探测层主备两次都超时即 `EGRESS_PROBE_TIMEOUT`，放行后的额度超时不再带 `EGRESS_*` 代码）；连接被拒、DNS、CONNECT 非 2xx、TLS 失败仍为代理不可达，407 仍为代理需认证；直连查额错误码不变；
  - **验证**：回环监听器覆盖「接受后不应答 / 407 / 502」与放行后额度超时，修复前「不应答」两例实测为 `EGRESS_PROXY_UNREACHABLE`；Release collector 经不应答端口实测 `EGRESS_PROBE_TIMEOUT`、未监听端口仍为 `EGRESS_PROXY_UNREACHABLE`；经本机专用代理单独请求备用信标 `1.1.1.1` 一次：200、`loc=US`、证书校验通过。
- **瞬态出口探测退避耗尽后未回到正常刷新节奏 ([C238](docs/archive/0.18.0/change/C238.json))**：
  - **现象**：三次退避（90/180/300 秒）耗尽后，门禁对无 `egressRetryAt` 的瞬态失败每轮都判 due，且瞬态失败从不写 `quotaAttemptedAt`、没有时间锚；刷新间隔设为 1 分钟时会每分钟重查该 provider 的全部账号，绕过 3 分钟自动查额下限（被 C237 掩盖，C237 修复后立即暴露）；
  - **修复**：档位耗尽的那次及之后的瞬态失败按普通失败写入 `quotaAttemptedAt` 并保留 `egressRetryCount`；门禁只对未耗尽的瞬态失败走退避分支，耗尽态回到正常新鲜度门禁，手动刷新与窗口边界仍可强制重查，旧 artifact 缺字段仍补排；回填对耗尽态不再补排首档退避；窗口边界强制重查改以快照与最近一次尝试中较晚者为锚，失败的 windows 类 service（如 Claude / Codex）在边界之后只重查一次，不再每轮重查；
  - **验证**：新增耗尽态间隔门禁、强制刷新、旧 artifact 补排、耗尽写时间戳 / 恢复清除用例与 `RefreshSchedulerHarness` 耗尽后回到正常间隔用例；Release collector 指向未监听端口、间隔 1 分钟实测：90/180/300 秒三次重试后每 180 秒探测一次。
- **瞬态出口探测失败的重试次数跨轮次不累计 ([C237](docs/archive/0.18.0/change/C237.json))**：
  - **现象**：C236 的 90/180/300 秒退避依赖 `egressRetryCount` 逐轮递增，但整轮回填与 mac 定向刷新都用 Collector 本轮新产出的 service 对象标注，计数每轮都从 0 起算，恒为 1——专用代理持续不可用时每约 90 秒提前唤醒并重查一次，永不升档、永不停止，同 provider 其余账号也随之低于 3 分钟自动查额下限；
  - **修复**：`collector-policy` 新增退避计数继承：仅当上一份与本轮都是瞬态出口阻断时按 service ID 继承计数，成功或转为非瞬态阻断时照旧清除；整轮 `merge` 与定向 `quotaAnnotate` 走同一函数，`quotaAnnotate` 请求新增可选 `previousServices`（mac 传入定向合并前的上一份 artifact），Windows 无出口保护、无行为变化；
  - **验证**：新增经 `plan + merge` 真实序列的跨轮次用例（计数 1/2/3/4、重试 +90/+180/+300 秒/无）、成功后重置与非瞬态不继承用例、契约与 `RefreshSchedulerHarness` 定向刷新用例（修复前实测发布计数 1）；Release collector 指向未监听回环端口连续 4 轮实测计数 1/2/3/4。
- **出口探测瞬态失败自愈与错误分类 ([C236](docs/archive/0.18.0/change/C236.json))**：
  - **现象**：出口探测每次新建连接且只有一次机会、硬超时 3 秒，本机 Release collector 实测 10 次出现 1 次 3.06 秒超时即判失败；失败又被写入 `quotaAttemptedAt`，使该 provider 在默认 30 分钟刷新间隔内被跳过并持续展示阻断；代理不可达、需认证、信标非 200 与真超时统一显示「探测失败」；
  - **探测重试**：主信标 3 秒失败后，退避 400ms 改用 `1.1.1.1` 备用信标再试一次（最长 5 秒），两次都失败才阻断；同轮同端口仍共享一次最终结论，国家决策（CN/不匹配）不在探测层重试；
  - **门禁与唤醒**：瞬态失败不再占额度刷新配额，改为 `egressRetryAt` / `egressRetryCount`，按 90/180/300 秒退避；调度器把最早的 `egressRetryAt` 计入下一次唤醒时间（至少 30 秒），到点后的定时刷新强制重查该 provider，成功或非瞬态阻断即清除；真实故障始终 fail-closed；
  - **错误分类**：新增 `EGRESS_PROXY_UNREACHABLE` / `EGRESS_PROXY_AUTH` / `EGRESS_BAD_STATUS`，看板徽标、卡片标题与设置页手测文案分别映射；设置页手测同步主备信标与超时预算；
  - **验证**：Rust workspace 全绿；`RefreshSchedulerHarness` 129 项（含主信标失败回退、最终结论缓存、瞬态退避与提前唤醒）、`PanelViewModelHarness` 71 项、`BruceOnboardingCoreHarness` 180 项全绿。
- **纵向布局快捷键收放在面板贴屏时仍抖动 ([C234](docs/archive/0.18.0/change/C234.json))**：
  - **现象**：收起 Token 用量卡、展开另外两张后，用 ⌘2 收起订阅用量卡会抖一下，鼠标点击同一张卡片不抖（C232 之后仍存在）；
  - **根因**：快捷键在收放前用 `scrollTo(card, anchor: .top)` 把整张卡片顶到视口上缘。内容未超出面板时这是空操作；面板被屏幕高度夹取、内容可滚动时，即使标题行本来可见也会瞬时滚走一段，随后卡片收起、内容变短，滚动偏移在同一段动画里被逐帧夹回——卡片栈先上跳再滑回；
  - **修复**：定位目标改为卡片标题行探针，以不带锚点的 `scrollTo` 做最小滚动：标题行已在视口内时不滚动，与鼠标点击逐帧一致；仅标题行在视口外时才带回视口。新增 `DashboardStackShortcutScrollAnchor`，`NativeLifecycleHarness` 以源码守卫锁定；
  - **边界**：收放动画、⌘ 映射、Tab 布局不变；Windows 端 `scrollIntoView({ block: "start" })` 未改动。
- **纵向布局快捷键展开收缩动画对齐鼠标点击 ([C232](docs/archive/0.18.0/change/C232.json))**：
  - **现象**：同一张卡片用 ⌘1/2/3 展开后再用快捷键收缩会出现抖动，鼠标点击卡片标题收放则平滑；
  - **根因**：鼠标路径只在标题 Button action 里包一条 `withAnimation` 调 `toggleCardCollapsed`；快捷键路径在 `MenuBarViews.onChange(shortcutScrollTarget)` 里把 `scrollTo` 与 `toggleCardCollapsed` **各包一条** 0.30s `withAnimation`，滚动目标/可用滚动范围随卡片高度逐帧变化，与卡片高度、窗口高度三方同时动画；
  - **修复**：快捷键先**无动画** `scrollTo` 定位，再用唯一一条 `DashboardMotionTiming.contentResizeCurve` 动画切换折叠；减弱动态效果时连收放动画也直接落值。新增 `DashboardStackShortcutMotionPolicy` 作为唯一编排点，`NativeLifecycleHarness` 断言两种映射；
  - **边界**：目标卡在视口外时表现为“瞬时定位 + 平滑收放”；Tab 布局、⌘ 映射、鼠标点击行为均不变。
- **verify-local 禁 Python 门禁误拦本机忽略目录，全套验证无法运行 ([C231](docs/archive/0.18.0/change/C231.json))**：
  - **门禁**：原 `find` 全盘扫描会被 `.gitignore` 已忽略的本机 AI 工具目录（如 `.agent/skills/**/*.py`）命中，在任何检查前 `exit 1`；改由新增 `scripts/check-no-python-assets.zsh` 以 `git ls-files --cached --others --exclude-standard` 只检查会进入仓库的文件，白名单仍仅 `scripts/adflow_verify.py`，强制跟踪的被忽略文件照常拦截，非 Git 工作树显式失败；正式检查前在临时仓库自检 4 项；`.gitignore` 补 `node_modules/`；
  - **Harness 接入守护**：verify-local 在 `swift build` 前核对 `Package.swift` 中每个 `*Harness` target 均被运行，漏接即失败；
  - **AGENTS.md**：Harness 数 18 → 19、Onboarding Core 用例数 165 → 180，禁 Python 规则改为描述新门禁口径。
- **夏令时在午夜跳变的时区整轮采集 `BRIDGE_INTERNAL_PANIC` ([C227](docs/archive/0.18.0/change/C227.json))**：
  - **现象**：America/Santiago、Asia/Beirut、America/Havana 等夏令时于 00:00 开始的时区，跳变日本地午夜不存在，`CollectionWindow::from_context` 计算该日起点时 `expect` panic，Bridge 以 `BRIDGE_INTERNAL_PANIC` 收尾、不产出 artifact；默认 14 天窗口覆盖跳变日期间（每年两次、各约两周）每轮刷新都复现；
  - **修复**：新增 `local_day_start`，午夜落在空档时自分钟向后探测、取空档结束后的首个合法本地时刻作为当日起点（午夜重叠仍取较早一次，其余时区边界毫秒值不变）；探测失败改返回 `WindowError::MissingDayBoundary` 诊断而非 panic；新增回归用例锁定智利 2026-09-06 与黎巴嫩 2026-03-29 两例。
- **订阅额度预警窗口未重置却重复弹气泡：窗口身份、观测、状态与投递四层重构 (T28–T31)**：
  - **窗口语义身份**：collector 为 `services[].windows[]` 输出 `windowKey`（`five_hour` / `weekly` / `monthly` / `weekly_scoped:*` / `credits` / `topup_credits` / `extra_usage` / `generic`）与 `windowMode`（`block` / `rolling` / `unknown`）；`label` 退化为纯展示字段，去重键改为 `serviceID|windowKey`；
  - **共享决策内核**：预警观测归一、换窗判定与 50/80/95 档位状态机收敛至 `collector-policy::alerts`，经 `alertDecide` 操作供 mac（C ABI 进程内）与 Windows（进程内）共同调用；`resetsAt` 秒级抖动/回退不再被误判为换窗，stale/缺失轮次只更新 `lastSeenAt`、不再清空档位记忆；
  - **独立持久化**：预警状态落 mac `~/Library/Application Support/Bruce/metadata/quota-alert-state-v1.json` / Windows `%APPDATA%\Bruce\metadata\quota-alert-state-v1.json`，原子写且与展示快照解耦（清理用量缓存不删除）；状态缺失/损坏时静默 bootstrap，重启不再重弹；
  - **单一投递出口**：mac `StatusAlertCenter` 统一合并 quota/egress 事件并按 `eventId` 去重，删除 `onQuotaAlerts` 展示接线与 `showQuotaAlertBubble` 旧接口；气泡对相同 items 幂等，不再重建视图/重播入场动画；
  - **退役旧路径**：mac `QuotaAlertEvaluator` / `QuotaAlertDeliveryState` 与 Windows `AlertDeliveryState` 本地状态机删除；双端共用 `tests/fixtures/quota-alert-state-parity/cases.json` 对拍。

### Changed
- **collector-application 内联测试按主题拆分 ([C230](docs/archive/0.18.0/change/C230.json))**：`lib.rs` 约 2000 行内联测试拆为 `tests_run` / `tests_quota` / `tests_local` / `tests_history`，共享夹具收进 `tests_support`，与同 workspace 其他 crate 的 `tests_*.rs` 约定一致；`lib.rs` 由 2936 行降至约 1000 行纯生产代码，33 个用例逐个保留、断言不变。
- **采集主流程去死注入与测试钩子 ([C229](docs/archive/0.18.0/change/C229.json))**：
  - **死凭据注入**：`collect_agent_usage_with_dependencies` 去掉从未被读取的 `CredentialSource` 参数与 `RunContext` 字段，凭据唯一来源为宿主注入的 `request.credentials`；`matrix-fixture` 的 `credential-expired` 基准模式因此从未生效，一并删除；新增源码扫描用例守住「生产代码不引用宿主凭据读取入口」，规则写入 design/02；
  - **分阶段**：230 行主函数拆为 `prepare_run` / `gather` / `assemble` / `publish`，另抽出 `resolve_pricing_table` 与 `build_agents`；生产签名中的 `#[cfg(test)] final_probe` 参数移除，取消用例改经真实阶段接缝在发布前取消；行为不变。
- **全仓死代码清理：三端 20 处零引用声明与启动期冗余兜底 ([C228](docs/archive/0.18.0/change/C228.json))**：
  - **collector**：删除无调用方的 `ALERT_THRESHOLDS`（与 `alert_tier` 硬编码判据可静默分叉的「假真源」）、`QuotaRunPolicy::local_only`、`CollectionWindow::day_of_millis / contains_day`、`UsageContributionBuilder::from_contribution`、`pricing::builtin_schema_version`，以及 `RunContext` 中与 `collect_local_usage` 重复解析的 `home` 字段；
  - **Windows 壳**：删除 `QUOTA_ALERT_THRESHOLDS / QUOTA_ALERT_THRESHOLD` 两个零引用常量，阈值唯一实现保持在共享 `collector-policy`；
  - **mac**：删除自称「兼容旧调用点 / 向后兼容」但已无调用方的 `BruceGlassStyle`、`glassButtonStyle / glassFormRowBackground` 及其修饰器、`usesGlass`、`NothingDragHandle`、三个 Codex v2 键别名，以及 `claudeCredentialsFileValid`、`displayNames()`、`liveQuotaRatios` 与三个未使用的 Nothing 颜色 token；
  - **启动兜底**：`BruceApp` 的 `ArtifactStore` 兜底链去掉与前一段同参数、必然再失败的第三次 `try!`，改为带目录路径的显式终止；行为与 UI 均不变。
- **现行总账瘦身：归档登记迁入归档批次总账，现行总账只留活跃卡 (C226)**：
  - **分层总账**：随 ad-flow 1.7.0 规范，`docs/devel/change/index.json` 与 `docs/devel/task/index.json` 中 212 / 19 条归档登记连同主题归属原样迁入 13 个 `docs/archive/<version>/index.json`（`adflow-archive-batch-v1`），现行变更总账 86,801 B / 2,319 行 → 6,500 B / 185 行；卡片文件零改动，历史查询改用 `scripts/adflow-verify --topic <主题>`；
  - **门禁不降级**：`scripts/check-change-ledger.mjs` 同时校验批次总账的主题归属、孤儿编号、路径存在与跨总账重号，`verify-local` 继续覆盖全部归档登记。

## [0.17.0] - 2026-11-06

### Added
- **官方网站落地主仓 website/：版本注入构建、同步门禁与 Pages 发布 (T27)**：
  - **站点迁入主仓**：官网从 gitignored 草稿区迁入 `website/`（单页站点 + 面板/系统规格摘录与预览截图脚本，后者不进入构建），源码只写 `{{VERSION}}` / `{{DMG_SIZE}}` / `{{EXE_SIZE}}` 占位，构建时由根 `VERSION` 与 GitHub Release 资产元数据注入，输出 `local/dist/site/`；`--strict` 模式遇到未解析占位符即失败；
  - **同步门禁**：`check-site-sync.mjs` 接入 `verify-local`，一次断言源码不写死版本号、必备占位符存在、厂商图标与 `docs/assets` 逐字节同源、README 版本徽章与正文版本行等于 `VERSION`；
  - **Pages 发布**：`.github/workflows/site.yml` 仅在网站路径 / 厂商图标源 / 构建与门禁脚本 / `VERSION` / 工作流自身变化时触发，先跑同步门禁再严格构建，经 Pages artifact 发布，与 App 的 CI/Release 解耦。
- **新增仪表盘固定卡片快捷键 ⌘/Ctrl 1/2/3 与通用页只读说明 (C211)**：
  - **固定身份映射**：⌘1 / ⌘2 / ⌘3 分别对应 Token 用量 / 订阅 / Agent 用量，与卡片拖拽顺序无关；顶栏 Tab 模式切换页签，纵向级联模式先滚动到目标卡片再切换折叠/展开；仅响应 key down（长按不连发），卡片当前不可用时静默 no-op；裸 1/2/3 正式退役；
  - **通用页只读说明**：mac 与 Windows 均在「全局快捷键」分组卡内、唤出看板行后新增「卡片快捷键」行，右侧仅展示 `⌘1/⌘2/⌘3`（Windows `Ctrl+1/2/3`）键帽，说明固定映射与双模式语义，不提供录制/编辑控件或持久化字段；
  - **双端同构**：Windows 全局 keydown 使用 `Ctrl` 组合并忽略 `event.repeat`；mac `DashboardShortcutPolicy` 纯映射由 Harness 覆盖。
- **用量历史聚合台账与全量读取：来源解耦、移除 30k 截断、覆盖全部 10 个 Agent (T26)**：
  - **collector 自有 SQLite 台账**：新增 `collector-history` crate，在 `~/Library/Application Support/Bruce/usage-history-v1.sqlite`（Windows `%LOCALAPPDATA%\Bruce\`）按 agent / 日期 / 日×模型 / 月×模型 / 今日小时 / 今日工程保存**派生数值**（不存消息正文、路径、凭据）；每轮全量本机扫描单事务单调合并（新扫描 total ≥ 存量才替换、扫描未出现的日期保留），来源修剪、会话文件删除、换根或部分扫描失败都不再抹掉已有历史；
  - **artifact 从台账投影**：`daily` / `today` / `hours` / `dailyModels` / `monthModels` / `hourModels` / `projects` 全部由台账窗口重建，成本仍按当前价表重算；App 侧数据来源不变（双端仍只读 artifact），`清理用量缓存` 仍只清快照与元数据、不删台账；
  - **来源消失不再丢用量**：来源 `found=false` 但台账窗口内有量时输出 `status = "history"` 与「本机未发现会话来源，显示已保存的历史用量（最后同步 …）」note，mac / Windows 显示「历史」标签并视为非故障；此前「卸载或清理某个 Agent → 该 Agent 从 Agent 表现整段消失」在 10 个来源上统一修复；
  - **移除 30000 行截断**：ZCode / OpenCode 全量与增量读取改为按 rowid / 时间游标流式逐行聚合（内存 O(1)、逐行取消检查，无 `LIMIT`），删除 `MAX_SOURCE_ROWS` / `SourceScan.capped` / `LOCAL_SOURCE_ROWS_CAPPED`，SQLite 缓存 schema 升至 v3；本机 ZCode 现有 39,719 行全部计入 182 天窗口，跨日全量重建不再丢历史，rowid 可用时增量缓存恢复；
  - **降级可解释**：台账打开/迁移/读写失败仅输出信息级 `LOCAL_HISTORY_STORE_UNAVAILABLE`（不触发 envelope `Partial`），该轮回退为「仅扫描贡献」；台账损坏不删除既有数据。首次升级只能回补来源当前仍保留的数据，升级前已被修剪/删除的历史无法恢复。
- **Agent 用量新增 dsh (DeepSeek Harness) 本机会话统计 (C189)**：
  - **第 10 个本机来源 `dsh`**：只读扫描 `~/.dsh/sessions`（`$DSH_HOME` 可覆盖家目录）下 `session.vN.jsonl.zstd`；dsh 每次追加事件各写一个独立 zstd 帧，引擎以多帧串接解码器读取并按 `assistant/message` 的 `data.usage` 采集四类 Token（`inputTokens` 非缓存输入、`outputTokens`、`cacheReadTokens` → 缓存读取、`cacheWriteTokens` → 缓存创建，派生 `totalTokens` 不重复计入）；模型取 `data.message.source.model` 原样入价卡归一化（`deepseek-flash`、`cline-pass/deepseek-v4.1-flash-1017` 等），项目取会话 `cwd` 末段；
  - **去重与增量缓存**：fork / seed 会话会继承历史消息，跨文件按 message id 摘要前 128 位去重（同键保留总量最大者）；zstd 帧边界与行不对应、解压字节偏移不可用于追加，故缓存按文件签名（设备 / inode / 大小 / 修改时间纳秒）整文件重建，未变更文件只读观测不解压；
  - **双端呈现对齐**：新增 `DSH` 品牌徽章（DeepSeek 官方图形 / 白底品牌蓝）与第 10 档系列色 azure `#4d6bfe`（含 4 档占比色阶，Nothing 绿阶固定第 1 档）；设置中心与首次启动欢迎向导的本机探测新增 `~/.dsh/sessions`（mac 9 → 10 个探测项、Windows 9 → 10 项），双端品牌身份对拍 fixture 同步新增 dsh 条目；调色板扩至 10 档后未知 agent（如 cline）的 FNV 散列落点一次性移位，双端同序仍保持一致，共享 golden 快照随之刷新 4 处 colorHex。
- **订阅额度网络出口国家校验（出口IP检查 · 双卡分立 + 两级熔断 + 极简磁贴）(T23)**：
  - **核心校验与两级熔断**：在发起云端订阅额度查询前，经本机专用代理端口（如 Clash Verge 7897）执行 Cloudflare Trace 出口探测；国内出口（CN）快速短路熔断，目标国家不匹配或探测失败时严格阻断查额并保护合格历史快照，绝不误标失效或回退直连；
  - **仪表盘纯净国旗呈现**：订阅用量卡片标题右侧彻底去除深灰胶囊包裹底框，采用纯净裸国旗 Emoji 自然流排版（如 `Claude 🇺🇸`）；阻断态以轻量 `⚠️ 🇺🇸` 警示并提供 40px 紧凑问题小卡片；
  - **设置中心「出口IP检查」卡片**：双卡分立解耦凭据，采用极简单行磁贴架构，现代 `PORT [ 7897 ]` 紧凑胶囊输入与自动保存，受保护服务采用纯品牌瓷砖图标展示并具备数量折叠（上限 3 个，超出折叠为 `+N` 胶囊）与智能隐藏；
  - **新建出口通道向导**：列表底部提供虚线新建磁贴卡片，点击唤起 3 步 Fluent 弹窗向导（目标国家磁贴网格选择、自定义代码点击激活防默认抢焦、代理端口与扫描填充、受保护服务勾选分配），彻底告别弹窗垂直滚动条。
- **macOS 原生开机自启动与设置中心/欢迎向导双入口配置 (T25)**：
  - 基于 macOS 14+ `ServiceManagement.SMAppService.mainApp` API 封装合规无侵入的自启动服务抽象，彻底规避隐式 LaunchDaemons/LaunchAgents；
  - 设置中心「通用」面板落地标准 Switch 开关；当系统登录项权限被系统策略拦截（`.requiresApproval`）时，即时提示「需在系统设置中允许」并提供一键跳转系统偏好设置；
  - 首次启动欢迎向导（Welcome Wizard）Step 3 外观与快捷唤出页同步内嵌「开机自动运行」偏好卡片，与设置页及底层服务双向实时联动；
  - 配置持久化于 `config/onboarding-v1.json`（POSIX 0600），旧配置缺失键时平滑向前兼容；提供 `MockLaunchAtLoginService` 供测试与 Preview 隔离。
- **首次启动双栏沉浸式欢迎向导（方案 A · macOS / Windows 双端同构）(T22)**：
  - 打造 780 × 540 独立双栏沉浸式三步欢迎向导（左侧 224pt 品牌导览栏展示真实 Puppy 比格犬 App 图标、三步导航轨与 100% 本地只读隐私承诺卡），彻底替换原冷启动直接弹设置窗口与钥匙串授权的割裂流程；
  - **Step 1 环境扫描与合并激活**：只读检测本机 9 个 AI Agent（Codex、Claude、Cursor 等）会话目录与 CC Switch 账号库，将本地 Token 统计与 0600 本机凭据存储合并为一键激活；支持存量老用户免打扰平滑升级；
  - **Step 2 订阅额度连接**：提供本机 CLI / CC Switch 订阅账号一键快速导入与 10 家服务商卡片，支持跳过；
  - **Step 3 偏好定制与双环实时预览**：支持菜单栏 I-2 双同心子母环实时预览、主题风格（经典/液态玻璃/Nothing）、卡片布局（纵向级联/顶栏分页）与默认快捷键定制；完成向导后自动关闭并即刻展开菜单栏主看板。
- **菜单栏图标与字体升级：I-2 双同心子母环与 Nothing 主题排版联动 (C180)**：
  - 菜单栏状态项升级为 I-2 双同心子母环规（外母环 r=6.8pt 映射全局平均剩余额度，内子环 r=4.0pt 映射最低短板额度），内外环独立按三色阶（翡翠绿 $\ge 30\%$、警示琥珀 $15\% \sim 30\%$、科技红 $< 15\%$）着色；刷新态呈现双向差速自旋；
  - 字体与排版随主题自适应联动：经典与液态玻璃主题采用 T-0 规范（12pt 等宽数字 + Cap-Height 光学垂直居中与 4pt 步进防抖）；切换至 Nothing 极客点阵主题时自动切换为 T-4 规范（11pt SF Mono Semibold + 弱化斜杠分隔符与大写单位），与下拉面板风格达成 100% 视觉统一；
  - 设置中心「通用」面板的菜单栏实时预览条同步对齐，保持所见即所得。

### Changed
- **热力图窗口末日锚定今天 (C223)**：近半年热力图窗口末日改为 `max(daily 数据末日, 今天)`；今天没有任何 Agent 用量时仍生成今天的 level 0 格，footer 截止日期显示今天，未来日保持空槽；mac `makeUsageHeatmap` 与 Windows `make_usage_heatmap` 同步，14 日柱与按月区块窗口不变。
- **热力图首尾列铺满（完整 7 天块）(C219)**：热力图每列 7 格全部渲染，level 0 / 空槽取主题空槽色（经典 `primary 7%` / Nothing surface-raised）；mac 与 Windows 均不再出现透明缺口或未来格，首尾列自然铺满。
- **经典 / 液态玻璃强调色对齐 Nothing 杏 / 绿 (C220)**：新增统一 accent（浅色 `#D4A843` / 深色 `#4A9E5C`）；hero 渐变改为 accent 深浅阶（`#B8860B → #E3BE6B` / `#2A6B3C → #8CCB98`），成本、月度 chip 当前/选中态、代码流 tint、订阅账号标签与热力图 1-5 档（20/40/60/80/100% 透明度）全部取该色系；五档 tier 彩色退役。Windows 新增 `--panel-accent` 面板 token，设置页 `--accent` 蓝色保持不变。
- **Nothing 浅色 Agent 卡图表改杏色 (C221)**：`PanelAgentColor.nothingRampHex` 浅色档由深绿五阶改为杏色五阶（`#946A08 → #F0D69A`）；14 日点阵柱分段、图例徽章、行首色点、逐小时走势线与模型/项目明细条同步改杏色，深色绿阶不变。
- **14 日柱总量改为悬停显示 (C222)**：经典 / 液态玻璃与 Windows fluent 的 14 日柱当日总量默认隐藏，悬停该日期列才淡入（mac `chartOverlay` 精确映射日期，Windows `.day:hover`）；标注行与 y 域余量保留，柱高、日期轴与图例不位移；Nothing 点阵柱语义不变。
- **Token 用量热力图移除呼吸动效，双端全主题静态渲染 (C213)**：删除 mac `HeatmapBreathingPolicy` / `DashboardPanelAnimationPolicy.allowsHeatmap` 与图层呼吸动画，热力图保留单 NSView + 每格 CALayer 的渲染承载但格子透明度恒 1；Windows 删除 `nothing-heat-breathe` / `--lo` / 逐格 `--d` 相位，热力图、图例与收起态迷你周格均不再呼吸；Nothing 档位绿阶与经典 tier 色、底部单行日期/图例保持不变。
- **顶栏 Tab 切换器去底色、保留 1px 发丝框、选中图标变色 (C214)**：双端移除容器填充与选中胶囊/滑块（mac 删除 `matchedGeometryEffect` 药丸与 `tabPillNamespace`，Windows 删除 `#tab-active-pill` 与 `translateX` 位移）；容器仅保留 3pt 圆角 + 1px 发丝描边，选中图标经典取主文本色、Nothing 取 accent（深色 `#4A9E5C` / 浅色 `#D4A843`），未选中 secondary；图标尺寸、hover 提示与 ⌘/Ctrl 1/2/3 切换不变。
- **订阅 Provider 用户可见名称 OpenCode GO / OpenCode Go 统一改为 OpenCode (C215)**：mac `SubscriptionProviderID.displayName`、collector `CatalogSpec.display_prefix`（决定订阅卡 section 名）、Windows settings providers 清单、配置面板/错误文案、README/官网与设计文档统一为 OpenCode；内部 provider ID `opencodeGo` / `opencode-go`、存储键 `opencode-go:oauth`、credential_field、官方端点与账号派生保持不变，旧凭据无需迁移。
- **Agent 用量展开明细统一为紧凑条形方案 C (C216)**：模型段与项目段在经典 / 液态玻璃 / Nothing 下统一为「段头数量 + 序号 + 名称 + 内联占比条 + 百分比 + Token」；Top3 + 「其他」全部保留、`<1%` 特例保留；删除 100% 堆叠条、点阵导引、6-Tick 与 `PRJ.CONSOLE` 控制台，双端同步（Windows 新增 `.detail-compact` / `.dc-*`，删除 `stackedShareBar` / `detailGroup` / `nothingProjectConsole`）。
- **移除 Token 用量卡 LIVE 徽标与绿色方点 (C210)**：mac `UsageHeroCard` 标题行状态槽不再渲染 `LiveIndicator`（绿点光环 + LIVE 文本，Nothing 方点变体），Windows `usageCard` 同步移除 `live-badge` 与 `.live-*` 样式；顶部 Bruce 左侧四色状态灯及其 `isLive` 新鲜度光环保留不变。
- **Agent 用量卡默认展开首个有明细 Agent、正文刷新与今日空态 (C212)**：
  - **默认展开**：每次进入 Agent 页签或从收起态展开卡片，自动打开第一个有模型/项目明细的 agent；无明细行保持全收起，数据刷新不重置用户手动状态；
  - **正文刷新**：有数据时「今日」行右侧仅显示 14×14 无边框刷新图标（与订阅 Provider 定向刷新同大小/样式，删除「0 – 23 时」文案），点击只跑本机会话采集、不查询订阅额度并保留上一份订阅 services；刷新中显示小型进度环，面板隐藏或关闭动效时不挂载；
  - **今日空态**：今日无用量时不显示「今日」行；有近 14 日历史则保留柱状图、只在图标/文案下方显示唯一刷新按钮；无历史则不渲染柱状图，标题为「暂无 Agent 用量」；收起态迷你摘要显示「暂无用量」，不再显示峰值 0。
- **移除「锁屏暂停订阅刷新」「额度预警气泡」两项通用配置，转为恒开默认行为 (C209)**：
  - **锁屏订阅抑制恒开**：电脑锁屏期间照旧抑制非手动的云端订阅额度查询、跳过额度边界提前唤醒，解锁后按相位与去重窗口补偿一次刷新；`RefreshScheduler` 不再读取开关，`OnboardingConfiguration.pauseSubscriptionRefreshOnScreenLock` 持久化键退役（旧配置遗留键按未知键忽略）；
  - **额度预警气泡恒开**：菜单栏 / 托盘图标锚定气泡恒可投递（mac 仍受主看板可见时静默的展示策略约束；Windows 自动刷新跨越即投递、手动刷新仅观察不投递，50/80/95 阶梯去重与窗口重置恢复不变）；`systemNotificationsEnabled` / `notifications_enabled` 持久化键退役，设置中心通用页两行与官网设置演示同步移除；
  - **死代码清理**：`QuotaAlertNotifier`（UNUserNotificationCenter 通知路径）与 `SystemNotificationDeliveryPolicy` 自 C159 改为图标锚定气泡后已无生产调用方，随开关退役一并删除；
  - **向前兼容**：双端解码器均忽略未知键，含两个退役键的旧配置文件可无损加载；mac `retiredLegacyKeysStillDecode` 与 Windows 遗留 JSON fixture 用例守护。
- **移除仪表盘顶栏 Tab 切换器 Agent 活跃图标绿点角标 (C208)**：Tab 模式下第 3 个图标右上角的呼吸绿点角标双端退役（mac Circle 角标与承载层 / win `#tab-active-dot` + `tabBreathe` 呼吸动画整体移除），活跃 Agent 数量仅保留悬停提示（mac「(N 个运行中)」/ win 按钮原生 tooltip）；三卡切换、滑动滑块与选中药丸不受影响。
- **仪表盘顶栏 Tab 切换器 Nothing 选中态改用点阵数字同源色 (C207)**：Nothing 主题下顶栏三图标分段切换器的选中高亮由纯黑白反色（浅色黑药丸底 / 深色白药丸底）改为跟随当前模式点阵数字 accent——浅色 `#D4A843` 黄底黑字形、深色 `#4A9E5C` 绿底白字形，与模型用量 tier chip（`UsageHeroCard.tierSegment`）同口径；Classic 主题选中态与未选中态字形保持不变，Windows 端 Nothing 选中色为独立实现，本卡不涉及。
- **卡片展开掉帧：用量热力图呼吸改由图层宿主与 Core Animation 承载 (C179)**：Nothing 主题下近半年热力图（约 180 格）此前每格一个 SwiftUI 视图并各挂一条 `repeatForever` 呼吸动画，展开时首帧集中建树、逐帧在主线程求值，展开过渡开头即掉帧（同进程交错 A/B 探针 12 轮：展开丢帧均值 2.42 → 0.42，展开首帧最长间隔中位 50.2 → 24.8ms）。现在整张网格由一个 `NSViewRepresentable` 图层宿主承载、每格一个纯色 `CALayer`，呼吸交给 Core Animation 在渲染服务逐帧插值，相位、曲线、透明度区间与门控（面板可见 ∧ Nothing ∧ 有填充格 ∧ 动效未抑制）保持不变；离屏像素对拍 Nothing 深浅色 × 静态/低谷/峰值 maxΔ ≤ 1，经典主题 2pt 圆角抗锯齿差 1.7–2.1% 像素。
- **用量热力图底部改为单行：起始日期 · 程度图例 · 截止日期 (C202)**：
  - mac 用量卡热力图底部由「起止日期轴 + 独占一行的右对齐图例」收为一行：起始日期贴网格左缘、程度图例（「少」 + level 0-5 色块 + 「多」）水平居中于网格中心、截止日期贴右缘，底部少一行且图例不再随日期文字宽度漂移；
  - Windows 端 `apps/win/` 同步镜像（`.heat-footer` 三列网格 `1fr auto 1fr`，`.heat-start` / `.heat-end` 各自贴边），字号 9pt、Nothing 主题字体与颜色口径不变。
- **订阅卡出口问题卡改为单行紧凑布局，标题改用「出口 IP 泄漏」 (C188)**：
  - 阻断态问题卡由 40pt 双行压缩为 30pt 单行：警示图标、标题、1px 分隔与保护说明同排，右侧「去设置 / 重测」以 8pt 间距 + 1px 竖线分隔；
  - 阻断态标题行下与卡片下各留 10pt（原 3pt / 0pt），解决黄色问题卡贴住 Provider 标题与进度条的问题；卡片本体反而比原实现矮 10pt，非阻断段落保持原 3pt 节奏；
  - 国家不匹配不再用 `US ≠ SG` 作为标题，固定显示「出口 IP 泄漏」，对比信息移入卡片悬停提示（`预期 SG · 探测为 US`）；国内直连 / 探测失败 / 出口未知 / 配置无效保留各自原因文案，状态预警气泡徽标文案不受影响。
- **菜单栏图标高级重构：德系包豪斯整体订阅单轨星规与新三档动态色阶 (C183)**：
  - **单轨星规几何与整体订阅映射**：彻底移除致密拥挤的双同心子母套圈，升级为极简德系包豪斯单轨星规（The Orbit & Satellite）；1.4pt 极细单轨完整映射整体订阅剩余额度（`subscriptionQuotaRatio`），并在当前弧端嵌合 1.8pt 卫星定位圆点与 0.75pt 高光微核，赋予机械腕表级精致微观质感与克制高级感；
  - **新三档动态预警色阶**：色阶动力学切换为 $>50\%$ 翡翠绿（深色 `#30D158` / 浅色 `#15803D`）、$20\% \sim 50\%$ 警示琥珀橙（深色 `#FFB800` / 浅色 `#D97706`）、$<20\%$ 科技红（深色 `#FF453A` / 浅色 `#DC2626`）；
  - **平滑自旋动效与设置页预览条对齐**：刷新态由卫星定位点沿轨顺时针 60fps 平滑自旋替代原双环差速撕裂感；设置中心「通用」面板的实时菜单栏预览条同步升级为单轨星规与新色阶算法。
- **调整仪表盘：订阅用量最后刷新时间由标题右侧移至卡片底部右侧与三档用量标注平齐 (C182)**：
  - 订阅用量卡片标题行（`CollapsibleCardHeader`）在展开态不再展示最后刷新时间，标题行更加极简聚焦；
  - 最后刷新时间（`updatedText`）移至订阅用量卡片展开态底部右侧，与左侧三档用量图例（`<50` / `50–79` / `≥80`）经弹性 `Spacer` 撑开在同一水平线平齐对齐；非 Nothing 主题下同样在底部分隔线下右对齐展示；
  - Windows 端 `apps/win/` 同步镜像适配（`cardHead` 状态件置空，底栏 Flexbox 居左图例、居右平齐刷新时间）。
- **菜单栏 Nothing 主题字体微调：字号由 11pt 放大至 12.5pt (C181)**：
  - 将 Nothing 极客点阵主题下的菜单栏文本字号从 11pt 放大至 12.5pt（SF Mono Semibold），消除原 11pt 等宽字体在 22pt 菜单栏高度中视觉偏小、偏窄的问题，视觉面积与高度同经典主题 12pt 达成平衡；
  - 动态宽度计算与 capHeight 光学垂直居中公式自适应适配，上下保留约 4.5pt 舒适呼吸空间；设置中心实时预览条 1:1 同步对齐。

### Changed
- **OpenCode GO 配置入口对齐 API Key 表单族 (C205)**：配置 UI 从 Cookie 时代的长文粘贴框切换为与 DeepSeek/Kimi/Jev/Cline 一致的 API Key 配置面板（mac `APIKeyProviderConfigDialog` / Windows `kind:apiKey` 表单）：API Key 必填掩码输入 + **Workspace ID 选填**（多工作区账号显式指定，留空由服务端按 Key 推断，Windows 表单族同步获得可选字段支持）；面板自带**多账号列表**（添加/重命名/删除，accountID 按 apiKey 派生自动 upsert，采集端逐账号查询出卡）；指引附 OpenCode Console 外链。旧 Cookie 账号可在账号列表直接删除；粘贴入口退役。

### Fixed
- **订阅卡单账号段补显「上次成功」时间，旧快照不再伪装成实时 (C224)**：查额失败或被跳过（冷却 / 过期回填）时 collector 沿用上一份窗口并标 `stale`，此前只有多账号子卡显示「上次成功 HH:mm」，占绝大多数的单账号 Provider（含 DeepSeek 等纯余额型）旧百分比与实时数据外观一致；mac / Windows 视图模型新增 section 级 `lastSuccessText`（多账号段恒空），单账号段在说明行后渲染同款标注，双端对拍 golden 同步新增该字段。
- **纯余额型订阅「订阅状态」槽改用状态灯映射表 (C225)**：此前状态点恒为绿色、非 ok 态直出 `error` / `partial` 英文状态码；现与顶部状态灯共用 `statusLabel` / `sectionTone`，显示「失败」「部分失败」「暂无数据」等中文态名，点色按阈值三色（绿 / 黄 / 红）与中性灰分档。
- **Agent 用量卡 14 日柱顶部总量标注被裁与图例徽章过大 (C218)**：mac 14 日柱 y 域由 `0...峰值` 改为 `0...(峰值 × 1.20)`，最高柱占绘图区约 83%，顶部留出约 13.6pt 给当日总量标注，`800.0M` 等最高柱数字不再被 chart frame 裁掉上半截；14 日图例厂商徽章由 14pt 收敛到 12pt，mac 新增 `usesBrandChrome`、Windows 新增 `forceBrand`，12pt 仍保留品牌真彩/位图与系列色环（不退回系列色瓷砖）；行首 agent 徽章保持 14pt，C217 的 3pt leading 内缩保留。
- **mac Agent 用量卡厂商徽章左侧被裁切 (C217)**：`HourlyLineCard` 末尾的 `.clipped()` 裁在卡片内容左缘，`AgentBrandBadge` 的系列色环通过 `padding(-1.5)` 外扩，14 日图例首项与每个 agent 行首徽章贴边导致左半边（色环与 tile 左圆角）被裁。现在 `dailyLegendRow` 与 `headRow` 各留 3pt leading 内缩，徽章完整落在裁剪线内；行高、24 点折线宽度与右侧总量位置不变。Windows 侧卡片裁剪在卡片外缘，无此问题，未改动。
- **订阅额度预警窗口重置后不再报警 (C206)**：5h 窗口依次触发 50/80/95 三档气泡后，即使服务端重置该窗口（换入新周期），用量再次越过阈值也不再弹气泡——去重状态只按 `serviceID|windowLabel` 记「最高已发档位」，且仅在采到 ≤50% 的采样时才清空；重置若发生在两次刷新之间（重置后用量很快又超过 50%）或重启时被缓存快照回填覆盖，旧 95 档记忆会带进新窗口，把新周期的 50/80/95 全部拦下。现在双端去重状态为每个键额外记录上次观察快照（`usedPercent` + 窗口重置时刻 `resetsAt` 归一化 token），命中「用量较上次下降超过 20 个百分点」或「两次采样 `resetsAt` 均非空且不同」即视为换窗、清空档位记忆并按首次跨越重新放行；`resetsAt` 支持采集端实际输出的整数 epoch 秒（旧实现只读字符串，窗口身份信息一直缺失）。回落清理、持续超标去重、手动刷新只同步不弹的既有语义不变。
- **OpenCode GO 用量查询切换官方端点与 API Key 配置 (C204)**：额度查询弃用 opencode.ai 控制台私有 server-fn 抓包（内容哈希 id 随控制台重新部署即失效、Fe26 浏览器 Cookie 会过期且无法判过期、seroval 私有序列化格式需约 200 行专用解析器），改用 opencode 官方客户端同源的 `GET opencode.ai/zen/go/v1/usage`（Bearer 认证）三窗口直读：5 小时滚动窗 / 每周 / 每月各带用量百分比与**绝对**重置时间（原为相对秒按采集时刻换算），`rate-limited` 窗口照常展示不再凭空消失；seroval 解析器整体退役。凭据配置从「浏览器开发者工具抓 auth Cookie 与 wrk_ ID 粘贴 JSON」改为「OpenCode Console → API Keys 创建 `oc_sk_...` 直接粘贴」（裸 key 自动包装，多工作区可粘贴含 `workspaceId` 的 JSON 显式指定），账号身份改按 apiKey 派生；旧 Cookie 凭据双端一律判「待重配」提示改用 API Key，不迁移。401/403 显式提示 key 失效或未订阅 Go。mac / Windows 双端同步（评估器、粘贴入口、指引文案与凭据校验）。
- **macOS 版运行中自动退出修复 (C203)**：安装版 v0.16.0 起每天多次自行退出（诊断报告 19 份完全同栈）：菜单栏图标的 `NSImage(drawingHandler:)` 绘制闭包内 `attrString.size()` 文本测量走 NSStringDrawingEngine 的 CoreText 排版路径，在离屏上下文中偶发属性字典插 nil（`NSInvalidArgumentException` → SIGABRT）；C180 引入该测量当天首崩，刷新动画每 50ms 强制重绘放大了命中概率。现在绘制闭包内严禁一切文本测量 API：排版高度改由字体度量（`ceil(ascender + |descender|)`）推导、宽度沿用闭包外已有的 `targetStatusItemLength` 测量，指标字体（经典 T-0 / Nothing T-4）提升为控制器级缓存，闭包内只执行 `draw(in:)`；NativeLifecycleHarness 新增 2,000 次双主题高频光栅化压力回归用例。
- **Claude 等 JSONL 来源与 dsh 的会话文件读不到时附说明 (C201)**：C196 / C192 之后，单个会话文件读取或解析失败只跳过该文件、有上次结果则沿用，但界面没有任何提示；Codex 在同样场景会附说明（C197）。现在 Claude / CodeBuddy / Kimi / Pi / Grok 与 dsh 也以信息级说明「会话文件读取失败 N 个, 本轮沿用上次结果或暂未计入, 下次刷新重试」附在该来源 note 后（不显示错误）；扫描时文件刚被删除、dsh 正在写入的末帧不算读取失败。实测：已缓存的 Claude 会话追加后变为不可读，Claude 保持 ok、用量 1,380 不降、note 附说明，恢复后 1,900、说明消失；本机真实数据无说明。
- **mac 状态灯的部分失败原因不再被信息级说明盖住 (C200)**：采集部分失败时，mac 以 envelope 的第一条诊断作为状态灯 hover 原因与模块状态说明；C198 起来源说明（如「Codex 会话副本已分叉…」）以信息级诊断输出，排在真实故障（如 ZCode 数据库不兼容）之前时，原因会显示说明而不是故障，宿主追加的凭证写回失败同样会被盖住。现在取第一条非信息级诊断，全部为信息级时才取第一条；信息级诊断码清单由 collector 与 mac 共用一份 fixture 校验，新增时两侧测试同时把关。Windows 以运行态机器码给原因，不受影响。
- **用量历史台账可修正已落库的多计 (C199)**：T26 台账按日取大、只增不减，少计时保护了历史，但任何多计一旦写入就永久保留（如 C194 的 Grok 重复计数：7 日视图 640、真实 340）。现在每个来源声明「派生口径版本」，只在修复多计的解析规则变更时升版（本批次只有 Grok 升到 2）；升版后来源第一次可见的全量扫描轮，扫描窗口内的日期按新值替换（允许向下、扫描没有的日期删除），起始日在窗口内的整月一并替换，之后恢复单调合并。台账 schema 升 v2（只加一列，既有来源记为基线版本，升级本身不触发修正）。实测：旧版本写下的 Grok 640 在升级后首轮变为 340、日与月一致，之后保持 340；本机真实台账由旧版本写入后再用新版本运行，迁移通过、各来源数值不变。代价写入设计：修正轮之前已被来源删除的窗口内日期会降到当前可见值。
- **Grok 跨日追加后历史用量重复计数修复 (C194)**：Grok 会话没有消息级时间，Bruce 以文件修改时间作为全部消息的使用时间，且每次追加都把已有消息整体改记到最新修改日；叠加用量历史台账按日取大，追加一次就会让旧日期与新日期各记一份（实测 07-26 写入 300、07-27 追加 40，7 日视图显示 640、月行却为 340）。现在来源带消息级时间时优先使用；没有时已记录的消息保留首次记录的日期，只有新追加的消息记到新日期，日与月一致（实测 340 / 340）。Grok 改用独立的解析口径版本，修复只重建 Grok 的缓存；Grok note 补充「不含每轮重发的上下文, 偏低」。升级前已写入台账的重复值不会因本条消失，由 C199 修正。
- **dsh 一帧损坏不再丢掉整个会话 (C192)**：dsh 会话每次追加写一个独立的 zstd 帧，此前任一帧解码失败或超过 8 MiB 上限，整个会话文件都按损坏跳过（首次扫描时该会话本轮为 0，永久损坏的文件每轮整文件重解压再失败）；8 MiB 上限也只在帧头声明长度时生效，而 dsh 帧头从不声明，实际是整帧解码进内存后才检查。现在逐帧隔离：损坏或超限的帧只跳过该帧并计数，帧间混入无法识别的字节时按 zstd 魔数重新同步，活写时被撕裂的末帧之前的内容照常计入；上限在解码过程中逐块执行，病态帧不再先占满内存。部分成功的结果照常缓存，坏帧数以信息级说明附在 dsh note 后。实测本机 dsh 17 个会话、7,087 帧用量修复前后一致（320,249,258），冷扫耗时不变。
- **单个会话文件消失或不可读不再让整个来源当轮丢量 (C196)**：Claude / CodeBuddy / Kimi / Pi / Grok 共用的 JSONL 引擎中，文件在扫描列目录与读取之间被删除、截断或变为不可读时，此前整个来源本轮失败——用量按 `LOCAL_SOURCE_IO_DEGRADED` 整体跳过、envelope 变为部分失败，Claude 还被误标为「本机未发现会话来源, 显示已保存的历史用量」。现在只跳过出问题的那个文件，其余文件照常计入；解析失败时沿用该文件上一次的缓存结果（与 dsh、Codex 同口径），下一轮重试。实测（临时 home，Bruce-collector）：已缓存的 Claude 会话追加后变为不可读，修复前 Claude 显示 history + IO_DEGRADED + envelope partial，修复后保持 ok、用量 1,380 不降，恢复后 1,900；本机真实数据各来源修复前后一致。
- **超过 1 MiB 的疑似用量记录不再静默跳过 (C195)**：单行超过 1 MiB 的会话记录一直按截断跳过，用量可能静默少计、artifact 无任何提示。现在只统计保留前缀命中该来源结构化用量字面量的超长行（Claude / Pi `"assistant"`、CodeBuddy `"assistant"` / `"function_call"`、Codex `"token_count"`、dsh `"usage"` 等），计数随缓存保存，非零时以信息级说明「N 条疑似用量记录超过 1 MiB 单行上限, 已跳过未计入」附在该来源 note 后；工具结果、图片等超长行不产生说明。本机 Claude 的 4 条超长行均为工具结果，冷、热两轮均无说明，各来源用量修复前后一致。目录深度上限只防 symlink 环，维持现状。
- **来源 usage 字段改名不再静默记 0：口径漂移哨兵；Codex 计入缓存写入 (C193)**：来源升级改了 usage 字段名或嵌套时，Bruce 此前静默记 0 或丢行、agent 仍显示正常，用户只会看到数字骤降。现在每个会话文件 / 数据库记录「末尾连续取不到用量的记录数」，会话文件末尾连续 5 条以上、数据库最近 20 行以上即以信息级说明「疑似来源 usage 字段口径变化: …」附在该来源 note 后（不显示错误；计数随缓存保存，命中缓存的轮次不消失）。覆盖 Claude、CodeBuddy、Kimi、Pi、Codex、dsh、OpenCode、ZCode（Grok 按内容估算不参与）；dsh 与 OpenCode 的入口预筛同时放行不含用量字段的助手消息，避免改名后的行被静默滤掉。Codex 0.164+ 的 `cache_write_input_tokens` 此前被忽略、写入部分按普通输入计；按 Codex 源码口径（包含在 `input_tokens` 内）现单列为缓存写入、从输入扣除，总量不变（本机真实数据该字段全为 0，数值不变；价卡未列 OpenAI 缓存写入价，费用按输入价计也不变），Codex 按文件缓存 schema 升 4。实测本机全部真实来源（Claude / Codex / ZCode / dsh / CodeBuddy）冷、热各一轮均无哨兵说明，各来源合计修复前后一致。
- **Codex 旧版 rollout 累计计数回退时少计修复 (C191，低优先级防御)**：只有累计计数（`total_token_usage`、无 `last_token_usage`）的旧版 Codex 事件，计数中途回退（如恢复会话后从 0 重计）时，此前在超过旧高水位之前一律记 0；现在回退到从未出现过的值按新基线计入，回退到见过的值仍视为重放快照不计。有回退的会话以信息级说明「Codex N 个会话的累计用量计数中途回退, 已按新基线计入」附在 note 后（计数随缓存持久化，命中缓存的轮次不消失），Codex 按文件缓存 schema 升 3。本机 1,413 条事件全部带 `last_token_usage`，真实用量修复前后一致。
- **Codex 跨根同名副本少计与误报冲突修复 (C190)**：CLI 与 Orca（会话目录 / 账号目录）里同名的 rollout 是同一会话的副本，此前整份只保留 size 最大的一份、其余整体丢弃——分叉副本的另一支静默少计，Orca 旧前缀副本还因 size 不同被判「内容冲突」让 Codex 每轮显示错误。现在每份非相同副本都解析（硬链接 / 内容相同的副本仍零解析跳过），按单次响应去重后取并集：Codex 0.164+ 用 `token_usage_record` 的 `response_id`，旧版 rollout 回退为时间戳 + 本次用量；共享前缀只计一次，不会多计（台账单调，多计不可回退）。前缀副本不再算冲突；真正分叉时以信息级说明「Codex 会话副本已分叉, 已按单次响应合并 (会话组: N)」附在 note 后。Codex 按文件缓存 schema 升 2，首次刷新整体重解析一次（同时修复 C197 之前写成的空条目）。实测（临时 home 双根，Bruce-collector）：分叉副本 12,430 → 12,760（真值），前缀副本 660 不变且不再显示错误；本机真实 `~/.codex`（42 个会话、1,406 条响应全部带 response_id）182 天合计修复前后一致，release 构建冷扫 0.15 s、热扫 0.08 s 与修复前持平，缓存文件 153 KB → 256 KB。
- **Codex 会话文件一次打不开即永久记 0 修复 (C197)**：Codex 按文件缓存此前把 rollout 打开失败（并行工作池 EMFILE、iCloud 已逐出、属主不同、瞬时 EINTR 等）当作「解析成功的空文件」，以当前文件身份写入空条目；文件恢复可读后身份不变、永久命中该空条目，已结束的会话再也不会重解析，且 artifact 仍为 `ok`、无任何诊断。现在打开 / 读取失败一律不写缓存条目：有旧条目时沿用其上次结果（与 dsh 活写兜底同口径），没有则本轮暂不计入，下一轮重试；本轮失败文件数以信息级说明附在 Codex note 后（「Codex 会话文件读取失败 N 个, 本轮沿用上次结果或暂未计入, 下次刷新重试」，经 C198 的 `LOCAL_SOURCE_NOTICE`，不把 Codex 置错误）。实测（临时 home，Bruce-collector）：rollout `chmod 000` 一轮后恢复权限，修复前连续两轮仍为 0、缓存条目 observations=0；修复后失败轮不写缓存，恢复后下一轮即回到 1,050。本机真实 `~/.codex`（41 个会话）182 天合计修复前后一致（310,202,004），冷 / 热扫描耗时不变。C197 之前已写成空条目的会话不会自愈（本机核查 0 例）。
- **来源说明不再被当成故障：Codex 缓存自愈与会话副本取舍不再显示错误 (C198)**：collector 此前把来源层的任何说明都按 `LOCAL_SOURCE_SCHEMA_INCOMPATIBLE` 输出并把 agent 置 `error`——Codex「缓存文件格式异常, 已整体重建」（用量完整、自愈）那一轮、以及 Orca 旧前缀副本触发的「会话副本内容冲突」每一轮，Codex 都显示错误、envelope 为 Partial。现在来源结果分故障（`diagnostic`：SQLite 库不可读 / schema 不兼容 / 查询失败，语义不变）与说明（`notice`）两个通道，说明以新的信息级诊断码 `LOCAL_SOURCE_NOTICE` 输出，不改变 agent 状态、不参与 Partial 判定，文字附在 agent note 后（如「额度见下方 Codex 账号 (实时查询) (Codex 缓存文件格式异常, 已整体重建)」）。Windows 用量卡同步修正：此前以 `status != "ok"` 判定，把 T26 的 `history`（台账历史）也报成故障，现与 mac 一致排除 `history`。实测（临时 home，Bruce-collector）：损坏 Codex 缓存后 Codex `ok`、1,050 不变、envelope success；ZCode 库损坏仍为 `error` + `LOCAL_SOURCE_SCHEMA_INCOMPATIBLE`。
- **出口IP检查线路测试不匹配改为红色警示并保留上次结果 (C184)**：设置中心出口IP检查卡片此前用包含关系判断测试结果，导致「出口国家不匹配」也被当成「匹配」显示绿色；现在状态点与文案精确区分：探测匹配绿色、国家不匹配红色警示、探测失败/无法识别黄色。测试结论与脱敏地址持久化到国家组，重新进入设置可恢复，端口变更时自动重置。

## [0.16.0] - 2026-11-02

### Changed
- **采集请求退役 `localScanSeconds` (C177)**：该超时字段只被校验、从未生效（本机扫描一直只受整轮 `moduleSeconds` 约束），mac 与 Windows 不再发送；Collector 仍兼容接受旧请求中的该字段。设计文档登记两端各自的超时预算（mac 90 / 10 s，Windows 150 / 30 s）。

### Fixed
- **定向刷新不再重弹其它订阅的出口告警 (C185)**：在仪表盘单独刷新某个订阅时，此前会把整份快照里所有被出口拦截的服务全部重新弹一遍黄色气泡（例如刷新 Claude 时 Codex 的「US ≠ JP」气泡再现），但实际上并没有对 Codex 发起新的出口探测。现在定向刷新只对目标 Provider 重新激活告警，全量刷新仍会提示当前全部阻断；定向刷新失败后的退避重试也保持在目标 Provider，不再放大成全量查询。
- **出口被拦截的订阅不再显示「刷新中」 (C186)**：被出口检测拦截后保留的是历史额度快照，窗口重置时间一旦过期，订阅卡窗口行右侧此前会一直显示「刷新中」，让人误以为刷新正在进行。现在阻断态的倒计时列统一显示「已拦截」，解除拦截或刷新成功后恢复真实倒计时。
- **默认纵向布局下「去设置」恢复可用 (C187)**：默认纵向级联看板里，出口问题卡的「去设置」此前没有任何反应（漏接回调）；现在与顶栏 Tab 布局一致，先关闭仪表盘再打开设置中心并定位出口校验卡片。出口预警气泡的跳转也改为先关面板再开设置，且仪表盘展开时不再叠加弹出气泡（对齐设计 03 §14 互斥门控）。
- **Windows 前端安全加固 (C178)**：Windows 应用的看板、设置、悬停预览与额度预警窗口启用严格内容安全策略（只允许加载应用自带脚本，不允许内联脚本与远程资源）；每个窗口只能调用它实际用到的后端命令（例如预警气泡只能收起自己或唤出看板，不能触碰凭据或更新安装），两个没有界面入口的凭据写入命令不再对任何窗口开放。预警气泡显示服务名等字段前做转义。界面与功能不变。
- **本机采集内存与缓存体积大幅下降 (C176)**：Collector 扫描 JSONL 会话时改为逐文件聚合，不再把全部观测同时留在内存；缓存条目改为紧凑格式（项目名按文件存一次、模型名按文件去重、去重键缩短、字段名缩写）。2,000 个 Claude 会话（40 万条观测）的热扫描峰值内存由 251 MB 降到 57 MB，缓存目录由 102 MB 降到 39 MB，热扫描由约 0.6 s 降到约 0.36 s，统计结果逐字节不变。升级后首轮会重建一次缓存。
- **本机冷扫描提速约 4 倍 (C175)**：Collector 写可再生缓存时不再逐条目强制落盘（macOS 上每条一次 F_FULLFSYNC）。2,000 个 Claude 会话（289 MB）的冷扫描由 18–20 s 降到约 4 s，产出逐字节一致；版本升级后全量重建缓存不再逼近 90 s 的整轮预算。掉电后若缓存条目为空或被截断，下一轮按损坏重建，统计结果不受影响。
- **mac 软件更新校验发布签名 (C174)**：mac 应用内更新此前只比对与安装包同源的 SHA256，随后剥离隔离属性，替换 Release 中的 `Bruce.zip` 与 `latest.json` 即可推送任意代码。现在安装前以内置公钥校验发布签名（与 Windows 更新同一把密钥，发布门禁断言两端一致），签名缺失或不通过时拒绝安装并提示「签名校验不通过」，不解压、不剥离隔离属性。已发布的 v0.15.0 安装包的真实签名可通过校验。发版作业本身被利用时签名仍会通过，这一残余风险不变。
- **删除订阅凭据后不再残留在备份文件 (C173)**：mac 删除账号时，被删的密钥此前会作为「上一版」留在 `credentials.json.bak`，直到下一次改配置才被覆盖。现在删除后主文件与备份都不再含该账号；凭据文件损坏时留下的现场副本只保留最近一份。
- **Windows 保存 Claude 刷新后的新令牌 (C172)**：Windows 版此前只回写 StepFun 的新令牌，Claude 订阅额度刷新换得的新令牌被直接丢弃，访问令牌一过期就只能重新导入登录态。现在与 mac 同口径写回（包括本轮采集失败时带回的新令牌），自动跟随本机 Claude 登录态的账号首次刷新后会自动保存；两端合并结果由共享对拍用例锁定。
- **订阅额度刷新换得的新令牌不再随失败丢弃 (C171)**：Claude 与 StepFun 的刷新令牌是一次性的，刷新成功后服务端即作废旧令牌。此前若紧接着的额度查询失败（如 429 限流、5xx、网络错误或超时），或本轮本机扫描失败 / 超时，新令牌没有写回，下一次刷新只能失败并要求重新登录。现在刷新成功即保留新令牌：查询失败的结果与整轮失败的错误响应都会带回新令牌，mac 先写回凭据再决定是否发布本轮结果；mac 采集外层超时也改为晚于采集进程自身的截止时间（默认 90 → 102 秒），确保到期时的响应能送达。另修复 mac 首次为本机 Claude CLI 登录态保存新令牌时写成采集进程读不到的格式，导致下一轮仍用已作废的旧令牌。Windows 侧的 Claude 写回见 C172。
- **CI 验证作业补齐 ripgrep 依赖 (C170)**：push 级「本地验证套件」在 macOS runner 上因缺少 `ripgrep` 失败——`check-bundle-resources.zsh` 把「命令不存在」误判成「打包脚本未调用共享资源函数」，报错与事实相反；`check-collector-fixtures.sh` 则静默跳过 fixture 凭证扫描（rg 未执行也输出通过）。CI 验证作业显式安装 `ripgrep`，两个脚本改为先 `command -v rg` 预检并明确报错，新增 `check-ci-tool-deps.mjs` 契约检查守住 CI 安装与脚本预检的一致性。
- **正式版打包补装 Nothing 主题字体 (C168)**：Developer ID 正式版脚本 `build-release-app.sh` 此前漏拷 `Assets/Fonts`，用它打出的包在 Nothing 主题下会静默回退为系统字体（当前 CI 发版走 `build-test-app.sh`，已发布版本不受影响）。两个打包脚本改为共用 `runtime-manifest.zsh` 的同一份资源清单投放并校验，本地验证新增 `check-bundle-resources.zsh` 防止再次漂移。
- **mac 自定义刷新间隔点别处即保存 (C167，修正 C160)**：设置页「刷新间隔 · 自定义」输入后点击别处或切走窗口即生效（此前只认回车，点别处后数字仍显示在框里却没有保存）；非法输入回到当前生效值，未改动时不重启刷新计时。
- **Agent / 模型品牌徽章补漏 (C166，修正 C161)**：Windows 端补登记 Cline 模型图形（此前 Cline 模型在 Windows 仍显示色点，mac 已是徽章）；Windows 真彩位图加载失败时改为显示矢量图形或字标，不再留下空白徽章；mac `AgentBrandBadge` 消除编译告警。两端品牌表新增共享对拍用例 `tests/fixtures/agent-brand-parity`，防止再次各改各的。
- **模型用量时序趋势图缩放 / 平移 / 刻度修复 (C165，修正 C162 / C163)**：
  - **不再劫持页面滚动**：鼠标悬停在图表上时，普通滚轮照常滚动设置页；缩放改为 mac ⌘ + 滚轮或触控板捏合、Windows Ctrl + 滚轮或触控板捏合，放大后水平滑动或拖拽平移；
  - **mac 捏合不再一捏到底**：捏合倍率相对手势起点计算，此前叠乘导致轻捏即跳到 4.0x 或 1.0x；缩放统一以视口中心为锚点；
  - **Windows 拖拽**：一次拖拽可连续平移（此前只能移一格）；点击两次后不再卡在拖拽态导致悬停探针失效；后台刷新不再把缩放复位，只有切换时间范围才回到全景；
  - **刻度**：按可见点数选 1 / 2 / 3 小时步长并锚定整点，平移时标签随数据移动；轻度放大不再退化成 4 小时步长；🔥 峰值胶囊两侧相邻刻度都会让位，不再与相邻标签贴住；
  - **费用维度**：🔥 胶囊与底部峰值 / 均值摘要改按费用计算，此前标的是 token 峰值；
  - 刻度与视口计算新增双端共享对拍用例 `tests/fixtures/timeline-axis-parity`。
- **订阅额度自动查询最短 3 分钟 (C164)**：C160 允许把刷新间隔设到 1 分钟后，订阅额度接口会跟着每分钟被查询一次，容易触发 429。现在额度查询周期取「刷新间隔」与 3 分钟中的较大值（双端共用 `collector-policy` 门禁，跳过回填的 fresh / stale 标注同一口径），本地 Token 统计仍按所选间隔采集；手动刷新、单 Provider 定向刷新与窗口重置后的重查不受此限。设置页「刷新间隔」说明同步注明。
- **设置中心「模型用量 · 时序趋势」X 轴拥挤修复与峰值胶囊高亮 (C162)**：
  - **修复分类轴全量挤占**：修复 macOS Swift Charts 对 `String` 离散分类轴忽略 `.automatic(desiredCount:)` 导致今日 24 小时及近 30 天全量标签首尾紧贴、边缘被截断为 `00:...` / `23:...` 的问题，改为通过 `WorkbenchAnalytics.timelineAxisTicks` 显式传入刻度集合；
  - **方案 A1 等步长 + 防撞吸附**：今日 24 小时采用 3 小时严格等步长（`00:00, 03:00 ... 21:00`），长周期按固定步长采样并收口末点；非网格峰值点若距最近基准刻度 $\le \text{minGap}$ 则自动替换邻近刻度防撞，否则追加；
  - **S2 峰值胶囊徽章（双端同构）**：X 轴峰值刻度渲染为 `🔥 <时刻>`（如 `🔥 15:00`）圆角胶囊徽章，文字与半透明胶囊底/细边框自动跟随峰值处主导曲线系列色（Agent / 模型 / Token 构成 / 费用切换时实时同步）。

### Added
- **更新 GPT-6.1 系列模型官方基准定价 (C169)**：
  - 更新 OpenAI GPT-6.1 系列模型定价：`gpt-6.1-sol` 调整为 $2.00 输入 / $10.00 输出 / $0.10 缓存读取；补齐 `gpt-6.1-terra`（$1.00 输入 / $5.00 输出 / $0.05 缓存读取）与 `gpt-6.1-luna`（$0.10 输入 / $0.50 输出 / $0.01 缓存读取）；
  - `config/pricing-catalog.json` 事实源、macOS `BuiltinModelPricingCatalog`、Windows `model_catalog` 与 Rust Collector 计费引擎全链路锁定与同步对齐。
- **模型价格表远端同步与维护页卡片 (T19–T21)**：
  - **价格表抽离与动态价卡契约 (T19)**：内置模型价格表从代码深层解耦至顶层 `config/pricing-catalog.json`，补充 `schemaVersion` 与 `updatedAt` 元数据；Collector 核心实现 `parse_and_validate` 校验与 `PricingTable::with_catalog` 动态构造，支持通过 `context.pricingCatalog` 动态注入，并严格校验版本防倒退与格式完整性；
  - **macOS 远端同步服务与维护页卡片 (T20)**：`BruceAppCore` 实现 `PricingCatalogSyncService`，支持后台按计划自动拉取远端价格表、SHA256 哈希完整性校验、原子更新与故障回滚；设置中心维护页新增「模型价格表」状态卡片，展示当前版本、发布日期与「立即同步」操作入口；新增 `PricingCatalogSyncHarness` 自动化验收套件（12 项测试，51 条双端对齐断言全绿）；
  - **Windows 远端同步与维护页卡片 (T21)**：Windows 端 `bruce-win-viewmodel` 与 Tauri 后端实现动态价卡读取、远端同步状态同步与维护页交互对齐；跨端单元测试、集成测试与前端对拍测试全部通过。
- **模型用量时序趋势图手势缩放、水平平移与动态 LOD 刻度步长自适应 (C163)**：
  - **手势交互与双端同构**：设置中心「模型用量 · 时序趋势」折线/面积图支持鼠标滚轮滚动（向上放大、向下缩小）与触摸板双指捏合缩放（1.0x ~ 4.0x），并在放大后支持水平左右拖拽平移视口；
  - **快捷缩放控制组**：顶部操作栏集成紧凑型 `[−] 1.0x [+]` 缩放按钮组；放大或平移时右上角浮现 `↺ 全景` 复位按钮，双击图表区域亦可一键复位；
  - **动态 LOD 分级刻度自适应**：基于视口切片模型（Slicing Viewport Model），全景（>18h）保持方案 A1 3h 严格等步长，中度放大（10h~18h）自动细化为 2h 等步长，深度放大（≤10h）展开逐 1 小时全量刻度；
  - **峰值跟随与手势探针解耦**：全局最大峰值仅在当前视口包含该时刻时高亮显示 `🔥 <时刻>` 系列色胶囊（移出视口不产生虚假峰值）；拖拽平移期间自动隐藏竖线探针与 tooltip 避免抢占焦点；图表底部提供 2pt 视口指示条实时呈现可视时间段在全周期中的绝对位置。

- **Agent / 模型身份升级为品牌徽章 (C161)**：
  - **真彩优先**：设置「Agent 表现」行首、归并模型行、模型 chip、时间线图例与仪表盘「Agent 用量」图例/逐小时行的色点，全部换成品牌徽章——有官方 App 位图的用真彩（ZCode / Codex / CodeBuddy），其余用品牌底色 + 官方图形（Claude clay 标记、Kimi、OpenCode、Grok）；
  - **逐档降级**：≥14pt 走真彩档并带 1.2pt 系列色环，保留「图表色 = 哪个 Agent」的映射；<14pt（模型 chip）落系列色瓷砖 + 白图形，避免位图缩糊；无素材退字标（Pi 的 π），Nothing 主题保持单色方角 + 绿阶档色；
  - **模型顺带消歧**：模型 chip 改为厂商图形，消掉 glm=ZCode、gpt=Kimi Code CLI、kimi 模型=Codex 的撞色歧义；未登记厂商仍保留原色点；
  - **素材纪律**：位图取自本机已安装应用内置图标并登记 SOURCES.json，生成器统一投放双端运行时目录并纳入 --check 字节比对；图表折线、堆叠柱、占比条配色一行未改。

- **刷新间隔预设与自定义、移除测试气泡入口 (C160)**：
  - **预设收敛**：设置页刷新间隔由 5/15/30/60 分钟四挡改为「3 分钟 / 6 分钟 / 自定义」三项；
  - **自定义分钟**：自定义值默认只读显示「X 分钟」并提供「编辑」入口，点击分段或「编辑」后才展开数字输入并聚焦；合法区间 1–1440 的整数分钟，超出区间或非整数输入还原为当前生效值且不写盘；打开设置时不再有输入框抢占初始焦点；
  - **历史值不丢**：既有的 5/15/30/60 等非预设值回显为「自定义」并保留原值，未配置仍默认 30 分钟；
  - **测试入口退役**：移除 macOS / Windows 设置页「额度预警气泡」行的「测试气泡」按钮及其 mock 触发通道。
- **订阅额度预警由系统通知升级为双端图标锚定气泡 (C159)**：
  - **交互升级**：全面退役操作系统系统通知弹窗（UNUserNotificationCenter 与 Windows Toast）；额度紧缺时在 macOS 菜单栏图标及 Windows 托盘正下方弹出轻量非激活无焦点微卡气泡（280pt 方案 A，鼠标悬停常亮，6s 静默淡出，点击直达主看板，不打断前台键入）；
  - **三档阶梯与倒计时**：升级为 [50%, 80%, 95%] 三档阶梯评定与跨档去重，支持 R3-A 电子表秒级倒计时跳动与用量平滑增长弹簧动效；
  - **Nothing 极客点阵与全主题适配**：深度适配 Nothing 主题（点阵字体、14 段方块点阵迷你进度条、方正微卡与高对比度边框）与经典/Fluent 毛玻璃圆角卡片；
  - **排版防折行与零空格**：周期标签规范为「每5小时」零空格 Chip，声明 `.fixedSize()` 刚性约束并提升排版优先级，杜绝长服务名下的意外折行；
  - **设置项**：原「系统通知」平滑演进为「额度预警气泡」并复用配置键。
- **订阅卡空状态与 Tab 回退修正 (C157)**：
  - **两态空态**：未配置任何仪表盘可见订阅时订阅卡不再整张消失，显示「未配置」空态（尚未添加订阅 → 添加订阅）；已有启用且验证通过的订阅但本次采集没有返回额度时显示「无数据」空态（暂未获取到额度 → 刷新额度）。仅添加未验证、验证失败、需重新登录、已停用与临时屏蔽的 Jev 一律归入未配置，不引入第三态；
  - **Tab 不再错卡**：Tab 模式选中订阅页签时显示空态卡，不再回退成 Token 用量卡；
  - **直达配置**：「添加订阅」直接打开设置「订阅额度」页（macOS `SettingsWindowController.present(category:)`；Windows 经同源 `localStorage` 深链，打开失败自动撤回）；
  - **双端同构**：判定口径、文案、虚线空位框与折叠行为 macOS / Windows 一致。
- **额度条与余额数字的更新动效 (C158)**：
  - **量条**：刷新带来的用量变化从旧值增量过渡到新值（0.85s 临界阻尼弹簧，零过冲），三档颜色交叉淡入，增长时右缘高光加一次扫光；Nothing 分段逐段点亮，动画期前沿段提亮；
  - **数字**：百分比与量条同拍逐位滚动，可用余额与 Credits 胶囊 0.6s 逐位滚动；`--` 占位与首次出现不滚动；
  - **门控**：面板隐藏、动效总开关关闭或系统减弱动态效果时全部直接落值，时长 / 曲线 / 门控由 `MeterMotionPolicy` 单点裁决；
  - **Windows**：全量重建 DOM 后按稳定 key 用 Web Animations 从旧值补间，数字列静止态与改动前逐像素一致（真实 Chromium 内核对拍无几何差异）。

## [0.15.0] - 2026-10-29

### Added
- **双端仪表盘物理卷轴抽屉展开动效 (C137)**：
  - **macOS 端**：以菜单栏图标为顶边固定锚点，自顶向下展开至目标高度（240ms `cubic-bezier(0.16, 1.0, 0.3, 1.0)` 阻尼曲线），内容采用低优先级垂直约束避免挤压形变，逆向回卷（140ms easeIn）后隐藏并归还焦点；支持 Reduce Motion 降级与连击打断保护；
  - **Windows 端**：通过 CSS `clip-path` 与硬件加速 `transform` 实现任务栏托盘侧物理卷轴展开（260ms）与逆向回卷收拢（140ms），并在 transitionend 后触发后端隐藏。
- **全局界面动效总开关 (C145)**：
  - **单一裁决源**：新增 `MotionPreference`（`跟随系统` / `始终播放` / `始终关闭`，默认跟随系统），解析规则唯一：`suppressed = (never) ‖ (system ∧ 系统减弱动态效果)`；macOS 收在 `OnboardingCoordinator.motionSuppressed`，Windows 收在 `app.js` 的 `motionSuppressed()`；
  - **macOS 全覆盖**：SwiftUI 的 `\.accessibilityReduceMotion` 为只读环境值无法覆盖，故自建可写环境键 `\.motionSuppressed`，在仪表盘面板与设置窗口两个宿主根注入，统一受控 19 处 `withAnimation`、5 处 `.animation()`、菜单栏刷新指示环与卷轴开合过渡；系统设置在运行中变更经 `accessibilityDisplayOptionsDidChangeNotification` 即时重算；
  - **Windows 全覆盖**：`AppSettings.motionPreference` 驱动 `<html data-motion>`，CSS 以 `html[data-motion="off"]` 全量闸门替换原 `prefers-reduced-motion` 媒体查询与 JS 判据的双重裁决，系统设置在运行中变更经 `matchMedia` change 事件重算；
  - **卷轴缓动曲线修正**：展开曲线由 `cubic-bezier(0.16, 1.0, 0.3, 1.0)`（前 45ms 即走完 74.5% 行程，视觉等同瞬移）改为 `cubic-bezier(0.22, 0.61, 0.36, 1)`，起始不透明度改为 0。

- **订阅多账号自定义名称 (T18)**：
  - **默认名**：新建账号统一使用「`<Provider> · 账号 N`」，N 为该 Provider 内最小未占用序号；Codex 优先用邮箱前缀。新名称不再写入 API Key 前 8 位，消除 Key 前缀泄漏与不可读哈希；存量账号不自动改名；
  - **重命名**：macOS 三处账号列表（API/Kimi/DeepSeek/火山/智谱/StepFun/Jev/Cline 配置对话框、通用订阅外壳、Codex 账号区）与 Windows 账号行均提供入口，只编辑标签，Provider 前缀、accountID、凭据与 collector service ID 不变；空输入恢复默认名，同 Provider 重名就地拒绝；
  - **保存安全**：重复粘贴同一凭证或令牌轮换不覆盖自定义名；StepFun 换站点时保留标签、仅重建站点前缀；站点判定改为名称开头的精确前缀，自定义标签里的「国际」不再误判站点。

### Fixed
- **面板滚动/回弹后内容高度与窗口高度失步 (C147)**：
  - **高度单一真源**：控制器记录 `lastContentSize` / `pendingContentSize`，过渡中或隐藏时上报的尺寸不再丢弃，动画结束与面板重新可见时补应用一次；打开面板优先用最近上报值而非 `fittingSize`；
  - **顶边锚定与屏幕夹取**：窗口 frame 统一经 `DashboardPanelSizingPolicy`，顶部不高于 `visibleFrame.maxY − 8`、底部不低于 `minY + 8`，内容超高时压缩高度；
  - **宿主视图锚定**：`hostingController.view` 改为显式 required 高度约束，并在每次窗口尺寸落定后 `realignContentToTop`，内容只向下溢出被视口裁切，不再整体平移；
  - **测量稳定**：卡片栈高度上限由计算属性改为视图缓存值，在出现、面板重新可见与屏幕参数变更时刷新，滚动/开合期间不再随键盘窗口抖动。
- **凭据存储「配置」不再是死按钮 (C156)**：
  - 该按钮自 C001 起只调用 `configureKeychainAccess()`（写配置、无界面），已配置用户点下去界面毫无变化，被判定为「点了没用」；
  - 现改为打开「凭据存储」面板：显示当前状态（已配置 / 未配置 / 访问被阻断）、存储位置与 0600 权限说明，点「重新配置」才执行写入；首次未配置的自动引导复用同一面板的解释文案。
- **Windows 启动或看板显示失败时用户拿不到任何线索 (C150)**：
  - **不再静默退出**：初始化失败原以 `expect` 直接结束进程，发布版又关闭控制台，用户只看到程序一闪而过。现改为按固定阶段码弹出原生提示（`TAURI_INIT_FAILED` / `DASHBOARD_WINDOW_MISSING` / `DASHBOARD_SHOW_FAILED`），不依赖 WebView 是否创建成功；
  - **看板显示失败不再被丢弃**：`show` 返回错误此前被忽略，现在分类为可见故障；焦点获取在窗口已显示后仍保持非致命，不把 Windows 前台激活策略的限制误报为启动失败；
  - **诊断内容收敛**：提示只由阶段码生成，不包含原始异常文本、完整路径、账号或凭证；一次性闸门保证失败不会反复弹窗或递归报错。
- **Windows 本地打包失败仍可能复制旧产物并报告成功 (C151)**：
  - **退出码逐条检查**：`cargo install` / `cargo tauri build` / `cargo build` 失败即停止，不再继续走到复制与 SHA256 步骤；
  - **产物按下标而非时间挑选**：原先按目录内最新 `LastWriteTime` 取安装包，增量构建复用未改写文件时会选错版本甚至拾取上一轮残留；现按 `tauri.conf.json` 的 `productName` / `version` 与目标架构精确匹配文件名，缺失即非零退出；
  - **目标与目录显式化**：构建目标取自 `CARGO_BUILD_TARGET` 或 `rustc -vV` 的 host 并显式传参，中间产物默认收拢到 `local/build-win/cargo-target`，越出 `local/` 的 `CARGO_TARGET_DIR` 直接拒绝；
  - **签名残留拦截**：`--no-sign` 构建遇到 `local/dist` 中同名旧签名时先失败，避免把旧签名与新安装包混搭；
  - **回归固化**：新增 `scripts/tests/test-build-win-app.ps1` 故障注入行为测试并接入 CI `verify-windows`。
- **Windows 启动后没有可见入口、重复启动只多一个静默进程 (C149)**：
  - **启动即呈现面板**：三个窗口此前全部 `visible: false` 且启动不显示任何窗口，用户双击快捷方式后只能自己去找托盘图标（Win11 新装应用的图标默认收进溢出区，而默认热键为空）。现 `setup` 末尾经统一入口呈现看板，双击启动即视为一次显式唤出；
  - **单实例**：接入 `tauri-plugin-single-instance`（首个注册），第二次启动唤出既有面板后退出，不再起第二个无声无窗口的进程；
  - **统一唤出入口**：托盘左键/托盘菜单/热键/预览卡展开/启动呈现/第二次启动统一走 `reveal_dashboard`（先 `record_shown` 再 `show`），修正预览卡展开漏记显式唤出、导致不参与 180ms 瞬态失焦保护的不一致；
  - **悬停预览卡事件授权**：`preview` 窗口此前不在任何 capability 内，`event.listen` 被静默拒绝，420px 预览卡收不到 `dashboard-updated`。新增最小权限的 `preview-panel` capability，并在 `check-win-frontend.mjs` 增加「订阅事件的窗口必须有 listen 授权」的结构断言（缺授权即 CI 红灯）；
  - **结构门禁修复**：`check-win-frontend.mjs` 的提前退出位于 T11 结构断言之前，那些 FAIL 只打印不影响退出码，现把退出判定移到全部断言之后。
- **macOS 仪表盘展开/收起与 Tab 切换的弹簧抖动 (C148)**：
  - **面板高度单一动画源**：内容高度变化统一折算成一次 0.30s `easeInOut` 窗口高度动画，同拍多条上报先经 30ms 合并成一个目标（此前每条上报各起一条 0.20s 窗口动画，反复重新起步读作弹簧回弹）；宿主视图改为四边贴合窗口、根视图去掉 `fixedSize`，视口弹性伸缩，底栏随窗口下边缘同步移动，消除「底栏先跳到位、窗口边缘追赶」的错位与底部空壳帧；
  - **交换态显式高度**：卡片正文、多账号段与 Tab 单卡改为 `ZStack` + 实测自然高度 + 显式 `frame` 插值（新增 `DashboardSwapHeight` 裁决），Tab 切换去掉 `spring(damping 0.82)` 过冲曲线，高度不再先冲高再缩回；屏高上限收敛到 `DashboardPanelSizingPolicy` 夹取，删除视图内的 `maxStackHeight` 缓存；
  - **标题行折叠交接**：拖拽手柄常驻、占位宽度随折叠态插值（展开 0 宽），收起摘要与「最后更新 / LIVE」改为接力淡入（退场 0.07s、入场延迟 0.06s），消除标题横向跳动与文字压在量条上的叠影。
- **macOS 构建源码告警清零 (C140)**：
  - **跨模块主题类型导入**：`ProviderBrandBadge` 显式 `import BruceOnboardingCore`，不再依赖 `BruceAppCore` 的传递可见性引用 `ResolvedTheme`，消除 Swift 6 implementation-only 可见性告警；
  - **WebKit Cookie 清理时序**：`StepFunWebLoginView` 清空登录缓存改用 `await cookieStore.deleteCookie(_:)`，全部 Cookie 删除完成后再重载页面，消除 async 替代告警并修正清理与重载的并发竞态。
- **构建源码告警清零（第二批）(C143 / C144)**：
  - **滚动条压制观察隔离 (C143)**：KVO 与通知回调改经 `nonisolated` 入口建立主线程语义（主线程 `MainActor.assumeIsolated` 同步压制，异线程交主队列），`deinit` 直接释放 KVO 观察与通知 token，不再调用 MainActor 隔离方法；
  - **设置下拉与测试卫生 (C144)**：`ProviderPopUpPicker.Coordinator` 标注 `@MainActor`，与 SwiftUI 协调器契约一致；`NativeLifecycleHarness` 的取消退出用例补断言「存在运行任务时先安排宽限期回调」，消除死变量。

### Changed
- **技术债批次收口 (C130–C136)**：
  - **TD-003/006 总账校准 (C130)**：Windows Provider 清单与四处巨型文件切分均已由既有实现落地，从远期债务池移除；
  - **TD-008/010 边界定稿 (C131)**：旧格式凭据迁移只在 macOS 侧发生（Windows 无历史格式）；`collector-credential` 只读探测函数定位为测试/兼容面，并写入设计 02；
  - **TD-012 滚动条压制事件化 (C132)**：面板滚动条压制由 0.3s Timer 轮询改为 KVO + 系统通知事件驱动，隐藏/离窗即解除观察；
  - **TD-009 菜单栏额度门禁 (C133)**：菜单栏「最低/平均剩余额度」与仪表盘共用验证门禁，未验证 Provider 不再影响菜单栏；
  - **TD-004 缓存原语收敛 (C134)**：JSONL / SQLite 缓存与 Codex 头尾指纹统一到 `collector-local::cache_util`，原子写盘补 `sync_all`；
  - **TD-011 Windows 设置前端拆分 (C135)**：`settings.js` 由 3,258 行拆分为共享状态 + 订阅 / 工作台 / 计费 / 维护分节脚本 + 56 行壳层，脚本按 `settings.html` 固定顺序加载；
  - **TD-005 重试契约通用化 (C138)**：`codexQuotaRetryOnly` 改为通用 `quotaRetryOnly`，额度计划一律经 `build_account_plan`，删除 codex 专属编排入口，并补非 codex provider 的重试回归；
  - **TD-002 峰谷/分档计价 (C139)**：`TokenBucket` 增加计价类别份额，DeepSeek V4 Pro 峰值 `00:30–16:30 UTC` 按 `$1.32/$3.96`、Qwen3.7 Plus 单请求 `>256K` 按 `$1.20/$4.80` 计费；SQLite/JSONL 缓存保留份额并升聚合版本。
- **设置页去除冗余说明文字 (C146)**：
  - **开关状态字移除**：macOS 通用页「锁屏暂停订阅刷新」「系统通知」与 Windows 维护页「系统通知」不再在开关旁渲染「已开启 / 已关闭」，开关开合位置即唯一状态表达（改写 C112 §5 的居左状态字契约）；
  - **软件更新卡去噪**：「自动检查更新」行去掉状态字；「当前版本」行去掉「正式版 · 从 GitHub Releases 检查 (...)」频道小字（dev 构建的降级小字同步移除），只保留等宽版本值；`UpdateCopy` / `update-presentation.js` 与共享 fixture `tests/fixtures/update-copy-parity/cases.json` 同步删键。
- **设置窗口侧栏改按窗口宽度锁定比例 (C152)**：
  - **比例锁定**：侧栏由固定 216pt 改为窗口内容宽度的 **17.6%**（1000pt 窗口下 176pt、右侧面板 823pt），窗口缩放时左右比例保持不变，160pt 为长标签可读性下限；macOS 统一由 `BruceAppCore.SettingsWindowMetrics` 计算，Windows `.sidenav` 以同比例 CSS 表达；
  - **默认尺寸**：设置窗口内容区默认 1040×680 → **1000×680**（mac `setContentSize` 与 Windows `tauri.conf.json` 同步），最小 980×620 不变，仍可自由缩放——锁定的是比例而非长宽；
  - **回归护栏**：新增 `SettingsWindowMetricsHarness`（默认尺寸 / 多宽度比例恒定 / 比旧值收窄 / 单调增长 / 非法输入兜底），Windows `frontend.test.mjs` 增补侧栏比例与窗口可缩放断言。
- **设置通用页配置项按功能分组重排 (C153)**：
  - **macOS 行序**：配色模式 → 界面风格 →（模糊风格）→ **界面动效** → 仪表盘卡片布局 → 刷新间隔 → 锁屏暂停订阅刷新 → 系统通知 → 凭据存储 → 外部 CLI 来源，外观类（含动效）聚在前，再看板呈现、刷新行为，最后通知与凭据安全；
  - **Windows 同构**：界面风格 → 界面动效 → 看板布局 → 刷新间隔 → 系统通知，与 mac 去掉平台独占行后的相对顺序一致；
  - **回归护栏**：`frontend.test.mjs` 新增通用页行序源码断言，并把「设置保存串行化」用例从分段控件下标定位改为按 `setting-interval` id 定位，避免行序变动造成误报。
- **凭据存储行去掉重复状态表达 (C154)**：
  - 已配置态不再渲染绿色「已配置」文字，只保留主按钮；按钮文案由「重新配置 / 配置 / 修复」统一为「配置」，三态共用同一处置入口；
  - 「未配置」「访问被阻断」两条需要用户处置的警示仍保留（warn 黄字，紧邻按钮）。
- **设置窗口行内按钮统一颜色与尺寸 (C155)**：
  - 凭据存储行的「配置」由主按钮改回中性次按钮，与订阅额度行的同名「配置」一致；主按钮只保留给区块级主动作（「添加…」「确认授权」）与对话框确认，危险操作仍用 danger；
  - `FluentButtonStyle` 为非 link 角色加 64pt 最小宽度并居中，短标签按钮（配置 / 管理 / 预览 / 导出 / 录制 / 清除）等宽，行尾控件成列对齐。

## [0.14.0] - 2026-10-27

### Added
- **额度策略请求 / 响应契约 (T14)**：新增 `schemas/policy-request-v1` / `policy-response-v1`，额度门禁与回填的入口只接收订阅服务列表与时间等纯数据，拒绝未知字段与任何凭据形态的字段，错误以诊断码返回。该契约先以 `Bruce-collector policy` 子命令提供给 macOS，T16 起改为 App 进程内调用，子命令在同一版本内退役。
- **macOS DMG 磁盘镜像安装包支持与 CI/CD 自动发布 (C114)**：
  - **DMG 打包工具脚本 (package-dmg.sh)**：新增 `scripts/package-dmg.sh`，将 Universal 2 架构的 `Bruce.app` 与 `/Applications` 软链接封装为带卷名 `Bruce` 的标准 UDZO 压缩 DMG 磁盘镜像，便于用户首次下载后开箱即用、一键拖拽安装；
  - **本地构建联动**：`scripts/build-test-app.sh` 与 `scripts/build-release-app.sh` 支持 `--dmg` 参数，可在组装完成 `Bruce.app` 与 `Bruce.zip` 后同步产出 `dist/Bruce-<version>.dmg`；
  - **CI/CD 流水线附加资产与校验和**：`.github/workflows/ci.yml` 的 `build-release-app` 与 `release` 作业接入 `--dmg` 构建与镜像完整性校验，并将 `Bruce-<version>.dmg` 纳入 `SHA256SUMS` 和 Release 上传清单，与应用内更新依赖的 `Bruce.zip` 资产并存。
- **Windows 系统托盘动态配额环与 420px 亚克力微缩实时预览卡 (T12)**：
  - **托盘动态配额环与状态指示**：Rust 后端基于聚合快照与视图模型，实时提取最紧俏 Provider 剩余百分比与四色健康状态灯（翠绿/琥珀/科技红/离线灰），纯数学内存绘制 32×32 动态透明配额环图标，动态同步托盘原生 Tooltip（`Bruce · 额度剩余 XX% · 运行正常 | 今日 $X.XX`）；
  - **420px 亚克力微缩实时预览卡**：在任务栏托盘悬停时弹出无边框、卡片级圆角（12px）、半透明 Fluent 亚克力（Mica/Acrylic）微缩子窗口；展示 42px 环形仪表、滑动窗口重置倒计时、今日费用/Token 以及活跃 Agent 状态点阵；
  - **优雅调度与互斥保护**：当主看板已打开时鼠标悬停托盘静默不唤起微缩卡，避免窗口重叠争抢；微缩卡失焦、移出鼠标 350ms 或按 ESC 平滑淡出自动隐藏；点击微缩卡内「展开完整看板」一键无缝唤起主面板；
  - **设置中心开关联动**：设置中心「通用」面板新增「托盘实时预览」开关（状态居左、开关居右），支持自由开启/关闭悬停弹出，配置即时持久化。

### Fixed
- **测试版打包冒烟恢复可用 (C129)**：C116 改写本机缓存格式后，打包脚本里的「旧缓存重建」冒烟仍按旧文件格式查找 Kimi 缓存条目，`scripts/build-test-app.sh` 与 CI 的测试版构建在组装完 App 后恒失败；冒烟改为按新格式定位条目并验证旧版本条目会被重新解析。采集端行为不变。
- **macOS 凭据存储说明更正 (C127)**：订阅凭证保存在本机凭据文件（`~/Library/Application Support/Bruce/credentials.json`），但多处界面仍称「Keychain / 钥匙串」——写入或删除失败时提示「请在 Keychain 中手动检查」会让人去钥匙串里找不存在的条目。界面文案、错误提示与无障碍提示统一改为「本机凭据文件」，配置对话框说明与 Windows 逐字一致，设置页「钥匙串访问」改为「凭据存储」并如实说明旧版钥匙串凭证的自动迁移。
- **未配置订阅时不再显示「部分失败」(C124)**：没有任何订阅凭证（或未同意云端授权）时，采集端此前仍输出两条「CC Switch 云端额度」/「Codex 账号额度」占位，使每一轮纯本机统计都被判为部分失败（Windows 状态灯恒为琥珀色）；现不再输出占位。同时更正 Claude Code 行「当前经 CC Switch 路由」与桌面小组件「经 CC Switch 查询 / 按 CC Switch 定价表估算 / 每 30 分钟刷新」等过时说明。
- **macOS 每轮刷新的主线程卡顿降低约 90% (C121)**：保存与读取用量快照时不再把同一份数据反复整体解析与校验（此前每轮约 0.3 秒主线程耗时，界面会短暂卡顿），本机真实快照实测保存 192 ms → 17 ms、读取 71 ms → 0.2 ms；不再额外写一份与上一份快照相同的备份文件。
- **macOS 新启用的订阅立即查询额度 (C120)**：macOS 只检查上一轮已有数据的订阅，重新开启的订阅要等其他订阅到期才会首次查询（最长一个刷新间隔）；现与 Windows 一致按当前启用的订阅逐个判断，新启用的立即查询，已停用订阅的旧数据不再触发查询，没有启用任何订阅时不再发起额度请求。两端的判定改由同一份共享用例校验。
- **移除恒为占位的 Orca 行 (C119)**：Orca 内置 Codex 的会话一直计入 Codex 行，Orca 行因此恒显示「未发现会话记录」；现删除该行。Windows 设置页会话探针同步删除 Orca 行，并在 Codex 行注明含 Orca 内置 Codex。
- **订阅限流与 provider 归属改读显式字段 (C118)**：collector 为每条订阅服务显式下发 `provider` 与 `failureKind`（此前仅 Codex 带 `failureKind`），mac 与 Windows 的 429 冷却记账与 provider 归属改读这两个字段，不再从 service id 前缀推断 provider，也不再在提示文案里查找「429 / 限流」；旧版本落盘的 artifact 缺少字段时回退原推断，升级后冷却状态不丢失。
- **Codex 缓存按文件复用 (C117)**：Codex 由「整树一份聚合快照」改为按文件缓存与窗口无关的用量观测，正在进行的会话追加时只重解析该文件，跨日与改窗口长度直接命中，热刷新也不再为全部 rollout 读取头尾指纹（冻结日志实测追加 / 次日首轮 0.04 s → 0.01 s，结果逐字节一致）。SQLite 源经实测评估保留现有缓存方式（全量读取约 60 ms/天，改造会拖慢每轮热刷新）。
- **本机缓存跨日不再失效 (C116)**：JSONL 源（Claude Code / CodeBuddy / Grok / Pi / Kimi Work / Kimi Code CLI）的缓存条目改为只保存与采集窗口无关的用量观测，身份不再包含「今日」与窗口天数，每天首轮刷新与改动窗口长度都直接命中缓存（冻结日志实测次日首轮 0.18 s → 0.02 s，结果逐字节一致）。Kimi Code CLI 并入共享 JSONL 缓存引擎，删除约 1,800 行旧版专用缓存引擎与流式聚合代码，旧引擎遗留的缓存文件自动清理。
- **Windows 托盘配额环与悬停预览卡读取真实面板字段 (C115)**：T12 交付的托盘速览与 420px 预览卡按面板中不存在的字段（`subscriptions` / `totalCostText` / `agents` / `resetsIn` / `status`）取数，托盘恒显示「额度剩余 100% · 今日 $0.00」、预览卡恒为 100% / 0 活跃。改为读取真实字段（跳过失败服务，与 mac 菜单栏配额环同口径），无配额窗口时只画底轨并在提示中省略，预览卡改读后端 `panel.preview`（与托盘同一份数据、状态灯同 C100 判定表）；托盘指针移动不再逐次读取设置并重复定位窗口。
- **软件更新旧版本信息残留治理 (C113)**：
  - **Windows 跳过版本追平自动清除**：修复用户跳过版本后升级至新版本时，因 `offered` 为 `None` 导致 `update_skipped_version` 在 `settings.json` 中永久残留的缺陷；`software_update.rs` 引入 `local_version` 比较，在应用启动首检与检查更新中判定本地版本追平或超过跳过版本时自动调用 `persist_update_fields` 清除跳过记录，严格对齐设计 07 §4.2 R4；
  - **macOS 启动即时比对清空**：`SoftwareUpdateService.start()` 启动时立即校验 `preferences.skippedVersion <= localVersion`，满足条件即刻清空 `UserDefaults`，无需等待 30 秒及联网请求，杜绝离线或关闭自动更新时的偏好滞留；
  - **自替换回滚安全保护**：`SoftwareUpdateInstaller` 新增 `removeWorkingArtifacts(keepBackup: true)`，在原子替换遭遇极端回滚失败时仅清理临时工作包、保护旧版完整备份目录不被误删。
- **设置中心统一悬浮极客高斯错误胶囊浮岛与 0px 布局防抖 (C111)**：彻底移除原 `ScrollView` 顶格裸插入的 `settingsErrorMessage` 导致的面包屑与标题剧烈下沉（CLS +38px 位移彻底归零）；右侧内容视口改用 `.overlay(alignment: .top)` 悬浮挂载 8pt 卡片级连续圆角、420pt 固定宽、42pt 标准舒适高的高斯毛玻璃胶囊；集成关闭按钮外圈 24×24pt 环形微圆环 4 秒平滑倒计时闭合，支持鼠标悬停 (Hover) 自动暂停并高亮 Accent 蓝，支持中心 ✕ 随时手动清除；增加侧边栏切 Tab 瞬时错误自动清除机制，彻底消灭跨 Tab 泄漏残留。
- **发版前置核实规则 (C105)**：`docs/devel/design/07-软件更新.md` 新增 §4.2 R1.4 —— 打 tag 前必须逐项核实 `VERSION` 与 `tauri.conf.json` 的 `version` 一致、`CHANGELOG.md` 存在 `## [<VERSION>] - <日期>` 版本块、并以 `gh secret list` **实测** `TAURI_SIGNING_PRIVATE_KEY` / `_PASSWORD` 已配置；卡片或文档内声称「已写入 secrets」不作为依据。源于 2026-10-26 v0.13.0 首发事故：T09 卡 check-5 声称密钥已同步写入 GitHub Actions secrets，实际仓库无任何 secret，导致 `release-windows` 按 fail-closed 退出、Release 停在草稿。
- **macOS artifact 逐日校验复用 ISO 格式器 (C106)**：`ArtifactStore` 逐日校验不再每轮新建 `DateFormatter`（解析开销约为复用格式器的 100 倍），热路径 ISO 解析统一走共享格式器，消除每轮刷新约 2 秒主线程 CPU；新增满尺寸（10 agent × 182 天）校验耗时用例。
- **Claude 单价按 Anthropic 官方校正并按 TTL 计价缓存写入 (C107)**：Opus 系列单价由高估约 70% 校正为官方口径，`cache_creation` 按 5 分钟 / 1 小时 TTL 分别计价（1 小时写价高于 5 分钟），设计 01 计费规则同步回写。
- **价卡单一事实源 pricing-catalog.json (C108)**：设置页展示单价与采集端计费同源，消除 `deepseek-v4.1-flash` 展示 `$0.15` 而按 `$0.30` 计费的漂移；新增 `scripts/gen-pricing-catalog.mjs` 由单一事实源生成两端价卡。
- **Windows 出站网络 command 移出主线程 (C109)**：设备码登录与订阅额度验证的阻塞式网络调用改为异步 command，不再冻结托盘与界面；设计 05 回写「主线程不得发起阻塞式出站网络」规则。

### Changed
- **窗口边界唤醒与刷新退避改为跨端共享 (T17)**：macOS 与 Windows 的额度窗口边界唤醒、刷新退避提为共享 `collector-policy::refresh` 的一份实现（Windows 进程内、mac 经静态库 C ABI 进程内调用），原两端公式删除；新增 `tests/fixtures/refresh-policy-parity` 双端对拍用例。行为不变，仅统一两处边界口径：重试计数 0 与 1 同为首个重试档、窗口重置时间接受数值小数。
- **macOS 额度策略改为进程内调用 (T16)**：macOS 链接共享策略的 Rust 静态库（Universal 2），额度门禁与回填在 App 进程内计算，单次约 0.06 ms（此前经采集端子命令约 5 ms），App 本体增大约 1.3 MB（+6%）。采集端的 `Bruce-collector policy` 子命令随之退役。直接 `swift build` 前需先运行 `zsh scripts/build-policy-ffi.sh`（验证与打包脚本已自动调用）。
- **macOS 额度门禁与回填改用共享实现 (T15)**：macOS 刷新时的额度查询门禁与回填改为调用与 Windows 相同的 Rust 实现（T15 经采集端子命令，T16 起在 App 进程内），删除 Swift 版本，两端不再各写一份。策略计算失败时本轮不更新也不猜测查询范围，按采集失败重试，界面继续显示上一轮数据；本轮换发的登录令牌照常保存。
- **订阅额度门禁与回填改为跨端共享的一份实现 (T13)**：额度查询门禁与回填从 Windows 端提为采集端共享 crate `collector-policy`，Windows 改为调用它；新增双端回填共享用例后发现并统一了四处分歧——macOS 查询失败时余额型订阅（如 DeepSeek）不再丢失上次的余额金额；Windows 被跳过查询的订阅卡保持原位置，不再被挪到末尾；成功结果已带的新鲜度标记不再被改写；旧版快照中「查询成功但无数据」的记录可作为失败时的回退值。
- **Windows 运行时核心按职责拆分 (C128)**：`runtime_core.rs`（1,639 行）拆出窗口激活与快捷键、看板几何、状态灯三个子模块，代码逐字移动、对外路径不变。
- **采集端本机扫描接口收敛 (C126)**：不走缓存的扫描函数只作为测试对拍的参照实现编入测试构建，`collector-local` 对外只保留缓存扫描接口。
- **README 与设计索引对齐现状 (C125)**：README 版本号更新为 v0.13.0，补充软件更新与用量分析工作台特性、`updates/` 数据目录，Harness 数量与设计基线范围按现状更正；设计中心索引的「最后更新」与各设计文档同步；设计文档中的刷新间隔可选值按实现更正为 5 / 15 / 30 / 60 分钟。
- **采集请求契约清理 (C123)**：两端不再发送采集端从未读取的 `localPricing` 能力与 `subscriptionQuotaOnly` / `subscriptionProviders` 标记，凭据白名单移除无人写入的 `providerEnv`（Windows 旧凭据文件中的该字段读取时丢弃，不影响其它凭据）；采集端改为显式拒绝这些字段。
- **采集端额度执行精简 (C122)**：删除从不生效的账号并发许可与两层账号去重（single-flight）脚手架，额度查询的并发上限与结果不变。
- **设置中心分段选择器高对比浮岛、开关状态居左对齐与模型用量统一更名 (C112)**：
  - **分段选择器选中对比度跃升**：浅色模式激活项采用纯白微浮岛 (`#FFFFFF`) 配合 `0.8px` 柔和边框与立体软投影，文字转为纯深黑 (`#0F172A`)；深色模式激活项采用明亮灰阶浮岛 (`#343946`) + 高亮描边 + 微阴影，文字为纯白，彻底解决此前配色模式、界面风格、仪表盘布局、刷新间隔分段选择器与轨道底色差过小（1/255）导致无法辨别激活项的问题；
  - **开关状态文字视线流统一居左**：「锁屏暂停订阅刷新」与「系统预警通知」开关说明文字统一由开关右侧移至开关左侧，规范为 `[已开启/已关闭] [Toggle 开关]` 统一视线流排布；
  - **概念统一更名为「模型用量」**：双端设置侧栏导航项、面板标题、面包屑、授权配置行等统一更名为「模型用量」，准确表达 Token 深度分析与各模型统计的业务内涵。
- **本机扫描提速：缓存一次性写盘、解析前字节预筛、次要源并行扫描 (C110)**：五处缓存写盘由 `serde_json::to_writer` 直写未缓冲文件改为 `to_vec` 后单次 `write_all`（Claude 冷扫内核态 0.61 s → 0.03 s）；行读取复用缓冲、JSONL / Codex 以 `memchr::memmem` 字节预筛跳过非用量行；8 个次要源改为 `local_workers` 工作池并行、按固定源序合并。冻结日志副本实测冷扫 2.15 s → 0.17 s，artifact（去 generatedAt）逐字节一致。
- **本地验证脚本 verify-local.sh 提速 (C104)**：17 项 Swift Harness 由 17 次串行 `swift run`（每次重解析依赖与重编译）改为 `swift build --build-tests` 一次性多核并行编译 + 经 `--show-bin-path` 直接运行二进制；`find` 剪枝由 `'./.build'` 修正为 `'*/.build'` / `'*/node_modules'` 递归排除子模块缓存。全量验证耗时 11m39s → 24.3s（约 28.7×），17 项 Harness 覆盖与输出 100% 等价。

## [0.13.0] - 2026-10-26

### Added
- **macOS 应用内软件更新 (T10)**：
  - **维护页「软件更新」卡（方案 B）**：设置中心「维护」页顶部新增分组，三行（自动检查更新开关 / 当前版本 / 检查更新 + 上次检查时间）+ 底部状态区，结构与逐字文案对齐高保真 demo `apps/win/demo/win-settings-update-flow-demo.html`；有可用更新时「维护」导航项尾部出现 6pt 蓝色发光角标；通用页原「版本」行移除，侧栏底部版本号带 `v` 前缀。
  - **检查与自动检查**：仅请求 Releases latest-download 直链 `latest.json`（不调用 GitHub API，超时 10 秒），semver 纯函数比较；自动检查默认开启、启动 30 秒后首查、此后每 24 小时一次，失败完全静默，仅手动检查失败在状态区与状态行告警；「跳过此版本」持久化，远端出现更新版本时自动恢复提醒；裸 `swift run` 等无 bundle 版本场景降级为「开发版本」且不发起网络请求。
  - **下载校验与自替换安装**：下载到 `~/Library/Application Support/Bruce/updates/`（进度可取消），SHA256 对照清单、`ditto` 解压并 `xattr -cr` 剥离 quarantine，复核包内 bundle 标识与版本（须等于清单且高于本地）后才进入就绪；「安装并重启」同卷原子替换并把旧版本移入备份，替换失败自动回滚；重启采用先退后起的等待器，避免新旧实例同时占用菜单栏与全局快捷键；从 DMG / 随机只读挂载等不可写位置运行时降级为引导手动下载。
  - **双端文案对拍 fixture**：8 态状态区与各失败分支的逐字文案落 `tests/fixtures/update-copy-parity/cases.json`，新增 `SoftwareUpdateHarness`（44 项）纳入 `verify-local.sh`，Windows 实现 (T11) 同读该文件。
- **经典风格升级高斯模糊（方案A 柔光云母高斯）与全风格 1:1 紧凑圆角体系 (C102)**：
  - **紧凑圆角体系 1:1 统一 (macOS & Windows)**：主面板外框圆角全风格（Classic / Liquid Glass / Nothing）统一收敛至 `10pt`（旧 Classic 22pt），顶部 1px 发线内缩对齐至 `8pt`；主卡片容器（`PanelCardContainer` / `.card`）统一收敛至 `4pt`（旧 Classic 16pt），顶部 1px 折光边内缩对齐至 `4pt`；卡片内细分子槽、分段统计格、操作按钮、状态指示芯片、品牌徽章与多账号子卡统一收敛至 `3pt`（旧 Classic 8~10pt）；顶栏 Tab 切换器外框为 `3pt`，滑动胶囊为 `2pt`，彻底消除原 Classic 风格大圆角对卡片内部内容排版的挤压感，与 Nothing 极客精密桌面美学彻底对齐。
  - **方案 A 柔光云母高斯光学质感**：深色模式采用高透高斯底板（macOS `.hudWindow`，Windows `rgba(18, 20, 26, 0.48)` + `backdrop-filter: blur(36px) saturate(185%)`），搭配面板顶部 1px 发线；卡片采用 `0.085` 纯白浮岛、`0.18` 描边与顶部 1px 晶体折光边；浅色模式重构为系统 `.popover` + 暖瓷云母底板（`rgba(243, 245, 250, 0.72)`）托底，纯白浮岛卡片（`rgba(255, 255, 255, 0.62)`）显著拔高视觉层级，搭配外冷灰暗界（`0.085`）与内纯白折射边（`0.88`）双层复合轮廓，图表与状态色适配高对比度森林绿（`#0E6245`）与深海蓝（`#184E77`），消灭浅色发灰发脏与无层次感问题。
  - **风格隔离与跨端一致性**：设置中心窗口保持 Fluent 平面风格（遵循既有 `C067` 契约，不引入毛玻璃与圆角覆盖）；Windows 端同步镜像 CSS 样式与几何参数，双端测试全绿通过。
- **双端仪表盘顶栏三图标 Tab 切换、角标融合与水平滑动动效 (C088)**：
  - **顶栏三图标导航与角标融合**：在仪表盘顶部 HUD Header 右侧以三图标导航（Token 用量 `chart.bar.xaxis` / 订阅配额 `creditcard` / Agent 活跃 `waveform.path.ecg`）替代原 `N AGENTS ACTIVE / STANDBY` 文本；Agent 运行状态作为绿色呼吸小点无缝融合于第 3 个图标右上角（悬停展示实时活跃数量与状态提示）。
  - **单卡轻量呈现与方案 1 方向感知水平滑动动效**：Tab 模式下仪表盘只展示当前激活卡片，卡片切换遵循方向感知水平滑动（左→右从右侧推入，右→左从左侧推入）配合药丸滑动指示条与卡片高度弹性过渡，保留键盘 `1`/`2`/`3` 快捷切卡；既有三张卡片内部视觉、指标与布局 100% 原样保留。
  - **卡片停留状态记忆与通用设置开关**：最后停留的 Tab 分页自动持久化并在下次唤醒面板时无缝恢复；通用设置中新增「看板卡片布局」分段选择器（`纵向级联` vs `顶栏 Tab`），macOS 与 Windows 11 双端 1:1 对齐交付。
- **面板底栏新增外观切换按钮 (C098)**：仪表盘底栏「刷新」按钮右侧新增一个仅图标按钮，单击在「跟随系统 → 浅色 → 深色 → 跟随系统」间循环，图标即当前态（`circle.lefthalf.filled` / `sun.max` / `moon`），无需打开设置窗口即可在面板内即时切换配色。与设置中心「通用 → 配色模式」共用同一持久化偏好 `OnboardingConfiguration.appearanceMode` 与「先存后生效」语义（保存失败不变更运行态外观），循环顺序由 `AppearancePreference.next` 单一纯函数给出，避免两处顺序漂移。该能力为 mac 独有（Windows 恒深色、无配色模式偏好，底栏有意不镜像，已在 `apps/win/src/index.html` 注释登记分歧）。
- **双端仪表盘顶部状态牌改为四色状态灯 (C100)**：
  - **形态收敛与品牌字统一**：删除 HUD 顶部左侧的 `SYS.OK` 文字牌（mac `MenuBarViews.swift` 与 Windows `index.html` `#runtime-status`），顶部左侧收敛为「状态灯 + 品牌字」；品牌字在所有主题（Classic / Liquid Glass / Nothing）统一为 `Bruce`（移除 `// HUD` 后缀与 Nothing `.hud-brand` 的 `uppercase` 转换）。
  - **四色语义与双端同口径聚合**：新增纯函数判定源 `DashboardStatusToneResolver.resolve`（mac `BruceAppCore` 与 Windows `app.js` `resolveDashboardStatus` 共享 `tests/fixtures/status-tone-parity/cases.json` 对拍），聚合「采集健康度」与「订阅服务健康度（`sections[].status`）」按 `error > warn > ok > neutral` 取并：绿（正常）、黄（`partial` / `stale` / `authRequired`）、红（`failed` / `error` / `unavailable`）、中性灰（`notConfigured` / `empty` 首次无数据），刷新中呈呼吸脉冲（遵循 C044 面板可见性门控）。
  - **Windows 托盘角标同源**：托盘图标角标色与提示文案改由与 HUD 状态灯同一判定表计算（Rust 端第三份实现，同读共享 fixture 对拍），不再出现托盘显绿「数据已更新」而看板亮红灯的分歧；提示为「Bruce · 原因」。
  - **触碰按需展开原因**：状态灯绑定悬停提示与无障碍标签（mac `.help` + `.accessibilityLabel`，Windows `title` + `aria-label` + `role="status"`），健康态显示「运行正常」、刷新中显示「正在刷新…」、异常态按「态名 · 具体原因」展开：采集侧决定灯色时取采集详情（Windows `runtime.error` 机器码先转为中文释义，未登记的码不外露），订阅侧更严重时点名对应服务（如「失败 · Codex」）。
- **Windows API Key 类五家专属配置对话框逐字对齐 mac (C083)**：Kimi / DeepSeek / Z.ai / Cline 统一为 `API Key` 单字段、火山引擎为 `Access Key` + `Secret Key` 双字段，字段标签、引导文案、控制台外链与脚注逐字对齐 mac 对应对话框（如 Kimi「在 kimi.com/code 申请 Kimi For Coding API key」、Cline「在 Cline 控制台 Settings > API Keys 创建 API Key」，Cline 另带 ClinePass 三窗口脚注）。火山引擎新增「从 CC Switch 导入」：以 `SQLITE_OPEN_READ_ONLY` 只读打开 CC Switch 本地库执行 `SELECT meta FROM providers WHERE name='火山Codingplan' LIMIT 1`，取 `usage_script.accessKeyId` / `secretAccessKey`（回落顶层同名键）并对 SK 逐层 base64 解码，导入前先拉起只读确认；库不存在时按钮隐藏、行缺失时给出可诊断错误，全程不回写外部库。Z.ai 由自由输入站点改为 `国内站 (open.bigmodel.cn)` / `国外站 (api.z.ai)` 单选并据此派生 `base_url`。保存成功后立即执行该 Provider 的结构校验（DeepSeek 额外一次真实余额试查，关闭重定向以避免 Bearer 随重定向外泄），并新增「重新验证」按钮。

- **Windows 订阅额度页文案与交互细节对齐 mac (C096)**：底部提示位置移到两张卡下方且措辞逐字对齐（含「统一」）；空态补「尚未配置任何订阅 Provider」+ 副标题「从下方添加服务」；对话框在验证通过时追加「 · 验证通过」后缀（对齐 mac `APIKeyProviderConfigDialog`）；「添加服务」改为「选择 → 点『添加…』」两步交互（对齐 mac `ProviderPopUpPicker`，选中仅暂存、点确认才落库）；必填字段未填齐时「保存并验证」置灰、填齐即启用；账号移除前弹出「移除 <名称> 账号?」二次确认。
- **Windows Codex 设备码登录与本机账号只读发现 (C084)**：
  - **设备码三步登录**：设置页新增「登录新账号」，按 mac `CodexDeviceFlow` 同一契约走 `POST /api/accounts/deviceauth/usercode`（JSON `{client_id}`）→ 在 `https://auth.openai.com/codex/device` 输入验证码 → 轮询 `POST …/deviceauth/token`（403/404 待授权、其余非 200 fail-closed，超 `expires_in` 报过期，服务端未给 `code_verifier` 时本地 PKCE 回落）→ `POST /oauth/token` 换 `id/access/refresh` 三令牌齐备才成功；只解析不验签 `id_token` 取 `chatgpt_account_id`（namespaced → 顶层 → `organizations` 首项）与 `email`，缺账号标识 fail-closed 不写半成品。验证页由 `ShellExecuteW` 打开（不新增 opener 插件），打不开时前端仍展示验证码与地址供手动访问。
  - **本机账号只读发现**：`发现本机 CLI 账号` 只读 `%USERPROFILE%\.codex\auth.json`（取 `tokens.account_id` + email），`发现 CC Switch 账号` 只读 `%USERPROFILE%\.cc-switch\codex_oauth_auth.json`（取 `accounts.*.email`）；两者一律只写元数据（`authorization_state = reauthRequired`，**不导入任何令牌**），已有记录不覆盖、外部文件绝不回写。
  - **fail-closed「已配置」判据**：`codexQuotaAccounts` 的 `access_token` 必填放宽为「元数据记录可缺令牌」，并新增逐账号「完整可用凭据记录」判定经 IPC 下发（`usable`）；UI 的「已配置」、启用开关禁用态与对话框横幅据此排除元数据记录 —— 发现账号在行上呈现为「需要重新授权」，但不会让看板去查询必然失败的额度。
- **Windows Claude / Grok / OpenCode GO 对话框对齐 mac (C085)**：
  - **Claude 高级入口收拢**：零配置只读跟随仍是主路径，手工粘贴令牌与凭证 JSON 收进「高级」折叠区（默认折叠），状态行、重新检测与移除服务保持不变。
  - **Grok 本机只读跟随**：新增 `%USERPROFILE%\.grok\auth.json` 只读跟随（取带非空 `key` 的 `https://auth.x.ai::*` / `*/sign-in` 作用域条目，按 `expires_at` 判过期），提供「重新检测」与「从本机导入」；本机跟随计入「已配置」（与 Claude 同范式），采集与定向刷新前同样自动注入 `grok-cli` 账号，全程只读不回写。
  - **OpenCode GO 引导与身份**：粘贴引导逐字对齐 mac（`打开 opencode.ai → 登录 → 开发者工具 → Application → Cookies → 复制 auth 值 (Fe26.2**...) 与 workspace URL 中的 wrk_ ID`），账号身份改由 `workspaceId` 派生 —— 同一工作区重新粘贴即 upsert 到同一账号；缺键文案改为「OpenCode GO 凭证不完整, 请重新粘贴」。
  - **三家验证语义**：Claude 访问令牌过期但刷新令牌仍有效时按「待刷新」照常放行、刷新令牌亦失效才判需重新登录；Grok 按作用域条目 `expires_at` 判定；OpenCode GO 按 `auth` + `workspaceId` 双非空判定。
- **Windows 订阅额度页骨架 1:1 对齐 mac (C082)**：页面收敛为「订阅服务（已添加行 + 配置按钮 + 拖拽重排）+ 添加服务（只列尚未添加项）」；新增按 Provider 的专属配置对话框基座与 Provider 验证状态存储（`enabled` / `lastVerifiedAt` / `verificationStatus` / `failureReason`），「保存并验证」写入成功后立即跑结构校验并按结果落状态，ok 触发该 Provider 定向刷新。
- **Windows StepFun 配置对话框与网页登录自动捕获 (C086)**：
  - **StepFun 对话框**：Oasis-Token 字段 + 引导文案（`可点击上方一键登录自动绑定(支持国内/国际站)，或控制台按 F12 复制 Cookie`）+ 控制台外链 + 脚注 + 网页登录自动绑定区（`🇨🇳 登录国内站` / `🌐 登录国际站`）。
  - **内置网页登录窗口**：独立 `WebviewWindow` + `WebviewUrl::External` 加载站点订阅页；导航栏（标题 + 站点切换 + 取消）+ 工具栏（后退/前进/刷新/订阅页/平台首页/当前 URL）+ 底部（清除登录缓存 / 我已登录，立即绑定）；UA 用桌面 Chrome 串 —— 用户在内置窗口登录即可，无需外部浏览器与 devtools。
  - **cookie 捕获与远程校验**：cookie 变更 + 2s 轮询双轨；仅在当前页面 URL 属目标站点域名时自动捕获，取 `Oasis-Token` 且长度 >10 且 cookie 域含目标关键字；捕获后 POST `QueryStepPlanRateLimit`（带 `Oasis-Token` / `Oasis-appID` 10300|20700 / `Oasis-Platform` / `Oasis-Language` / `Oasis-Webid`），200 才回填绑定并持久化；「清除登录缓存」删除该域全部 cookie 后重载。
  - **实现约束与平台退路**：cookie 读取必须经 async command 或独立线程（Windows 同步 command 会死锁）；若真机无法稳定读取，退化为「外部浏览器登录 + 手动粘贴 Oasis-Token」并按设计规则 24 登记为平台差异。
- **Windows 看板订阅段按 Provider 验证状态过滤 (C087)**：看板订阅段只保留 `verificationStatus == ok` 的 Provider 的 service（对齐 mac），未验证 / 验证失败 / 需重新登录一律过滤；本地用量（agents）与总成本不受影响；过滤点落在视图模型 / 面板组装层，不在前端做猜测。

### Removed
- **Windows 删除三张 mac 没有的遗留凭证卡片 (C095)**：在 C084–C086 三个专属录入通道就位后，移除「添加或更新账号凭证」「导入账号」「高级：完整凭证字段维护」三张卡与整页「检查已保存账号连接」—— 凭据只能经专属对话框（保存即验证）写入，不再保留绕过验证与「已添加」步骤的旁路入口。

### Fixed
- **浅色经典风格视觉重构（方案A 苹果纯净白）与全主题 8pt 呼吸感圆角体系升级，修复视口腰斩、坐标下沉与布局塌陷 Bug (C103)**：
  - **经典浅色配色重塑（方案 A Apple Studio Pro Light）**：经典浅色卡片告别 0.45 塑料白与透黑水泥灰，消费纯白浮岛磨砂玻璃（`rgba(255, 255, 255, 0.96)`）搭配冷灰精密微边框；底板通过 AppKit 原生 `NSVisualEffectView` 挂载 `tintView` 实现纯正 `rgba(246, 248, 252, 0.92)` 柔白云母雾面；Token 与金额数据色彩升级为高对比度森林墨绿（`#047857`）与冷光蓝调（`#0284C7`），背景噪点弱化 65%，消除视觉脏感。
  - **现代呼吸感圆角体系平滑化 (8pt，全主题覆盖)**：主面板外框统一升级至 `14pt`（macOS & Windows）；主卡片容器（`PanelCardContainer` 与 `.card`）统一升级至 `8pt`（覆盖 Classic、Liquid Glass 以及 Nothing 主题）；内部细分子槽、双槽位卡、账号卡、操作按钮等按黄金比例平滑对齐至 `6pt`；进度条与指示量条收敛为 `4pt`，彻底消除原 4pt 直角给桌面带来的局促压迫感。
  - **视口与布局防越界修复**：修复当内容高度溢出时视口生硬硬截断导致双槽位卡被腰斩的问题，在卡片滚动区底部注入平滑渐隐 Mask；修复 `resizePanel` 丢失下边界吸附致窗口下沉穿透屏幕的坐标计算缺陷，补齐 `max(unclampedY, minimumY)` 安全 Clamp；对多模型行引入弹性截断压缩，防止极端长模型名称顶破换行。
- **Windows 订阅凭据载荷形状与「已配置」判据修正 (C081)**：Claude / Grok / OpenCode GO 三家手工录入的载荷改为采集端可解析的原生形状（`claudeAiOauth` 包装 / 作用域条目 / `{auth, workspaceId}`），形状不合法时在写入前即拒绝；「已配置」改为 fail-closed —— 只有完整可用的凭据记录才算数，形状不合法或被读取侧丢弃的账号不再计入；出站注入仍只下发采集端需要的字段并剔除 `reauthRequired` 账号。
- **Windows「移除服务」只删已添加条目不删凭据 (C089)**：移除改为后端 `remove_provider_credentials` 在凭据存储锁内一次原子写删除该 Provider 全部凭据（含读取侧已丢弃、界面不可见的不合规账号，以及 Claude / Grok 遗留的整体 OAuth 字段），再移出已添加集合并派生收敛启用态；删除失败即中止、不改已添加集合（fail-closed），杜绝半删状态；删除前二次确认，失败以就地错误给出可诊断原因；重加服务不再复活旧账号。
- **Windows 订阅行状态尾件不读验证结果与本机登录态 (C091)**：行尾件判据改为「配置判据 × verificationStatus」两维，输出未配置 / 已配置 / 验证失败 / 需重新登录四态；本机只读跟随的 Claude 登录态计入「已配置」（对齐 mac `claudeAppOrLocalProbe`），该判据由行尾件、启用开关禁用态、对话框横幅与「重新验证」入口、授权摘要共用；未发现或已过期的本机登录态仍算未配置。
- **Windows 接受 mac 拒绝的密钥格式 (C092)**：`validate_credential_payload` 按 Provider 补齐格式校验——含空白字符一律拒绝；火山 AccessKey / SecretKey 长度 ≥8；Cline ≥16；Z.ai 必须 `id.secret` 形式且站点主机为 `open.bigmodel.cn` / `api.z.ai`；Kimi 非空无空白。写入与验证共用同一套判据，拒绝时指出具体不合规字段。
- **Windows StepFun 站点由对话框默认值决定而非令牌 (C093)**：站点不再预选默认值，仅当用户显式选择时才写入 `site`，未选择则只存 token、由采集端按令牌推导；采集端 `is_stepfun_global` 明确「用户显式选择 > 令牌推导」优先序，保存值等于自动推导结果时视同未指定，避免国际站令牌被默认值查错站点。
- **Windows「授权与隐私」摘要列出全部启用 Provider (C094)**：摘要改取「已启用 ∧ 已配置」交集（与行尾件共用同一判据，含规则 21 fail-closed 与本机跟随），未配置或未启用的 Provider 不再出现，空集保留兜底文案，并随验证结果 / 启用开关 / `settings-updated` 一起重绘。
- **Windows 全局快捷键唤出看板焦点闪退、重复触发与设置页录制器键码缺陷 (C099)**：
  - **唤出焦点保护期与防抖状态机 (`DashboardActivityState`)**：新增 180ms 唤出焦点保护期（过滤 Windows 前台切换瞬态 `Focused(false)` 并补发 `set_focus`，杜绝按快捷键闪退）、250ms 热键防抖（距上一次生效切换不足 250ms 的触发一律忽略；global-hotkey 以 `MOD_NOREPEAT` 注册，长按本身不会连发）、以及 300ms 被动失焦防重开（防止修饰键或托盘点击先触发失焦隐藏后紧接着反向重开面板）。
  - **多显示器光标定位与移除冗余写盘**：扩展托盘 `Move`/`Enter`/`Click` 事件自动缓存托盘矩形；托盘唤出贴托盘弹出，快捷键唤出始终在当前鼠标光标所在显示器弹出（托盘不在该屏时按该屏任务栏角落贴靠，不再借用别屏托盘坐标，也不会因悬停过托盘而被钉在托盘屏）；移除每次失焦收起时无意义的 `panel_x/panel_y` 磁盘写入。
  - **设置页物理键码规范化与录制态挂起**：录制器改按 `event.code`（回退 `event.key`）规范化主键（彻底修复 `Ctrl+Shift+1` 被录成 `Control+Shift+!`、`Alt+Space` 被录成 `Alt+ ` 导致注册失败的问题），小键盘键原名保留（`Control+Alt+Numpad1` 不再被录成主键盘的 `Control+Alt+1`），无法解析的键直接提示不支持；拦截系统保留热键（`Alt+Tab` / `Alt+F4` / `Control+Escape` 等）与纯 `Shift+非功能键`。录制期间真正注销已生效热键（`RegisterHotKey` 会截走组合键，否则设置页录不到当前热键），退出录制或关闭设置窗口即恢复注册、恢复失败给出提示；录制中再次点击「录制热键」即取消（对齐 mac），也可 `Esc` 或失焦退出并恢复原值。
- **Windows 看板右侧滚动条与 mac 不一致 (C101)**：主看板卡片滚动区 `#scroll` 原有一条半透明细滚动条（`scrollbar-width: thin` + 4px `::-webkit-scrollbar`），而 mac 看板恒隐藏滚动指示条（`.scrollIndicators(.hidden)` + C044 看门狗）。现改为 `scrollbar-width: none` + `::-webkit-scrollbar { display: none }` 不再显示滚动条，滚轮 / 触控板滚动照常；内容溢出时卡片也不再因让出滚动条宽度而变窄。设置窗口的滚动条不在本次范围内。
- **Windows 订阅启用开关不再跟随验证结果 (C090)**：`subscription_providers[].enabled` 升为该 Provider 启用态的唯一事实源（`enabled_providers` 降级为兼容读入），验证 `ok` 即启用、`failed` / `needsRelogin` 即禁用（fail-closed），与 mac `applyingVerification` 同语义；启用开关恒取已保存的启用态渲染（移除重绘前勾选的沿用），验证结果与 `settings-updated` 后开关即时跟随；全新安装的订阅集合默认不在已添加/启用集合内（不再默认全开），既有用户配置按迁移规则保留、不做批量关闭。
- **Windows 无法配置 Cline，保存恒报「凭证字段不受支持」(C097)**：`clineQuotaAccounts` 并入 `api_key` 类分支（allowed `display_name` / `api_key`，required `api_key`），与 Kimi / DeepSeek / Jev 同形；合法 Cline 凭据可保存并读回，过短仍按 C092 的长度下限规则拒绝。

## [0.12.2] - 2026-10-22

### Added
- **Windows 端 Claude 凭据零配置跟随本机 CLI 登录态 (C075)**：对齐 mac 的 cc-switch 式跟随范式，Windows 不再强制手工粘贴 —— 启用 Claude 订阅后自动只读跟随本机 `%USERPROFILE%\.claude\.credentials.json`（缺失时回退 `%USERPROFILE%\.claude.json`），规范化后注入 `claudeQuotaAccounts` 的 `claude-cli` 账号（用户已存自有账号时手工配置优先）；设置中心「订阅额度」新增「Claude 本机登录态」卡，显示已跟随 / 未发现 / 已过期，并提供「立即检测」与「读取本机登录态」（显式持久化为账号凭证）。仅只读、不回写外部文件，文件缺失或格式非法时静默回落，粘贴入口保留作多账号兜底。
- **Windows 端 Nothing 点阵主题 1:1 深度对齐 (C066)**：
  - **内置官方授权 Doto / Space 矢量字体族**：引入开源 SIL OFL 授权的 `Doto[ROND,wght].ttf`、`SpaceGrotesk[wght].ttf` 与 `SpaceMono` 系列字体，通过 `@font-face` 注册。彻底告别通用字体与 CSS 粗糙径向渐变伪点阵，还原与 macOS 1:1 等价的纯正 N-Dot 工业点阵质感。
  - **OLED 纯黑纯平面几何基座**：Nothing 模式下锁定为 10px 紧凑圆角、`#000000` 纯黑底色与 1px `#222222` 细边框，彻底关闭毛玻璃模糊与阴影；内部卡片与槽位统一为 3px 硬朗方角。
  - **逐像素对齐视觉组件**：
    - **Hero 数字与呼吸微光晕**：Doto 52pt 翠绿 (`#4A9E5C`) 主数值，带呼吸微光晕；小数点提纯为 4×4px 实心小方块，与整数和小数部分平滑对齐；
    - **LIVE 方块指示灯**：重塑为 5×5px 纯色实心方块，移除 Fluent 光晕呼吸环；
    - **订阅卡三档阈值图例**：底部新增 `<50`（绿）/ `50–79`（黄）/ `≥80`（红）方块阈值图例；
    - **Agent 展开区点阵控制台**：多模型占比采用 P4 方案（Top 1 翡翠绿，次要模型 45° 斜点阵条）；项目分布深度对齐 `PRJ.CONSOLE` 终端控制台（`[P1]` 标签、点阵导引虚线、数值、百分比 Badge 与 6-Tick 微型液晶进度格）；
    - **T07 工作台 Nothing 风格化**：全景工作台（KPI 磁贴、时序分析图、归一化大盘、Agent 透视矩阵）在 Nothing 下自动切换为纯黑表面、单色翠绿折线与 Space Mono 字体。
- **Windows 端视觉重塑与 T07 Agent 用量全景工作台深度对齐 (T08)**：
  - **窗口底座透明化与悬浮质感**：`tauri.conf.json` 配置 `transparent: true`，`#panel` 注入 16px 平滑连续圆角、0 24px 64px 弥散环境阴影与 1px 微发光边框，配合毛玻璃滤镜彻底消除黑灰直角方块感。
  - **Catmull-Rom 三阶平滑曲线走势图**：`app.js` 引入 `catmullRomToBezier` 平滑样条插值算法与渐变面积填充，终结生硬锯齿折线，对齐 macOS Swift Charts 工业级视觉质感；进度条全面升级为微圆角胶囊条与状态光晕。
  - **设置中心 T07 Agent 用量数据分析工作台深度移植**：完整移植 4 格核心 KPI 磁贴（总 Token / 折算费用 / Cache 命中率 / 活跃 Agent）、5 档时间跨度选择器（今日/近7天/近30天/本月/全部历史）、多维度时序折线分析、全域模型智能归一化大盘（剥离渠道前缀与版本修剪，保留底层渠道树下钻）、多 Agent 协同透视矩阵与 Token 构成四象限，保留底层会话探针与授权。
  - **Fluent 2 现代药丸滑动开关**：全面替换原生粗糙的 HTML `input[type=checkbox]`，重构为具备流畅滑动微动效的 Fluent 2 Toggle Switch 胶囊开关，完美兼容现有自动化测试接口与 Nothing 主题。
- **设置中心 Agent 用量深度分析与多模型跨源归并工作台 (T07)**：
  - **多源异构模型智能归一化 (ModelNormalizer)**：剥离渠道前缀（`cline-pass/`、`zhipu/`、`openrouter/` 等）与版本变体修剪（`-20250219`、`[thinking]` 等），将跨 Agent、跨渠道的碎片化模型名称自动聚合成官方主模型规范大盘（如将多渠道 `glm-5.3` 或 `cline-pass/deepseek-v4.1-flash` 收敛合并），保留来源渠道贡献树（Sources Contribution）下钻能力，自动继承内置 43+ 款主流基准单价与用户自定义单价覆盖。
  - **Swift Charts 原生时序折线分析 (TimelineChartCard)**：支持 Catmull-Rom 平滑曲线与堆叠面积图；支持按 Agent、按主模型、按 Token 构成、按费用 4 维切换；提供 MA7 均线与 Crosshair 悬停探针。
  - **全景数据分析组件矩阵**：实现 `CanonicalModelAnalyticsCard`（模型份额与渠道下钻）、`AgentComparisonMatrixCard`（多 Agent 贡献矩阵与 Top 3 代码仓分布）与 `TokenCompositionCard`（输入/输出/缓存四象限与 Prompt Caching 节省金额分析）。
- **电脑锁屏后禁止订阅刷新 (C064)**：在设置中心新增「锁屏暂停订阅刷新」开关（持久化至 `OnboardingConfiguration.pauseSubscriptionRefreshOnScreenLock`，默认开启）。当开关开启且系统处于锁屏状态时，定时刷新自动降级为纯本地扫描（`localUsageOnly`，`includeExternalQuotas=false`），杜绝人离开电脑时的无意义云端订阅配额消耗与 429 限流风险；当屏幕解锁后，若订阅额度已陈旧或已到期，立即补偿触发一次全量刷新，实现无缝衔接。

### Changed
- **Windows 看板顶部彻底零输出 (C080)**：继 C079 撤除状态行与诊断行的内容之后，本次连承载元素 `#dashboard-status` 一并移除 —— 看板顶部除 HUD 状态牌（`SYS.OK` / 刷新中 / 部分失败 / 数据过期）外不再存在任何能显示文字的节点，与 macOS 结构一致。
  - 定向刷新被后端拒绝时改为**静默**：与 mac `RefreshScheduler.refreshSubscription` 一致（mac 在拒绝条件下直接 `return`，无任何用户提示，靠按钮禁用态预防），可见反馈仅为按钮恢复可点；原先的状态行文案与 `SCOPED_REFRESH_ERRORS` 映射表一并删除。
  - 面板无法渲染 / IPC 失败等致命错误只把状态牌标为「失败」，详情输出到浏览器控制台，不再往顶部写任何文案。
  - 影响：若你依赖「定向刷新被拒时看板顶部出现中文提示」，该提示已按 mac 口径移除；如需保留，应改为在订阅卡内部呈现（与 mac 的 provider note 同位置）。
- **Windows 看板顶部撤除运行态状态行与诊断行，完全对齐 macOS (C079)**：看板顶部此前会打印运行态详情（错误文案、上次成功时间、空数据提示）与服务级诊断行。现顶部除 HUD 头（状态牌 + Agent 计数）外不再有任何文字行，与 macOS 一致。信息不丢：服务级失败（含「需要重新授权」）改在**订阅卡内部**呈现（与 mac 同位置），整体采集错误在设置窗口，Agent 探针在设置中心。HUD 状态牌（`SYS.OK` / 刷新中 / 部分失败 / 数据过期）按原设计保留。
  说明：同一元素 `#dashboard-status` 仍保留给两个事件驱动场景 —— 定向刷新被后端拒绝时的可读提示，以及面板无法渲染时的致命错误提示；常规态该行不存在（`:empty` 隐藏），故不影响「顶部只有 HUD 头」的观感。

### Fixed
- **Windows 看板顶部不再直出诊断码，诊断行只留需用户动作的故障 (C078)**：看板状态行此前把内部诊断码原样打印给用户 —— 其中 `SNAPSHOT_RESTORED` 是每次正常启动都会写入的码，而「上次成功」时间是持久化的，导致冷启动到首次刷新之间面板顶部恒定挂着 `SNAPSHOT_RESTORED · 上次成功 2026-…Z`；同一行还直出 ISO 原文。现诊断码一律映射为中文文案（如 `COLLECTION_PARTIAL` → 「部分订阅查询失败」），正常重启类码不再进入用户可见文案，「上次成功」改为本地可读时间。同时诊断行的过滤条件从「任何 error 级服务问题」收紧为「需用户动作的严重故障」（认证 / 权限 / 凭证缺失类）—— 一次「临时不可用」或限流不再与「需要重新授权」同等占据看板顶部，这些一次性失败仍保留在订阅卡内部与设置页。HUD 状态牌（`SYS.OK` / 刷新中 / 部分失败 / 数据过期）按原设计保留。
- **Windows 订阅额度改为按 provider 独立门控并补齐 429 冷却 (C077)**：此前每轮刷新都把全部已启用 provider 的凭据连同额度查询一并下发，一个 provider 被限流会把整轮刷新拖入 300s 固定退避。现按 `quotaAttemptedAt`（回退 `capturedAt`）新鲜度与 `rateLimitedAt` 30 分钟冷却逐 provider 独立门控：仍新鲜的 provider 跳过查询、命中 429 的 provider 单独进入冷却（其余照常查询），被跳过的 provider 用上一份结果回填并标过期，不丢卡片也不误报新鲜；窗口重置后即使未满间隔也强制重查；手动刷新绕过新鲜度与冷却。Codex 不受门禁影响（其四源合并需要完整首轮结果）。
- **Windows 刷新调度接入网络可达性闸门 (C076)**：此前断网时仍按指数/限流退避反复重试，既空耗 CPU 又会在恢复瞬间叠加一串补偿请求。现自动刷新前置连通性探测（Windows `InternetGetConnectedState`）：离线时跳过本轮、不累加重试次数、不进入退避，只按 30s 周期重探并把运行态标为「网络不可用」；网络恢复后只补偿一次刷新，不补发离线期间积压的多轮；手动刷新语义不变（离线仍执行一次、不重试）。
- **价卡表补 deepseek-flash 条目，消除工作台未定价模型 (C073)**：zcode 等直连官方 API 的历史 `deepseek-flash` 命名（无任何既有价卡键为其前缀）此前落入「未定价 tokens」；现按官方 V4 Flash 同档（输入 $0.15 / 输出 $0.60 / 缓存读 $0.003 每 1M）独立建卡，不跨档并入 ClinePass 的 v4.1 档，双端共用。
- **修复升级后 Agent 用量工作台近 7/30 天模型明细只剩当天 (C072)**：C070 为增量缓存新增逐日/逐小时模型明细桶时，SQLite 缓存条目未纳入聚合格式版本身份，升级后旧格式条目（无日/时明细）被当作合法基数增量追加，历史逐日模型明细永久缺失——月度视图 44.9 亿而「近七天」只显示当天（约 8.7M）。现缓存身份强制比对聚合格式版本，旧条目自动回退全量重建，升级后首次采集即恢复全部明细（一次性全量重扫）。mac 与 Windows 共用同一采集内核，同步生效。
- **修复锁屏后订阅用量卡片消失 (C071)**：锁屏期间自动刷新被 C064 抑制为纯本地扫描时，发布的 artifact 携带零 `services`，仪表盘订阅卡整体消失且因发布时间戳刷新无法自动补偿，只能手动刷新恢复。现「本轮被抑制跳过查询」等价于「全部 Provider 进入跳过集合」，抑制运行原样回填上一份订阅服务并按新鲜期标注（锁屏超 30 分钟显示为过期值而非消失）；锁屏期间仍不发起任何外部额度请求。
- **Agent 用量工作台改为真实数据，mac 与 Windows 同口径 (C070)**：工作台（设置 → Agent 用量）此前多数数值为估算 —— mac 今日逐小时按固定 42/18/40 拆分、费用按 $2.8/1M 平价折算、「轮交互」= Agent 数 × 12、缓存节省按 90% 兜底、7/30 天模型构成按当月比例缩放、构成四象限的输出与缓存写入按总量比例推算、模型归并的子串别名把不同型号（不同单价）混算；Windows 费用 ×¥15.2/1M、模型 ×¥16.5/1M、缓存命中写死 21.0%，「近 30 天」实际只有看板的 14 天。
  - **采集端**：artifact 新增逐日（近 31 天）/ 逐月 / 今日逐小时 × 模型的 token 桶，每桶按单价表（含用户价格覆盖）计价并给出缓存节省；`daily` 补齐缓存读取 / 写入拆分。价格前缀匹配改为确定性的最长前缀（原遍历 HashMap 取首个命中，跨进程结果可能不同）。**增量缓存格式升级，升级后首次采集会全量重扫一次本机会话。**
  - **工作台**：KPI、模型分布、时序（今日逐小时 / 7·30 天与本月逐日 / 全部历史逐月）、Agent 表现与 Token 构成全部取自上述真实桶，不做任何估算；未定价模型单列「未定价」token 量而不计入费用，旧版 artifact 缺明细时显示「—」。「轮交互」（无数据来源）改为「最活跃 Agent · 占比」；项目分布只在「今日」显示（采集端只有今日数据）。模型归并只合并同一型号的不同写法（渠道前缀、快照日期、`-latest`、`[标记]`），不再跨型号别名。
  - **Windows**：工作台按 mac 卡片逐项重做（分段时间范围、导出 CSV 账单 / JSON 明细、折线 / 面积与四维度时序、合并 / 原始渠道模型视图、Agent 构成比例条与下钻、今日 24 小时密度），数据由 Rust 计算并以 mac 产出的 golden 逐字段（含浮点位）对拍锁定。
- **Windows 订阅卡 Provider 定向刷新 (C068)**：订阅段每个 Provider 头部行尾补齐 mac 同款刷新按钮，只重新查询该 Provider 的额度、不重扫本机会话；结果合并回快照（其他 Provider、本机用量与成本保持不变，失败保留上次成功窗口并标记过期），与全量刷新串行执行。刷新中显示进度环，全量刷新中 / 未授权 / 未启用时禁用。
  - **修复 Windows 从不查询 Cline 额度**：采集请求的 provider→凭证字段表漏了 Cline，设置页可保存 Cline 凭证却从未注入采集请求；改为单一映射表并加测试锁定其覆盖全部 Provider。
  - 订阅 section 的 provider 键改由 Rust 运行时层单点归一后下发，前端不再镜像前缀规则（顺带修复 OpenCode GO 徽章取色失败）。
- **Windows 设置窗口即时生效 (C069)**：对齐 mac，移除底部「保存设置」，每个控件变更立即保存；保存串行合并、失败回滚并提示原因（如热键冲突）；只有影响采集的设置（授权、本机会话、启用的订阅、价格覆盖、刷新间隔）才触发重新采集，切换主题或调整顺序不再引发全量扫描。修复授权页「Agent 用量」开关切换无效。
- **Windows 看板与设置窗口按 mac 源码逐项对齐 (C067)**：以 mac SwiftUI 卡片离屏渲染与 Windows 真实内核渲染在同一份 artifact 上并排比对，定位并修复 Windows 观感与 macOS 差异巨大的根因。
  - **渲染缺陷**：`.card-title` / 模型档位按钮 / 品牌徽章的 `font: … inherit` 简写为无效声明被整条丢弃（标题失去 12.5pt 半粗、档位按钮回落 13.33px），改为逐项声明并加测试锁；Fluent 14 日柱容器恒为 0 高导致柱体不可见、只剩悬空数字，改为按当日总量占比取高、段按日内份额堆叠、总量紧贴柱顶；热力图程度图例色块无配色规则 (全透明)，补齐两主题色阶。
  - **结构对齐**：卡片标题行按 mac `CollapsibleCardHeader` 重排（拖拽手柄 → 定宽标题 → 行尾状态件 LIVE / 最后更新 → chevron），收起态迷你摘要嵌入标题行；四格细分按内容定宽；模型用量改由标题旁 chevron 切换前 3 / 全部（移除自创「展开全部 N 项」行）；顶部 Header 改为「状态灯 · 品牌 · SYS.OK | Agent 数」布局，异常态仍在同一小牌内显式提示；底栏改为 SF Symbols 等价线性图标并在刷新中旋转。
  - **数值对齐**：热力图列等宽撑满整卡（移除 Windows 自加的列宽上限）；classic 卡片描边白 24%、无顶部高光、面板圆角 22；量条高 5 / 圆角 3 / mac 三档渐变 (去外发光)；走势线改回 mac `LineMark` 默认线性折线 (更正 T08 的 Catmull-Rom 平滑，mac 仪表盘并未使用平滑插值)；系统字体行高 1.2，Nothing 字体行高取自身度量；mac overlay 描边不增加尺寸，带边框组件 padding 扣除边框宽度。
  - **Nothing 主题**：当月/选中月份与档位按钮改用 hero accent 绿（原被染成告警红）；热力图改为 accent 透明度五阶并错相位呼吸；Hero 改为 Doto 52pt 字体自身点阵 + 纯色呼吸光晕（移除叠加的 radial 遮罩）；字体只在 mac 指定的元素上替换；品牌徽章改为品牌色 16% 底 + 品牌色图形；阈值红统一 `#D71921`；走势线 heroGreen `#30D158`；点阵日柱段序对齐 mac（首段在顶）；Header 状态灯保持圆点。
  - **Token 计数 B 档**：Rust `token_count` 补齐 ≥1B 的 `x.xxB` 档并按 mac 规则裁剪末尾 0（原显示 `6235.9M`，mac 为 `6.24B`）。
  - **设置窗口**：mac 设置窗口恒用 Fluent 平面 token，不随界面风格切换 —— 撤销 C066 的设置窗口 / T07 工作台 Nothing 纯黑化；侧栏 216 宽并以版本号收尾，内容区间距、分组标题（卡片外）、行标题字重、按钮与主色对齐 `SettingsDemoTokens`；界面风格与刷新间隔改为 mac 分段选择器，热键独立为「全局快捷键」分组。
- **回调 30 分钟额度硬编码门禁 (C065)**：解决设置中心配置的 5 分钟或 10 分钟刷新间隔未能正常刷新订阅额度的问题。
  - **额度周期与用户设置联动**：`RefreshScheduler` 的 `quotaRefreshInterval` 与用户在设置中心配置的 `refreshInterval` 实时双向联动绑定，当用户选择 5 分钟或 10 分钟时，订阅额度随定时器按 5/10 分钟周期真实查询刷新，不再被一刀切降级为 `localOnly`。
  - **锁屏状态探测加固**：`SystemScreenLockMonitor.isScreenLocked` 引入动态双重判定（通知缓存 `locked` 与 `CGSessionCopyCurrentDictionary` 底层标志位或运算），确保锁屏状态 100% 精确感知，锁屏期间可靠抑制外部额度查询，解锁后无缝补偿全量刷新。
  - **设置界面文案修正**：移除说明中“订阅云端额度自动查询最长 30 分钟一次”的限制性表述，对齐真实联动行为。
- **对齐 Claude Code (cc) 刷新机制 (C063)**：解决 Claude 凭证在 8 小时 token 过期后必然报错 `PROVIDER_AUTH_REJECTED` 导致订阅额度刷新失效的问题。
  - **Collector 主动续期与 401 容错**：在 `expires_at_epoch_ms` 剩余时间 $\le 60\text{s}$ 或遇到 401 时，主动调用官方 OAuth 刷新端点 `POST https://api.anthropic.com/v1/oauth/token`（对齐 cc 2.1.302 的 `client_id` 与请求头）；换取成功后向返回载荷附加 `credential_update` 指令。
  - **凭据白名单与嵌套持久化**：`collector-credential` 增加 `claude` 的 `access_token` / `refresh_token` / `expiry` 校验；Swift 侧 `CredentialRotationMerge` 支持更新 `claudeAiOauth` 与 `claude.ai_oauth` 内部嵌套字段，`CredentialUpdateCoordinator` 对 `claude-cli` 自动写回 `ProviderAccountStore` 隔离存储，实现无感自动续期与持久化。
  - **外部 CLI 读取静默防护与弹窗根除**：探测 Claude CLI 登录态时改用 `/usr/bin/security find-generic-password -s "Claude Code-credentials" -w` 独立子进程静默读取，彻底根除进程内触碰外部应用 Keychain 项触发的 macOS SecurityAgent 密码弹窗。
  - **隔离与防护**：自动化测试全程使用 `FixtureHttp` 内存 Mock 与沙箱临时目录，严禁真实外网连接；遵循 POSIX `0600` 权限安全存储。

## [0.12.1] - 2026-10-19

### Changed
- **Claude 订阅配置完整 cc-switch 化 (C059)**：Claude 登录态读取改为 Keychain 静默优先（`kSecUseAuthenticationUISkip`，绝不弹窗）→ `~/.claude/.credentials.json` 文件回退；设置区升级为 Claude 专属区块（登录态状态行、零配置跟随、主操作行，粘贴入口收进「高级」）；新增 RefreshPending 语义（access token 过期但 refresh token 存活时提示运行一次 Claude CLI 即恢复）。

### Fixed
- **Claude 订阅统计脱节 cc-switch 现行口径 (C058)**：新增 `limits[]` 模型专属周限额（`weekly_scoped`）解析与 Fable 窗口；坏窗口逐条跳过，不再因单条脏数据把整卡打成解析失败；双端周窗口标签保留模型后缀。
- **Claude 登录态自动读取仍偏离 cc-switch (C060)**：Claude Keychain 读取去掉外部来源白名单/状态门禁（拦截仅静默降级、不污染全局策略）；凭据规范化完整保留 `refreshTokenExpiresAt`/`subscriptionType`/`rateLimitTier`/`scopes` 等字段；设置区恢复显式「从本机导入」入口。
- **Claude 订阅频繁 429：额度查询与本地刷新解耦 (C062)**：`agentUsage` 原先把本地会话扫描与全部订阅额度查询绑在同一次 run，5 分钟刷新间隔下 Claude usage 端点约 288 次/天；Claude 单独 429 仍按 5 分钟继续轮询，且全量 run 会用 error 覆盖上次窗口。现在未到期的 provider 跳过查询，全部未到期时执行 `localUsageOnly` 本地专用 run（不产生网络请求）；429 后进入 30 分钟冷却，失败时保留上次窗口并标 `stale`；手动刷新与定向刷新强制查询并绕过冷却，窗口边界唤醒强制查询但尊重冷却；启动/激活在运行中或 60 秒内不重复触发。设置页文案同步说明额度查询周期。
- **订阅刷新断网仍反复退避重试 (C061)**：全部订阅 Provider 共用的 `agentUsage` 刷新链路新增 `NWPathMonitor` 断网闸门。无网络时定时刷新、唤醒补偿与退避重试一律不启动 Collector、不排任何定时器，保留上次数据并提示「网络不可用, 已暂停自动刷新」；手动刷新（含单 Provider 定向刷新）仍可执行一次，但失败后不进入自动重试。网络恢复后只补偿一次刷新并恢复常规间隔，避免断网期间积压的重试在恢复瞬间叠加触发 Claude 等 Provider 的限流。同步更正设计基线 §7.2 中 429 重试间隔的文档漂移（15 分钟 → 实现值 300 秒）。

## [0.12.0] - 2026-10-16

### Changed
- **发版封箱归档首次执行 (v0.12.0)**：按 `docs/archive/README.md` 的 SOP 建立 `docs/archive/0.12.0/`，把 29 张 `closed` 变更卡（C015–C041，以及 v0.12.0 发布后回补并随本次封箱归档的 C056/C057）与 2 张 `completed` 任务卡（T05 Jev 适配、T06 ClinePass 适配）物理迁入，同步刷新 `change/index.json` 与 `task/index.json` 的 `file` 映射，并为两本总账各写入一份冻结快照。卡片内容一字未改；全仓 6 条指向卡片的 Markdown 链接（均指向仍留在 `docs/devel/` 的 C001–C004）0 断链。**说明**：该 SOP 自 2026-09-23 写下后 16 个历史 tag 均未执行，本次为首度执行，故也一并收拢了此前已发版但未归档的 C015–C018（其自身 `version` 声明为 v0.11.3/0.11.4/0.11.5，原样保留）；C001–C014 虽随 v0.9.0–v0.11.2 发布但状态仍为 `verified` 而非 `closed`，按「仅迁移 closed 卡片」留在原处。
- **变更总账 `topics[].changes` 语义定稿 (TD-011 结清)**：把此前从未写明的口径写入 `docs/devel/change/README.md` §3.1 —— **下限（机器强制）**：数组必须包含所有以该设计文档为主设计文档的卡；**上限（人工维护）**：允许登记「非主卡归属但确实改过该文档」的卡以实现跨文档多归属。新增 `scripts/check-change-ledger.mjs` 校验该下限与路径存在性，并接入 `verify-local.sh`，使此前导致 C039/C040/C041 脱节与 `PricingEngine` topic 整体缺失的这类漂移此后由门禁兜住。
- **README 精简与排版重构 (C054)**：仓库门面文档自 C001 Monorepo 重构（v0.10.0）后未同步实现，按预检实测存在 21 处失效路径引用（其中 8 个被引用路径在文件系统中已不存在）与整节死链。本次对齐 v0.11.5 现状并压缩排版，仅改动表述层，不涉及代码、脚本与设计基线规则：
  - **结构树与关键入口重写**：顶层由 `macos/BruceApp`、`bridge`、`rust/Bruce-collector`、`agent-usage` 旧命名改为 `apps/`（macos / win / widget）+ `core/collector/` 双层；关键入口更正为 `apps/macos/Sources/BruceApp/BruceApp.swift`、`core/collector/bin/Bruce-collector/src/main.rs` 与 `core/collector/schemas/`。
  - **文档索引去死链**：「更多文档」7 条指向已归档的 `docs/development/*.md`，改为现行 ad-flow 入口（文档中心、设计基线 00~05、变更总账、部署指南、资源库）。
  - **命令路径修正**：按需验证命令由 `rust/Bruce-collector/Cargo.toml` / `--package-path macos/BruceApp` 更正为 `core/collector/Cargo.toml` / `--package-path apps/macos`，并补 `verify-rust.sh` 跨平台入口与 15 个 Swift Harness 口径。
  - **安全模型描述对齐**：订阅凭证存储由 macOS Keychain service 更正为 `~/Library/Application Support/Bruce/credentials.json`（POSIX `0600` + 父目录 `0700` + 临时文件原子替换 + 写后重读校验，含 C042 的损坏三态读语义）。
  - **能力清单补全**：本机会话补齐至 10 个 Agent（Kimi Work / Kimi Code CLI / Claude Code / Codex / Grok / OpenCode / Orca / Pi / ZCode / CodeBuddy），订阅额度 10 家并标注 Cline 三窗口直读服务端权威端点（C039）；补 43 款定价表规模、采集缓存 `collector-cache-v1` 与 Windows 数据位置。
  - **排版去重**：合并重复的签名/公证叙述与架构图后冗余的 5 步运行链路列表，安全/隐私与数据位置并为一节；247 → 206 行。
  - **核验证据**：README 内 18 条仓库相对引用经脚本解析全部可达（dead=0）；Markdown 围栏 14 处平衡、表格 0 错列、7 处脚本引用全部存在；`C054.json` 与 `change/index.json` JSON 解析通过（总账 54 卡）。
  - **衍生发现（未在本卡修复）**：design/01 第 192 行称缓存位于 `~/Library/Caches/Bruce/collector-cache/`，与实现 `~/Library/Application Support/Bruce/collector-cache-v1` 不符，已登记 `docs/devel/todo/now.md` B-001 待单独建卡回写。

### Fixed
- **发布产物并非 Universal 2 (C057)**：v0.12.0 发布后核对产物时发现，线上 `Bruce.zip` 解包后 `Contents/MacOS/BruceApp` 与内置 `Contents/Resources/Bruce-collector` 经 `lipo -archs` 实测**均为 arm64 单架构**（该 zip 的 SHA256 与 Release 上的 `SHA256SUMS` 校验一致，排除下载损坏），即 Intel Mac 用户拿到的产物无法启动 —— 而 `AGENTS.md`、design/01 的 NFR 与 README 均声明 macOS 侧具备 Universal 2（Apple Silicon + Intel Mac 原生）能力。根因：`build-test-app.sh` 的 `--universal` 能力自 v0.9.0 起就可用，但 CI 的两个构建步骤都未传该选项，流水线一直走单架构分支；而架构属性只在「构建 + 解包 + lipo」时才可见，push 级门禁只看编译通过，单架构产物照样全绿。修复：两个作业改以 `--universal` 构建、构建前显式 `rustup target add x86_64-apple-darwin`（该 target 是否预装随 runner 镜像而变），并新增「校验产物为 Universal 2」步骤对**两个二进制分别**断言双架构（App 与 Collector 分别构建，任一退化为单架构都会让对应平台无法启动）。设计基线新增 design/00 §3.3「发布产物规格」，并提炼纪律「凡只在 tag 场景被消费的产物属性（版本号 / 架构 / 文件名），必须在 push 级或流水线内附带断言」。**产物已就地重打包**：该修复生效后, 维护者授权拆除 tag、把 v0.12.0 重指到修复提交并重跑流水线, 故 v0.12.0 自身的产物已为 Universal 2 (详见本次发版的封箱说明)。
- **Windows 应用版本号脱离单一事实源 (C056)**：v0.12.0 发版后核对产物时发现，本应名为 `Bruce_0.12.0_x64-setup.exe` 的 Windows 安装包实际命名为 **`Bruce_0.11.5_x64-setup.exe`**，且该构建的应用内「版本」行会向用户显示 0.11.5。根因：`apps/win/src-tauri/tauri.conf.json` 的 `version` 自 v0.11.5 起一直硬编码，而 Windows 侧从未接入仓库根 `VERSION` 这一权威源（`build-win-app.ps1` / `upload-win-release.ps1` 均不读取它，grep 零命中）—— 该字段同时决定 NSIS 安装包文件名与 `get_runtime_info` 返回的 `package_info().version`（即设置中心版本行）。macOS 侧不受影响（`build-test-app.sh` 读取 `VERSION` 注入 `CFBundleShortVersionString`）。修复：把 conf 版本对齐到 0.12.0，并在 `scripts/check-win-frontend.mjs` 新增 push 级一致性断言（conf 版本必须等于根 `VERSION`，不等即红灯）—— 此前该字段只在 tag 场景被消费，漂移可静默存活整个版本周期。红绿双向实测：conf 改回 0.11.5 → 退出码 1 并输出可定位诊断；恢复 → 退出码 0。**另修正 README 两处不实的发布口径**：原文称 CI「产出未签名 Preview 草稿 Release」，实际 `upload-win-release.ps1` 在两端产物齐备后执行 `draft=false` + `make_latest`（v0.12.0 实测 08:20:42Z 建草稿、08:43:31Z 转为公开），现按两段式如实描述。设计基线 `05-§6.4` 同步新增「应用版本号单一事实源」条与纪律「凡 tag 场景才消费的字段，必须在 push 级至少校验其与权威源的相等性」。
- **设计基线与 UI 的本机数据落盘事实校正 (C055)**：由 C054 的衍生发现复核扩大而来的同类失真批次 —— 设计基线与用户界面中关于「缓存根 / 配置文件名 / 快照文件名」的表述**从未与实现对齐**，且全部系**自诞生即错**（非重构失同步）。逐项：
  - **design/01 §7.1 缓存持久化三条断言全部失真**：(a) 路径 `~/Library/Caches/Bruce/collector-cache/` 从未存在过 —— C001 重构之前的代码（`b2b580e^`）已是 `~/Library/Application Support/Bruce/collector-cache-v1`，全仓零 `Library/Caches`，且 App 侧**无能力**覆盖该值（`collector-application` 恒调 `default_cache_root`，仅 Windows 壳注入且注入同值）。(b) 字段名 `last_byte_offset` / `parsed_turn_count` / `bucket_deltas` 在**全部 git 历史中零命中**（`git log --all -S` 唯一次命中即 C001 引入该正文本身，对照组 `safe_offset` 命中 6 次），且模型实为 C021 起的**源级缓存**。(c) 「版本升级时自动淘汰旧缓存文件」实为「身份失配即忽略条目并重建」，文件删除只发生在源文件从源路径集合消失时。现按实现重写为「位置（`default_cache_root` 双平台真值）+ 四层缓存表（Kimi Code CLI 专用 / JSONL 源级 / SQLite 源级 / Codex 树缓存，各自 schema 常量、覆盖源与身份判定）+ 复用与版本迁移」，并声明「字段全集以代码为准，不做逐字段镜像」以免再次腐化。
  - **design/04 五处 `config.json` 不存在**：真值为 `config/onboarding-v1.json`（`OnboardingConfiguration.configURL`，`AtomicJSONStore` 0600 文件 / 0700 目录）。简介、NFR、时序图 participant 与 store 消息、§3 单价覆盖契约五处一并更正。
  - **design/00 快照文件名不存在**：`snapshots/current.json` / `snapshots/previous.json` 真值为**按模块分文件** `<module>.json` / `<module>.previous.json`（当前唯一模块 `agent-usage`，本机 `snapshots/` 目录实测为 `agent-usage.json` / `agent-usage.previous.json` / `agent-usage.json.backup.json`），并补记 `AtomicJSONStore` 写入前备份与旧 schema 迁移备份两条旁路副本。
  - **design/05 待办表述过期**：§6.1 的 R1（缓存根平台化）/ R2（Windows CI job）/ R3（`verify-rust.sh` 抽取）**均已实施**，现补「实施状态」列并注明 R4 真机实测仍欠账、R5 走了壳侧 `CredentialPayloads` 注入的替代路线；§8 去掉会随文件增长漂移的 `文件:行号` 改为符号锚点；§3.1 显式标注为 v0.9.0 / `0a7f2e2` 的**时间点存档**并加「后续落地」注记，避免其结论列被误读为现状。
  - **Windows 侧顺带修掉一个真实渲染缺陷**：设置中心说明卡的展示路径字面量 `"%APPDATA%\Bruce\config\settings.json"` 中 `\B` / `\c` / `\s` 是 JS 无效转义、反斜杠会被丢弃 —— `node -e` 实测求值为 `%APPDATA%Bruceconfigsettings.json`，Windows 用户一直看到残缺路径（同文件另有 :48、:761 两处写法正确，仅此一处疏漏）。现修正转义并把标签一并对齐为 `settings.json`；mac 侧标签由 `config.json` 改为 `onboarding-v1.json`。`apps/win/tests/frontend.test.mjs` 新增两条断言锁定标签与完整路径（该文案此前**无任何测试覆盖**，故长期未被发现），测试标题同步为 settings json。
  - **变更总账挂接补齐**：C039/C040/C041 的卡条目已声明 `topic` 却未登记进对应 `topics[].changes`，现补齐；design/04 回链的 `PricingEngine` topic 在 `index.json` 中根本不存在，现新增（changes = C001/C002/C052/C055，即 git 历史与本卡实测确认改过该文档的卡）。跨文档归属语义（「主卡归属」vs「改过即登记」）现行两种混用，已登记 `future.md` **TD-011** 待定稿后全量重算，未擅自定名。
- **全仓对抗性审查缺陷批次修复 (C042–C052)**：2026-10-16 对主干做了一次全仓对抗性审查（覆盖 41 张已闭环变更卡 + 19.1k 行 Rust + 52.4k 行 Swift + 9.3k 行 Windows），按「有真实失败路径」优先的次序立项 12 张卡并完成 10 张修复（另 2 张为结构性债，已登记 `future.md` TD-005/TD-006 待独立开批）。逐卡要点：
  - **C042 凭据文件存储加固（数据丢失路径）**：`ProtectedFileCredentialStore.loadPayloadLocked` 原以 `try?` 把任何读/解码失败折叠为空 payload，而 `saveCredential` 是「读全量 → 改一个 key → 整体覆盖写」——文件一旦损坏，用户下次保存任一凭据即**永久抹除其余全部凭据**（无备份无回滚）。现读路径改为三态（不存在→空 / 损坏→保留现场副本后抛 `corrupted` / 正常→解码）；写路径对齐 `AtomicJSONStore` 规格：`createFile(0600)` → write → `synchronize` → **重读解码校验** → 备份 `.bak` → `replaceItemAt` → 复位 0600 且失败即抛；目录存在时也校正为 0700。新增两条 Harness 用例（损坏不被静默抹除 / 写入加固），`BruceOnboardingCoreHarness` 165 项全绿。
  - **C043 消除生产 panic 路径（进程硬崩路径）**：`sqlite_cache.rs` 增量合并路径的 `CompactContribution::from_domain(...).expect(...)` 在窗口不匹配时会 panic（而窗口身份错位正是 C040 认定「现实中会发生」的情形）；`collector-application` 的三处 `join().expect` 会把 worker panic 升级为主线程 panic；`bin/Bruce-collector` 无兜底 → panic 时 **stdout 无任何 JSON envelope**，宿主只看到非零退出码。现缓存编码失败回退为「跳过写条目 + 计 `cache_corruptions`」（与 C040 语义一致），worker 失败降级为 `COLLECTOR_WORKER_PANICKED` 诊断，入口改用 `run_bytes_panic_safe`（`catch_unwind` 兜底输出 `BRIDGE_INTERNAL_PANIC` error envelope）；**Windows 侧采集入口同步切换**（`apps/win/src-tauri/src/collector.rs` 原直调 `run_bytes`）。collector workspace 138 项全绿（基线 132）。
  - **C044 面板隐藏态可见性门控补齐**：项目曾因「隐藏面板动画不暂停致 ~40% CPU」建立 `DashboardPanelAnimationPolicy`，但只覆盖 hero/heatmap 两条路径。实测遗漏三处：订阅卡定向刷新 `ProgressView`（未透传 `panelVisible`，而定向刷新最长 90s）、`SuppressorView` 的 0.3s 看门狗（面板 `orderOut` 不触发视图离窗 → 首次打开后 Timer 终身运行）、小时卡柱体生长 `.task`（绕过策略）。现三处全部纳入策略并加断言（`allowsRefreshProgress` / `allowsHourlyGrowth` / `allowsSuppressorWatchdog`），`NativeLifecycleHarness` 14 项含 7 条新门控断言。
  - **C045 目录递归防护统一（栈溢出风险）**：同仓 `walk_jsonl_tree` 有深度上限 + 已访问集合与 symlink 环测试，而新增的 `jsonl_cache::visit_tree` 与 `sources.rs::collect_codex_files` 两样都没有。现 `MAX_DIRECTORY_SCAN_DEPTH` 收敛为单一 `pub(crate)` 常量、四个 walker 共用双护栏；新增用例以 `files_visited` 计数锁定护栏有效性（**红绿验证**：撤掉深度检查 → 用例 FAILED `left:2 right:1`；恢复 → 全绿）。用例注释同时如实记录实测事实：symlink 环在 macOS 被内核路径长度限制拦截，故断言对准深度上限而非「环致崩溃」。
  - **C046 静默吞错改为故障可见**：`finalize_local_agent` 原 `let _ = accumulator.merge_delta(...)` 吞掉合并失败而 agent 仍报 ok（用量静默丢失，且与 `aggregation.rs` 同类失败产诊断的口径自相矛盾）→ 现降级 `partial` 并说明「数据不完整」；次要源 I/O 错误原完全静默 → 现产出信息级 `LOCAL_SOURCE_IO_DEGRADED`（区分「源不存在」与「读取失败」）；Codex 树缓存解码异常原静默 → 现计 `cache_corruptions` 并在 note 说明；mac 侧 `ProviderAccountStore.loadIndex/loadRecord` 解码失败原返回空索引/`nil`（空索引被后续 `saveIndex` 覆盖会使遗留记录成孤儿）→ 现抛 `ProviderAccountStoreError`，`removeAllAccounts` 失败上抛。新增 3 条用例（Rust partial 降级 / Swift 索引与记录损坏 fail-closed，含「损坏原文未被覆盖」断言），`SubscriptionCredentialsHarness` 33→35 项。
  - **C047 缓存写盘权限口径统一**：`sources.rs` 的 Codex 树缓存是仓内唯一用 `File::create` 继承 umask 的缓存写盘，现改为 `create_new + 显式 0600`。三个同名辅助函数（`fingerprint_range`/`append_is_safe`/`ends_with_newline`）经核实分属两套不同签名类型，机械合并需先统一类型契约，已登记 TD-004 并入 C053 结构重构。
  - **C048 provider 专属逻辑下沉（已登记待实施）**：`execution.rs` 的 `app == "codex"` 分支、`resolve_credential` 的 claude/grok 硬编码、`codexQuotaRetryOnly` 编排层短路等，改法已定（provider 层标准化输出 `ProviderOutcome`），但触及刚经 C037/C041 验证的 codex 重试/降级路径，需独立回归窗口 → 登记 TD-005，卡状态 open。
  - **C049 provider 映射表单一事实源**：前缀字符串原在 `CATALOG_SPECS` / `ACCOUNT_FIELDS` / `account_prefix` 三处手工重复且无编译期约束 → 现 `CatalogSpec` 增加 `credential_field` 并对外暴露 `catalog_entries()` 投影，`collector-application` 全部派生、删除两份手写映射；新增 `catalog_entries_are_complete_and_unique` 一致性用例（10 条目齐备唯一 + 关键前缀逐字抽查）。
  - **C050 截断文案失真**：C041 把上限从 1 万改 3 万时漏改 opencode 诊断文案（仍写「最新 10000 条」），现 opencode 与 zcode 两处均改为引用 `MAX_SOURCE_ROWS` 生成。
  - **C051 死代码/协议面裁定**：逐项核实后确认三项均属「有意保留但缺说明」而非死代码 —— collector-credential 只读探测函数有测试消费者（提供 claude/grok 凭据解析语义覆盖）、bridge 白名单的 `subscriptionQuotaOnly`/`subscriptionProviders` 是 Swift 侧标记且被 C038 预检脚本当契约使用、`#[cfg(test)]` 探针与既有 `collect_agent_usage_with_final_probe` 范式一致；已全部登记 TD-007/TD-010 说明取舍。
  - **C052 设计基线回写（文档失真）**：design/00–04 的「最后更新」原停留 2026-09-23 与 C027–C041 演进脱节。回写四处量化失真：provider 计数统一为 **10 家**（原 8/11 两份说法，实际实现 10 家）、定价表 **26→43 款**（`pricing.rs` 的 `add()` 去重实测 43，17 款新增从未回写，涉及 5 处文档）、design/00 补 Windows 平台模块矩阵行、`schemas/*.json` 表述由「IPC 通信契约规范」改述为「协议字段参考（强制力在 bridge 白名单 + schemaVersion 比对）」；`future.md` 技术债池由 1 条恢复至 10 条（TD-004..TD-010）。
  - **本轮验证**：`cargo test --workspace` 138 项全绿（基线 132）、`cargo fmt`/`clippy -D warnings` 零告警、`swift build` 退出码 0、Swift Harness（OnboardingCore 165 / SubscriptionCredentials 35 / NativeLifecycle 14 / PanelViewModel 53 等）全绿、Windows `cargo check` 通过、`zsh scripts/verify-local.sh` 退出码 0。
  - **未闭环项（诚实记账）**：C048（provider 抽象下沉）与 C053（四个巨型文件按职责拆分：`sources.rs` 5,231 行 / `collector-provider/lib.rs` 4,155 行 / `SettingsView.swift` 1,972 行 / `SubscriptionService.swift` 1,630 行）为结构性重构，无即时故障路径，登记 `future.md` 后独立开批；本批 10 张卡状态为 `verified`（证据已回填卡内），**待用户复核后转 `closed`**。
- **ZCode 万行截断被误报为故障致菜单栏红圈修复 (C041)**：修复菜单栏配额环误变红（警告三角）的缺陷。排查确认配额余量最低 40%（智谱周窗）不满足红圈阈值（<15%），红圈来自采集 envelope `partial`。根因：ZCode DB `model_usage` 在 182 天窗口内已有 10,986 行，超过 `MAX_SOURCE_ROWS = 10,000`，扫描按计划内语义「保留最新、丢最旧」降级并附诊断，但该降级被两处按故障处理 —— `collect_local_usage` 把任意源诊断统一挂 `LOCAL_SOURCE_SCHEMA_INCOMPATIBLE`（名不符实，并非 schema 问题）并计入 `response_status` 诊断计数，`finalize_local_agent` 见诊断即置 `agent.status=error`。按当前用量（约 500 行/天）上限将长期触发：红圈不可自愈，半年视图静默只保留最近约 3 周，且截断后缓存 `append_safe=false` 每轮全量重扫 1 万行。现将上限提至 `MAX_SOURCE_ROWS = 30,000`（覆盖 ZCode 自身修剪天花板约 1.1 万行，上限休眠；opencode 同享），截断路径新增结构化 `capped` 标记贯穿缓存条目，对外改用**独立信息级诊断码 `LOCAL_SOURCE_ROWS_CAPPED`**：agent 状态保持 ok 仅记 note（诊断与降级说明仍可见，可观测性不降），`response_status` 改为按诊断列表判定、信息级不参与 Partial，`LOCAL_SOURCE_SCHEMA_INCOMPATIBLE` 仅用于真实 schema/读取故障。**实测**：Universal 包重打包安装并强制重启后，app artifact zcode 恢复 `status=ok` / note「本机会话聚合」（11K 行 < 3 万新上限，万行截断诊断消失），today.total 持续正常累计，全部订阅服务 ok → envelope Success → 菜单栏恢复绿色配额环（红圈两触发条件均排除：余量最低 40% > 15%、模块状态 fresh）。
- **SQLite 增量缓存跨窗口身份错位静默清空历史 base 修复 (C040)**：修复 ZCode 今日 token 统计大幅偏低（cline-pass/deepseek-v4.1-flash 今日真实 99.7M+ 完全不可见，今日全量 134M 只显示约 1-4.5M）的缺陷。对账锁定根因在 `scan_sqlite_cached` 追加路径：缓存身份（窗口长度/时区/今日）不匹配时不命中缓存但**仍允许增量追加**，旧条目的 days 索引在新窗口 `day_list` 下有两种败坏形态 —— 越界时 `to_domain` 返 None 被静默替换为空 base（历史清零），索引恰在界内时解码「成功」但数据整体平移到错误日期（实锤：今日桶 139M 被挪到 13 天前）；两形态均照常前推游标且无自愈（诱因是探测脚本直跑 collector 未带 `days/timezone`，默认 14 天/UTC 与 app 实际 182 天/本机时区错位，但缺陷本身潜伏：任何窗口/时区配置变更都会触发）。现**增量追加必须以缓存身份全匹配为前置**（`cache_identity_matches`），身份错位一律回退全量重建；base 解码失败不再以空 base 合并后推进游标。新增回归用例 `zcode_sqlite_cache_window_mismatch_rebuilds_instead_of_empty_append`（已做红绿验证：修复后通过、旧代码上失败）。**实测**：Universal 包重打包安装并强制重启后，app artifact today.total = ΣtodayModels = 163,747,628 逐 token 一致，cline-pass 今日 99,783,779 恢复可见。
- **Cline 三窗口改直读网页同源服务端权威端点 (C039)**：修复 Cline 三窗口与网页控制台偏差大的缺陷（面板 24.05%/12.02% vs 网页 34%/17%）。对账锁定两层根因：**(1) 台账翻页截断** —— 安装中的构建仍是 C038 之前版本（12 页 × 200 = 2400 单上限，静默截断），本机台账已达 3319 单，最旧 919 单（约周分子 30.1%）被丢弃；**(2) 客户端窗口建模与服务端口径的结构性漂移** —— 5h 实为「上一块到期后首单开块 [t, t+5h)」的服务端活动块（纳秒级实证：端点 `resetsAt` 减 5h 恰为台账开块那一单），纪元网格固定槽（5 日轮转）与之语义不同。扫描 app.cline.bot 前端 bundle 发现网页 USAGE LIMITS 的真实数据源 `GET /api/v1/users/me/plan/usage-limits`（Bearer API key 直连 200），返回三窗口整数百分比 + 纳秒级 `resetsAt`，与网页逐字一致。现三窗口**直读该权威端点**，删除台账翻页、user id 获取与全部窗口建模代码；C038 引入的 `LedgerCache` 脚手架（端口 + `FileLedgerCache` + `RunContext` 接线）因失去唯一消费者整体回收（git 历史保留，`/usages` 与 `/usages/daily` 在 design/02 备案为将来模型级明细或端点失效时的既定回退路径）；design/02 规则 5 改写为「数据源直读 + 失败语义」，红线改为**严禁在客户端复刻服务端窗口建模**。
- **Cline 逐单台账跨运行增量缓存 (C038)**：修复 Cline 长窗口（7d/30d）用量分子被单轮页数上限截断导致系统性偏低的问题。`/usages` 接口不支持时间过滤且单页硬上限 200，历史实现每轮固定深翻 12 页（约 2400 单、约 8s），30 天内单据数超过该上限的账户（本机账户实测 30 天 3464 单）其 7d/30d 分子被静默截断。现引入**跨运行台账缓存**：新增 `LedgerCache` 端口（定义于零依赖的 `collector-runtime`，实现 `FileLedgerCache` 归 `collector-local`，落 `<cache_root>/provider-ledger/`，临时文件 + rename 原子替换），provider 保持无状态、缓存缺失或损坏按空态自愈；取数分两段 —— **追新**（从首页起直到一页不再产出新单据，稳态仅 1 页）与**回溯**（未覆盖 30 天 horizon 时从上次中断游标续翻，每轮最多 8 页分次收敛，游标失效则放弃本轮并于下轮重新收敛）。单据按服务端 `id`（实测存在）去重，缺失时回退内容指纹，跨页重复单据不再被重复计入。**实测**：首次深翻 12 页即触上限（2400 单，`complete=false`，复现截断）→ 回溯收敛至 3464 单覆盖完整 30 天，7d 分子由 29.61% 修正至 35.44%、30d 由 14.8% 修正至 17.72%；稳态每轮 1 页约 1.3s（原 12 页约 5.3s）。fixture 通道保持 `NoLedgerCache`，无外部 I/O 的测试契约不变。
- **额度窗口边界唤醒与过期窗口文案 (C037)**：修复「到点不刷新」的观感缺陷 —— 订阅刷新间隔（默认 1800s）与额度窗口的重置时刻无关，槽/窗口边界过后至下次定时刷新之间（最长约 30 分钟）面板仍展示上一窗口的百分比，并把倒计时写成「已到期」。现新增**窗口边界唤醒**：下次定时唤醒 = min(间隔剩余, 最近一个**未来**窗口重置时刻 + 20s slack)，边界取自 artifact `services[].windows[].resetsAt`，只在采集成功时参与调度（退避路径语义不变）。为杜绝刷新风暴设三道防线：只认严格在未来的边界（滚动窗口的滑出时刻随刷新前移时天然不触发）、同一「边界值」只消费一次（epoch 秒精确去重）、未命中或边界比间隔更远时回落原间隔 —— 这是 C025「滚动窗口倒计时恒贴近当前时刻」教训的直接防护。同时把过期窗口（`resetsAt <= now`：窗口已重置、数据仍属上一窗口）的文案由「已到期」改为「**刷新中**」，mac 与 Windows 两端一致（`PanelModels.resetText` / `viewmodel::reset_text`），配合边界唤醒该中间态通常只持续数十秒。mac 侧新增 `SubscriptionBoundaryWakePolicy`（纯策略，与 Windows `runtime_core::boundary_wake` 同构），双端各带边界提取/防风暴回归用例。
- **Windows 发布流水线三处缺陷修复与发布脚本可验证化 (C036)**：修复 Windows 安装包上传环节的三处缺陷。**(1) release 列表分页**：上传步骤经列表端点取草稿 release 的 `upload_url`，但未传分页参数（该端点默认 30 条/页），仓库 release 总数超过 30 后目标草稿不在首页会导致查找落空、发版失败（当前 16 个 release，属潜伏缺陷；已用 `per_page=2` 模拟超页场景复现旧逻辑命中数为 0）。现改为 `gh api --paginate --slurp …?per_page=100` 取全量并逐页展平 —— 实测 `--slurp` 输出为「外层数组套各页数组」（单页亦然），不展平会把 `upload_url`/`assets` 取成数组并拼出损坏的上传 URL（该陷阱已在实现中踩到并修正）。**(2) tauri-cli 钉版**：`cargo install tauri-cli --locked` 的 `--locked` 只钉 CLI 自身依赖树，不钉 CLI 版本本身——v0.11.5 发布实测装的是当时的 latest `2.12.2`，如今已是 `2.12.3` 且 `3.0.0-alpha` 已发布，3.0 稳定后该命令会跨大版本升级并冲掉已验证的 NSIS 打包链路。CI 与 `scripts/build-win-app.ps1` 现统一钉 `=2.12.2`（v0.11.5 发布实测通过版本），消除本地与 CI 的打包链路漂移。**(3) 重跑幂等**：同名资产已存在时上传返回 422 `already_exists`，而「重试失败的 Windows 发布作业」正是最自然的恢复动作，此前必然再次失败并只能人工删资产；现上传前按 `assets[].name` 清理同名残留。**(4) 发布脚本可验证**：上传逻辑抽出为 `scripts/upload-win-release.ps1`，并由 `verify-windows` 作业新增的 AST 解析步骤在**每次 push** 对 `build-win-app.ps1` / `upload-win-release.ps1` 做语法门禁（这些脚本只在 tag 场景执行，此前任何改动都无法在 push 场景验证）。
- **看板面板任务栏四方向自适应定位 (C035)**：修复 Windows 任务栏停靠左/右侧时面板定位错乱的缺陷。原实现的定位判据只有一个「任务栏在上还是在下」的布尔量，左右停靠方向在代码中没有任何表示：**左侧任务栏 + 全局热键（或首次用托盘右键菜单「显示看板」）唤出**时，横向兜底恒取工作区右缘，面板会跑到屏幕另一端（1920×1080、48px 左栏实测 x=1468，正确值 60，距任务栏 1420px）；纵向任务栏下的沿轴对齐也只是巧合（托盘恒落在纵向栏底部，被误判为「任务栏在下方」而套用横向上方贴靠逻辑，右栏实测 y=250，统一模型下应为 y=310）。现改为**四边统一模型**：由系统真实工作区相对显示器四边的内缩量判定任务栏所在边（`detect_taskbar_edge`），托盘 `rect` 落在候选条带内时用于消歧（第三方 appbar/dock 与真任务栏共存场景），定位统一为「贴边轴恒贴任务栏内侧（水平 12 / 垂直 10 逻辑px）+ 对齐轴沿任务栏轴向居中于托盘，无可用托盘坐标时贴托盘所在角落」，两轴均按含边距区间夹紧，面板矩形恒在工作区内且与任务栏条带不相交。同时补齐两处健壮性：托盘 `rect` 与判定出的任务栏边不一致（任务栏换边/换屏后的陈旧坐标）时丢弃并走贴角兜底；任务栏自动隐藏（工作区无内缩）时按托盘贴边方向推断停靠边。顶/底任务栏与各档分辨率/DPI 的既有行为逐字符保持不变（原 7 项几何测试期望值未变）。
- **面板几何 Demo 与实现的可证明同构 (C035)**：任务栏交互 Demo 扩展为四方向停靠 + 模拟屏幕缩放框，面板位置/尺寸/DPI 内容缩放全部由与 `runtime_core::compute_dashboard_geometry` 逐行同构的内联几何镜像驱动；新增 `tests/fixtures/geometry-parity/cases.json`（50 例：5 档分辨率/DPI × 4 方向 × 有/无托盘 + 竖屏 + 自动隐藏 + 第三方 appbar 消歧 + 陈旧 rect + 负坐标副屏），由 Rust 与 Node 双侧读取对拍（`apps/win/tests/geometry-parity.test.mjs` 随 `scripts/check-win-frontend.mjs` 进 CI），消除维护者无 Windows 机器时「Demo 与实现漂移而核验失效」的风险。

### Added
- **订阅用量卡徽章升级为品牌图形 (C026)**：仪表盘订阅区各 Provider 的身份标识由「品牌色首字母字母标」升级为**品牌图形徽章**（品牌色瓷砖 + 白色品牌图形），10 家 provider（Kimi / DeepSeek / 火山引擎 / Z.ai / ChatGPT / Claude / Grok / OpenCode GO / StepFun / Cline）各取官方 mark，未收录图形的 provider（Jev）保持首字母兜底：
  - **多图标库取材**：Simple Icons（CC0，Kimi / DeepSeek / Claude / Cline / OpenCode）、theSVG（MIT，火山引擎 / 阶跃星辰）、SVG Logos（CC0，ChatGPT / Grok）；Z.ai 因图标库仅有「智谱」点阵 mark 与现显示名不符，改取其**官方 logo 的 Z 字形**；
  - **单一事实源数据管线**：源 SVG 归档于 `docs/assets/provider-icons/`（含逐图标来源与许可证登记），`scripts/gen-provider-glyphs.mjs` 归一化为绝对 M/L/C/Z 路径（圆弧与简写曲线在生成期展开为三次贝塞尔），同一份数据生成 macOS 与 Windows 两端产物，`verify-local` 校验产物与源文件一致；
  - **双端实现**：macOS 新增 `ProviderBrandGlyphData` / `SVGPathBuilder` / `ProviderBrandGlyph` / `ProviderBrandPalette` 与共享徽章视图 `ProviderBrandBadge`；Windows 端徽章改为 DOM API 构建内联 SVG；新增 `SubscriptionBrandGlyphHarness` 7 项边界测试（覆盖率 / 兜底 / 画布适配 / 命令集纪律 / 色板 / 深色集合 / 透明度保留）；
  - **品牌色板调整**：Z.ai 改用官方锁版深色 `#2D2D2D`（与其官方 logo 深色瓷砖一致，取代旧蓝 `#3859ff`），补齐此前缺失的 Cline 品牌色 `#18181b`（原先落默认灰 `#8e8e93`）；Nothing 主题深色品牌色（Grok / Z.ai / Cline）沿用 secondary 灰兜底；
  - **设置中心同步图标化**：设置中心「订阅额度」Provider 行首加入 26pt 品牌图形大图标（拖拽柄右侧），配置弹窗标题前置 20pt 品牌徽章；徽章组件尺寸参数化（15pt 仪表盘 / 26pt 设置行 / 20pt 弹窗标题），圆角与首字母字号按比例缩放；
  - **「添加服务」下拉选项带品牌图标**：选择 Provider 的下拉保持原有控件与两步（选择 → 添加…）流程不变——改用同一原生 `NSPopUpButton`（SwiftUI `Picker` 的菜单项不渲染图像），每个选项前为 16pt 品牌瓷砖 + 白色图形（`NSMenuItem.image`，非模板染色保留品牌色），图形右侧留 6pt 留白把标题右移（AppKit 菜单标题位置由图像列宽决定），闭合态由系统自动带出所选 provider 的图标。

## [0.11.5] - 2026-10-14

### Added
- **统一余额型订阅仪表盘展示规范为双槽对称流并暂时屏蔽 Jev (C018)**:
  - **仪表盘双槽对称流 (方案 B)**: 为 DeepSeek 等按量计费/余额型订阅重构正文布局，标头移出拥挤的 `BalanceChip`，正文平铺为 50/50 规整双槽（左槽为大号等宽粗体「可用余额」，右槽为「本月消费」及覆盖区间说明，若无账本则显示「订阅状态」）；Classic/LiquidGlass 适配微透明平滑圆角磨砂槽，Nothing 主题适配 3pt 方角、透明底加强边框与 Space Mono 字体。
  - **界面暂时屏蔽 Jev**: 因 TypeSafe 官方未开放免费查询剩余额度的公开 API，在 `SettingsView` 与 `SubscriptionPresentationPolicy` 中暂时隐藏 Jev 显示与配置入口，避免无官方查额接口对用户造成误导；底层 Collector 解析、凭据存储及全部 168 项安全测试 100% 完整保留。
- **TypeSafe Jev 订阅额度监控与多模型计费全链路适配 (T05 & C017)**:
  - **Core Collector**: 内置 TypeSafe Jev 模型定价（`jev-1.13.0`, `jev-1.13`, `jev-latest`, `jev-preview`），基准单价输入 $0.042/1M tokens ($42/1B)，输出免费；实现 `JevProvider` 出站探测 `GET https://api.typesafe.ai/v1/models`，自动解析活跃模型列表与速率限额（100k tok/s, 80 req/s），标准化映射 401 凭证失效与 429 限流退避。
  - **凭据白名单与安全传输**: 扩充 `ALLOWED_CREDENTIAL_FIELDS` 白名单与 `request-v1.schema.json`，支持 `jevQuotaAccounts` 安全注入与 POSIX 0600 凭据权限隔离。
  - **macOS 原生设置中心与看板卡片**: `BruceOnboardingCore` 与 `BruceApp` 接入 Jev API Key 单一凭据配置弹窗（`console.typesafe.ai` 快捷引导）、即时连通性校验（`reverify`）、品牌色 `#e551ba` 与 System One 决策模型专属配额卡片渲染；补全全量 Harness 测试（168 项用例）。

## [0.11.4] - 2026-10-14

### Fixed
- **Windows 任务栏托盘弹出位置偏离与静态坐标死锁修复 (C016)**: 修复点击托盘图标位置错位、钻入任务栏后方或多屏切换后失效的缺陷。彻底废弃历史失焦时写入 `settings.json` 并永久死锁面板坐标的旧逻辑；改为基于 Win32 操作系统底层真实的 `monitor.work_area()` 工作区（自动扣除任务栏占用）与 Tauri 2 托盘点击物理 `rect`，动态计算贴靠位置（底部任务栏上方 10px / 顶部任务栏下方 10px），并居中对齐托盘图标与安全边缘钳制；支持 Windows 10/11 任意任务栏停靠位置与多显示器负坐标环境。
- **多分辨率与高 DPI 缩放仪表盘高度自适应 (C016)**: 修复 `tauri.conf.json` 写死高度 760 导致在 1080p 150% 缩放笔记本（可用逻辑高度仅 688px）及 1366×768 屏幕下窗口超出屏幕下界、底栏设置与退出按钮不可见的严重 Bug。实现纯函数 `compute_dashboard_geometry` 动态根据工作区可用高度自适应降高（留出上下各 10px 安全边距），开启 `resizable: true` 支持程序级尺寸适配。
- **消除前端 CSS Flex 截断与细滚动条优化 (C016)**: 修复 `styles.css` 中 `#scroll` 缺少 `min-height: 0` 导致的 Flex 规范下子项拒绝收缩并挤出底栏的缺陷；为 `#scroll` 注入 `flex: 1 1 0; min-height: 0;` 并配备 4px 细致半透明滚动条；为 `#footer` 显式设置 `flex: 0 0 auto;`，底栏齿轮设置与退出按钮永久绝对锁定在可视区底端。
- **交付 Windows 任务栏高保真交互与多分辨率模拟 Demo**: 更新 `apps/win/demo/win-taskbar-interaction-demo.html`，新增 1080p 100%、1080p 150%、1366×768、2K 125%、4K 200% 分辨率切换与顶部/底部任务栏切换，并实时渲染几何 Telemetry 状态参数与挂靠对齐效果。

## [0.11.3] - 2026-10-13

### Fixed
- **Windows 设置窗口打开全白屏与生命周期修复 (C015)**: 修复 v0.11.2 中打开独立设置窗口呈现无内容全白屏的严重缺陷。原因系 C013 曾尝试「懒创建」从 `tauri.conf.json` 移除了 `settings` 窗口，在 Tauri v2 命令工作线程中动态构建 Webview 破坏了 Win32 STA 线程要求导致 WebView2 初始化死锁/失败且缺少 `show()`。现全面恢复设置窗口静态预建配置（`visible: false`），启动时由主线程完成 WebView2 预备，点击设置即开即显；补充主线程兜底创建与显式呈现逻辑；为 `settings.js` 和 `app.js` 强化 Tauri 全局 IPC 对象防御性判空，彻底消除脚本未捕获异常隐患。
- **Windows 仪表盘去噪与会话探针 1:1 对齐 macOS**: 剥离仪表盘上混杂的“未发现会话记录”与空 Agent 探测噪音，主面板恢复纯净极简 HUD（仅保留严重服务级重授权异常）；将 10 大 Agent（Claude Code, Codex, Kimi, OpenCode, Grok, 火山引擎, Orca, Pi, ZCode, CodeBuddy）与 Rust Collector 的探针就绪/未发现记录/未安装状态完整对齐收拢至「设置 -> Agent 用量 -> 会话来源」，并配备「重新检查」即时扫描能力。
- **Windows 任务栏托盘交互体验对齐 macOS 菜单栏**: 增加 300ms 失去焦点去抖动防护，彻底消除在面板激活时点击托盘收起窗口因 Win32 焦点丢失与 Tauri Click 事件竞争产生的“反弹重开”恶性 Bug；未记忆位置时默认自动贴靠当前主显示器右下角任务栏上方；新增 `Escape` 快捷键与 `hide_dashboard` 命令，按下 `Esc` 键即刻平滑收起看板。
- **交付 Windows 仪表盘与设置中心高保真 Fluent 预览 Demo**: 交付 440px Fluent 仪表盘（`apps/win/demo/win-dashboard-fluent-preview.html`）与 1040×680 WinUI 导航设置中心（`apps/win/demo/win-settings-fluent-preview.html`），支持暗黑/浅色、状态与折叠交互。

## [0.11.2] - 2026-10-13

### Fixed
- **Windows 仪表盘去 Tab 纯净化与 Fluent 侧栏设置窗口对齐 (C014)**: 修复早期原型遗留的内嵌 Tab 与内嵌表单容器破坏 440px 窄面板布局的缺陷; 物理移除 `<nav id="tabs">` 与内嵌容器, 仪表盘 1:1 对齐 macOS `MenuBarDashboardView` (纯净卡片栈 + 顶底栏); 独立设置窗口彻底重构为 Fluent L2 侧栏架构 (WinUI `NavigationView` 6 大分类导航: 通用、Agent 用量、模型计费、订阅额度、授权与隐私、维护), 彻底解耦主面板与配置中心。
- **Windows 字体栈与抗锯齿排版防折行加固**: 引入 Windows 11/10 专用字体栈 (`Segoe UI Variable Text` / `Segoe UI` / `Microsoft YaHei UI` / `Cascadia Mono`)、表单控件全局字体继承、`-webkit-font-smoothing` 平滑抗锯齿；全面加固 `white-space: nowrap` 与 `overflow: hidden; text-overflow: ellipsis;`，彻底消除单词折行（`Claud\ne`、`DeepSe\nek`）；为右侧操作按钮设置 `flex-shrink: 0`；注入 Fluent 6px 悬浮细滚动条，消除 Windows 17px 原生粗滚动条宽度挤压；全量启用 Tabular Nums 防止数据刷新数值跳动。

## [0.11.1] - 2026-10-12

### Fixed
- **Windows 应用图标缺失与常驻卡顿 (C013)**: 真机反馈修复——`icons/icon.ico|png` 此前是占位空图 (998B/104B), 现由 mac `AppIcon.icns` 生成真图标 (ico 七层 16-256 + png 512), 安装器/开始菜单/任务栏/窗口/托盘全场景显示 Bruce logo; 性能优化: 设置窗口改为首次打开时懒创建 (启动常驻 WebView 减半)、采集线程降 BELOW_NORMAL 优先级 (周期扫描与装机全量首扫不再抢占前台)、面板隐藏时跳过全量重渲染 (脏标记 + 可见补渲)。
- **Windows 品牌色板与 mac 事实源统一 (C012)**: 订阅徽章与余额胶囊圆点的 Provider 品牌色此前双端各自维护, 9 家中 7 家漂移 (如 DeepSeek `#4A9E5C`→`#4d6bfe`、Grok `#6c63ff`→`#111111`、Claude `#ff7a59`→`#d97757`), 违背 styles.css「配色 token 按 mac 源码数值」契约; 现以 mac `ProviderLogoBadge.brandColor` 为唯一事实源逐家对齐。同时回写设计基线 05: 浅色外观显式豁免 (Windows 恒深色, mac dark 侧 1:1 复刻)、订阅卡 Provider 数修正为 9 (含 StepFun)、Nothing 主题保真边界注明。

## [0.11.0] - 2026-10-10

### Changed
- **GPT Credits 改为剩余余额展示 (C010)**: Codex 的 Credits 从订阅卡头部小字升级为「Credits 余额 N.NN」结构化余额 (非货币纯数字); 余额归零或耗尽后采集侧不再产出, 下一次刷新自动消失; 不限量计划维持「Credits 不限量」文案; 双端 golden 对拍锁定渲染契约。
- **余额行升格为订阅段头部元数据胶囊 (C011)**: Credits 与「账户余额」不再占用窗口行下方的裸文本行, 改为 section 头部「品牌色圆点 + 金额」胶囊 (与套餐胶囊并排, 多账号折叠态也可见); Credits 名称去掉「余额」二字, 金额千分位两位小数 (如 2,998.12), 分隔符双端固定一致; Windows 端顺带修正单账号徽章因 id 后缀取不到品牌色而退灰的问题。

### Fixed
- **Windows 仪表盘、配置与生命周期对齐 (C009)**: 修复卡片空白、页签和月度模型切换；接通主题、卡片/Provider 排序、模型价格覆盖、用量开关及出站同意；补齐账号管理/导入、诊断和 DeepSeek 月度账本。刷新统一走有界调度，读面板不触发采集；失败保留旧快照并标记过期。凭据改用实际 SID 的受保护 ACL，收权失败拒绝写入，补充令牌轮换与 Codex 有界恢复。增加生产 HTML/JS 行为回归及 valid/partial/empty 双端对拍。Windows 真机窗口、热键、Toast、ACL 和真实路径仍待人工验收，卡片保持 `in_progress`。
- **Windows 前端三重脱节白屏 (C005)**: 0184900 前端 1:1 复刻只回写了 app.js/styles.css 而漏 index.html 与窗口配置，真机面板加载即抛 `ReferenceError` 白屏。修复：按 styles.css 契约重写 index.html (HUD/三视图/底栏)；app.js 移除 demo 模板残留 `PANEL` 数据段并接线主题选择器, 补模型用量区块 `models` 判空 (无模型月度数据时该区块隐藏而非整栈渲染崩溃, 浏览器真实数据预览已验证三卡完整渲染)；窗口 380x620 → 440x760 对齐 440px 布局, 并清除 demo 残留的 body 20px padding (此前把面板挤压到 400 宽致卡片破版)；新增 `scripts/check-win-frontend.mjs` 结构冒烟 (语法 + DOM id 交叉 + 残留哨兵) 并纳入 verify-rust.sh 与 verify-windows CI，此类缺陷此后双侧 CI 直接红灯。
- **限流退避分类双端死代码 (C006)**: 采集链路诊断 category 值域不含 `rateLimit`，Windows `classify_rate_limited` 与 mac `RefreshErrorClassifier` 按 category 匹配永远落空，「限流固定 300s 退避」从未生效。修复：双端改按 `code == PROVIDER_RATE_LIMIT` 判定 (兼容保留 category 分支)；Windows 测试改用真实形态诊断 (旧测试自造 `rateLimit` fixture 属自证清白) 并补 `compute_backoff(0)` 下溢防御；mac RefreshSchedulerHarness 增分类器用例 (82 项)。
- **面板隐藏暂停采集偏离 mac 常驻语义 (C007)**: mac 后台始终周期采集 (配额告警依赖)，Windows 侧隐藏即停采导致面板关闭后告警停摆，且 `panel_visible` 因关闭路径 (失焦/托盘切换/初始态) 行为不一。修复：删除可见性门控 (`panel_visible`/`set_panel_visible`/`visibilitychange` 上报)，采集恒周期 + 打开面板即时手动刷新；设置加载侧将刷新间隔钳制到 `[60, 86400]` 秒 (手改 `settings.json` 为 0 不再触发零间隔 busy-loop)；设计基线 05 与 T03 卡口径同步回写。
- **Windows 壳采集窗口偏离 mac 半年口径 (C008)**: 壳层把采集窗口写死 `days=14`, 而 mac 事实源为 `days=182` (半年窗口供热力图与按月聚合, 14 日柱状图由映射层截取), 导致真机热力图永远只有 2-3 周、按月聚合最多 2 个月; 测试曾把 14 锁进断言。修复: 对齐 `days=182` 并补 `home` 上下文; 前端热力图列宽设上限并右对齐, 短数据 (新用户) 时不再胀成巨型方块; `dump_panel` 支持注入当前时间, 已用本机真实 182 天数据验证 27 周热力图网格完整渲染。
- **壳层测试临时目录并行碰撞 (伴随修复)**: `temp_root()` 以 `pid-纳秒` 命名，测试线程并行启动时同纳秒碰撞共享目录导致间歇失败 (本轮实测复现)。改用进程内原子序号保证唯一。

---

## [0.10.0] - 2026-10-06

### Added
- **Windows 平台适配 (apps/win, T01-T04)**: Tauri 2 托盘常驻看板, 与 mac 共享 core/collector 单引擎 (进程内直调, 双端 artifact fixture 对拍逐字段锁定); 落地本地采集、订阅凭证存储 (白名单 + 原子写 + 最小权限)、配额 Toast 预警 (5h 窗口 >80% 跨越沿去重)、全局热键、设置中心 (主题/刷新间隔/热键/位置记忆)、NSIS 安装包与 Windows 发布矩阵。设计基线 `docs/devel/design/05-Windows平台适配.md`。
- **现行系统设计基线体系**: 依据 `ad-flow` 治理规范与标准化 8 节大纲，提炼并定稿 5 篇现行设计基线文档（`docs/devel/design/00~04`），覆盖系统宏观架构、多模型计费引擎、POSIX 0600 安全凭据存储、赛博环形菜单栏渲染及价格校准交互。

### Changed
- **精简菜单栏状态指示图标**: 保留外侧 1.5pt 底环与订阅配额比例弧线，彻底移除就绪态、刷新中及未配置状态下的 2.4pt 中心实心微点，使圆环中心完全通透轻盈，与设置窗口中的极简圆环预览条视觉规范保持 100% 对齐。双向回链变更卡 `[C004](./docs/archive/0.9.0/change/C004.json)`。
- **工程目录 Monorepo 分层重构**: 根目录历史碎片与平台目录全面重组为 `apps/`（`apps/macos`, `apps/widget`）应用层与 `core/`（`core/collector`）核心引擎层；更新全部构建验证脚本与运行时探测；清理 4.4GB 本地 Rust 构建调试缓存。双向回链变更卡 `[C001](./docs/archive/0.9.0/change/C001.json)`。
- **历史文档归档与设计真理源纯化**: 将历史过程文档目录 `docs/development/` 与旧版原型目录 `docs/design/` 完整隔离迁移至 `_adflow_backup/original_docs/`，消除历史多头维护；同步修订现行微设计文档 `00~04.md` 与设计中枢索引，杜绝悬空死链。双向回链变更卡 `[C002](./docs/archive/0.9.0/change/C002.json)`。

### Fixed
- **Agent 用量卡片收起动画与过渡行为对齐**: 修复 Agent 用量卡片收起动画与其他卡片不一致的缺陷。为 `HourlyLineCard` 收起态迷你折线图附加动画事务阻断（`.transaction { $0.animation = nil }`），彻底杜绝 Swift Charts 在 0.25 秒收折期间发生线条形变与插值跳动；为展开区附加 `.clipped()` 视口裁切与 `.transition(.opacity)`，消除高度坍缩时内部柱状图与多行图表的垂直挤压；为卡片头部 `mini` 与 `status` 统一应用平滑淡出转场，消除水平位移。双向回链变更卡 `[C003](./docs/archive/0.9.0/change/C003.json)`。

---

## [0.9.0] - 2026-09-23

### Added

- **模型计费与价格校准引擎**:
  - Rust Collector 内置 26 款主流大模型官方基准定价表（覆盖 OpenAI、Anthropic、DeepSeek、火山引擎、Google、Moonshot 等），支持模型名称前缀智能匹配与模糊解析；
  - 恢复全局与单模型/单 Agent 维度的 Token 成本（`costUsd`）精确核算；
  - 设置窗口新增「模型计费」专区，支持全模型定价一览、关键字实时搜索、单模型一键弹窗校准与输入/输出价格自定义覆盖，配置与 `config.json` 实时双向映射联动。
- **菜单栏纯图标模式与赛博环形精密仪表**:
  - 新增“仅显示图标”紧凑模式开关，隐藏冗长文字指标，满足极简桌面偏好；
  - 状态栏图标深度集成 Style 01 绿阶雷达扫描动态与 Precision Cyber Ring Gauge 环形仪表，实时呈现订阅额度健康度与剩余用量比例；
  - 菜单栏指示器与刻度环原生适配浅色与深色桌面环境，根据 `effectiveAppearance` 动态调整高对比度色阶，杜绝辨识度不足。
- **菜单栏指标动态自适应与实时交互配置**:
  - 设置窗口提供高保真 macOS 菜单栏实时模拟预览条，调整指标启停与顺序时所见即所得；
  - 引入点阵抓手卡片式拖拽排序与指标备选池交互，自由定制菜单栏指示器；
  - 菜单栏状态项控制器支持多指标宽度动态测量排版，彻底解决右侧文本截断问题。
- **Nothing 风格 Agent 项目看板视觉升级**:
  - 引入 Dot-Leader Console 点阵导引线控制台，项目列表支持虚线点阵对齐与阶梯式 Glyph 翠绿标签；
  - 进度条应用 P4 风格 6 格 LCD 迷你仪表，由实心 Hero 翠绿主段与 45° 斜向点阵纹理构成；
  - 逐小时折线图全面升级为 Emerald Glow 极光绿微光趋势线，搭配平滑渐变衰减，大幅提升暗色背景下的辨识度与工业美感。
- **本地权限保护文件凭据存储**:
  - 实现 `ProtectedFileCredentialStore`，凭证统一落盘至 `~/Library/Application Support/Bruce/credentials.json`，采用严格的 Unix `0600` POSIX 权限与临时文件原子替换；
  - 彻底摆脱本地 Ad-hoc 签名哈希改变导致频繁弹出 macOS Keychain 授权输入密码对话框的困扰；
  - 内置无感向下兼容迁移机制，初次启动自动读取旧版 Keychain 凭证并静默迁移；
  - 外部 CLI 探测（如 Claude Code）引入 `kSecUseAuthenticationUISkip` 强制静默，遇到未授权直接平滑降级至本地文件，0 弹窗打扰。
- **Universal 2 通用二进制与跨平台路径基底**:
  - `scripts/build-test-app.sh` 增加 `--universal` 选项，一键编译产出原生适配 Apple Silicon（arm64）与 Intel Mac（x86_64）的通用应用；
  - Rust Collector 抽象跨平台统一路径解析器 `paths.rs`，原生适配 macOS、Windows（`%APPDATA%`）与 Linux（XDG）路径规范；
  - 会话扫描器引入规范路径集合排重与 16 层深度限制，防止软链接死循环与深层目录卡死。

### Changed

- **看板卡片头部视觉纯化**: 移除各卡片顶部冗余的等宽印章字符，界面更具呼吸感与精致感。
- **设置窗口尺寸优化**: 默认视口调整为 1040x680（最小 980x620），确保新增的模型计费与实时预览在不同分辨率下舒展呈现。

---

## [0.8.0] - 2026-09-21

### Added

- **阶跃星辰（StepFun）订阅用量支持**: 新增 StepFun Provider 适配器，支持国内站（`stepfun.com`）与海外站（`stepchat.com`）双站点用量与额度查询；支持 API Key 与基于内置 WebKit 的网页登录授权流（自动拦截提取 session cookie、防循环重定向与安全清理历史登录态）。
- **仪表盘全局 HUD 状态栏**: 顶部新增终端点阵状态栏，展示系统运行状态（`SYS.OK`）与全局活跃 Agent 统计（`X AGENTS ACTIVE` / `STANDBY`），适配 Nothing、经典及液态玻璃全视觉风格。
- **多账号站点差异化标识**: 同一 Provider 存在多账号时，在仪表盘海外站点账号旁呈现专属标记，保持单账号场景的视觉克制。

### Changed

- **仪表盘 Fluent 微光边框与原生圆角**: 面板引入 Fluent 双层微光边框体系与顶部渐隐高光线；保持窗口底色全透明并由 GPU 硬件加速图层裁剪，彻底消除直角死角，呈现精致平滑的原生圆角（Nothing 10pt / 经典 22pt）。
- **折叠态卡片专属手柄与拖拽解耦**: 仅在卡片缩小/折叠态允许拖动排序，展开态卡片禁止拖拽以杜绝手势干扰；缩小态左侧提供物理隔离的专属 6 点拖拽手柄（Nothing 方点阵 / 经典圆点阵），彻底解耦拖拽排序与点击展开。
- **设置窗口生命周期规范**: 强化设置窗口单例控制与事件调度，防止重复触发打开或意外影响主菜单栏状态。

---

## [0.7.0] - 2026-09-17

### Added

- 新增统一的 Bruce 钥匙串访问配置和首次启动引导, 让用户明确授权后再读取凭证、迁移账号和刷新状态。
- 新增系统通知的应用层开关, 支持在设置中关闭 Bruce 自有的额度预警投递。
- 新增可收起的仪表盘卡片和折叠态迷你摘要, 并持久化每张卡片的收起状态。
- 新增稳定的 macOS 原生菜单栏状态项内容, 在菜单栏显示 Bruce 图标、今日用量和状态摘要。

### Changed

- macOS 27 下改用固定尺寸的原生状态项图像和确定性的仪表盘切换状态, 提升菜单栏重排、Pelmet 管理和首次/二次点击行为的稳定性。
- 设置窗口始终保持菜单栏应用的 accessory activation policy, 不再因为打开或关闭配置页残留 Dock 或 `⌘Tab` 图标。
- 启动时优先恢复本地缓存和今日用量, 避免钥匙串授权弹窗阻塞菜单栏指标显示。
- macOS 14–25 继续使用兼容的经典面板路径, macOS 26+ 才启用液态玻璃主题。
- 隐藏或遮挡仪表盘时卸载装饰性动画, 并缓存 Codex 会话树扫描, 降低后台 CPU、IO 和内存开销。
- 发布流水线继续生成未签名 Preview 草稿包, 正式签名与公证从 CI/CD 自动流程中延后处理。

### Fixed

- 修复 CodeBuddy reasoning token 重复计数、缓存详情丢失和 cache-inclusive prompt cost 计算错误。
- 修复原子 JSON 存储的备份不更新、IO 读取错误被误判为损坏, 以及回滚路径未校验 schema 版本的问题。
- 修复 macOS 27 菜单栏图标偶发消失、今日用量不显示、仪表盘位置异常和点击后无法正确关闭的问题。

### Removed

- 移除没有 Rust 额度消费者的 Antigravity 凭证、注入、设置和 SQLite 探测链路, 同步收缩 Bridge schema 与测试。

## [0.6.0] - 2026-09-04

### Added

- **Nothing 风格主题**: 新增定制字体、卡片外观、Hero 强调色、热力图呼吸效果和绿色阶系列色, 形成独立的 Nothing 视觉主题。
- **模型用量多窗口明细**: Hero 卡新增模型用量分解, 支持多个时间窗口展示和对应的模型占比。
- **CodeBuddy CLI 会话采集**: 新增 CodeBuddy CLI 会话扫描, 支持原始 usage 解析、快照去重和与其他 Agent 统一聚合。
- **设置页配置体验**: 新增 Fluent 卡片式设置外观、模态 API Key 配置和更集中的 Provider 配置流程。

### Changed

- **会话用量归因**: Codex token 用量按 turn context model 归因, OpenCode 与 ZCode 在行数上限场景保留最新消息和模型记录。
- **持久化可靠性**: 提取 `AtomicJSONStore`, 统一 JSON 配置的原子读写与恢复边界。
- **订阅配置结构**: 收敛订阅 Provider 配置和 CodeBuddy 会话源接入, 保持凭证配置与运行时注入职责分离。
- **界面可读性**: 调整模型用量列表和 Nothing 主题的文本、颜色与间距表现, 避免 token 数值在卡片中意外换行。

### Fixed

- **CodeBuddy usage 解析与去重**: 兼容 raw usage 和 camelCase cache breakdown, 按 session/message identity 去重重复快照。
- **Codex 快照重复计数**: 使用文件头尾 fingerprint 替代完整文件 digest, 在重复 rollout 副本和大文件场景保持稳定去重。
- **Rust CI Clippy 门禁**: 兼容新版 Clippy 对 cache writer、JSONL source reader 循环和 `io::Error` 构造的 lint 要求, 恢复 `verify-local.sh` 发布门禁。

---

## [0.5] - 2026-08-25

### Added

- **Rust Collector 完整迁移**: 完成从 Python Collector 到 Rust workspace 的运行时切换, 统一 Bridge artifact、额度 Provider 和本地会话采集边界。
- **Rust 运行时验证与发布门禁**: 增加 Collector fixture、进程边界、资源指标、安装/升级/回滚与缓存重建验证, 并接入 macOS App 打包和 GitHub Release 草稿流程。

### Changed

- **刷新与资源占用优化**: 本地采集、缓存和 Bridge 运行时采用有界读取、增量处理与资源指标, 降低刷新期间的 CPU、IO 和内存峰值。
- **订阅额度兼容性增强**: Provider 解析和 App 注入契约统一, 支持多账号额度查询、定向刷新与可诊断失败状态。
- **仓库与工程文档清理**: 清理过期迁移说明、OpenSpec/本地工作流残留和未打包参考契约, 同步更新治理、CI、工具链和正式发布文档。

### Fixed

- **智谱 GLM Coding Plan 额度不显示**: 兼容新版 `CREDIT_LIMIT` 与 `data` 数组响应, 在缺少百分比字段时从当前用量和剩余额度推导窗口进度。
- **火山引擎额度查询凭证键名错配**: 修正 App 注入字段与 Rust Provider 契约不一致导致的查询失败。
- **Codex 用量重复统计**: 去重重复 rollout 文件和重复会话副本, 避免 token 用量被重复累计。
- **Provider 错误诊断不准确**: 保留 HTTP 状态并区分非 JSON 响应、业务拒绝和 HTTP 错误, 避免把不同故障都显示成同一错误。

### Removed

- **旧 Python Collector 与桥接实现**: 移除遗留 Python 采集器、旧 Bridge 运行时和对应契约测试, 项目运行时完全由 Rust Collector 提供。
- **冗余死代码与本地产物**: 清理无调用方的 Rust/Swift/Widget 路径、过期图标和本地工作流产物, 不再进入仓库或 App 包。

---

## [0.4] - 2026-08-21

### Added

- **全局快捷键与原生状态项**: 新增可配置全局快捷键呼出看板 (设置「通用」分区录制, 组合被占用时非致命提示); `MenuBarExtra` 重构为原生状态项 + 无边框面板, 状态栏标签改用模板图片渲染, 深浅外观下尺寸与着色稳定, 面板关闭后焦点正确归还。
- **Pi agent 用量**: 新增 Pi 会话本地扫描 (会话路径经运行上下文注入), 数据源、服务拓扑与面板配色并列展示。
- **ZCode CLI 会话扫描**: 新增 ZCode CLI 会话用量统计, 与 Kimi/Claude/Codex/Grok/OpenCode 并列展示; 同步更新应用图标。
- **智谱 GLM Coding Plan 订阅额度**: 新增 Zhipu GLM Coding Plan 个人订阅额度采集与展示。
- **订阅额度 Provider 定向刷新**: Scheduler 支持按 Provider 定向刷新并联动面板刷新状态, 定向快照合并保留单 Provider 失败语义; Bridge/Collector 增加 quota-only Provider 白名单与凭证隔离。

### Changed

- **项目更名 mddd → Bruce**: 应用、构建产物 (`Bruce.app`/`Bruce.zip`)、CI 发布标题与文档统一更名为 Bruce。
- **Kimi 订阅额度切换 API Key**: Kimi 额度采集从 Web Tokens 切换为 Kimi For Coding API Key 查询。
- **用量档位与热力图刻度统一**: 用量档位与热力图等级统一为 100M 绿色刻度, OpenCode agent 使用独立绿色。
- **液态玻璃面板优化**: 统一面板玻璃表面矩阵, 提升液态玻璃对比度并打磨面板与刷新指示细节。
- **设置窗口卡片化**: 设置窗口重构为卡片化 UI 体系, 应用版本号改为动态单一真源。
- **README 重写**: 重整文档结构与发布信息, 应用图标启用圆角版本。

### Fixed

- **Claude 用量少计修复**: 重复写入的 Claude 消息按完整 usage 条目计数, 修复骨架消息导致的用量低估。
- **菜单栏缓存误失效修复**: 菜单栏摘要缓存与面板缓存版本分离, 不再相互触发重建。

---

## [0.3.0] - 2026-08-10

### Added

- **OpenCode Go 订阅额度**: 接入 opencode.ai 网页控制台的 Go 订阅用量 (滚动/每周/每月窗口), 支持多账号 Keychain 凭证管理与统一窗口语义 (每 5 小时/每周/每月, 服务端无窗口不显示)。
- **OpenCode agent 用量**: 新增 OpenCode 会话本地扫描 (只读 SQLite), 精确 token 计数与模型/项目分布, 与 Kimi/Claude/Codex/Grok 并列展示。
- **用量卡增强**: 新增 26 周用量热力图、月度聚合分解与用量档位指示 (UsageHeroCard/HourlyLineCard)。

### Changed

- **Keychain 访问免弹窗**: 显式宽松 ACL, 避免 ad-hoc 签名下每次启动刷新触发授权密码框。
- **刷新与内存优化**: 本地扫描改串行执行 (内存降约 27%, 耗时降约 35%), 跳过超长 JSONL 行避免碎片化分配; 清理 `collect_usage.py` 死代码。
- **CPU 优化**: 用量卡代码流背景与 LIVE 指示改为静态渲染, 移除窗口隐藏后仍持续驱动 SwiftUI 渲染循环的动画 (主线程 CPU 由 20-40% 降至约 0%)。
- **启动提速**: 凭证异步后台加载与快速初始菜单栏指标渲染。

---

## [0.2] - 2026-08-06

### Added

- **多账号订阅凭证管理**: 支持火山引擎 (Volcengine)、Kimi Web Tokens 以及 DeepSeek API Keys 的多账号 Keychain 持久化保存、标签管理与配额并行采集。
- **主题降级与多版本兼容**: 新增 `ThemeResolution` 解析模块，支持 macOS 14+ 经典玻璃与 macOS 26+ 液态玻璃主题自动适应与降级防护。
- **刷新调度与执行管道重构**: 引入 `RefreshIntent`、`RefreshExecutionPipeline` 与 `CredentialUpdateCoordinator`，提升并发刷新稳定性与异常恢复能力。
- **测试套件拓展**: Harness 测试扩充至 388 项 Swift 测试（涵盖多账号凭证存储、刷新调度与映射），Pytest 契约测试扩充至 162 项。

### Changed

- 优化 `SubscriptionCard` 与 `HourlyLineCard` 面板卡片字号、布局及 24 点折线图渲染表现。
- 规范化请求结构 Schema 定义 (`request-v1.schema.json`)。

---

## [0.1] - 2026-08-05

### Added

- **macOS 原生菜单栏应用 (Bruce)**: 原生 SwiftUI 液态玻璃看板，支持 Agent 用量、成本、额度监控与趋势折线图展示。
- **订阅凭证校验与管理**: 支持 Kimi Web Tokens、火山引擎 API Key、DeepSeek API Key、Codex OAuth 以及 Antigravity OAuth 凭证导入、自动生成与 Keychain 安全存储。
- **DeepSeek 月度账本**: 支持 DeepSeek 月度 Token 消费追踪、每日差分增量算法与跨日持久化账本。
- **Claude & Grok 官方额度采集**: 自动探测 CLI Keychain 与登录会话，支持 Claude Code 与 Grok 官方订阅额度只读采集。
- **配额预警与系统通知**: 支持额度临界线计算、预警去重、通知中心提示与自动恢复判定。
- **模块化 Collector 架构**: 解耦 `pricing`、`runtime`、`quota_services`、`local_usage`、`codex_compat` 与 `quota_official` 独立数据管道。
- **多账号 Codex 刷新与故障恢复**: 支持多账号合并诊断、自动 Token 轮换、401 故障重试与去重。
- **本地 Harness 测试套件**: 提供 10 个独立 Swift Harness（352 项 Swift 测试）与 Python 契约测试（155 项 Pytest 测试）。

### Changed

- 打包脚本产物重命名为 `dist/Bruce.app` 与 `dist/Bruce.zip`（去除了 `test` 后缀）。
- 应用 Icon 正式采用原生 AppIcon 资源与规范文档。
