// C281: 设置中心文案消噪回归防护。
// 防止已清理的重复副标题、实现细节与开发向提示重新流入设置页面。
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const repoRoot = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const read = rel => readFileSync(join(repoRoot, rel), "utf8");

const MAC_SETTINGS = [
  "apps/macos/Sources/BruceApp/SettingsView.swift",
  "apps/macos/Sources/BruceApp/SettingsView+Sidebar.swift",
  "apps/macos/Sources/BruceApp/SettingsView+GeneralPane.swift",
  "apps/macos/Sources/BruceApp/SettingsView+MenuBarMetrics.swift",
  "apps/macos/Sources/BruceApp/SettingsView+SubscriptionPane.swift",
  "apps/macos/Sources/BruceApp/SettingsView+SubscriptionRoute.swift",
  "apps/macos/Sources/BruceApp/SettingsView+MaintenancePane.swift",
  "apps/macos/Sources/BruceApp/GlobalHotkeyRecorder.swift",
  "apps/macos/Sources/BruceApp/Settings/AgentUsageWorkbenchView.swift",
  "apps/macos/Sources/BruceApp/Settings/TimelineChartCard.swift",
  "apps/macos/Sources/BruceApp/Settings/CanonicalModelAnalyticsCard.swift",
  "apps/macos/Sources/BruceApp/Settings/AgentComparisonMatrixCard.swift",
  "apps/macos/Sources/BruceApp/Settings/TokenCompositionCard.swift",
  "apps/macos/Sources/BruceApp/Settings/ModelPricing/ModelPricingSettingsView.swift",
  "apps/macos/Sources/BruceApp/Settings/ModelPricing/MonthlyBillView.swift",
  "apps/macos/Sources/BruceApp/Settings/ModelPricing/MonthlyBillAnalysisPanels.swift",
  "apps/macos/Sources/BruceApp/Settings/ModelPricing/CodingPlanMatrixView.swift",
  "apps/macos/Sources/BruceApp/Settings/ModelPricing/ModelRateTableView.swift",
  "apps/macos/Sources/BruceApp/Settings/ModelPricing/ModelPricingSheets.swift",
  "apps/macos/Sources/BruceApp/Settings/RequestLogView.swift",
  "apps/macos/Sources/BruceApp/Settings/EgressSettingsCard.swift",
  "apps/macos/Sources/BruceAppCore/SoftwareUpdatePresentation.swift",
  "apps/macos/Sources/BruceAppCore/PricingCatalogSyncPresentation.swift",
];

const FORBIDDEN_COPY = [
  // 通用页 / 面包屑
  "立即作用于菜单栏面板与设置窗口",
  "Nothing 为纯色平面风格",
  "关闭后全应用不做过渡动画",
  "关闭后整个应用不做过渡动画",
  "纵向级联可滚轮纵览",
  "本地统计采集与订阅额度自动刷新周期",
  "已授权模块的自动采集周期",
  "开机时自动启动 Bruce 并在后台常驻菜单栏",
  "统一管理 Bruce 保存的订阅凭证访问权限",
  "仅允许已明确开启的 Claude / Grok 本机来源",
  "固定快捷键，不可修改",
  "所见即所得 · 联动外观与排版",
  "开启后菜单栏隐藏全部文本指标",
  "菜单栏将按下列序号在左至右紧凑展示",
  "点击上移 / 下移调整置顶面板各卡片的堆叠顺序",
  // 模型用量
  "多维度用量走势与峰值下钻分析",
  "自动归并同类模型，支持展开查看各渠道细分贡献",
  "透视各 Agent 用量占比、Token 结构与关联工程",
  "所选范围的输入、输出与缓存读写结构，以及今日 24 小时活跃分布",
  "鼠标悬停查看单时段用量",
  "扫描本机会话目录并计算 Token 增量缓存与指纹",
  "所有会话仅在本机分析，绝不上报远程服务器",
  "开启后在本机读取会话记录，计算 Token 用量与费用。",
  "在用户本机闭环计算 Token 总量与估算费用",
  "严格执行只读模式（mode=ro）",
  // 模型计费
  "今日 TOKEN 预估折算总费用",
  "基于当前本机全部活跃 Agent 真实 Token 吞吐量进行折算",
  "配置文件实时映射",
  "除在当前图形界面调整",
  "每 100 万 (1M) Tokens 费用",
  "备注说明 (可选)",
  "实时折算公式与效果预估",
  // 请求日志 / 订阅 / 授权 / 维护
  "只读本机请求台账，保留最近 30 天；打开此页不会启动全量采集。",
  "配置并启用后, Agent 用量将在统一授权生效时查询对应云端额度",
  "只列出尚未配置的 Provider, 添加后打开配置窗口",
  "按住拖拽以调整在仪表盘的展示顺序",
  "云端额度凭证",
  "受保护的订阅服务通过出口校验后方可查询余额。",
  "配置国家、代理端口与受保护服务",
  "允许按授权范围采集本机会话用量",
  "授权后应用将",
  "可随时在此撤销授权暂停采集",
  "仅删除本应用快照",
  "最近采集错误与模块状态, 脱敏 JSON",
  "脱敏后 zip, 不含 Artifact 与凭证",
  "启动 30 秒后静默检查一次",
  "启动 30 秒后静默同步一次",
];

