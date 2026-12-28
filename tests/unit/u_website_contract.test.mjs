// @managed-by: test-anything
// @module: website_contract
// @type: unit_test
// @cases_doc: tests/docs/cases/u_website_contract_cases.md
import test from "node:test";
import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import vm from "node:vm";

const here = dirname(fileURLToPath(import.meta.url));
const repoRoot = join(here, "..", "..");
const local = JSON.parse(
  readFileSync(join(here, "..", "fixtures", "website_contract_fixtures.json"), "utf8")
);
const siteRoot = join(repoRoot, local.site_root);

const context = { window: {} };
vm.createContext(context);
vm.runInContext(readFileSync(join(siteRoot, "js", "data.js"), "utf8"), context);
const data = context.window.BRUCE_DATA;

// @case: UT-website_contract-001
// @feature: FP-website_contract-01
// @scenario: normal
test("UT-website_contract-001: 官网 11 类本地会话与 14 家云端订阅数据源及图标完整", () => {
  // Arrange
  const agents = data.sources.agents;
  const providers = data.sources.providers;
  // Act + Assert
  assert.ok(data, "BRUCE_DATA 应挂载到 window");
  assert.equal(agents.length, local.expected_agent_sources, "应覆盖全部本机会话源");
  assert.equal(providers.length, local.expected_provider_sources, "应覆盖全部云端订阅源");

  for (const row of [...agents, ...providers]) {
    assert.ok(row.name && row.tag, `${row.name} 应同时声明名称与路径/窗口说明标签`);
    if (row.icon) {
      assert.ok(
        existsSync(join(siteRoot, "assets", "provider-icons", `${row.icon}.svg`)),
        `缺少 provider 图标: ${row.icon}.svg`
      );
    }
    if (row.image) {
      assert.ok(
        existsSync(join(siteRoot, "assets", "agent-icons", `${row.image}.png`)),
        `缺少 agent 位图: ${row.image}.png`
      );
    }
    if (row.logo) {
      assert.ok(
        existsSync(join(siteRoot, "assets", "agent-icons", `${row.logo}.svg`)),
        `缺少 agent 矢量图标: ${row.logo}.svg`
      );
    }
  }
  const codebuddy = providers.find((row) => row.name === "CodeBuddy");
  assert.ok(codebuddy, "数据源名录应包含 CodeBuddy");
  assert.equal(codebuddy.icon, local.codebuddy_provider_source.icon);
  assert.equal(codebuddy.tag, local.codebuddy_provider_source.tag);
});

// @case: UT-website_contract-002
// @feature: FP-website_contract-02
// @scenario: boundary
test("UT-website_contract-002: 官网 HTML 保留构建占位符、关键锚点且无自指套话", () => {
  // Arrange
  const html = readFileSync(join(siteRoot, "index.html"), "utf8");
  // Act + Assert
  for (const token of local.required_placeholders) {
    assert.ok(html.includes(token), `index.html 应保留构建占位符 ${token}`);
  }
  for (const id of local.required_anchor_ids) {
    assert.ok(html.includes(`id="${id}"`), `index.html 缺少关键锚点 ${id}`);
  }
  for (const stalePhrase of local.forbidden_phrases) {
    assert.ok(!html.includes(stalePhrase), `index.html 不应残留套话或元说明: ${stalePhrase}`);
  }
  assert.ok(!html.includes("deck-switcher__btn") && !html.includes("data-focus-theme"), "首屏不应再渲染三个底部材质切换按钮");
});

// @case: UT-website_contract-003
// @feature: FP-website_contract-03
// @scenario: normal
test("UT-website_contract-003: 面板热力图图例与分析工作台保持原生克制，无硬编码色块或装饰 Emoji", () => {
  // Arrange
  const panelJs = readFileSync(join(siteRoot, "js", "panel.js"), "utf8");
  const analysisJs = readFileSync(join(siteRoot, "js", "analysis.js"), "utf8");
  const egressJs = readFileSync(join(siteRoot, "js", "egress.js"), "utf8");
  // Act + Assert
  assert.ok(!panelJs.includes("levelColor("), "panel.js 热力图图例应交由 CSS 主题变量控制，不应行内写死绿色");
  assert.ok(panelJs.includes("orbitGaugeSvg"), "panel.js 应提供按源码常数绘制的 22pt 配额环渲染");

  for (const noisyEmoji of local.forbidden_emojis) {
    assert.ok(!analysisJs.includes(noisyEmoji), `analysis.js 不应包含装饰性 Emoji ${noisyEmoji}`);
    assert.ok(!egressJs.includes(noisyEmoji), `egress.js 不应包含装饰性 Emoji ${noisyEmoji}`);
  }
});

