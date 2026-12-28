# Agent 用量分析与 Token 统计工作台设计方案

<!-- @topic: AgentAnalytics -->
> **文档ID**: DESIGN-ANALYTICS ｜ **状态**: 现行基线
> **最后更新**: 2026-12-25 ｜ **所属总体**: [00-系统总体设计.md](00-系统总体设计.md) ｜ **对应 Topic**: `AgentAnalytics`

---

## 1. 简介 (Introduction)

本方案定义 `Bruce` 设置中心中的 **Agent 用量深度分析、Token 统计与多模型跨源归并工作台**。

- **业务动因**：
  1. 菜单栏下拉弹窗（`UsageHeroCard` / `HourlyLineCard`）宽度受限于 ~380pt 紧凑尺寸，仅能承载概览与速览指标，无法展开进行长周期时序复盘、横向对比与工程下钻；
  2. 原设置中心中 `agentUsage` 分区仅有一张粗糙的“会话来源”探针卡片，没有实际用量数据报表，白白浪费了宽屏桌面窗口的展示空间；
  3. 多 Agent、多中转代理并行开发导致模型名称严重碎片化（如 `cline-pass/deepseek-v4.1-flash`、`zhipu/glm-5.3`、`openrouter/glm-5.3`、`claude-3-7-sonnet-20250219`），导致模型账单碎裂，亟需系统级的**自动归一化与跨源合并统计**。
- **系统定位**：
  - 位于 `apps/macos/Sources/BruceApp/Settings/` 与 `BruceAppCore`，重构现有 `agentUsagePane`；
  - 向上提供包含全局 KPI、时序折线分析、多 Agent 矩阵、多模型归并大盘与代码仓下钻的现代化工作台；
  - 向下联动 Rust Collector 核心产出的 `AgentUsageArtifact`、增量指纹与 `PricingTable` 价格引擎。

---

## 2. 目标与非目标 (Goals & Non-Goals)

### 2.1 目标 (Goals)
1. **全局核心 KPI 与时间切片**：
   - 支持「今日 (Today)」、「近 7 天 (7d)」、「近 30 天 (30d)」、「本月 (This Month)」、「全部历史 (All-time)」5 档时间跨度切换；
   - 4 格高保真 KPI 磁贴：总 Token、折算估算费用、Prompt Cache 命中率与节约金额、活跃 Agent 数与会话轮次。
2. **专业级时序趋势折线分析 (Swift Charts)**：
   - 采用原生 macOS 13+ `Charts`（`LineMark`, `AreaMark`）绘制平滑曲线（Bézier Spline）；
   - 支持多维度切换：**按 Agent 拆分**、**按归一化主模型**、**按 Token 构成**、**费用走势 ($)**；
   - 支持**平滑折线**与**堆叠面积图**形态切换；
   - 支持十字准线（Crosshair）与浮动 Tooltip 数据泡、MA7 7日移动平均线。
3. **多模型智能归一化与跨源合并统计 (Canonical Normalization)**：
   - 自动剥离渠道/代理前缀（如 `cline-pass/`, `zhipu/`, `openrouter/`, `anthropic/`）；
   - 自动修剪版本与运行变体（如 `-20250219`, `[thinking]`）；
   - 将异构多源同一模型合并为一个主模型条目，同时支持点击展开查看底层各个来源渠道的独立贡献树；
   - 自动继承基准单价与用户自定义覆盖项，无需用户重复录入单价；
   - 提供「已合并」与「原始渠道名」一键切换对照。
