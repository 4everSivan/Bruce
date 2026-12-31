# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed
- **升级官方网站视觉与渲染素材以对齐新版设置中心及看板**：重渲适配 C344/C345（696pt 高度与浅/深色双套 2x 设置窗口）和 C336 看板切片的官网素材；将顶栏升级为纯 CSS 零抖动极简悬浮高斯模糊玻璃胶囊（首页隐藏 `Bruce` 字标，右侧置更新日志、历史版本与 GitHub 项目主页链接），重写八章现代旗舰标题并统一全站英文为 Times New Roman；新增全页自动跟随系统深浅色切换、第 4 章出口保护即时展示拦截态且保持当前深浅色、macOS 下载右侧等宽「下载 Windows 版」悬停 `Coming soon` 预告，以及页脚驱动开发工具链署名（[C349](docs/devel/change/C349.json)）。
- **升级 macOS 设置页开关样式并清理侧栏正常态绿点**：以 34×19pt 连续圆角机械拨钮替代系统默认开关（同步覆盖首次引导偏好卡），并隐藏左侧订阅列表正常服务的绿色圆点，仅在异常或未配置时提示（[C345](docs/devel/change/C345.json)）。
- **重构 macOS 设置中心视觉体系与侧栏导航**：升级为 Apple 原生克制风格并将订阅服务平铺至侧栏独立滚动区，同步优化账号额度卡片、用量主指标层级与请求日志可读性（[C344](docs/devel/change/C344.json)）。
- **精简并规范全量变更日志**：按 Keep a Changelog 1.1.0 与 SemVer 2.0.0 重写全部历史版本，每条收敛为面向用户的简明原因与结果，合并同版本内部工程项并补全卡片与对比链接（[C337](docs/devel/change/C337.json)）。
- **重构仪表盘 Agent 用量卡与本地刷新退避**：四套主题统一无框原色图标并改以模型速率列表呈现，同时为纯本地刷新启用更短的重试退避以加快恢复（[C334](docs/devel/change/C334.json)）。
- **统一设置页「用量排行」时间切片**：移除排行卡独立周期选择器并直接联动顶部时间切片，保持与 KPI、趋势及导出口径一致（[C332](docs/devel/change/C332.json)）。
- **更新模型价格表至 2026-12-29**：补齐多款新增及本机未定价模型（如 GPT-6.3 Astra、GLM-5.4、Kimi K3.2 等）的计费与长上下文倍率（[C333](docs/devel/change/C333.json)）。
- **同步官网看板与设置页渲染素材**：按最新 Agent 用量卡、用量排行与订阅卡样式重跑渲染管线，保持官网展示与客户端一致（[C335](docs/devel/change/C335.json)）。

### Removed
- **移除闲置 Web Widget 页面及配套夹具**：彻底删除早期 WKWebView 遗留的 `apps/widget/` 单文件页面、性能与视觉预览夹具并同步清理全部现行文档与知识库引用，收敛为纯 macOS 原生应用形态（[C347](docs/devel/change/C347.json)）。
- **移除 CC Switch 订阅导入与环境扫描**：所有订阅不再允许从 CC Switch 导入或发现账号（火山引擎仅支持手动配置 AK/SK，Codex 仅支持设备码登录与官方 CLI 发现），本机环境扫描收敛为 10 项纯 Agent 会话源，并同步清理应用文案与文档描述（[C346](docs/devel/change/C346.json)）。

### Fixed
- **修复请求日志新刷新行蓝色高亮未填满与错误圆角**：显式指定直角背景并让左侧蓝色强调条满高贴边，同时切换为悬浮细滚动条消除右侧留白截断，使新刷新行高亮与悬停态完整铺满整行（[C348](docs/devel/change/C348.json)）。
- **修复本地用量历史台账跨时区重基、部分失源与跨月追加重复计账**：引入无损增量贡献单元台账与请求级证据核销机制，确保跨超 24 小时时区切换、会话文件部分丢失、同键跨月流式追加及请求日志时间修正下历史用量与费用严格守恒且不丢失已有可信历史（[C340](docs/devel/change/C340.json)）。
- **统一四套主题 Token 用量卡右侧展示**：原生、石墨、松绿主题与 Nothing 对齐为单行估算金额，避免版式拥挤（[C336](docs/devel/change/C336.json)）。
- **系统维护页发现新版本时整页高度抖动**：更新横幅改为固定高度槽位并将详细说明移入弹层，防止撑高导致卡片联动跳动（[C329](docs/devel/change/C329.json)）。
- **浅色模式下设置页确认弹窗过度压暗页面**：改用按明暗自适应的轻遮罩，恢复浅色模式下的自然观感（[C330](docs/devel/change/C330.json)）。
- **仪表盘订阅卡底部多余留白**：移除分隔线上方冗余边距，使末段服务间距与其他段落一致（[C331](docs/devel/change/C331.json)）。

## [0.21.0] - 2026-12-29

### Added
- **月度账单分析与 Coding Plan 目录**：新增 16 家 Coding Plan 声明式目录、本地计费台账与三页签「模型计费」工作台，替代手动改价并支持跨月汇总与导出（[T56](docs/archive/0.21.0/task/T56.json)、[T57](docs/archive/0.21.0/task/T57.json)、[T58](docs/archive/0.21.0/task/T58.json)、[T59](docs/archive/0.21.0/task/T59.json)）。
- **macOS 看板新增原生、石墨、松绿三套主题**：在保留默认 Nothing 主题的基础上扩展三套可选外观，支持首次引导与设置页实时切换（[T50](docs/archive/0.21.0/task/T50.json)）。
- **请求日志供应商/模型汇总与计时速度**：新增供应商与模型可排序汇总页签、四源请求耗时与输出速度统计及前台智能刷新，便于定位慢请求与高消耗来源（[T43](docs/archive/0.21.0/task/T43.json)、[T44](docs/archive/0.21.0/task/T44.json)、[T45](docs/archive/0.21.0/task/T45.json)、[T46](docs/archive/0.21.0/task/T46.json)）。
- **Ollama 订阅额度接入**：支持通过 API Key 查询 Ollama 每月套餐窗口与充值余额，并将官网订阅源扩展至 12 家（[T41](docs/archive/0.21.0/task/T41.json)、[C279](docs/archive/0.21.0/change/C279.json)）。
- **订阅卡片长按浮出拖拽排序**：支持在仪表盘展开态与收起态直接长按拖拽调整服务顺序，并移除设置页冗余排序入口（[T53](docs/archive/0.21.0/task/T53.json)、[T54](docs/archive/0.21.0/task/T54.json)）。
- **时区污染防护与用量台账跨时区自愈**：启动时拦截意外继承的 `TZ` 环境变量并动态跟踪系统时区变化，跨时区切换时自动重基近 182 天台账以保证日/月统计一致（[T51](docs/archive/0.21.0/task/T51.json)、[T52](docs/archive/0.21.0/task/T52.json)）。