test("UT-settings_copy-001: 设置源码不再含已清理的冗余文案", () => {
  const violations = [];
  for (const file of MAC_SETTINGS) {
    const source = read(file);
    for (const phrase of FORBIDDEN_COPY) {
      if (source.includes(phrase)) violations.push(`${file}: ${phrase}`);
    }
  }
  assert.deepEqual(violations, [], `删除/压缩后的文案不得回归:\n${violations.join("\n")}`);
});

test("UT-settings_copy-002: 设置源码保留清理后关键短文案", () => {
  const expectations = [
    [
      "apps/macos/Sources/BruceApp/SettingsView+GeneralPane.swift",
      [
        "订阅额度最快 3 分钟查询一次",
        "仅读取已开启来源，不保存凭证",
        "⌘1 用量 · ⌘2 订阅 · ⌘3 Agent 用量",
        "只读扫描本机会话目录",
        "查询已启用订阅的云端额度：",
      ],
    ],
    ["apps/macos/Sources/BruceApp/SettingsView+MaintenancePane.swift", ["仅删除快照缓存", "不含凭证与业务数据"]],
    ["apps/macos/Sources/BruceApp/Settings/ModelPricing/ModelPricingSettingsView.swift", ["模型计费", "月度账单", "Coding Plan", "模型单价"]],
    ["apps/macos/Sources/BruceApp/Settings/ModelPricing/CodingPlanMatrixView.swift", ["Claude 价目采自第三方"]],
    ["apps/macos/Sources/BruceApp/Settings/ModelPricing/ModelRateTableView.swift", ["USD / 1M Tokens"]],
    ["apps/macos/Sources/BruceApp/Settings/RequestLogView.swift", ["本机会话日志 · 保留 30 天", ".help(\"基于本机会话日志，不包含未落盘的失败请求"]],
    ["apps/macos/Sources/BruceAppCore/SettingsCategory.swift", ["\"订阅服务\""]],
    ["apps/macos/Sources/BruceApp/Settings/AgentUsageWorkbenchView.swift", ["仅本机分析"]],
    ["apps/macos/Sources/BruceAppCore/SoftwareUpdatePresentation.swift", ["每 24 小时检查一次"]],
    ["apps/macos/Sources/BruceAppCore/PricingCatalogSyncPresentation.swift", ["每 24 小时同步一次"]],
  ];
  for (const [file, required] of expectations) {
    const source = read(file);
    for (const phrase of required) {
      assert.ok(source.includes(phrase), `${file} 缺少清理后短文案: ${phrase}`);
    }
  }
});

test("UT-settings_copy-003: 共享文案 fixture 与新文案对齐", () => {
  const updateFixture = JSON.parse(read("tests/fixtures/update-copy-parity/cases.json"));
  const pricingFixture = JSON.parse(read("tests/fixtures/pricing-sync-parity/cases.json"));
  assert.equal(updateFixture.rows.autoCheckSubtitle, "每 24 小时检查一次");
  assert.equal(pricingFixture.rows.autoSyncSubtitle, "每 24 小时同步一次");
  assert.ok(!JSON.stringify(updateFixture).includes("启动 30 秒后静默"));
  assert.ok(!JSON.stringify(pricingFixture).includes("启动 30 秒后静默"));
});

test("UT-settings_copy-004: macOS 订阅服务页减法与分类更名契约 (C288)", () => {
  const categorySrc = read("apps/macos/Sources/BruceAppCore/SettingsCategory.swift");
  assert.ok(categorySrc.includes('case .subscription: return "订阅服务"'), "macOS 分类名应为「订阅服务」");

  const egressSrc = read("apps/macos/Sources/BruceApp/Settings/EgressSettingsCard.swift");
  assert.ok(!egressSrc.includes("受保护服务须通过出口校验后才能查额。"), "macOS 出口校验页不应残留副标题说明");
  assert.ok(!egressSrc.includes("尚未配置出口校验通道"), "macOS 出口校验空态应保持精简标题");

  const subSrc = ["Pane", "Route"]
    .map((part) => read(`apps/macos/Sources/BruceApp/SettingsView+Subscription${part}.swift`))
    .join("\n");
  assert.ok(!subSrc.includes("尚未配置任何订阅 Provider"), "macOS 订阅服务页不应残留旧单列空态文案");
});