4. **多 Agent 主从对比与联动详情（C309 修订，仅 macOS）**：
   - macOS「Agent 表现」采用**固定高度左主选择列表（232pt）+ 右常驻详情板（主体高 252pt）**双栏主从布局，替代逐行手风琴展开，切换选中或刷新周期时外卡高度恒定；左行展示 18pt 无框品牌徽章、名称、等宽 Token 总量与系列色份额条 + 占比，选中项使用 `railSelected` 圆角浅底（无左竖线）；右栏依次呈现「总 Token / 费用 / 份额」基线对齐等宽数字（无文字标签）、与下方模型行同源色同序的 Top 3 模型份额堆叠条（悬停色段与模型行双向高亮，超出 Top 3 余量留轨道底色）+ 一行纯文字「输入 / 输出 / 缓存」汇总（无颜色方块图例）、Top 3 模型行（18pt 厂商徽章 + 模型名 + 份额细条 + % + Token）与今日 Top 工程双列等宽网格（仅 `range == today` 且 `topProjects` 非空时渲染，`projects` 字段）；
   - **左栏滚动与极细悬浮滚动条（C309 返工补充）**：左栏经 AppKit 桥接切 `overlay` 并永久关闭原生 scroller（`hasVerticalScroller = false`，0pt 布局占位），与「模型用量排行」共用 `SlimOverlayScrollSupport`（3.5pt 极细胶囊滑块 + 12pt 隐形命中槽，默认隐藏，仅悬停卡片或拖拽时淡入并遵守 `motionSuppressed`）；悬停 Agent 表现卡片且左栏确实可滚动（`contentHeight > viewportHeight + 1`）时，本地滚轮监听将纵向滚轮直接转发给左栏 `NSScrollView.scrollWheel` 原生处理并吞掉原事件（保留触控板惯性与方向，不吞修饰键与横向滑动），阻断外层设置页跟着滚动；左栏装得下无需滚动时不拦截，页面照常滚动。监听随 `.onAppear`/`.onDisappear` 安装与移除，闭包弱引用控制器、不捕获过期 SwiftUI 值副本；
   - **去噪与异常例外**：去除卡头「N 个活跃」胶囊、行内 `ok` 状态胶囊、`note` 副标题、80pt 自归一彩条、蓝圆按钮与 emoji 小标题 / chip 壳；`history` 保留无边框「历史」小字（T26）并将徽章去色淡化，`note` 含跳过/损坏/未记录时仅显示 5pt 琥珀圆点并在 hover tooltip 展示原文；费用缺失显示 `—`；默认选中第一名，周期切换后原选中 ID 不存在时回退首个。Windows 端保持原矩阵与下钻结构不变。
5. **Token 构成四象限与 24 小时密度**：
   - 明确拆解 Prompt Input、Model Output、Cache Read、Cache Creation；
   - 呈现 24 小时活跃时段热力密度图。
6. **探针管理与数据导出**：
   - 原有会话目录探针健康度下沉为底部状态组，保留「重新检查」；
   - 支持导出 CSV 账单与 JSON 原始明细。

### 2.2 非目标 (Non-Goals)
1. **不引入重型第三方图表库**：严格基于 Apple 原生 SwiftUI 与 Swift Charts 构建，保持轻量与零三方包膨胀；
2. **不修改底层会话原始日志**：所有归一化与合并聚合均在内存态与展示视图模型完成，绝不向第三方日志文件执行篡改或重写。

---

## 3. 功能架构与数据流 (Architecture & Data Flow)

```mermaid
flowchart TD
    subgraph DataEngine ["底层引擎 (core/collector)"]
        Artifact["AgentUsageArtifact<br/>(agents, today, daily+缓存拆分, hours, models, projects,<br/>dailyModels / monthModels / hourModels 含 costUsd)"]
        Pricing["PricingTable<br/>(43 基准模型 + 用户 pricingOverrides, 采集端逐桶计价)"]
    end

    subgraph NormalizationLayer ["归一化与聚合计算层 (BruceAppCore)"]
        Norm["ModelNormalizer<br/>1. 剥离渠道前缀与 [标记]<br/>2. 修剪日期 / -latest 后缀<br/>(不做跨型号别名合并)"]
        Agg["AnalyticsViewModel<br/>- 全局 KPI 与环比推导<br/>- 多模型归并大盘 (CanonicalModelSummary)<br/>- 时序折线数据集 (DailyTimelineSeries)<br/>- Agent 对比与代码仓分布"]
    end

    subgraph PresentationLayer ["原生设置呈现层 (BruceApp/Settings)"]
        KPICard["AnalyticsKPICard (4格核心磁贴)"]
        TimeTabs["TimeRangeSelector (今日/7天/30天/本月/历史)"]
        ChartCard["TimelineChartCard (折线/面积 + 悬停探针)"]
        ModelCard["CanonicalModelAnalyticsCard (归并大盘 + 渠道下钻)"]
        AgentCard["AgentComparisonCard (多Agent对比 + 下钻)"]
        TokenCard["TokenCompositionCard (四象限 + 缓存收益)"]
        HeatmapCard["HourlyDensityCard (24h 密度)"]
        ProbeCard["SessionProbeFooterCard (探针 + CSV/JSON 导出)"]
    end

    Pricing --> Artifact
    Artifact --> Norm
    Norm --> Agg
    Agg --> TimeTabs
    Agg --> KPICard
    Agg --> ChartCard
    Agg --> ModelCard
    Agg --> AgentCard
    Agg --> TokenCard
    Agg --> HeatmapCard
    Agg --> ProbeCard
```