### Changed
- **大幅缩减 App 安装包体积**：打包时剥离本地符号并单独归档 dSYM，通用版主程序体积减少一半以上且不影响运行速度（[C314](docs/archive/0.21.0/change/C314.json)）。
- **采集缓存统一与增量写入提速**：将六种派生缓存收敛为单一 SQLite，并改为仅增量读取和写入新增请求日志，无新用量时刷新耗时降至约四分之一（[C315](docs/archive/0.21.0/change/C315.json)、[C316](docs/archive/0.21.0/change/C316.json)、[C317](docs/archive/0.21.0/change/C317.json)）。
- **重构首次启动欢迎与引导向导**：升级为左侧控制栏与右侧实时预览画布的双屏布局，支持原地完成服务配置与主题预览，减少跳出中断（[T61](docs/archive/0.21.0/task/T61.json)）。
- **重构看板卡片与级联交互体验**：升级 Token 用量卡、Agent 用量卡、订阅卡并列版式与多账号失败分级，优化纵向级联收起态摘要、长按排序手感、原位数值动效及告警气泡主题适配（[T49](docs/archive/0.21.0/task/T49.json)、[T55](docs/archive/0.21.0/task/T55.json)、[T60](docs/archive/0.21.0/task/T60.json)、[C283](docs/archive/0.21.0/change/C283.json)、[C284](docs/archive/0.21.0/change/C284.json)、[C292](docs/archive/0.21.0/change/C292.json)、[C295](docs/archive/0.21.0/change/C295.json)、[C308](docs/archive/0.21.0/change/C308.json)）。
- **重构设置中心主要页面布局与文案消噪**：基础配置与系统维护改为 2×2 Bento 布局并调整侧栏分组，订阅服务改为左右分栏并统一账号表单，模型用量升级双栏与主从详情布局，同时精简重复说明并统一异步加载反馈（[T47](docs/archive/0.21.0/task/T47.json)、[C278](docs/archive/0.21.0/change/C278.json)、[C281](docs/archive/0.21.0/change/C281.json)、[C287](docs/archive/0.21.0/change/C287.json)、[C288](docs/archive/0.21.0/change/C288.json)、[C290](docs/archive/0.21.0/change/C290.json)、[C291](docs/archive/0.21.0/change/C291.json)、[C293](docs/archive/0.21.0/change/C293.json)、[C304](docs/archive/0.21.0/change/C304.json)、[C307](docs/archive/0.21.0/change/C307.json)、[C309](docs/archive/0.21.0/change/C309.json)）。
- **DeepSeek 仪表盘余额改为充值/赠金双列**：拆分展示充值与赠金余额并在不可用时高亮提示，信息更直观（[C305](docs/archive/0.21.0/change/C305.json)、[C306](docs/archive/0.21.0/change/C306.json)）。
- **升级模型归并规则与图标体系**：增强模型名多阶段归一化与显式别名支持，切换 Claude 订阅/模型为 Anthropic 图形，并同步更新模型价卡至 2026-12-22（[C280](docs/archive/0.21.0/change/C280.json)、[C289](docs/archive/0.21.0/change/C289.json)、[C297](docs/archive/0.21.0/change/C297.json)）。
- **官网整站重做与发布流程简化**：官网改版为单屏交互桌面与真实界面渲染图，看板样张对齐 380pt 宽度；更新包签名与发布收敛为 macOS 单作业流水线（[T67](docs/archive/0.21.0/task/T67.json)、[C277](docs/archive/0.21.0/change/C277.json)、[C324](docs/archive/0.21.0/change/C324.json)）。
- **代码架构整理、渲染基线与文档同步**：拆分超长源文件、集中订阅与额度合并规则、清理冗余代码并接入 136 画面渲染基线与发布入口测试，同步更新文档并移除旧截图（[C310](docs/archive/0.21.0/change/C310.json)、[C311](docs/archive/0.21.0/change/C311.json)、[C312](docs/archive/0.21.0/change/C312.json)、[C313](docs/archive/0.21.0/change/C313.json)、[C318](docs/archive/0.21.0/change/C318.json)、[C319](docs/archive/0.21.0/change/C319.json)、[C320](docs/archive/0.21.0/change/C320.json)、[C321](docs/archive/0.21.0/change/C321.json)、[C325](docs/archive/0.21.0/change/C325.json)、[C327](docs/archive/0.21.0/change/C327.json)）。

### Removed
- **移除 Windows 版**：自本版本起仅提供 macOS 版，共享采集与策略层予以保留，最后一个 Windows 安装包留在 v0.20.0 发布页（[C324](docs/archive/0.21.0/change/C324.json)）。

### Fixed
- **Codex 压缩归档会话不再丢失历史用量**：新增 `.jsonl.zst` 归档会话流式读取，升级后自动补回磁盘上已压缩的历史记录（[C323](docs/archive/0.21.0/change/C323.json)）。
- **切换时区不再清空已不可读的历史天数**：跨时区重算时对原会话已被清理的日期保留原用量，防止历史统计凭空归零（[C322](docs/archive/0.21.0/change/C322.json)）。
- **修复 Google One AI 与 ChatGPT 账号识别及切号问题**：按官方 CLI 规范修正导入查额边界、恢复一键切号与双池四窗显示，并修复计费档位未关联及冷启动误显为空的问题（[C298](docs/archive/0.21.0/change/C298.json)、[C299](docs/archive/0.21.0/change/C299.json)、[C300](docs/archive/0.21.0/change/C300.json)、[C301](docs/archive/0.21.0/change/C301.json)、[C302](docs/archive/0.21.0/change/C302.json)、[C303](docs/archive/0.21.0/change/C303.json)）。
- **根治 SQLite 并发锁冲突与竞态迁移**：抽离统一 `collector-sqlite` 基础层以重试 WAL 锁升级并在写锁内执行迁移，消除偶发 `SQLITE_BUSY` 报错（[C286](docs/archive/0.21.0/change/C286.json)）。
- **修复界面与文案细节缺陷**：补齐 Gemini 模型图标与冒号标签归一化，修复 Agent 卡未选中页签底线贯穿图标，并消除更新说明中透出卡片链接及价格表同步测试偶发失败（[C282](docs/archive/0.21.0/change/C282.json)、[C294](docs/archive/0.21.0/change/C294.json)、[C326](docs/archive/0.21.0/change/C326.json)、[C328](docs/archive/0.21.0/change/C328.json)）。

## [0.20.0] - 2026-12-09

### Added
- **macOS 浅深色切换柔边渐变动画**：切换明暗外观时对所有可见窗口播放自顶向下的 GPU 渐变过渡，避免生硬闪烁且不触发录屏权限弹窗（[C274](docs/archive/0.20.0/change/C274.json)）。

### Changed
- **Grok Bot 升级为独立 PKCE OAuth 在线查额**：不再依赖客户端本地缓存分片，支持多账号浏览器授权、自动续期与出口国家校验（[T40](docs/archive/0.20.0/task/T40.json)）。
- **看板宽度收敛至 380pt 并精简 Tab 顶栏**：双端统一收窄主看板比例以减少桌面遮挡，同时移除 Tab 模式多余页标题与外框（[C275](docs/archive/0.20.0/change/C275.json)、[C276](docs/archive/0.20.0/change/C276.json)）。
- **跨端策略 FFI 收敛、工作区整理与测试迁移**：将价卡与更新决策迁入共享策略层、统一跨端映射与 Rust 模块结构，并将 macOS Harness 迁移为标准 SwiftPM `testTarget`（[C268](docs/archive/0.20.0/change/C268.json)、[C269](docs/archive/0.20.0/change/C269.json)、[C270](docs/archive/0.20.0/change/C270.json)）。

### Fixed
- **跨平台构建与回环代理测试偶发失败**：修复 Windows Clippy 告警并在 macOS 回环测试中显式恢复阻塞模式，稳定 CI 门禁（[C269](docs/archive/0.20.0/change/C269.json)）。

## [0.19.0] - 2026-11-26

### Added
- **请求粒度用量台账与请求日志页**：新增独立 SQLite 请求库与设置页「请求日志」分类，支持 Claude Code、Codex、Antigravity 与 ZCode 的逐请求明细、速度估算、筛选分页与自动刷新（[T35](docs/archive/0.19.0/task/T35.json)、[T36](docs/archive/0.19.0/task/T36.json)、[T37](docs/archive/0.19.0/task/T37.json)、[T38](docs/archive/0.19.0/task/T38.json)、[C248](docs/archive/0.19.0/change/C248.json)）。
- **接入 Antigravity 本机用量与 Grok Bot 订阅周用量**：新增第 11 个本机 Agent 来源（覆盖 CLI 与 IDE 双根）及只读本地缓存的 Grok Bot 周用量监控，并补入 Gemini 3.5–4 与 GPT-6.2 价卡（[T34](docs/archive/0.19.0/task/T34.json)、[T39](docs/archive/0.19.0/task/T39.json)、[C248](docs/archive/0.19.0/change/C248.json)）。
- **Windows 端补齐出口校验、请求日志与采集隔离**：同步落地网络出口国家校验、请求日志页、采集租约看门狗与锁屏抑制，对齐双端核心能力（[C264](docs/archive/0.19.0/change/C264.json)）。