// @case: UT-website_contract-004
// @feature: FP-website_contract-04
// @scenario: boundary
test("UT-website_contract-004: 看板、出口保护与分析工作台使用连续过渡与持久骨架，并强制开启动效", () => {
  // Arrange
  const baseCss = readFileSync(join(siteRoot, "css", "base.css"), "utf8");
  const siteCss = readFileSync(join(siteRoot, "css", "site.css"), "utf8");
  const panelCss = readFileSync(join(siteRoot, "css", "panel.css"), "utf8");
  const settingsCss = readFileSync(join(siteRoot, "css", "settings.css"), "utf8");
  const panelJs = readFileSync(join(siteRoot, "js", "panel.js"), "utf8");
  const siteJs = readFileSync(join(siteRoot, "js", "site.js"), "utf8");
  const egressJs = readFileSync(join(siteRoot, "js", "egress.js"), "utf8");
  const analysisJs = readFileSync(join(siteRoot, "js", "analysis.js"), "utf8");

  // Act + Assert
  const fileContents = new Map([
    ["css/base.css", baseCss],
    ["css/site.css", siteCss],
    ["css/panel.css", panelCss],
    ["css/settings.css", settingsCss],
    ["js/panel.js", panelJs],
    ["js/site.js", siteJs],
    ["js/egress.js", egressJs],
    ["js/analysis.js", analysisJs],
  ]);
  for (const [relative, tokens] of Object.entries(local.required_file_tokens)) {
    const content = fileContents.get(relative);
    assert.ok(content !== undefined, `缺少待检文件: ${relative}`);
    for (const token of tokens) {
      assert.ok(content.includes(token), `${relative} 缺少连续过渡/持久骨架标记: ${token}`);
    }
  }
  for (const [name, content] of fileContents) {
    assert.ok(!content.includes("prefers-reduced-motion"), `${name} 不应包含 prefers-reduced-motion 降级规则，确保关闭系统动画的机器也能强制播放官网动效`);
    assert.ok(!content.includes("reduceMq"), `${name} 不应通过 reduceMq 跳过动画效果`);
  }

  assert.ok(!panelJs.includes("syncSwitcher") && !siteCss.includes(".deck-switcher__btn"), "已移除首屏底部材质切换按钮及相关滑块/样式代码");
});