---

## 4. 详细技术规范 (Detailed Technical Design)

### 4.1 模型智能归一化算法规范 (`ModelNormalizer`)

#### 1. 规范键 (Canonical Key) —— C070 / C282 / C289 修订（ModelNormalizer v2）
归一化只做「同一型号的不同写法」收敛, **不做跨型号/跨版本模糊合并** (C070 前的子串别名表会把 `glm-4.5` 记为 GLM 5.3、把任何含 `opus` 的模型记为 Claude Opus 5.5、把 `deepseek-chat` 并入 `deepseek-v4.1-flash`, 不同单价的模型被混算)。自 C289 起升级为四阶段确定性幂等归并管道（Swift `ModelNormalizer.swift` 与 Windows `apps/win/viewmodel/src/analytics.rs` 逐条镜像）：
1. **文本与通道清洗**：转小写、去首尾空白；截去 `[...]`；仅当尾部 `(...)` 内全为已知部署/加速/推理/日期修饰词时剥离（保留 `Orchestrator (Neon)` 等含型号身份词的括号）；以最后一个 `/` 剥离渠道前缀，并剥离已知云平台点分前缀（如 `us.anthropic.`、`anthropic.`）；截去 `@` 版本/路由后缀；无保留括号时将空白与 `_` 统一为 `-` 并折叠连续 `--`；
2. **冒号标签智能分类**：若 `:<tag>` 以参数规模开头（如 `:8b`、`:70b`、`:8x7b`、`:1.5b`），保留参数规模（纯量化/修饰尾标如 `llama3:8b-q4_k_m` 收敛为 `llama3:8b`，不合并不同参数量）；其余所有非参数部署/路由标签（`:cloud`、`:1214-cloud`、`:fast`、`:free`、`:nitro`、`:online`、`:0` 等）**无论模型是否在价格目录中一律剥离**；
3. **迭代剥离尾部非型号修饰词 + 显式 `aliasOf`**：构建目录「点/横杠版本中性键」索引与显式别名表（**仅限** `config/pricing-catalog.json` 中 `listed: false` 且显式声明 `aliasOf` 指向同目录 `listed` 目标的条目，如 `deepseek-flash` → `deepseek-v4-flash`，经 `pricingValidate` 拦截非法/链式引用）；每轮前置目录精确命中与 `aliasOf` 短路保护，未命中时从右向左迭代剥离日期快照（`-YYYY-MM-DD`/`-YYYYMMDD`/`-YYYYMM`/`-MMDD`）、前有数字版本时的通道尾标（`-v1`/`-v2`）与部署/路由/加速/模式/推理强度修饰词（`cloud`/`fast`/`tiered`/`free`/`vip`/`nitro`/`thinking`/`high`/`latest`/`1m` 等），并受短名护栏保护（剥离后须命中目录、含数字或 ≥2 段，避免误伤 `mistral-medium`）；
4. **目录最长连字符边界前缀锚定**：若仍未命中目录，在目录/别名锚点中按最长优先匹配 `M + "-"`，仅当尾段不含型号身份词（`pro`/`flash`/`mini`/`lite`/`nano`/`preview`/`opus`/`sonnet`/`codex`/`chat` 等）、参数规模、独立上下文分档或 1–3 位子版本号（防止未来 `claude-opus-5-7` 或 `deepseek-v4.1-flash-lite` 误并）时锚定至 `M`，兜底 `-cpass`/`-hk`/`-cn2` 等自定义渠道尾标；
5. **未入目录新模型版本分隔符规范化**：尚未收录的新模型，对 `claude-*` 保留 `-`（如 `claude-opus-6.1` → `claude-opus-6-1`），其余系列统一收敛为小数点（如 `glm-5-4` → `glm-5.4`、`gpt-6-3-astra` → `gpt-6.3-astra`）。