test("UT-settings_copy-005: macOS 模型计费已彻底退役手动校准与旧版分类文案 (T59)", () => {
  const pricingFiles = [
    "apps/macos/Sources/BruceApp/Settings/ModelPricing/ModelPricingSettingsView.swift",
    "apps/macos/Sources/BruceApp/Settings/ModelPricing/MonthlyBillView.swift",
    "apps/macos/Sources/BruceApp/Settings/ModelPricing/MonthlyBillAnalysisPanels.swift",
    "apps/macos/Sources/BruceApp/Settings/ModelPricing/CodingPlanMatrixView.swift",
    "apps/macos/Sources/BruceApp/Settings/ModelPricing/ModelRateTableView.swift",
    "apps/macos/Sources/BruceApp/Settings/ModelPricing/ModelPricingSheets.swift",
  ];
  const retired = [
    "ModelPricingCalibrationSheet",
    "pricingOverrides",
    "已人工校准",
    "全部重置为基准",
    "留空按 10% 折算",
  ];
  for (const file of pricingFiles) {
    const src = read(file);
    for (const token of retired) {
      assert.ok(!src.includes(token), `${file} 不应残留已退役手动校准符号/文案: ${token}`);
    }
  }
});

test("UT-settings_copy-006: macOS 基础配置页 2×2 Bento 去噪与授权隐私侧栏收敛契约 (C293)", () => {
  const categorySrc = read("apps/macos/Sources/BruceAppCore/SettingsCategory.swift");
  assert.ok(!categorySrc.includes("case .consent"), "macOS 侧栏分类不应保留独立 .consent");
  assert.ok(!categorySrc.includes('"授权与隐私"'), "macOS 侧栏分类标题不应保留独立「授权与隐私」");

  const generalSrc = read("apps/macos/Sources/BruceApp/SettingsView+GeneralPane.swift");
  assert.ok(generalSrc.includes('bentoCaptionBar("外观")'), "基础配置页上排左卡应为「外观」");
  assert.ok(generalSrc.includes('bentoCaptionBar("菜单栏")'), "基础配置页上排右卡应为「菜单栏」");
  assert.ok(generalSrc.includes('bentoCaptionBar("运行与快捷键")'), "基础配置页下排左卡应为「运行与快捷键」");
  assert.ok(generalSrc.includes('bentoCaptionBar("授权与隐私")'), "基础配置页下排右卡应为「授权与隐私」");
  assert.ok(!generalSrc.includes("ExternalKeychainSourceManagerView"), "外部 CLI 来源应已内联，不再弹出旧管理 sheet");

  const menuBarSrc = read("apps/macos/Sources/BruceApp/SettingsView+MenuBarMetrics.swift");
  for (const noisy of ['"菜单栏实时预览"', '"已选指标"', '"待选指标"', '"已达到 3 项展示上限"', '"#\\(order)"']) {
    assert.ok(!menuBarSrc.includes(noisy), `菜单栏指标卡片不应残留冗余次要标签: ${noisy}`);
  }

  const hotkeySrc = read("apps/macos/Sources/BruceApp/GlobalHotkeyRecorder.swift");
  assert.ok(!hotkeySrc.includes("按快捷键后立即生效"), "全局快捷键录制胶囊不应残留冗余副标题");
});