### Changed
- **界面风格收敛为 Nothing（破坏性变更）**：退役经典与液态玻璃主题以聚焦单一视觉体系，旧偏好自动迁移至 Nothing，Tab 顶栏同步改版（[C271](docs/archive/0.19.0/change/C271.json)）。
- **全链路热路径性能优化**：降低采集引擎稳态写盘、将 macOS 解码与落盘移出主线程，并为 Windows 增加进程内 I/O 缓存与状态保活（[C260](docs/archive/0.19.0/change/C260.json)、[C261](docs/archive/0.19.0/change/C261.json)、[C262](docs/archive/0.19.0/change/C262.json)）。
- **跨端单一事实源收敛与工程治理**：统一品牌注册表、共享策略 FFI、Schema 契约、Universal 2 打包与官网数据同步，并清理死代码（[C263](docs/archive/0.19.0/change/C263.json)、[C265](docs/archive/0.19.0/change/C265.json)、[C266](docs/archive/0.19.0/change/C266.json)、[C267](docs/archive/0.19.0/change/C267.json)）。

### Fixed
- **加固请求日志查询调度、计价与写放大**：修正并发筛选丢查询与重放标记竞态，增加未变行守卫显著降低写放大，并隔离 Windows 测试路径（[C249](docs/archive/0.19.0/change/C249.json)、[C250](docs/archive/0.19.0/change/C250.json)、[C272](docs/archive/0.19.0/change/C272.json)、[C273](docs/archive/0.19.0/change/C273.json)）。
- **修复多端稳定性、计费与安全边界问题**：涵盖采集计费边界、Provider 额度重试解析、SQLite/FFI 并发安全、Antigravity 缓存校验、macOS 进程探针与调度生命周期，以及 Windows 凭据 DPAPI 加密迁移、导出 ACL 与界面缺陷（[C251](docs/archive/0.19.0/change/C251.json)、[C252](docs/archive/0.19.0/change/C252.json)、[C253](docs/archive/0.19.0/change/C253.json)、[C254](docs/archive/0.19.0/change/C254.json)、[C255](docs/archive/0.19.0/change/C255.json)、[C256](docs/archive/0.19.0/change/C256.json)、[C257](docs/archive/0.19.0/change/C257.json)、[C258](docs/archive/0.19.0/change/C258.json)、[C259](docs/archive/0.19.0/change/C259.json)）。

## [0.18.0] - 2026-11-18

### Added
- **官网首屏牌堆三档响应式适配**：针对宽屏、中屏与手机端实现等比缩放与纵向缩略叠放，消除窄屏裁切与缩放死区（[T33](docs/archive/0.18.0/task/T33.json)）。

### Changed
- **看板动效精简为核心交互**：移除装饰性呼吸、扫光与数值补间动画，仅保留面板开合、卡片收放、Tab 切换与刷新旋转以提升流畅度（[C233](docs/archive/0.18.0/change/C233.json)）。
- **Token 用量卡收起态摘要升级**：移除迷你热力条，改用命中率、估算费用、较昨日环比、缓存省费与本月总量组成双行高密度摘要（[C235](docs/archive/0.18.0/change/C235.json)）。
- **订阅刷新失败统一为段内问题卡**：与出口阻断共用单行问题卡并按失败类型输出可读中文标题及重试/设置入口（[C246](docs/archive/0.18.0/change/C246.json)）。
- **官网版式精修与导航补充**：优化视觉叠放、精简工程文案并新增右上角个人 GitHub Pages 链接（[C244](docs/archive/0.18.0/change/C244.json)、[C247](docs/archive/0.18.0/change/C247.json)）。
- **工程维护、死代码清理与门禁补齐**：将顶层契约测试接入本地门禁，按主题拆分测试、精简采集主流程、清理三端死代码并随 ad-flow 规范瘦身现行总账（[C226](docs/archive/0.18.0/change/C226.json)、[C228](docs/archive/0.18.0/change/C228.json)、[C229](docs/archive/0.18.0/change/C229.json)、[C230](docs/archive/0.18.0/change/C230.json)、[C242](docs/archive/0.18.0/change/C242.json)）。

### Removed
- **移除重复跟踪的历史基准文件**：删除已迁移至 `tests/fixtures/` 的旧目录冗余副本，消除重复资产（[C243](docs/archive/0.18.0/change/C243.json)）。

### Fixed
- **重构订阅额度预警防重复弹窗**：以语义化窗口键、共享状态机与独立持久化替代旧判定，根治窗口未重置却反复弹气泡的问题（[T28](docs/archive/0.18.0/task/T28.json)、[T29](docs/archive/0.18.0/task/T29.json)、[T30](docs/archive/0.18.0/task/T30.json)、[T31](docs/archive/0.18.0/task/T31.json)）。
- **修复出口探测瞬态失败自愈与分类错误**：引入备用信标重试与分档退避计数，修正真实超时被误报为代理不可达、退避耗尽未恢复节奏及代理需认证反复重试的问题（[C236](docs/archive/0.18.0/change/C236.json)、[C237](docs/archive/0.18.0/change/C237.json)、[C238](docs/archive/0.18.0/change/C238.json)、[C239](docs/archive/0.18.0/change/C239.json)、[C241](docs/archive/0.18.0/change/C241.json)）。
- **修复夏令时午夜跳变时区采集崩溃**：为午夜空档自动向后寻找合法起点，消除特定时区在跳变期每轮刷新 panic 的故障（[C227](docs/archive/0.18.0/change/C227.json)）。
- **修复纵向快捷键收放抖动与收起态月份错显**：对齐快捷键与鼠标点击的滚动动画逻辑，并修正月初无数据时将上月总量误标为「本月」的问题（[C232](docs/archive/0.18.0/change/C232.json)、[C234](docs/archive/0.18.0/change/C234.json)、[C240](docs/archive/0.18.0/change/C240.json)）。
- **修复本地禁 Python 门禁误拦与官网动画被系统设置禁用**：改为仅校验纳入 Git 跟踪的文件避免误伤本机工具目录，并移除官网 `prefers-reduced-motion` 拦截及冗余切换钮（[C231](docs/archive/0.18.0/change/C231.json)、[C245](docs/archive/0.18.0/change/C245.json)）。

## [0.17.0] - 2026-11-06

### Added
- **独立用量历史聚合台账与全量读取**：新增自有 SQLite 历史台账并与来源目录解耦，移除 3 万行截断限制，防止会话清理或卸载导致历史用量丢失（[T26](docs/archive/0.17.0/task/T26.json)）。
- **双端首次启动双栏欢迎向导与开机自启动**：新增三步沉浸式引导（环境探测、订阅快导、外观预览）及 macOS 原生登录项开关，替代旧版冷启动直弹设置窗口的割裂体验（[T22](docs/archive/0.17.0/task/T22.json)、[T25](docs/archive/0.17.0/task/T25.json)）。
- **订阅额度网络出口国家校验**：查额前经本机代理执行出口探测并在国内直连或国家不匹配时熔断保护历史快照，配套设置页新建通道向导（[T23](docs/archive/0.17.0/task/T23.json)）。
- **新增 dsh (DeepSeek Harness) 本机会话统计**：支持多帧 zstd 会话流式解析与跨文件去重，将本机监控 Agent 扩展至 10 家（[C189](docs/archive/0.17.0/change/C189.json)）。
- **新增固定卡片快捷键与菜单栏单轨星规图标**：支持 `⌘/Ctrl+1/2/3` 按固定身份切换或收放三张主卡，并将菜单栏图标升级为单轨星规配三档色阶与主题联动排版（[C180](docs/archive/0.17.0/change/C180.json)、[C183](docs/archive/0.17.0/change/C183.json)、[C211](docs/archive/0.17.0/change/C211.json)）。
- **官方网站迁入主仓并接入自动化发布**：落地版本注入构建、图标同源同步门禁与 GitHub Pages 独立发布工作流（[T27](docs/archive/0.17.0/task/T27.json)）。