#### 2. 展示元数据
- **展示名 / 厂商**: 规范键与内置价格目录 (`BuiltinModelPricingCatalog` / Windows `model_catalog.rs`, 与采集端 `PricingTable` 同表) 的模型名**按同一规则归一后精确相等**时取目录的展示名与厂商; 否则展示名即规范键, 厂商按前缀表推断 (`claude`→Anthropic, `gpt`/`o`→OpenAI, `deepseek`→DeepSeek, `glm`→智谱, `kimi`/`k`→Moonshot …), 未知为「其他」;
- **配色**: 按规范键前缀取品牌色 (纯展示, 不参与统计)。

#### 3. 费用归属
费用不在客户端估算: 采集端对每个 `dailyModels` / `monthModels` / `hourModels` 桶以 `PricingTable` (内置 + 用户 `pricingOverrides`) 计价并写入 `costUsd` / `cacheSavingsUsd`; C289 同步升级 `PricingTable::normalize_model_name`（小写、空白/`_`、修饰括号、`/` 与云点前缀、`@` 与非参数冒号标签）与连字符边界/点横杠版本匹配，使归并后的各类写法变体稳定继承基准单价并拦截跨定位档/未来子版本误套单价。前缀匹配存在多个候选时取**最长**的目录键 (最具体), 结果与进程无关。无匹配单价的桶 `costUsd` 为 null, 工作台计为「未定价 tokens」而不是按平均单价折算。

#### 4. 双层数据结构契约
```swift
/// 单个规范模型的归并汇总
public struct CanonicalModelSummary: Identifiable, Equatable, Sendable {
    public var id: String { canonicalKey }
    public let canonicalKey: String
    public let displayName: String
    public let vendor: String
    public let colorHex: String
    public let totalTokens: Int
    public let totalTokensText: String
    public let estimatedCostUsd: Double?
    public let sharePercent: Double
    /// 各原始渠道的细分贡献
    public let sources: [ModelSourceContribution]
}

/// 原始渠道来源明细
public struct ModelSourceContribution: Identifiable, Equatable, Sendable {
    public var id: String { rawModelName + agentID }
    public let rawModelName: String
    public let agentID: String
    public let agentDisplayName: String
    public let tokens: Int
    public let tokensText: String
    public let costUsd: Double?
    public let shareOfModelPercent: Double
}
```

---

### 4.2 真实数据口径 (C070)

C070 前工作台多处数值为估算 (今日逐小时固定按 42/18/40 拆输入/输出/缓存; 时序费用 tokens × $2.8/1M; KPI 无定价时同样平价兜底; 「轮交互」= 活跃 Agent × 12; 缓存节省按 90% 折扣 + $3/1M 兜底; 7/30 天模型构成由当月构成按比例缩放; Token 构成四象限「输出」= 总量 / 5、「缓存写入」= 缓存读取 / 4; 多日缓存命中恒为 0 —— `daily.input` 已含缓存, 再以 `total − input − output` 求缓存必为 0)。C070 起所有数值只取自采集端真实聚合, 采集端缺数据的指标显示「—」而不是估算。

**artifact 契约 (agent 层, 均为可选字段, 旧快照缺失时工作台对应指标显示「—」直至下次采集)**:

| 字段 | 粒度 / 范围 | 内容 |
|---|---|---|
| `daily[].cacheRead` / `daily[].cacheCreation` | 逐日, 采集窗口全部天 | 原始缓存读取 / 写入 token (`daily[].input` 仍为含缓存的展示口径, 原始输入 = `input − cacheRead − cacheCreation`) |
| `dailyModels[]` | 逐日 × 模型, 截至今日的最近 31 天 | `{date, model, input, output, cacheRead, cacheCreation, total, costUsd, cacheSavingsUsd}` (token 为原始口径, 与 `today` 同) |
| `monthModels[]` | 自然月 × 模型, 采集窗口内全部月份 | `{month, model, …同上}` |
| `hourModels[]` | 今日逐小时 × 模型 | `{hour, model, …同上}` |

非零桶才输出; 不过滤任何模型 (含 `unknown`), 因此任一范围内「模型桶合计 = 该范围 token 合计」恒等。增量缓存新增逐日×模型与今日小时×模型桶, `AGGREGATION_VERSION` 升级, 首次升级后全量重扫一次。