test("UT-settings_copy-007: macOS 侧栏 S3、分类重排与系统维护 Bento 布局去噪契约 (C307)", () => {
  const categorySrc = read("apps/macos/Sources/BruceAppCore/SettingsCategory.swift");
  assert.ok(
    categorySrc.includes("case general, subscription, agentUsage, modelPricing, requestLog, maintenance"),
    "分类顺序应为基础配置 → 订阅服务 → 模型用量 → 模型计费 → 请求日志 → 系统维护"
  );
  assert.ok(categorySrc.includes('case .general: return "基础配置"'), "「通用」应更名为「基础配置」");
  assert.ok(categorySrc.includes('case .maintenance: return "系统维护"'), "「维护」应改为四字标题「系统维护」");

  const welcome = read("apps/macos/Sources/BruceApp/WelcomeOnboardingView.swift");
  assert.ok(!welcome.includes("设置 → 通用"), "引导界面不得残留旧「通用」名称");

  const sidebarSrc = read("apps/macos/Sources/BruceApp/SettingsView+Sidebar.swift");
  assert.ok(!sidebarSrc.includes(".frame(width: 3)"), "侧栏不得残留左缘 3pt 蓝色高亮竖线");
  assert.ok(!sidebarSrc.includes("navSelected"), "侧栏选中态不得回退旧 navSelected 浅底");
  for (const token of ["navActiveFill", "navActiveBorder", "navActiveText", "navText", "navIcon"]) {
    assert.ok(sidebarSrc.includes(token), `侧栏应使用 S3 风格 token: ${token}`);
  }

  const chromeSrc = read("apps/macos/Sources/BruceApp/Settings/FluentSettingsChrome.swift");
  assert.ok(chromeSrc.includes('light: Color(hex: "474E58")'), "侧栏浅色未选中文字应加深为 #474E58");
  assert.ok(chromeSrc.includes('light: Color(hex: "007AFF").opacity(0.10)'), "Apple 原生克制浅色选中底应为 accent 10% 淡底");
  assert.ok(chromeSrc.includes('light: Color(hex: "007AFF").opacity(0.24)'), "Apple 原生克制浅色选中描边应为 accent 24%");
  assert.ok(chromeSrc.includes("struct FluentCardSlot"), "应提供维护页底部常驻状态槽组件");

  const maintenanceSrc = read("apps/macos/Sources/BruceApp/SettingsView+MaintenancePane.swift");
  assert.ok(
    maintenanceSrc.includes("Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 16)"),
    "系统维护页应使用 2×2 Bento Grid"
  );
  for (const caption of ["软件更新", "模型价格表", "数据", "诊断"]) {
    assert.ok(maintenanceSrc.includes(`maintenanceCell("${caption}")`), `系统维护页应包含分组标题 ${caption}`);
  }
  assert.ok(maintenanceSrc.includes("仅删除快照缓存") && maintenanceSrc.includes("不含凭证与业务数据"), "安全约束必须保留为卡片底注");
  assert.ok(!maintenanceSrc.includes('sub: "仅删除快照缓存"'), "安全约束不再作为行内副标题");
  assert.ok(!maintenanceSrc.includes('sub: "不含凭证与业务数据"'), "安全约束不再作为行内副标题");
  assert.ok(!maintenanceSrc.includes("paneCaption(UpdateCopy.caption)"), "软件更新分组不再使用旧单列 paneCaption");
  assert.ok(!maintenanceSrc.includes("paneCaption(PricingCopy.caption)"), "模型价格表分组不再使用旧单列 paneCaption");

  const updateSrc = read("apps/macos/Sources/BruceApp/Settings/SoftwareUpdateCard.swift");
  assert.ok(!updateSrc.includes("sub: UpdateCopy.autoCheckSubtitle"), "自动检查更新行不得保留行内副标题");
  assert.ok(!updateSrc.includes("sub: UpdatePresentation.lastCheckSubtitle"), "检查更新行不得保留行内副标题");
  assert.ok(updateSrc.includes(".help(UpdateCopy.autoCheckSubtitle)"), "24 小时周期应移入 hover tooltip");
  assert.ok(updateSrc.includes("FluentCardSlot"), "软件更新卡应使用常驻底部状态槽");

  const pricingSrc = read("apps/macos/Sources/BruceApp/Settings/PricingCatalogSyncCard.swift");
  assert.ok(!pricingSrc.includes("sub: PricingCopy.autoSyncSubtitle"), "自动同步价格表行不得保留行内副标题");
  assert.ok(!pricingSrc.includes("sub: PricingCatalogPresentation.currentCatalogSubtitle"), "当前价格表行不得保留行内副标题");
  assert.ok(!pricingSrc.includes("sub: PricingCatalogPresentation.lastSyncSubtitle"), "同步价格表行不得保留行内副标题");
  assert.ok(pricingSrc.includes(".help(PricingCopy.autoSyncSubtitle)"), "24 小时同步周期应移入 hover tooltip");
  assert.ok(pricingSrc.includes("FluentCardSlot"), "模型价格表卡应使用常驻底部状态槽");
  const fixedWidthCount = pricingSrc.split(".fixedSize(horizontal: true, vertical: false)").length - 1;
  assert.ok(fixedWidthCount >= 3, "同步更新/恢复内置按钮与当前价格表日期应固定单行固有宽度，防止半宽卡内被压缩换行");
});