### Changed
- **统一视觉色阶与热力图呈现**：经典/液态玻璃强调色对齐 Nothing 杏/绿体系，热力图改为静态图层渲染、首尾列铺满并锚定今天，底部收为单行图例并移除呼吸与 LIVE 徽标（[C179](docs/archive/0.17.0/change/C179.json)、[C202](docs/archive/0.17.0/change/C202.json)、[C210](docs/archive/0.17.0/change/C210.json)、[C213](docs/archive/0.17.0/change/C213.json)、[C219](docs/archive/0.17.0/change/C219.json)、[C220](docs/archive/0.17.0/change/C220.json)、[C221](docs/archive/0.17.0/change/C221.json)、[C222](docs/archive/0.17.0/change/C222.json)、[C223](docs/archive/0.17.0/change/C223.json)）。
- **优化顶栏、订阅卡与 Agent 卡交互细节**：精简 Tab 切换器外观与角标，订阅卡将刷新时间移至底栏并将出口问题卡压为单行「出口 IP 泄漏」，Agent 卡统一紧凑明细条并支持默认展开与正文定向刷新（[C181](docs/archive/0.17.0/change/C181.json)、[C182](docs/archive/0.17.0/change/C182.json)、[C188](docs/archive/0.17.0/change/C188.json)、[C207](docs/archive/0.17.0/change/C207.json)、[C208](docs/archive/0.17.0/change/C208.json)、[C212](docs/archive/0.17.0/change/C212.json)、[C214](docs/archive/0.17.0/change/C214.json)、[C216](docs/archive/0.17.0/change/C216.json)）。
- **收敛 OpenCode 命名、配置入口与默认常开行为**：统一名称为 OpenCode 并对齐 API Key 多账号配置表单；将锁屏暂停订阅刷新与额度预警气泡转为默认恒开并移除对应冗余开关（[C205](docs/archive/0.17.0/change/C205.json)、[C209](docs/archive/0.17.0/change/C209.json)、[C215](docs/archive/0.17.0/change/C215.json)）。

### Fixed
- **修复 macOS 运行中高频闪退**：移除菜单栏图标绘制闭包内的 CoreText 文本测量调用，根治刷新动画期间偶发的 `SIGABRT` 崩溃（[C203](docs/archive/0.17.0/change/C203.json)）。
- **OpenCode 额度查询切换官方端点与 API Key**：弃用易失效的网页私有接口与 Cookie 抓包，改用官方 API Key 直连三窗口（[C204](docs/archive/0.17.0/change/C204.json)）。
- **加固本地会话采集容错与口径校验**：隔离单文件/坏帧读取失败、对超长行与 usage 字段改名给出可见提示、修正 Codex 跨根副本分叉与回退计数及缓存写入缺陷，并区分来源说明与真实故障（[C190](docs/archive/0.17.0/change/C190.json)、[C191](docs/archive/0.17.0/change/C191.json)、[C192](docs/archive/0.17.0/change/C192.json)、[C193](docs/archive/0.17.0/change/C193.json)、[C195](docs/archive/0.17.0/change/C195.json)、[C196](docs/archive/0.17.0/change/C196.json)、[C197](docs/archive/0.17.0/change/C197.json)、[C198](docs/archive/0.17.0/change/C198.json)、[C200](docs/archive/0.17.0/change/C200.json)、[C201](docs/archive/0.17.0/change/C201.json)）。
- **修复 Grok 跨日重复计数与台账多计修正能力**：避免无消息级时间会话在追加后重复累计，并为台账引入口径版本机制以修正历史多计（[C194](docs/archive/0.17.0/change/C194.json)、[C199](docs/archive/0.17.0/change/C199.json)）。
- **修复预警换窗不报警及若干看板显示缺陷**：补充 `resetsAt` 与用量骤降换窗判定，修复单账号旧快照未标上次成功时间、纯余额状态灯直出英文码、出口测试不匹配标绿及 14 日柱标注/徽章裁切（[C184](docs/archive/0.17.0/change/C184.json)、[C206](docs/archive/0.17.0/change/C206.json)、[C217](docs/archive/0.17.0/change/C217.json)、[C218](docs/archive/0.17.0/change/C218.json)、[C224](docs/archive/0.17.0/change/C224.json)、[C225](docs/archive/0.17.0/change/C225.json)）。

## [0.16.0] - 2026-11-02

### Added
- **模型价格表远端同步与动态价卡**：将价格表抽离至顶层配置并支持双端后台定时同步、校验与维护页展示，同时补齐 GPT-6.1 系列定价（[T19](docs/archive/0.16.0/task/T19.json)、[T20](docs/archive/0.16.0/task/T20.json)、[T21](docs/archive/0.16.0/task/T21.json)、[C169](docs/archive/0.16.0/change/C169.json)）。
- **订阅额度预警升级为双端图标锚定气泡**：弃用系统通知改用菜单栏/托盘锚定微卡，支持三档阶梯去重、秒级倒计时与 Nothing 主题适配（[C159](docs/archive/0.16.0/change/C159.json)）。
- **模型用量时序趋势图手势缩放与动态刻度**：支持滚轮/捏合缩放与水平平移，按视口自动切换刻度步长并高亮峰值胶囊（[C163](docs/archive/0.16.0/change/C163.json)）。
- **Agent 与模型身份升级为品牌徽章**：双端改用官方位图与品牌矢量图标替换色点，消除多模型撞色歧义（[C161](docs/archive/0.16.0/change/C161.json)）。
- **刷新间隔预设重构与订阅卡空状态**：将刷新间隔收敛为 3/6 分钟与自定义并移除测试气泡入口；补齐订阅卡「未配置 / 无数据」空态及进度条与余额增量更新动效（[C157](docs/archive/0.16.0/change/C157.json)、[C158](docs/archive/0.16.0/change/C158.json)、[C160](docs/archive/0.16.0/change/C160.json)）。

### Changed
- **退役无效的 `localScanSeconds` 采集超时字段**：移除双端未生效的冗余超时参数，统一由整轮超时预算控制（[C177](docs/archive/0.16.0/change/C177.json)）。

### Fixed
- **本机采集冷扫描提速约 4 倍并大幅降低内存与缓存占用**：移除可再生缓存的逐条强刷落盘并改为逐文件紧凑聚合，热扫描峰值内存与缓存体积显著下降（[C175](docs/archive/0.16.0/change/C175.json)、[C176](docs/archive/0.16.0/change/C176.json)）。
- **macOS 软件更新校验发布签名并消除已删凭据残留**：安装前以内置公钥校验签名防止篡改；删除账号时同步清理备份文件，不再残留旧密钥（[C173](docs/archive/0.16.0/change/C173.json)、[C174](docs/archive/0.16.0/change/C174.json)）。
- **保留订阅刷新换发的新令牌并补齐 Windows Claude 回写**：即使紧随其后的额度查询或本机扫描失败，也优先持久化一次性新令牌，避免被迫重新登录（[C171](docs/archive/0.16.0/change/C171.json)、[C172](docs/archive/0.16.0/change/C172.json)）。
- **修复定向刷新误弹出口告警、拦截态文案与纵向跳转失效**：定向刷新不再重弹其他服务的出口气泡，阻断态倒计时改显「已拦截」，并修通纵向布局「去设置」回调（[C185](docs/archive/0.17.0/change/C185.json)、[C186](docs/archive/0.17.0/change/C186.json)、[C187](docs/archive/0.17.0/change/C187.json)）。
- **Windows 前端安全加固与跨端品牌/趋势图体验修复**：收紧 Windows CSP 与命令权限；修复时序图劫持滚动、捏合跳变、X 轴拥挤及品牌徽章补漏与自定义间隔失焦保存（[C162](docs/archive/0.16.0/change/C162.json)、[C165](docs/archive/0.16.0/change/C165.json)、[C166](docs/archive/0.16.0/change/C166.json)、[C167](docs/archive/0.16.0/change/C167.json)、[C178](docs/archive/0.16.0/change/C178.json)）。
- **订阅额度自动查询增加 3 分钟下限并加固打包与 CI 依赖**：防止短间隔刷新触发 429 限流；统一正式版字体打包清单并补齐 CI `ripgrep` 依赖检查（[C164](docs/archive/0.16.0/change/C164.json)、[C168](docs/archive/0.16.0/change/C168.json)、[C170](docs/archive/0.16.0/change/C170.json)）。