**各时间范围的数据来源**:

| 范围 | 日期集合 | token / Agent / 构成 | 模型与费用 | 时序点 |
|---|---|---|---|---|
| 今日 | 今日 | `today` 桶 / `hours` | `dailyModels` (今日) | 24 个小时点, 来自 `hours` 与 `hourModels` |
| 近 7 天 / 近 30 天 | 窗口日序列末尾 7 / 30 天 | `daily` | `dailyModels` | 逐日 |
| 本月 | 窗口内本自然月各天 | `daily` | `dailyModels` (31 天覆盖整月) | 逐日 |
| 全部历史 | 窗口全部天 (约半年) | `daily` | `monthModels` | **逐月** (逐日模型数据只保留 31 天, 故全部历史改以月为粒度, 不再按周估算) |

**指标定义**: 输入 (原始输入 + 缓存写入, 即按输入计价的部分) / 输出 / 缓存读取 / 缓存写入 四象限直接取聚合值; 缓存命中率 = 缓存读取 ÷ (原始输入 + 缓存读取 + 缓存写入); 费用 = 范围内各模型桶 `costUsd` 之和, 另报「未定价 tokens」; 每 1M 均价 = 费用 ÷ 已定价 tokens; 缓存收益 = 范围内 `cacheSavingsUsd` 之和 (缓存读取 × (输入单价 − 缓存读取单价)); 活跃 Agent = 范围内 token > 0 的 Agent 数, 副标题为最活跃 Agent 及其占比 (不再展示无数据来源的「轮交互」); Agent 矩阵的代码工程分布只有今日数据, 仅在「今日」范围展示; 24 小时密度为今日数据, 标题注明「今日」。

**缺数据与边界语义**:
- 费用 / 缓存收益: 范围内无明细桶 (无用量) 为 `$0.00`; 有桶但全部未定价为「—」; 旧 artifact 无明细数组为「—」, 费用标签为「无明细」(有未定价桶时标签为「X 未定价」, 否则「单价表计价」);
- 旧 artifact 的多日范围缺 `daily` 缓存拆分时, 输入 / 缓存读取 / 缓存写入 / 命中率显示「—」(输出照常), 时序不出 Token 构成序列; 「今日」恒取 `today` 桶 (自带拆分);
- 次序键全部显式: 模型按 token 降序 → 规范键; 来源按 token 降序 → 原始模型名 → Agent 在 artifact 中的位置; Agent 按 token 降序 → artifact 位置; 峰值取首个最大点, 全 0 时为「—」; 均值为整数除法;
- 浮点累加顺序固定 (按 artifact 中 Agent 顺序、各明细数组原序左累加), 保证双端逐位相同。

**双端一致性**: mac `BruceAppCore/WorkbenchAnalytics.swift` 为计算事实源; Windows 在 `apps/win/viewmodel/src/analytics.rs` 逐条镜像, 经 Tauri 命令 `get_usage_analytics(range)` 下发, 前端只做呈现。mac `PanelParityHarness` 对共享 fixture (`workbench.json` 新版 / `valid.json` 旧版) 逐范围产出 `tests/fixtures/viewmodel-parity/agent-usage-*.analytics.json`, 由 `apps/win/viewmodel/tests/analytics_parity.rs` 逐字段 (含浮点位) 对拍锁定 (与面板视图模型同一机制)。工作台「导出 CSV 账单」双端列一致 (未定价模型费用列留空)。

### 4.3 时序趋势折线图设计 (`TimelineChartCard`)

#### 1. 维度支持
1. **按 Agent 拆分**（四色曲线：Claude Code 橙、Codex 绿、Kimi 蓝、OpenCode 紫）；
2. **按主模型拆分**（范围内 token 前 5 的规范模型, 数据来自 `dailyModels` / `hourModels` / `monthModels`）；
3. **按 Token 构成拆分**（输入 [含缓存写入] 蓝、输出 紫、缓存读取 绿, 三者之和等于该点总量）；
4. **按费用走势 ($)**（各点模型桶 `costUsd` 之和; 未定价桶计 0, 未定价 token 量见费用 KPI 标签）。