test("UT-settings_copy-008: macOS Agent 表现主从详情双栏与去噪契约 (C309)", () => {
  const src = read("apps/macos/Sources/BruceApp/Settings/AgentComparisonMatrixCard.swift");
  const workbench = read("apps/macos/Sources/BruceApp/Settings/AgentUsageWorkbenchView.swift");

  // 主从固定高度双栏与单选回退
  assert.ok(src.includes("private static let masterWidth: CGFloat = 232"), "左主选择列表宽度应为 232pt");
  assert.ok(src.includes("private static let bodyHeight: CGFloat = 252"), "主从主体高度应固定为 252pt 防伸缩抖动");
  assert.ok(src.includes("masterDetailBody") && src.includes("detailPane(current)"), "应为左主列表 + 右常驻详情板结构");
  assert.ok(src.includes("selectedAgentID") && src.includes("return agents.first"), "单选状态在选中项消失时应回退首个 Agent");
  assert.ok(src.includes("SettingsDemoTokens.railSelected"), "选中行应使用 railSelected 浅底（无左竖线）");

  // 品牌徽章仍为 18pt 无框规格（Agent + 模型两处）
  const badgeCalls = src.split("AgentBrandBadge(").length - 1;
  assert.ok(badgeCalls === 2, "应只有 Agent 行与模型行两处品牌徽章调用");
  assert.ok(src.split("size: AgentBrandBadge.configurationSize").length - 1 === 2, "两处徽章均须为 18pt configurationSize");
  assert.ok(src.split("frameless: true").length - 1 === 2, "两处徽章均须 frameless");

  // 已退役的次要标签、胶囊、手风琴与 chip 壳不得回归
  const retired = [
    "\(agents.count)",
    "个活跃",
    "Self.displayStatus",
    "stackedProportionBar",
    "expandedAgentIDs",
    "FlowLayout",
    "chevron.down.circle",
    "chevron.up.circle",
    "📁",
    "⚡️",
    "今日 Top 工程:",
    "主要消耗模型:"
  ];
  const codeOnly = src.split("\n").map(line => line.replace(/\/\/.*$/, "")).join("\n");
  for (const token of retired) {
    assert.ok(!codeOnly.includes(token), "Agent 表现代码不应残留已清理标签/胶囊/下钻结构: " + token);
  }
  assert.ok(!codeOnly.includes("Text(note)"), "agent.note 不得作为行内副标题 Text 渲染");

  // 异常状态保留 T26 历史文案与数据跳过告警（均不带胶囊底色）
  assert.ok(src.includes('Text("历史")'), "history 状态须保留「历史」文案（T26）");
  assert.ok(src.includes("hasDataLossNote") && src.includes("SettingsDemoTokens.warn"), "数据跳过/损坏 note 应以琥珀圆点提示");
  assert.ok(src.includes("!projects.isEmpty") && src.includes("agent.topProjects"), "工程区仅在 topProjects 非空时渲染");

  // 空态文案与挂载签名不变
  assert.ok(src.includes("暂无活跃 Agent 消耗数据"), "空态文案不得丢失");
  assert.ok(workbench.includes("AgentComparisonMatrixCard(agents: snapshot.agents)"), "工作台挂载签名不应改变");
});

test("UT-settings_copy-009: Agent 表现左栏极细悬浮滚动条与滚轮路由契约 (C309 返工)", () => {
  const card = read("apps/macos/Sources/BruceApp/Settings/AgentComparisonMatrixCard.swift");
  const shared = read("apps/macos/Sources/BruceApp/Settings/SlimOverlayScrollSupport.swift");
  const sibling = read("apps/macos/Sources/BruceApp/Settings/CanonicalModelAnalyticsCard.swift");
  assert.ok(shared.includes("scrollView.scrollerStyle = .overlay"), "桥接必须切 overlay scrollerStyle 消除 legacy 占位");
  assert.ok(shared.includes("scrollView.hasVerticalScroller = false"), "桥接必须永久关闭原生垂直滚动条");
  assert.ok(shared.includes("width: 3.5, height: thumbHeight"), "悬浮滑块必须为 3.5pt 极细胶囊");
  assert.ok(shared.includes("shouldShow ? 1 : 0") && shared.includes("isHostHovered || isDragging"), "滑块默认隐藏，仅悬停或拖拽时显示");
  assert.ok(shared.includes("scrollView?.scrollWheel(with: event)"), "滚轮转发必须调用原生 NSScrollView.scrollWheel");
  assert.ok(card.includes("SlimOverlayScrollBridge("), "Agent 表现左栏必须挂载极细滚动桥接");
  assert.ok(card.includes("SlimOverlayScrollbar("), "Agent 表现左栏必须挂载悬浮极细滚动条");
  assert.ok(card.includes("SlimOverlayScrollController()"), "Agent 表现必须持有极细滚动控制器");
  assert.ok(card.includes("addLocalMonitorForEvents(matching: .scrollWheel)"), "必须安装本地滚轮监听器做左栏滚轮路由");
  assert.ok(card.includes("NSEvent.removeMonitor(monitor)"), "视图消失时必须移除本地滚轮监听防泄漏");
  assert.ok(card.includes("guard controller.metrics.isScrollable else { return false }"), "仅当左列表可滚动时才拦截滚轮，列表装得下时放行页面滚动");
  assert.ok(card.includes("event.modifierFlags.contains(.command)"), "修饰键滚轮不得被吞掉");
  assert.ok(card.includes("motionSuppressed"), "滚动条显隐必须遵守 motionSuppressed");
  assert.ok(!sibling.includes("private final class SlimRankingScrollController"), "排行卡应复用共享控制器而非私有重复类");
  assert.ok(sibling.includes("SlimOverlayScrollBridge(") && sibling.includes("SlimOverlayScrollbar("), "排行卡应继续使用共享细滚动条组件");
});