## [0.15.0] - 2026-10-29

### Added
- **双端仪表盘物理卷轴展开动效与全局动效总开关**：实现锚定顶边/托盘的阻尼卷轴开合过渡，并新增「跟随系统 / 始终播放 / 始终关闭」统一动效控制（[C137](docs/archive/0.15.0/change/C137.json)、[C145](docs/archive/0.15.0/change/C145.json)）。
- **订阅多账号自定义名称**：新建账号改用序号默认名避免暴露 API Key 前缀，双端支持安全重命名且不被凭证轮换覆盖（[T18](docs/archive/0.15.0/task/T18.json)）。

### Changed
- **设置窗口布局、分组与视觉一致性精修**：侧栏改按窗口宽度锁定比例，通用页按功能重排，去除开关冗余状态字并统一按钮尺寸与颜色层级（[C146](docs/archive/0.15.0/change/C146.json)、[C152](docs/archive/0.15.0/change/C152.json)、[C153](docs/archive/0.15.0/change/C153.json)、[C154](docs/archive/0.15.0/change/C154.json)、[C155](docs/archive/0.15.0/change/C155.json)）。
- **集中清理历史技术债并支持峰谷/分档计价**：完成事件化滚动条压制、菜单栏额度门禁对齐、缓存原语收敛、通用化重试契约、Windows 设置脚本拆分与峰谷/长上下文分档计费（[C130](docs/archive/0.15.0/change/C130.json)、[C131](docs/archive/0.15.0/change/C131.json)、[C132](docs/archive/0.15.0/change/C132.json)、[C133](docs/archive/0.15.0/change/C133.json)、[C134](docs/archive/0.15.0/change/C134.json)、[C135](docs/archive/0.15.0/change/C135.json)、[C136](docs/archive/0.15.0/change/C136.json)、[C138](docs/archive/0.15.0/change/C138.json)、[C139](docs/archive/0.15.0/change/C139.json)）。

### Fixed
- **修复 macOS 面板高度失步与展开/切 Tab 弹簧抖动**：收敛内容尺寸上报为单一动画源并锚定窗口顶边，消除回弹错位与底部空壳帧（[C147](docs/archive/0.15.0/change/C147.json)、[C148](docs/archive/0.15.0/change/C148.json)）。
- **修复 Windows 启动无可见入口、静默崩溃与本地打包误取旧产物**：补齐启动显式唤出、单实例切回、初始化失败原生提示与按精确文件名匹配安装包（[C149](docs/archive/0.15.0/change/C149.json)、[C150](docs/archive/0.15.0/change/C150.json)、[C151](docs/archive/0.15.0/change/C151.json)）。
- **修复凭据存储「配置」死按钮并清零 macOS 构建源码告警**：点击「配置」改为打开状态说明面板，同步消除 Swift 6 并发与可见性编译告警（[C140](docs/archive/0.15.0/change/C140.json)、[C143](docs/archive/0.15.0/change/C143.json)、[C144](docs/archive/0.15.0/change/C144.json)、[C156](docs/archive/0.15.0/change/C156.json)）。

## [0.14.0] - 2026-10-27

### Added
- **macOS DMG 磁盘镜像打包与自动发布**：新增 DMG 封装脚本并接入 CI 发布清单与校验和，方便用户下载后拖拽安装（[C114](docs/archive/0.14.0/change/C114.json)）。
- **Windows 托盘动态配额环与悬停微缩预览卡**：新增 32×32 动态配额环图标及 420px 亚克力悬停预览卡，支持快速查看额度与一键展开看板（[T12](docs/archive/0.14.0/task/T12.json)）。
- **跨端共享额度策略契约**：定义纯数据策略协议以承载跨端统一的额度门禁与回填逻辑（[T14](docs/archive/0.14.0/task/T14.json)）。

### Changed
- **额度门禁、回填与唤醒退避全面收敛为跨端共享策略**：将双端分散的额度判定与刷新退避抽离至共享 `collector-policy` 静态库（macOS 进程内 FFI 调用），消除双端逻辑分歧（[T13](docs/archive/0.14.0/task/T13.json)、[T15](docs/archive/0.14.0/task/T15.json)、[T16](docs/archive/0.14.0/task/T16.json)、[T17](docs/archive/0.14.0/task/T17.json)）。
- **本机扫描与本地验证大幅提速**：通过缓存整块写盘、字节预筛与次要源并行扫描大幅缩短冷扫耗时，并将本地全量验证由串行运行改为一次性并行构建（[C104](docs/archive/0.14.0/change/C104.json)、[C110](docs/archive/0.14.0/change/C110.json)）。
- **设置中心对比度升级与概念统一**：提升分段选择器激活态对比度、开关状态字居左对齐，并将双端导航统一更名为「模型用量」（[C112](docs/archive/0.14.0/change/C112.json)）。
- **采集契约清理、代码拆分与文档对齐**：清理未使用的请求标记与无效并发脚手架，拆分 Windows 运行时核心模块并同步 README 与设计索引（[C122](docs/archive/0.14.0/change/C122.json)、[C123](docs/archive/0.14.0/change/C123.json)、[C125](docs/archive/0.14.0/change/C125.json)、[C126](docs/archive/0.14.0/change/C126.json)、[C128](docs/archive/0.14.0/change/C128.json)）。

### Fixed
- **本机 JSONL 与 Codex 缓存改为窗口无关并跨日复用**：避免每日首轮或调整统计窗口导致缓存整体失效，并修复打包冒烟测试（[C116](docs/archive/0.14.0/change/C116.json)、[C117](docs/archive/0.14.0/change/C117.json)、[C129](docs/archive/0.14.0/change/C129.json)）。
- **大幅降低 macOS 每轮刷新的主线程卡顿**：复用 ISO 日期格式器并消除快照读写重复解析，显著减少主线程 CPU 占用（[C106](docs/archive/0.14.0/change/C106.json)、[C121](docs/archive/0.14.0/change/C121.json)）。
- **价卡单一事实源与 Claude 官方 TTL 计价校正**：建立 `pricing-catalog.json` 单一事实源消除展示与计费漂移，并按 5 分钟 / 1 小时 TTL 校正 Claude 缓存写单价（[C107](docs/archive/0.14.0/change/C107.json)、[C108](docs/archive/0.14.0/change/C108.json)）。
- **修复软件更新跳过版本残留与设置页错误提示布局抖动**：本地版本追平后自动清理跳过记录，设置页错误提示改为悬浮毛玻璃胶囊避免页面下沉（[C111](docs/archive/0.14.0/change/C111.json)、[C113](docs/archive/0.14.0/change/C113.json)）。
- **修复多项跨端状态与交互缺陷**：修正 Windows 托盘预览卡字段错读与阻塞网络冻结主线程、macOS 新启用订阅延迟查额、未配置订阅误报部分失败、凭据存储文案仍称钥匙串及冗余 Orca 占位行，同时确立发版前置核实规则与显式限流字段（[C105](docs/archive/0.14.0/change/C105.json)、[C109](docs/archive/0.14.0/change/C109.json)、[C115](docs/archive/0.14.0/change/C115.json)、[C118](docs/archive/0.14.0/change/C118.json)、[C119](docs/archive/0.14.0/change/C119.json)、[C120](docs/archive/0.14.0/change/C120.json)、[C124](docs/archive/0.14.0/change/C124.json)、[C127](docs/archive/0.14.0/change/C127.json)）。

## [0.13.0] - 2026-10-26