#### 2. 实现参数 (mac Swift Charts; Windows SVG 等价实现)
- 曲线平滑：macOS 端（C290）采用单调三次样条 `.interpolationMethod(.monotone)` 且默认固定为面积图（移除「折线 / 面积」开关，消除 `.catmullRom` 在 0 基线附近的负数过冲），面积填充为 `LinearGradient(color.opacity(0.34) → 0.03)`，点数 ≤ 14 时绘制点标记；Windows 端保留既有 SVG 折线/面积实现；
- x 轴刻度抽稀与峰值胶囊高亮（C162，C165 修订）：
  - **显式刻度抽稀（方案 A1）**：Swift Charts 对字符串分类轴忽略 `.automatic(desiredCount:)`，必须显式传入 `AxisMarks(values: xAxisTicks.map(\.label))`。刻度按**视口内可见点数 N** 选步长（全景时 N 即总点数）：小时粒度 N ≤ 10 逐 1 小时、11–18 每 2 小时、其余每 3 小时（今日全景即 `00:00, 03:00 … 21:00`），`minGap` 逐时为 0、其余为 1；日 / 月粒度 N ≤ 8 全显，否则 `step = max(2, ceil((N-1)/6))`、`minGap = max(1, step/2)`，末点（今日 / 最后一月）在视口内时收口（距末个刻度 ≤ minGap 则替换，否则追加）；
  - **全局下标锚定（C165）**：刻度取「全局下标 % 步长 == 0」的点，平移时标签随数据移动；C163 按视口起点重排，平移 1 小时所有标签在奇偶整点间跳变，且 1.1x–1.2x（20–22 点）落入长跨度公式退化为 4 小时步长；
  - **峰值防撞合入与 S2 胶囊高亮**：峰值点为当前维度的首个最大点（**费用维度按 `costUsd`**，其余按 `totalTokens`，C165；`WorkbenchAnalytics.timelinePeakIndex` / Windows `timelinePeakIndex`），仅在视口内时显示。峰值不在刻度上时，先移除距峰值 $\le \text{minGap}$ 的**全部**刻度再插入（C162 只移除最近的一个，2 小时步长下峰值落在两刻度正中时仍与另一侧相邻 1 格）。峰值刻度以 S2 胶囊徽章渲染：文案 `🔥 <label>`，字色、16% 透明底与 42% 细描边跟随该峰值时刻数值最大的系列色（`peakDominantColorHex` / Windows `peakDominantColor`；费用维度单系列取费用绿）；
  - **均值展示口径（C290 修订，macOS）**：移除卡片底部悬停/均值条；改为在**绘区内部右上角**叠放半透明「时均 / 日均 / 月均」微标（`.allowsHitTesting(false)`，费用维度取 `$x.xx`/`$x.xxxx`，Token 维度取紧凑 Token 格式化），仅当图内悬浮用量卡与其边界碰撞时自动淡出（Windows 端保留既有底部摘要条与 `costSummaries` 对拍口径）；
- x 轴手势缩放与平移（C163，C165，C290 修订）：
  - **视口模型**：只存倍率 `zoom`（1.0x–4.0x）与起点下标，计算集中在 `AnalyticsTimelineViewport` / Windows `timelineViewport`：可见点数 `min(N, max(4, round(N / zoom)))`，起点钳制在 `[0, N − 可见点数]`；按钮（±0.5x）、滚轮与捏合均**以视口中心为锚点**缩放；macOS 端缩放条采用定宽 `[- 1.0x +]`（放大态高亮倍率并支持点击直接复位全景，无额外按钮插入宽度抖动），`minimapIndicator` 以 `overlay` 叠放于绘区底边不改变卡片高度；
  - **手势**：mac 触控板双指捏合（`MagnifyGesture`，倍率相对手势起点计算，C163 叠乘到每帧已更新倍率导致轻捏即到 4x）或 ⌘ + 滚轮（每格 ×1.2）；Windows Ctrl + 滚轮（WebView2 触控板捏合同为 ctrlKey 滚轮，每 100 deltaY ×1.2）。**普通纵向滚轮不拦截**，设置页照常滚动（C163 悬停在图表上时吞掉全部纵向滚动）。放大后可鼠标拖拽平移（位移相对按下时的视口，按实测点宽换算）或水平滑动平移（累计位移按点宽换算）；双击或点击高亮倍率（Windows 为「全景」按钮）复位；
  - **复位时机**：换时间范围（时序标签序列变化）才复位为 1.0x 全景；同一范围的后台刷新（Windows `dashboard-updated`、mac 快照重算）保留当前缩放（C163 Windows 每次刷新都复位）；
  - **拖拽态**：Windows 拖拽状态挂在模块级（平移会重绘卡片，闭包状态随旧 plot 丢失，C163 一次拖拽只能移一格），`mouseup` 在模块加载时注册一次，并以 `buttons === 0` 兜底结束窗口外松开的拖拽（C163 每次重绘注册 `{ once: true }`，第二次点击后拖拽卡死、悬停探针失效）；拖拽期间抑制竖线探针与图内悬浮卡，松手后恢复；
  - **双端对拍**：刻度与视口计算以 `tests/fixtures/timeline-axis-parity/cases.json` 共享用例对拍（mac PanelViewModelHarness / Windows frontend.test.mjs），任一端改动先改 fixture。
