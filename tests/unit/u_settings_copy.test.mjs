// C281: 设置中心双端文案消噪回归防护。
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

const WIN_SETTINGS = [
  "apps/win/src/settings.html",
  "apps/win/src/settings-state.js",
  "apps/win/src/settings-maintenance.js",
  "apps/win/src/settings-workbench.js",
  "apps/win/src/settings-pricing.js",
  "apps/win/src/settings-requestlog.js",
  "apps/win/src/settings-subscription.js",
  "apps/win/src/settings-egress.js",
  "apps/win/src/update-presentation.js",
  "apps/win/src/pricing-presentation.js",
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
  "鼠标悬停任务栏托盘图标时，弹出 420px",
  "setting-tray-hover-preview-state",
  "syncToggleState",
  'id="crumb"',
  "crumb: \"设置 /",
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
  "Windows 侧导出写入 %APPDATA%",
  "启动 30 秒后静默检查一次",
  "启动 30 秒后静默同步一次",
];

test("UT-settings_copy-001: 双端设置源码不再含已清理的冗余文案", () => {
  const violations = [];
  for (const file of [...MAC_SETTINGS, ...WIN_SETTINGS]) {
    const source = read(file);
    for (const phrase of FORBIDDEN_COPY) {
      if (source.includes(phrase)) violations.push(`${file}: ${phrase}`);
    }
  }
  assert.deepEqual(violations, [], `删除/压缩后的文案不得回归:\n${violations.join("\n")}`);
});

test("UT-settings_copy-002: 双端设置源码保留清理后关键短文案", () => {
  const expectations = [
    [
      "apps/macos/Sources/BruceApp/SettingsView+GeneralPane.swift",
      [
        "订阅额度最快 3 分钟查询一次",
        "仅读取已开启来源，不保存凭证",
        "⌘1 用量 · ⌘2 订阅 · ⌘3 Agent 用量",
        "只读扫描本机会话目录与 CC Switch 数据库",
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
    ["apps/win/src/settings-maintenance.js", ["订阅额度最快 3 分钟查询一次", "Ctrl+1 用量 · Ctrl+2 订阅 · Ctrl+3 Agent 用量", "仅删除快照缓存", "不含凭证与业务数据", "只读扫描本机会话目录与 CC Switch 数据库"]],
    ["apps/win/src/settings-pricing.js", ["今日费用预估", "单价单位：USD / 1M Tokens", "留空按 10% 折算", "费用预估"]],
    ["apps/win/src/settings-requestlog.js", ["本机会话日志 · 保留 30 天", "intro.title = \"只读本机请求台账"]],
    ["apps/win/src/settings-egress.js", ["受保护服务须通过出口校验后才能查额。", "intro.title = \"保护受管订阅"]],
    ["apps/win/src/settings-workbench.js", ["仅本机分析"]],
    ["apps/win/src/update-presentation.js", ["每 24 小时检查一次"]],
    ["apps/win/src/pricing-presentation.js", ["每 24 小时同步一次"]],
  ];
  for (const [file, required] of expectations) {
    const source = read(file);
    for (const phrase of required) {
      assert.ok(source.includes(phrase), `${file} 缺少清理后短文案: ${phrase}`);
    }
  }
});

test("UT-settings_copy-003: 双端共享文案 fixture 与新文案对齐", () => {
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

  const subSrc = read("apps/macos/Sources/BruceApp/SettingsView+SubscriptionPane.swift");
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

test("UT-settings_copy-006: macOS 通用页 2×2 Bento 去噪与授权隐私侧栏收敛契约 (C293)", () => {
  const categorySrc = read("apps/macos/Sources/BruceAppCore/SettingsCategory.swift");
  assert.ok(!categorySrc.includes("case .consent"), "macOS 侧栏分类不应保留独立 .consent");
  assert.ok(!categorySrc.includes('"授权与隐私"'), "macOS 侧栏分类标题不应保留独立「授权与隐私」");

  const generalSrc = read("apps/macos/Sources/BruceApp/SettingsView+GeneralPane.swift");
  assert.ok(generalSrc.includes('bentoCaptionBar("外观")'), "通用页上排左卡应为「外观」");
  assert.ok(generalSrc.includes('bentoCaptionBar("菜单栏")'), "通用页上排右卡应为「菜单栏」");
  assert.ok(generalSrc.includes('bentoCaptionBar("运行与快捷键")'), "通用页下排左卡应为「运行与快捷键」");
  assert.ok(generalSrc.includes('bentoCaptionBar("授权与隐私")'), "通用页下排右卡应为「授权与隐私」");
  assert.ok(!generalSrc.includes("ExternalKeychainSourceManagerView"), "外部 CLI 来源应已内联，不再弹出旧管理 sheet");

  const menuBarSrc = read("apps/macos/Sources/BruceApp/SettingsView+MenuBarMetrics.swift");
  for (const noisy of ['"菜单栏实时预览"', '"已选指标"', '"待选指标"', '"已达到 3 项展示上限"', '"#\\(order)"']) {
    assert.ok(!menuBarSrc.includes(noisy), `菜单栏指标卡片不应残留冗余次要标签: ${noisy}`);
  }

  const hotkeySrc = read("apps/macos/Sources/BruceApp/GlobalHotkeyRecorder.swift");
  assert.ok(!hotkeySrc.includes("按快捷键后立即生效"), "全局快捷键录制胶囊不应残留冗余副标题");
});