### Added
- **双端应用内软件更新与发布清单**：维护页新增自动/手动检查更新、签名/SHA256 校验、原子自替换与失败回滚能力，并打通 `latest.json` 更新清单发布链路（[T09](docs/archive/0.13.0/task/T09.json)、[T10](docs/archive/0.13.0/task/T10.json)、[T11](docs/archive/0.13.0/task/T11.json)）。
- **双端仪表盘顶栏三图标 Tab 切换与面板外观按钮**：新增「顶栏 Tab」单卡布局及方向感知滑动切换，macOS 底栏新增一键循环浅/深/跟随系统外观按钮（[C088](docs/archive/0.13.0/change/C088.json)、[C098](docs/archive/0.13.0/change/C098.json)）。
- **双端仪表盘顶部状态牌升级为四色状态灯**：统一健康度聚合口径并在悬停时按需展示具体故障原因，Windows 托盘角标同步同源计算（[C100](docs/archive/0.13.0/change/C100.json)）。
- **经典风格柔光云母质感与紧凑圆角体系**：重构经典主题深/浅色材质层次，双端统一收敛面板与卡片圆角以提升内容排布舒适度（[C102](docs/archive/0.13.0/change/C102.json)）。
- **Windows 订阅配置全流程 1:1 对齐 macOS**：补齐订阅页骨架、API Key 五家专属表单、Codex 设备码登录与本机发现、Claude/Grok/OpenCode 跟随与引导、StepFun 内置网页自动抓 Cookie 绑定及按验证状态过滤看板（[C082](docs/archive/0.13.0/change/C082.json)、[C083](docs/archive/0.13.0/change/C083.json)、[C084](docs/archive/0.13.0/change/C084.json)、[C085](docs/archive/0.13.0/change/C085.json)、[C086](docs/archive/0.13.0/change/C086.json)、[C087](docs/archive/0.13.0/change/C087.json)、[C096](docs/archive/0.13.0/change/C096.json)）。

### Removed
- **移除 Windows 三张遗留凭证旁路卡片**：专属配置对话框就位后删除旧版手工录入卡片，确保所有凭据均经校验写入（[C095](docs/archive/0.13.0/change/C095.json)）。

### Fixed
- **浅色经典风格视觉重塑与视口防越界修复**：改善浅色模式通透度与 8pt 圆角体系，修复内容溢出硬截断、窗口下沉越界与长模型名换行问题（[C103](docs/archive/0.13.0/change/C103.json)）。
- **修复 Windows 全局快捷键唤出闪退与录制器键码缺陷**：引入焦点保护期与防抖状态机，改用物理键码规范化录制并支持多屏光标定位，同时隐藏主看板滚动条对齐 macOS（[C099](docs/archive/0.13.0/change/C099.json)、[C101](docs/archive/0.13.0/change/C101.json)）。
- **修复 Windows 订阅凭据校验、启用态与移除原子性缺陷**：严格校验各家密钥格式与载荷形状，修正移除服务残留旧凭据、状态行未读验证结果、Cline 无法配置、StepFun 站点误判及授权摘要范围错误（[C081](docs/archive/0.13.0/change/C081.json)、[C089](docs/archive/0.13.0/change/C089.json)、[C090](docs/archive/0.13.0/change/C090.json)、[C091](docs/archive/0.13.0/change/C091.json)、[C092](docs/archive/0.13.0/change/C092.json)、[C093](docs/archive/0.13.0/change/C093.json)、[C094](docs/archive/0.13.0/change/C094.json)、[C097](docs/archive/0.13.0/change/C097.json)）。

## [0.12.2] - 2026-10-22

### Added
- **设置中心 Agent 用量全景分析工作台（双端）**：新增多源模型智能归一化、时序折线/面积分析、模型分布下钻、Agent 协同矩阵与 Token 构成四象限（[T07](docs/archive/0.12.2/task/T07.json)、[T08](docs/archive/0.12.2/task/T08.json)）。
- **Windows 端 Nothing 点阵主题对齐与 Claude 零配置本机跟随**：内置 Doto/Space 字体还原纯黑点阵风格，并支持自动只读跟随本机 Claude CLI 登录态（[C066](docs/archive/0.12.2/change/C066.json)、[C075](docs/archive/0.12.2/change/C075.json)）。
- **电脑锁屏后暂停订阅额度刷新**：新增锁屏抑制开关，离席期间降级为纯本地扫描以节省云端配额并减少 429 限流，解锁后自动补偿刷新（[C064](docs/archive/0.12.2/change/C064.json)）。

### Changed
- **Windows 看板顶部撤除运行态文字行**：移除 `#dashboard-status` 文本输出并将服务级失败收拢至订阅卡内部，与 macOS 极简顶栏结构保持一致（[C079](docs/archive/0.12.2/change/C079.json)、[C080](docs/archive/0.12.2/change/C080.json)）。

### Fixed
- **Agent 用量工作台全面切换真实统计数据**：采集端补齐逐日/逐月/逐小时模型真实桶，淘汰双端固定比例与平价估算，并补入 `deepseek-flash` 价卡及修复升级后历史明细丢失（[C070](docs/archive/0.12.2/change/C070.json)、[C072](docs/archive/0.12.2/change/C072.json)、[C073](docs/archive/0.12.2/change/C073.json)）。
- **修复 Claude 自动续期弹窗、429 限流联动与锁屏卡片消失**：支持 Claude OAuth 令牌无感续期与静默子进程探测（根除钥匙串密码弹窗），解除 30 分钟硬编码门禁使额度刷新跟随用户间隔，锁屏抑制时保留历史卡片不消失（[C063](docs/archive/0.12.2/change/C063.json)、[C065](docs/archive/0.12.2/change/C065.json)、[C071](docs/archive/0.12.2/change/C071.json)）。
- **Windows 看板/设置对齐 macOS 并补齐定向刷新与网络闸门**：修正 CSS 渲染与 Nothing 配色差异，设置页改为即时生效，补齐单 Provider 定向刷新、按服务独立 429 冷却、断网闸门及中文诊断映射（[C067](docs/archive/0.12.2/change/C067.json)、[C068](docs/archive/0.12.2/change/C068.json)、[C069](docs/archive/0.12.2/change/C069.json)、[C076](docs/archive/0.12.2/change/C076.json)、[C077](docs/archive/0.12.2/change/C077.json)、[C078](docs/archive/0.12.2/change/C078.json)）。

## [0.12.1] - 2026-10-19

### Changed
- **Claude 订阅配置全面 cc-switch 化**：改为 Keychain 静默优先并回退本地文件，设置页升级为专属登录态区块，收拢手工粘贴至高级区（[C059](docs/archive/0.12.1/change/C059.json)）。

### Fixed
- **解耦额度查询与本地刷新并新增断网闸门**：未到期服务跳过网络请求、429 独立冷却 30 分钟、断网时暂停自动重试并在恢复后仅补偿一次，显著减少 Claude 限流（[C061](docs/archive/0.12.1/change/C061.json)、[C062](docs/archive/0.12.1/change/C062.json)）。
- **补齐 Claude 模型专属周限额与本机登录态字段**：支持 `weekly_scoped` 窗口并跳过单条坏数据，同时保留完整 OAuth 刷新字段并恢复显式导入入口（[C058](docs/archive/0.12.1/change/C058.json)、[C060](docs/archive/0.12.1/change/C060.json)）。

## [0.12.0] - 2026-10-16

### Added
- **订阅用量卡徽章升级为官方品牌图形**：双端 10 家服务商改用统一 SVG 管线生成的品牌图形徽章，设置页与「添加服务」下拉同步图标化（[C026](docs/archive/0.12.0/change/C026.json)）。

### Changed
- **首次执行版本归档并对齐 README 与总账门禁**：落地首批次历史卡片归档，确立变更总账跨文档校验门禁，精简重写 README 并修复失效路径（[C054](docs/archive/0.12.0/change/C054.json)、[T05](docs/archive/0.12.0/task/T05.json)、[T06](docs/archive/0.12.0/task/T06.json)）。