- y 轴刻度在左（费用 `$x.xx`，token `x.xM` / `xK` / `xB`）；
- **图内悬浮用量卡与模型去重配色（C290，macOS）**：采用 `.chartOverlay` + `.onContinuousHover` 驱动选点（离开绘区与拖拽平移时立刻清空防粘滞），在绘区绘制虚线 `RuleMark` 与各活跃曲线交点高亮圆点，并以紧凑清单悬浮卡（`.allowsHitTesting(false)`，逻辑收口于 `BruceAppCore.TimelineHoverPresentation`）展示当日明细——按当日实际用量降序过滤 0 值、左右智能避让翻转并钳制于绘区内部（不挡 Y 轴与底部峰值胶囊）、峰值日附 `🔥 峰值`、模型模式 Top 5 之外差额补灰字「其他模型」核平占比、Token 构成附缓存命中率、费用模式展示总用量/每 1M 均价/较均值增减（严守零估算）；呈现层对 `模型` 维度同色系曲线自动去重并对浅色模式纯白（如 Grok）做高对比深色替换；
- （C070 校正：此前文档所列 7 日均线 mac 端从未实现，已删除。）

#### 3. 徽章与图例规格（2026-12-23 修订 / 2026-12-24 仅 macOS，T47 已实施；C290 移除时序图例条）
- **macOS** Agent 用量页属于设置中心配置页，页内 Agent / 模型品牌徽章统一按 [04-设置中心与价格校准交互.md](04-设置中心与价格校准交互.md) §5.1 规则 11 的「配置页统一规格」执行：**18×18pt、无系列色外圈、无基底描边**，只保留图标本体（位图或品牌底色 + 图形 / 字标）。Windows 端按用户 2026-12-24 决定「不做win端」，不调整本页徽章。
- 尺寸收敛：Agent 表现主列表行首与详情板模型行品牌徽章均为 18pt（C309 起移除 chip 下钻壳与手风琴展开）、归并模型行 18pt；时序趋势卡片自 C290 起全维度移除图例条，改由图内悬浮用量卡色点直接映射各曲线，彻底消除多行折行导致的高度跳动。
- 2026-12-24 由 T47 在 macOS 实施并完成验收（completed）；Windows 端不做。

### 4.4 模型用量排行双栏融合与探针折叠摘要（L1 + S3 · T55 / C290，macOS）