// @case: UT-website_contract-005
// @feature: FP-website_contract-05
// @scenario: normal
test("UT-website_contract-005: 顶栏右上角提供个人 GitHub Pages 图标链接", () => {
  // Arrange
  const html = readFileSync(join(siteRoot, "index.html"), "utf8");
  const start = html.indexOf('class="masthead__icon-link"');
  // Act + Assert
  assert.ok(start >= 0, "顶栏应包含 .masthead__icon-link 图标链接");
  const anchorStart = html.lastIndexOf("<a", start);
  const anchorEnd = html.indexOf("</a>", start);
  assert.ok(anchorStart >= 0 && anchorEnd > start, "图标链接应是完整的 <a> 元素");
  const anchor = html.slice(anchorStart, anchorEnd + 4);

  const escapedUrl = local.masthead_pages_url.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  assert.match(anchor, new RegExp(`href="${escapedUrl}"`), `图标链接应指向 ${local.masthead_pages_url}`);
  assert.match(anchor, /target="_blank"/, "图标链接应在新窗口打开");
  assert.match(anchor, /rel="noopener"/, "图标链接应带 rel=noopener");
  assert.match(anchor, /aria-label="访问 sivan 的 GitHub Pages/, "图标链接应有明确的 aria-label");
  assert.match(anchor, /<svg[\s\S]*<\/svg>/, "图标链接应以内联 SVG 呈现 GitHub 图形");

  const metaStart = html.indexOf('class="masthead__meta"');
  assert.ok(metaStart >= 0 && metaStart < start, "图标链接应位于顶栏右上角 .masthead__meta 内");
});

// @case: UT-website_contract-006
// @feature: FP-website_contract-06
// @scenario: boundary
test("UT-website_contract-006: 官网看板样张对齐 380pt 收窄比例体系（C275/C276）", () => {
  // Arrange
  const panelCss = readFileSync(join(siteRoot, "css", "panel.css"), "utf8");
  const siteCss = readFileSync(join(siteRoot, "css", "site.css"), "utf8");
  const panelJs = readFileSync(join(siteRoot, "js", "panel.js"), "utf8");
  const html = readFileSync(join(siteRoot, "index.html"), "utf8");
  const panelWidth = local.panel_width_px;
  const deckWidth = local.deck_width_px;

  // Act + Assert
  assert.match(panelCss, new RegExp(`\\.bruce-panel\\s*{[^}]*width:\\s*${panelWidth}px`), `面板固定宽应为 ${panelWidth}px（C275）`);
  assert.match(panelCss, /\.bp-card\s*{[^}]*padding:\s*11px 14px/, "卡片内距应为 11/14（C275）");
  assert.match(panelCss, /\.bp-heatmap__grid\s*{[^}]*repeat\(26, minmax\(0, 1fr\)\)/, "26 周热力图应自适应铺满内容宽");
  assert.match(panelCss, /grid-template-columns:\s*repeat\(3, 5px\)/, "14 日点阵应为 5px 方格（C275）");
  assert.match(panelCss, /gap:\s*1\.5px/, "14 日点阵间距应为 1.5px（C275）");
  assert.match(panelCss, /font-size:\s*44px;[\s\S]*?letter-spacing:\s*-0\.88px/, "Hero 数字应为 44px / -0.88px（C275）");
  assert.ok(!panelCss.includes("animation: bp-breathe"), "热力图不得残留呼吸循环（C213/C271 静态化）");

  assert.ok(panelJs.includes(`var DECK_W = ${deckWidth};`), `牌堆自然宽应为 ${deckWidth}（380 + 2×168）`);
  assert.ok(panelJs.includes("var total = 20;"), "订阅量条应为 20 段（C275）");
  assert.ok(panelJs.includes(`avail / ${panelWidth}`), `菜单栏与看板缩放基准应为 ${panelWidth}`);
  assert.ok(!panelJs.includes("avail / 440"), "不得残留 440pt 缩放基准");

  assert.ok(siteCss.includes(`width: ${deckWidth}px;`), `牌堆容器宽应为 ${deckWidth}px`);
  assert.ok(siteCss.includes(`width: ${panelWidth}px;`), `牌堆、菜单栏条与看板舞台应为 ${panelWidth}px`);
  assert.ok(!siteCss.includes("width: 440px;"), "不得残留 440px 面板宽度");

  assert.ok(html.includes(`${panelWidth}pt`), `页面元信息应写 ${panelWidth}pt`);
  assert.ok(!html.includes("440pt"), "页面不得残留 440pt 文案");
});

// @case: UT-website_contract-007
// @feature: FP-website_contract-07
// @scenario: normal
test("UT-website_contract-007: 官网 02 数据源计数口径与来源说明含 Ollama（C279）", () => {
  // Arrange
  const html = readFileSync(join(siteRoot, "index.html"), "utf8");
  const sourcesStart = html.indexOf('<section class="section" id="sources"');
  const sourcesEnd = html.indexOf("</section>", sourcesStart);
  assert.ok(
    sourcesStart >= 0 && sourcesEnd > sourcesStart,
    "index.html 应包含 02 数据源与隐私边界章节"
  );
  const sourcesHtml = html.slice(sourcesStart, sourcesEnd);

  // Act + Assert
  for (const token of local.page_count_tokens) {
    assert.ok(sourcesHtml.includes(token), `02 章应同步数据源计数口径: ${token}`);
  }
  for (const stale of local.stale_page_counts) {
    assert.ok(!sourcesHtml.includes(stale), `02 章不应残留旧计数: ${stale}`);
  }
  assert.ok(
    sourcesHtml.includes(local.section_02_ollama_description),
    "02 章云端订阅栏说明应补充 Ollama 每月额度与充值余额"
  );

  const ollama = data.sources.providers.find((row) => row.name === "Ollama");
  assert.ok(ollama, "数据源名录应包含 Ollama");
  assert.equal(ollama.icon, local.ollama_provider_source.icon);
  assert.equal(ollama.tag, local.ollama_provider_source.tag);
  assert.equal(
    data.subscriptions.sections.some((section) => section.id === "ollama"),
    false,
    "本次仅补充 02 章，不应改动订阅用量样例数据"
  );
});