test("UT-settings_copy-010: Agent 表现方案 D 模型份额顶条与纯文字类型行契约 (C309)", () => {
  const src = read("apps/macos/Sources/BruceApp/Settings/AgentComparisonMatrixCard.swift");
  const codeOnly = src.split("\n").map(line => line.replace(/\/\/.*$/, "")).join("\n");
  assert.ok(src.includes("modelShareBar(models)"), "右详情板必须调用模型份额堆叠条 modelShareBar");
  assert.ok(src.includes("hoveredModelKey"), "必须维护 hoveredModelKey 实现色段与模型行联动高亮");
  assert.ok(src.split("hoveredModelKey").length - 1 >= 5, "色段与模型行双向悬停绑定必须同时存在");
  assert.ok(src.includes("tokenTypeSummaryLine(agent)"), "必须保留纯文字 Token 类型汇总行");
  const q = String.fromCharCode(34);
  for (const label of ['输入', '输出', '缓存']) {
    assert.ok(src.includes('Text(' + q + label + q + ')'), '纯文字类型行缺少 Text 标签: ' + label);
  }
  for (const retired of ["swatchItem(", "ioCompositionBar(", "inputColor", "cacheColor"]) {
    assert.ok(!codeOnly.includes(retired), "不应残留色块图例或旧类型色条代码: " + retired);
  }
  assert.ok(src.includes("private static let bodyHeight: CGFloat = 252"), "主体固定高度 252pt 不得改变");
  assert.ok(src.split("size: AgentBrandBadge.configurationSize").length - 1 === 2, "两处徽章仍为 18pt configurationSize");
});

test("UT-settings_copy-011: 模型用量排行卡标题改为「用量排行」且统一跟随顶部时间切片 (C332)", () => {
  const card = read("apps/macos/Sources/BruceApp/Settings/CanonicalModelAnalyticsCard.swift");
  const workbench = read("apps/macos/Sources/BruceApp/Settings/AgentUsageWorkbenchView.swift");
  const analytics = read("apps/macos/Sources/BruceAppCore/WorkbenchAnalytics.swift");
  const appModel = read("apps/macos/Sources/BruceAppCore/AppModel.swift");

  assert.ok(card.includes('Text("用量排行")'), "排行卡标题必须为「用量排行」");
  assert.ok(!card.includes('Text("模型用量排行")'), "排行卡不得残留旧标题「模型用量排行」");
  assert.ok(!card.includes("FluentSegmentedPicker"), "排行卡顶栏不得保留独立周期分段选择器");
  assert.ok(!card.includes("rankingPeriod"), "排行卡不得残留 rankingPeriod 绑定");
  assert.ok(card.includes(".frame(height: 24)"), "排行卡须保持 24pt 单行顶栏与左侧时序趋势齐平");

  assert.ok(workbench.includes("canonicalModels: snapshot.models"), "工作台须将顶部时间切片 snapshot.models 传入排行卡");
  assert.ok(!workbench.includes("rankingPeriod") && !workbench.includes("analyticsModelRanking"), "工作台不得残留独立周期状态或调用");
  assert.ok(!analytics.includes("WorkbenchModelRankingPeriod") && !analytics.includes("func modelRanking("), "WorkbenchAnalytics 不得残留废弃的独立周期排行接口");
  assert.ok(!appModel.includes("analyticsModelRanking"), "AppModel 不得残留废弃的 analyticsModelRanking 接口");
});