### Fixed
- **修复发布产物单架构与 Windows 版本号脱节**：CI 补齐 Universal 2 双架构构建断言，Windows 配置版本对齐单一事实源，并修复 Windows 发布脚本分页、钉版与重跑幂等缺陷（[C036](docs/archive/0.12.0/change/C036.json)、[C056](docs/archive/0.12.0/change/C056.json)、[C057](docs/archive/0.12.0/change/C057.json)）。
- **Cline 改直读服务端权威端点并新增额度窗口边界唤醒**：消除客户端窗口建模偏差与台账截断，窗口重置后自动提前唤醒刷新并将过期倒计时改显「刷新中」（[C025](docs/archive/0.12.0/change/C025.json)、[C037](docs/archive/0.12.0/change/C037.json)、[C038](docs/archive/0.12.0/change/C038.json)、[C039](docs/archive/0.12.0/change/C039.json)）。
- **修复 ZCode 截断误报故障与 SQLite 缓存跨窗口错位**：将行数截断降为信息级说明并提高上限，增量缓存增加窗口身份全匹配前置条件防止历史清零或日期平移（[C040](docs/archive/0.12.0/change/C040.json)、[C041](docs/archive/0.12.0/change/C041.json)）。
- **修复 Windows 任务栏四方向定位并补齐几何同构对拍**：统一四边任务栏定位模型，消除左右停靠或自动隐藏时面板偏移屏幕另一端的缺陷（[C035](docs/archive/0.12.0/change/C035.json)）。
- **全仓对抗性审查批量加固、性能优化与文档事实校正**：加固凭据文件损坏保护与 0600 写盘、消除生产 panic 与目录递归溢出、落地源级缓存与双端渲染对齐、收敛 Provider 映射并校正设计基线与界面落盘路径描述（[C021](docs/archive/0.12.0/change/C021.json)、[C027](docs/archive/0.12.0/change/C027.json)、[C042](docs/archive/0.12.0/change/C042.json)、[C043](docs/archive/0.12.0/change/C043.json)、[C044](docs/archive/0.12.0/change/C044.json)、[C045](docs/archive/0.12.0/change/C045.json)、[C046](docs/archive/0.12.0/change/C046.json)、[C047](docs/archive/0.12.0/change/C047.json)、[C048](docs/archive/0.12.0/change/C048.json)、[C049](docs/archive/0.12.0/change/C049.json)、[C050](docs/archive/0.12.0/change/C050.json)、[C051](docs/archive/0.12.0/change/C051.json)、[C052](docs/archive/0.12.0/change/C052.json)、[C053](docs/archive/0.12.0/change/C053.json)、[C055](docs/archive/0.12.0/change/C055.json)）。

## [0.11.5] - 2026-10-14

### Added
- **余额型订阅双槽布局与 TypeSafe Jev 底层适配**：为 DeepSeek 等按量计费服务重构可用余额/本月消费对称双槽；完成 Jev 采集与计费底层接入，因官方暂未开放免费查额接口在界面暂时隐藏（[T05](docs/archive/0.12.0/task/T05.json)、[C017](docs/archive/0.12.0/change/C017.json)、[C018](docs/archive/0.12.0/change/C018.json)）。

## [0.11.4] - 2026-10-14

### Fixed
- **修复 Windows 托盘弹出偏移、高 DPI 截断与底栏被挤出**：改用实时工作区与托盘坐标动态贴靠定位，按可用高度自适应窗口尺寸并固定底栏区域，附交互模拟 Demo（[C016](docs/archive/0.12.0/change/C016.json)）。

## [0.11.3] - 2026-10-13

### Fixed
- **修复 Windows 设置窗口白屏并对齐托盘与去噪体验**：恢复静态预建设置窗口解决 WebView2 线程死锁，剥离主面板空探测噪音至设置页，并补齐失焦去抖与 `Esc` 隐藏（[C015](docs/archive/0.12.0/change/C015.json)）。

## [0.11.2] - 2026-10-13

### Fixed
- **Windows 仪表盘纯净化与 Fluent 侧栏设置重构**：移除主面板内嵌 Tab，将设置窗口重构为 6 分类侧栏并加固字体栈与防折行排版（[C014](docs/archive/0.11.2/change/C014.json)）。

## [0.11.1] - 2026-10-12

### Fixed
- **修复 Windows 图标缺失、常驻卡顿与品牌色板漂移**：生成真实多尺寸应用图标并降低后台采集优先级，以 macOS 品牌色板为唯一事实源对齐全部服务配色（[C012](docs/archive/0.11.0/change/C012.json)、[C013](docs/archive/0.11.1/change/C013.json)）。

## [0.11.0] - 2026-10-10

### Changed
- **GPT Credits 与余额行升级为段头元数据胶囊**：Codex Credits 改为结构化剩余余额展示并随耗尽隐藏，与账户余额一并收拢至订阅段头部胶囊（[C010](docs/archive/0.11.0/change/C010.json)、[C011](docs/archive/0.11.0/change/C011.json)）。

### Fixed
- **修复 Windows 面板白屏、采集窗口偏离与多端限流退避失效**：重写缺失的 Windows 前端骨架、对齐 182 天半年采集窗口并移除隐藏暂停采集门控，修复限流退避分类死代码与测试临时目录碰撞（[C005](docs/archive/0.10.0/change/C005.json)、[C006](docs/archive/0.10.0/change/C006.json)、[C007](docs/archive/0.10.0/change/C007.json)、[C008](docs/archive/0.10.0/change/C008.json)、[C009](docs/archive/0.10.0/change/C009.json)）。

## [0.10.0] - 2026-10-06

### Added
- **Windows 平台适配与现行设计基线体系**：基于 Tauri 2 落地 Windows 托盘看板并共享 Rust 采集引擎；依据 `ad-flow` 规范建立 5 篇核心设计基线文档（[T01](docs/devel/task/T01.json)、[T02](docs/devel/task/T02.json)、[T03](docs/devel/task/T03.json)、[T04](docs/devel/task/T04.json)）。

### Changed
- **工程目录 Monorepo 重构、文档归档与菜单栏图标精简**：重组为 `apps/` 与 `core/` 双层结构并归档历史过程文档，同时移除菜单栏圆环中心微点使外观更通透（[C001](docs/archive/0.9.0/change/C001.json)、[C002](docs/archive/0.9.0/change/C002.json)、[C004](docs/archive/0.9.0/change/C004.json)）。

### Fixed
- **对齐 Agent 用量卡收起动画与过渡行为**：阻断迷你折线图在收折期间的插值跳动并增加视口裁切，消除高度坍缩时的图表挤压（[C003](docs/archive/0.9.0/change/C003.json)）。

## [0.9.0] - 2026-09-23

### Added
- **模型计费与价格校准引擎**：内置 26 款主流大模型官方基准价表以恢复 Token 成本核算，并在设置页支持实时搜索与单模型价格校准。
- **菜单栏纯图标模式与赛博环形仪表**：新增「仅显示图标」模式与自适应浅/深色的环形配额仪表，配套设置页实时模拟预览条与拖拽指标排序。
- **本地 0600 权限文件凭据存储**：订阅凭据改存为本机受保护 JSON 文件并静默迁移旧钥匙串记录，彻底消除本地签名变化引发的钥匙串密码弹窗。
- **Universal 2 通用构建与跨平台路径基底**：支持一键构建 Apple Silicon + Intel 双架构应用，并抽象跨平台路径解析与目录递归防环保护。
- **Nothing 风格 Agent 项目看板视觉升级**：新增点阵导引控制台、6 格 LCD 进度条与极光绿趋势线，提升暗色界面辨识度。

### Changed
- **看板卡片头部纯化与设置窗口扩容**：移除卡片顶部冗余等宽印章，并将设置窗口默认尺寸调至 1040×680 以容纳模型计费与实时预览。

## [0.8.0] - 2026-09-21

### Added
- **阶跃星辰（StepFun）订阅用量支持**：支持国内/海外双站点额度查询，提供 API Key 与内置网页登录自动抓取 Cookie 授权。
- **仪表盘全局 HUD 状态栏与海外账号标识**：顶部新增运行状态与活跃 Agent 统计栏，多账号场景下为海外站点账号提供差异化标识。

### Changed
- **仪表盘微光边框与折叠态拖拽解耦**：引入原生硬件裁剪圆角与微光边框，仅允许折叠态通过专属手柄拖拽排序以避免误触。
- **规范设置窗口单例生命周期**：防止重复打开设置窗或意外干扰主菜单栏状态。

## [0.7.0] - 2026-09-17