- **定稿来源**：2026-12-25 交互原型确认：从菜单栏 Token 用量卡移出的模型用量排行不再以第二张独立卡片堆叠，而是与本页既有 `CanonicalModelAnalyticsCard` 融合升级，同时将底部 12 行纵向探针卡片大幅精简；C290 进一步将双卡顶栏统一收敛为单行 24pt 齐平版式并锁定全状态零抖动高度。
- **L1 黄金双栏融合（`AgentUsageWorkbenchView` + `CanonicalModelAnalyticsCard` + `TimelineChartCard`）**：
  - 4 格核心 KPI 下方改为首屏等高双栏主区（左 ~57% `TimelineChartCard` 决定行高，右 ~43% 升级版 `CanonicalModelAnalyticsCard`「模型用量排行」严格锁定同高并采用内部垂直滚动，避免「展开全部」或展开多渠道撑破双栏结构），无需滚动外页即可同屏对照趋势与模型排行；列表滚动区永久压制原生粗滚动条（`scrollerStyle = .overlay` + `hasVerticalScroller = false` 零占位），并在右侧留白槽以 `3.5pt` 极细悬浮胶囊滑块仅在悬停卡片且可滚动时淡入（支持拖拽），显隐全程零布局抖动伸缩；
  - `TimelineChartCard` 在双栏窄宽下全面做零抖动适配（C290）：头部收敛为单行 `24pt` 齐平顶栏（标题 + 定宽缩放条 `[- 1.0x +]` + 紧凑 4 维度分段器，在 980pt 最小窗宽下零换行零截断）；移除折线/面积开关（固定 `.monotone` 面积图）、全维度图例条与底部条，将释放空间回补给恒高 `276pt` 绘区（空态同锁 `276pt`、`minimapIndicator` 以 overlay 叠放），全维度/缩放/空态切换 0pt 高度变化；绘区右上角叠放均值微标并配合图内紧凑悬浮用量卡提供完整无截断明细；
  - 「模型用量排行」卡移除「合并 / 原始」切换，将 `WorkbenchModelRankingPeriod` 三档独立周期（`本月` / `近 3 月` / `近 6 月`，不含「同步上方」）上移至单行 `24pt` 顶栏右侧与左侧卡片齐平，在不改动 `AnalyticsTimeRange.allCases`（守护 `PanelParityHarness` 与 Windows 双端对拍）的前提下，通过 `WorkbenchAnalytics.modelRanking(artifact:period:)` 完整承接原 Token 卡的月度/多月排行能力（真实读取 `monthModels`，旧 artifact 缺明细时按 `modelMonths` 退化展示纯 Token 排行且不估算费用）；
  - 去除冗余次要徽章与描述（如卡头「N 款」胶囊与「渠道」字样），排行行以「名次徽章（#1/#2/#3 主题色阶）+ 18pt 品牌徽章 + 模型名 + 极简多渠道计数指示 + 份额色条 + Token/占比/费用」自解释，始终展示归并视图并保留点击多渠道行「`N ▾`」在固定高度滚动区内直接展开/收起原始来源树。
- **S3 折叠摘要条（`SessionProbeCompactFooter`）**：
  - 取代原 12 行纵向 `FluentRow` 探针列表（~560pt → 收起态 ~44pt / 展开态 ~165pt）；
  - 常态收起为极简单行摘要栏：状态灯 + `会话来源` + 至多 6 个就绪来源的 18pt 叠层品牌图标 + 紧凑比例 `N/M` + `详情 ▾` 与 `重新检查` 按钮（不堆砌冗余次要描述）；
  - 任一探针为未授权、Rust Collector 不可用或存在可见告警时，自动高亮琥珀提示并自动展开，不掩盖异常；
  - 展开后在分隔线下方以 **3 列紧凑微格矩阵**展示全部会话源（保留未安装置灰项，含 18pt 品牌图标、来源名与状态点/状态词），并附告警条。
- **平台范围**：仅 macOS（由 `T55` 交付）；Windows 端继续保留原有单列布局与双端对拍契约（差异登记 `docs/devel/todo/future.md` `TD-018`）。

---

## 5. 验收标准与测试契约 (Acceptance & Test Contract)

1. **归一化算法幂等性**：输入已归一化的模型名，输出不变；各种前缀（带斜杠、无斜杠）、目录已知模型的冒号部署标签与日期后缀均能精准收敛；目录外冒号标签保持独立；
2. **合并统计数值恒等**：所有合并后的模型总 Token 之和，必须严格等于底层对应各 Agent 原始日志的总 Token，零溢出、零丢弃；
3. **定价自动继承**：带有前缀的 `cline-pass/deepseek-v4.1-flash` 由采集端自动命中 `deepseek-v4.1-flash` 的价格，无需手动补充单价；前缀匹配多候选时取最长键, 结果确定；
4. **UI 性能与流畅度**：切换时间维度（今日/7天/30天/历史）与切换归并模式时，视图响应延迟 $\le 16\text{ms}$，Swift Charts 缩放平滑无撕裂；
5. **零估算**（C070）：工作台任何数值都可追溯到 artifact 字段或采集端计价结果, 不存在固定比例拆分、平均单价兜底或常数乘数; 数据缺失显示「—」；
6. **双端对拍**（C070）：同一 fixture 下 mac 与 Windows 各范围的 KPI、模型归并、时序点与 Agent 矩阵逐字段一致。