test("UT-settings_copy-012: 设置中心 Apple 原生克制视觉、扁平导航与 2/3A/3B/3C/4B 细节契约 (C344)", () => {
  const chrome = read("apps/macos/Sources/BruceApp/Settings/FluentSettingsChrome.swift");
  const sidebar = read("apps/macos/Sources/BruceApp/SettingsView+Sidebar.swift");
  const subPane = read("apps/macos/Sources/BruceApp/SettingsView+SubscriptionPane.swift");
  const workbench = read("apps/macos/Sources/BruceApp/Settings/AgentUsageWorkbenchView.swift");
  const reqLog = read("apps/macos/Sources/BruceApp/Settings/RequestLogView.swift");
  const general = read("apps/macos/Sources/BruceApp/SettingsView+GeneralPane.swift");

  assert.ok(chrome.includes("static let radiusCard: CGFloat = 12"), "方案 C 卡片圆角应为 12pt");
  assert.ok(chrome.includes("static let radiusControl: CGFloat = 8"), "方案 C 控件圆角应为 8pt");
  assert.ok(chrome.includes("matchedGeometryEffect(id: \"segThumb\""), "Emil 动效：分段器应使用 matchedGeometryEffect 滑动浮岛");
  assert.ok(chrome.includes("0.96 : 1.0"), "Emil 动效：按钮应支持按压 0.96 微缩");
  assert.ok(chrome.includes("var pulsing: Bool = false"), "4B 脉冲：FluentStatusDot 应支持 pulsing 参数");

  assert.ok(sidebar.includes("sidebarTopActionBar") && sidebar.includes("sidebarSubscriptionList") && sidebar.includes("sidebarBottomNavigation"), "侧栏应采用顶部固定操作+中间订阅滚动+底部 5 项系统导航三段结构");
  assert.ok(sidebar.includes("SidebarScrollFadeHost") && sidebar.includes("SlimOverlayScrollbar("), "多服务列表应具备边缘渐隐遮罩与悬浮细滚动条");
  assert.ok(!sidebar.includes("TextField("), "左侧多服务列表不得出现搜索框");
  assert.ok(!sidebar.includes("accounts.count > 1"), "左侧订阅列表状态点旁不得显示多账号数量");
  assert.ok(sidebar.includes(".padding(.top, 12)"), "底部版本号与系统导航项之间应留足 12pt 间距");
  assert.ok(!subPane.includes("private var subscriptionLeftRail"), "订阅页不得残留旧二级左栏嵌套");
  assert.ok(subPane.includes("accountQuotaWindowColumns(") && subPane.includes("accountDualPoolQuotaColumns("), "3A 无嵌套细线分栏：订阅账号卡应采用独立 12pt 卡片 + 细线分栏进度条额度区");

  assert.ok(workbench.includes("AsymmetricKPIStripLayout(heroWeight: 1.45"), "3B 非对称主次 KPI 应使用 1.45× 权重布局");
  assert.ok(workbench.includes("pulsing: !hasIssues"), "4B 脉冲：会话来源就绪点应启用脉冲态");
  assert.ok(reqLog.includes("NSPasteboard.general.setString") && !reqLog.includes("TokenCompositionMiniBar"), "3C：请求日志行应保留悬停复制模型名且不含模型名下彩色微条");
  assert.ok(general.includes('Image(systemName: "info.circle")') && !general.includes('Text("i")'), "基础配置授权说明应使用标准 info.circle 图标");
});