### Added
- **首次启动授权引导与系统通知开关**：引导用户明确授权后再读取凭证与刷新，并支持在设置中关闭额度预警投递。
- **可收起看板卡片与原生菜单栏状态项**：支持折叠卡片、显示迷你摘要并持久化折叠态，在菜单栏稳定呈现图标、今日用量与状态摘要。

### Changed
- **优化启动速度、后台能耗与系统兼容**：启动优先恢复本地缓存避免阻塞，隐藏面板时卸载装饰动画并缓存 Codex 扫描；macOS 26+ 启用液态玻璃，旧版保持经典路径，设置窗保持 accessory 策略不残留 Dock 图标。

### Removed
- **移除无消费者的 Antigravity 旧链路**：清理未接入 Rust 额度的旧凭证、设置与探测代码，收缩协议与测试面。

### Fixed
- **修复 macOS 27 菜单栏状态项与 CodeBuddy 计费缺陷**：修正图标偶发消失、面板定位异常、CodeBuddy 推理 Token 重复计数及原子存储备份与回滚校验问题。

## [0.6.0] - 2026-09-04

### Added
- **Nothing 风格主题与模型多窗口明细**：新增独立 Nothing 极客视觉主题，并在 Hero 卡增加多时间窗口模型用量分解。
- **CodeBuddy CLI 会话采集与 Fluent 设置外观**：接入 CodeBuddy 本地会话扫描，设置页升级为 Fluent 卡片外观与模态 API Key 配置。

### Changed
- **改进用量归因、原子持久化与界面可读性**：Codex 用量按轮次模型归因，抽离 `AtomicJSONStore` 统一原子读写，收敛订阅配置职责并避免 Token 数值意外换行。

### Fixed
- **修复会话重复计数与 CI Clippy 门禁**：完善 CodeBuddy 去重、Codex 改用头尾指纹防重复累计，并适配新版 Clippy 恢复本地发布门禁。

## [0.5.0] - 2026-08-25

### Added
- **完整迁移至 Rust Collector 引擎**：完成从 Python Collector 到 Rust workspace 的运行时切换，补齐 fixture、资源指标与发布门禁验证。

### Changed
- **刷新性能、多账号额度与工程文档优化**：本地采集与缓存改用有界增量处理以降低资源峰值，统一多账号定向刷新与失败诊断，并清理过期迁移文档。

### Removed
- **移除旧 Python Collector 与冗余死代码**：清理遗留 Python 采集器、旧桥接契约及无调用方路径，运行时完全由 Rust 提供。

### Fixed
- **修复多服务额度解析与 Codex 重复统计**：适配智谱新版额度响应、修正火山引擎凭证键名错配、去重 Codex 重复会话副本并细化 Provider HTTP 错误诊断。

## [0.4.0] - 2026-08-21

### Added
- **全局快捷键、原生状态项与定向刷新**：支持全局快捷键呼出无边框原生面板并按 Provider 定向刷新额度。
- **新增 Pi、ZCode 会话采集与智谱 GLM 订阅额度**：扩展两类本地 Agent 统计并接入智谱个人订阅额度。

### Changed
- **项目更名为 Bruce 并重塑界面体系**：统一应用、构建产物与文档命名，Kimi 额度改用 API Key 查询，统一热力图刻度、液态玻璃对比度及卡片化设置窗口。

### Fixed
- **修复 Claude 用量少计与菜单栏缓存误失效**：按完整 usage 条目统计消除低估，分离菜单栏摘要与面板缓存版本避免互相触发重建。

## [0.3.0] - 2026-08-10

### Added
- **OpenCode 会话与 Go 订阅额度接入**：新增只读 SQLite 本地会话统计及多账号 Go 订阅滚动/周/月窗口监控。
- **用量卡新增热力图与月度分解**：增加 26 周用量热力图、月度聚合分解与用量档位指示。

### Changed
- **大幅降低内存与后台 CPU 占用**：本地扫描改串行并跳过超长行，隐藏面板后停止渲染循环动画，凭证改为后台异步加载以加速启动，并为 Keychain 设置宽松 ACL 减少弹窗。

## [0.2.0] - 2026-08-06

### Added
- **多账号凭证管理与主题降级兼容**：支持火山引擎、Kimi 与 DeepSeek 多账号持久化并行采集，并自动适配 macOS 14+ 经典玻璃与 macOS 26+ 液态玻璃。
- **重构刷新调度管道并扩充测试套件**：引入并发刷新协调与异常恢复管道，大幅扩充 Swift Harness 与契约测试覆盖。

### Changed
- **打磨卡片排版与请求 Schema**：优化订阅卡与小时趋势图字号布局，并规范化请求 Schema 定义。

## [0.1.0] - 2026-08-05

### Added
- **macOS 原生菜单栏应用首发**：提供原生 SwiftUI 看板，支持本地 Agent 用量统计、成本估算、订阅额度监控、配额预警与模块化采集架构。
- **首批订阅与本地测试套件**：支持 Kimi、火山引擎、DeepSeek（含月度账本）、Codex、Antigravity、Claude 与 Grok 额度采集，配套本地 Swift 与契约测试套件。

### Changed
- **规范构建产物命名与应用图标**：打包产物正式命名为 `Bruce.app` / `Bruce.zip` 并启用原生 AppIcon 资源。

[Unreleased]: https://github.com/4everSivan/Bruce/compare/v0.21.0...HEAD
[0.21.0]: https://github.com/4everSivan/Bruce/compare/v0.20.0...v0.21.0
[0.20.0]: https://github.com/4everSivan/Bruce/compare/v0.19.0...v0.20.0
[0.19.0]: https://github.com/4everSivan/Bruce/compare/v0.18.0...v0.19.0
[0.18.0]: https://github.com/4everSivan/Bruce/compare/v0.17.0...v0.18.0
[0.17.0]: https://github.com/4everSivan/Bruce/compare/v0.16.0...v0.17.0
[0.16.0]: https://github.com/4everSivan/Bruce/compare/v0.15.0...v0.16.0
[0.15.0]: https://github.com/4everSivan/Bruce/compare/v0.14.0...v0.15.0
[0.14.0]: https://github.com/4everSivan/Bruce/compare/v0.13.0...v0.14.0
[0.13.0]: https://github.com/4everSivan/Bruce/compare/v0.12.2...v0.13.0
[0.12.2]: https://github.com/4everSivan/Bruce/compare/v0.12.1...v0.12.2
[0.12.1]: https://github.com/4everSivan/Bruce/compare/v0.12.0...v0.12.1
[0.12.0]: https://github.com/4everSivan/Bruce/compare/v0.11.5...v0.12.0
[0.11.5]: https://github.com/4everSivan/Bruce/compare/v0.11.4...v0.11.5
[0.11.4]: https://github.com/4everSivan/Bruce/compare/v0.11.3...v0.11.4
[0.11.3]: https://github.com/4everSivan/Bruce/compare/v0.11.2...v0.11.3
[0.11.2]: https://github.com/4everSivan/Bruce/compare/v0.11.1...v0.11.2
[0.11.1]: https://github.com/4everSivan/Bruce/compare/v0.11.0...v0.11.1
[0.11.0]: https://github.com/4everSivan/Bruce/compare/v0.10.0...v0.11.0
[0.10.0]: https://github.com/4everSivan/Bruce/compare/v0.9.0...v0.10.0
[0.9.0]: https://github.com/4everSivan/Bruce/compare/v0.8.0...v0.9.0
[0.8.0]: https://github.com/4everSivan/Bruce/compare/v0.7.0...v0.8.0
[0.7.0]: https://github.com/4everSivan/Bruce/compare/v0.6.0...v0.7.0
[0.6.0]: https://github.com/4everSivan/Bruce/compare/v0.5...v0.6.0
[0.5.0]: https://github.com/4everSivan/Bruce/compare/v0.4...v0.5
[0.4.0]: https://github.com/4everSivan/Bruce/compare/v0.3.0...v0.4
[0.3.0]: https://github.com/4everSivan/Bruce/compare/v0.2...v0.3.0
[0.2.0]: https://github.com/4everSivan/Bruce/compare/v0.1...v0.2
[0.1.0]: https://github.com/4everSivan/Bruce/releases/tag/v0.1