test("UT-settings_copy-013: 方案 C 紧凑圆角开关与侧栏正常态无绿点契约 (C345)", () => {
  const chrome = read("apps/macos/Sources/BruceApp/Settings/FluentSettingsChrome.swift");
  const sidebar = read("apps/macos/Sources/BruceApp/SettingsView+Sidebar.swift");
  const general = read("apps/macos/Sources/BruceApp/SettingsView+GeneralPane.swift");
  const updateCard = read("apps/macos/Sources/BruceApp/Settings/SoftwareUpdateCard.swift");
  const pricingCard = read("apps/macos/Sources/BruceApp/Settings/PricingCatalogSyncCard.swift");
  const welcome = read("apps/macos/Sources/BruceApp/WelcomeOnboardingView.swift");

  // 1. FluentSwitchToggleStyle 规格与同心圆角、动效门控
  assert.ok(chrome.includes("struct FluentSwitchToggleStyle: ToggleStyle"), "应定义自定义 FluentSwitchToggleStyle");
  assert.ok(chrome.includes("func fluentSwitch() -> some View"), "View 应提供 fluentSwitch() 便捷扩展");
  assert.ok(
    chrome.includes("static let trackWidth: CGFloat = 34")
      && chrome.includes("static let trackHeight: CGFloat = 19")
      && chrome.includes("static let trackCornerRadius: CGFloat = 6")
      && chrome.includes("static let inset: CGFloat = 2.5")
      && chrome.includes("static let knobWidth: CGFloat = 15")
      && chrome.includes("static let knobHeight: CGFloat = 14")
      && chrome.includes("static let knobCornerRadius: CGFloat = 3.5"),
    "方案 C 开关须保持 34×19pt 紧凑规格与 6pt/3.5pt 同心圆角"
  );
  assert.ok(
    chrome.includes("switchTrackActiveBorder") && chrome.includes("switchKnobOff") && chrome.includes("switchNotchOff"),
    "方案 C 开关应使用明暗自适应令牌"
  );
  assert.ok(
    chrome.includes("0.95 : 1.0") && chrome.includes("motionSuppressed ? nil : .spring("),
    "方案 C 开关须支持按压微缩且严守 motionSuppressed"
  );

  // 2. 设置中心全部 5 处与首次引导 2 处均切换为 fluentSwitch，不得残留 .toggleStyle(.switch)
  for (const [name, src] of [
    ["SettingsView+GeneralPane", general],
    ["SoftwareUpdateCard", updateCard],
    ["PricingCatalogSyncCard", pricingCard],
    ["WelcomeOnboardingView", welcome],
  ]) {
    assert.ok(!src.includes(".toggleStyle(.switch)"), `${name} 不得残留系统原生 .toggleStyle(.switch)`);
    assert.ok(src.includes(".fluentSwitch()"), `${name} 应接入 .fluentSwitch()`);
  }

  // 3. 侧栏订阅列表正常状态不渲染绿点，问题/未配置状态仍保留
  const providerRowStart = sidebar.indexOf("private func sidebarProviderRow(");
  const providerRowEnd = sidebar.indexOf("// MARK: - 底部锚定区", providerRowStart);
  const providerRow = sidebar.slice(providerRowStart, providerRowEnd);
  assert.ok(providerRow.includes("FluentStatusDot.Level?"), "侧栏订阅行 dotLevel 应为可选类型以支持正常态静默");
  assert.ok(providerRow.includes("if let dotLevel"), "侧栏订阅行应仅在存在问题/未配置状态时渲染 FluentStatusDot");
  assert.ok(!providerRow.includes("? .warn : .ok") && !providerRow.includes("pulsing: dotLevel == .ok"), "侧栏订阅行正常态不得渲染绿点或脉冲");
  assert.ok(providerRow.includes("egress.isFailed || hasWarn"), "出口失败或账号异常/凭据阻断仍须保留问题态圆点");
});

test("UT-settings_copy-014: 订阅导入与本机扫描契约仅保留官方 CLI 与纯 Agent 会话源 (C346)", () => {
  const general = read("apps/macos/Sources/BruceApp/SettingsView+GeneralPane.swift");
  const sheet = read("apps/macos/Sources/BruceApp/Settings/ProviderConfigSheet.swift");
  const fields = read("apps/macos/Sources/BruceApp/Settings/SubscriptionAccountFields.swift");
  const welcome = read("apps/macos/Sources/BruceApp/WelcomeOnboardingView.swift");
  const scanner = read("apps/macos/Sources/BruceOnboardingCore/LocalDependencyScanner.swift");
  const models = read("apps/macos/Sources/BruceOnboardingCore/CodexCredentialModels.swift");

  assert.ok(general.includes('"只读扫描本机会话目录"'), "基础配置授权文案应仅声明只读扫描本机会话目录");
  assert.ok(!general.includes("只读扫描本机会话目录与"), "基础配置授权文案不得附带外部工具数据库描述");
  assert.ok(
    sheet.includes("仅删除 Bruce 本地保存的该账号凭证，不会修改 CLI 或第三方服务上的账号。"),
    "移除账号确认语应保持面向 CLI 与第三方服务的准确表述"
  );
  assert.ok(!fields.includes("onImportRequest"), "添加账号表单不应保留第三方导入确认回调");
  assert.ok(fields.includes("coordinator.codexCLIAuthFileExists()"), "Codex 官方 CLI 本机导入入口应保留");
  assert.ok(fields.includes("coordinator.importClaudeFromLocal"), "Claude 官方 CLI 本机导入入口应保留");
  assert.ok(fields.includes("coordinator.importGrokFromLocal"), "Grok 官方 CLI 本机导入入口应保留");
  assert.ok(welcome.includes('id: "codex-cli"') && welcome.includes('id: "claude-local"') && welcome.includes('id: "grok-local"'), "欢迎向导应保留官方 CLI 本机快导");
  assert.ok(!welcome.includes("volcengine-cc") && !welcome.includes("codex-cc"), "欢迎向导不应保留已移除的第三方导入项");
  assert.ok(!scanner.includes("sqliteDatabases") && !scanner.includes("SQLiteSchemaProbe"), "本机扫描器不应残留外部 SQLite schema 探测死代码");
  assert.ok(models.includes("case Bruce") && models.includes("case localDiscovery"), "CodexCredentialOrigin 应仅包含 Bruce 与 localDiscovery");
});
