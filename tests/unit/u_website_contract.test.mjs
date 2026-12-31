// @managed-by: test-anything
// @module: website_contract
// @type: unit_test
// @cases_doc: tests/docs/cases/u_website_contract_cases.md
import test from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { cpSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { brotliDecompressSync } from "node:zlib";

const here = dirname(fileURLToPath(import.meta.url));
const repoRoot = join(here, "..", "..");
const local = JSON.parse(readFileSync(join(here, "..", "fixtures", "website_contract_fixtures.json"), "utf8"));
const siteRoot = join(repoRoot, local.site_root);
const read = (path) => readFileSync(join(siteRoot, path), "utf8");
const filesIn = (path) => readdirSync(join(siteRoot, path), { recursive: true, withFileTypes: true })
  .filter((entry) => entry.isFile())
  .map((entry) => join(entry.parentPath, entry.name));

const html = read("index.html");
const manifest = JSON.parse(read("assets/panel/manifest.json"));
// 仓库没有 package.json，站点的 .js 以 data: 地址按 ES 模块载入
const data = await import(`data:text/javascript;base64,${Buffer.from(read("js/data.js")).toString("base64")}`);
const textOf = (markup) => markup.replace(/<[^>]+>/g, "").trim();
const headlines = [...html.matchAll(/<h([12])>([\s\S]*?)<\/h\1>/g)].map((match) => textOf(match[2]));

/** 读取 WebP（VP8 / VP8L / VP8X）的像素宽高。 */
const webpDimensionsOf = (buffer) => {
  assert.equal(buffer.toString("ascii", 0, 4), "RIFF");
  assert.equal(buffer.toString("ascii", 8, 12), "WEBP");
  const chunk = buffer.toString("ascii", 12, 16);
  if (chunk === "VP8X") {
    return [
      1 + (buffer[24] | (buffer[25] << 8) | (buffer[26] << 16)),
      1 + (buffer[27] | (buffer[28] << 8) | (buffer[29] << 16)),
    ];
  }
  if (chunk === "VP8 ") return [buffer.readUInt16LE(26) & 0x3fff, buffer.readUInt16LE(28) & 0x3fff];
  if (chunk === "VP8L") {
    const bits = buffer.readUInt32LE(21);
    return [(bits & 0x3fff) + 1, ((bits >> 14) & 0x3fff) + 1];
  }
  assert.fail(`不支持的 WebP 块类型: ${chunk}`);
};

/** 读取 WOFF2 的字符表。cmap 不参与变换，解压后按表长累加即可定位。 */
const charactersOf = (woff2) => {
  const tableCount = woff2.readUInt16BE(12);
  const compressedSize = woff2.readUInt32BE(20);
  let cursor = 48;
  const base128 = () => {
    let value = 0;
    for (let byte = 0x80; byte & 0x80;) {
      byte = woff2[cursor];
      cursor += 1;
      value = value * 128 + (byte & 0x7f);
    }
    return value;
  };
  let offset = 0;
  let cmapAt = -1;
  for (let i = 0; i < tableCount; i += 1) {
    const flags = woff2[cursor];
    cursor += 1;
    const tag = flags & 0x3f;
    if (tag === 63) cursor += 4;
    const original = base128();
    const isGlyphTable = tag === 10 || tag === 11;
    const transformed = isGlyphTable ? flags >> 6 !== 3 : flags >> 6 !== 0;
    const length = transformed ? base128() : original;
    if (tag === 0) cmapAt = offset;
    offset += length;
  }
  assert.ok(cmapAt >= 0, "字体缺少 cmap 表");
  const cmap = brotliDecompressSync(woff2.subarray(cursor, cursor + compressedSize)).subarray(cmapAt);
  const characters = new Set();
  for (let i = 0; i < cmap.readUInt16BE(2); i += 1) {
    const table = cmap.subarray(cmap.readUInt32BE(4 + i * 8 + 4));
    const format = table.readUInt16BE(0);
    if (format === 12) {
      for (let g = 0; g < table.readUInt32BE(12); g += 1) {
        const [first, last] = [table.readUInt32BE(16 + g * 12), table.readUInt32BE(20 + g * 12)];
        for (let code = first; code <= last; code += 1) characters.add(String.fromCodePoint(code));
      }
    } else if (format === 4) {
      const segments = table.readUInt16BE(6);
      for (let s = 0; s < segments; s += 2) {
        const [last, first] = [table.readUInt16BE(14 + s), table.readUInt16BE(16 + segments + s)];
        for (let code = first; code <= last && code < 0xffff; code += 1) characters.add(String.fromCodePoint(code));
      }
    }
  }
  return characters;
};

// @case: UT-website_contract-001
// @feature: FP-website_contract-01
// @scenario: normal
test("UT-website_contract-001: 11 种本机工具与 14 家订阅的名录、图标与标题口径一致", () => {
  // Arrange
  const { AGENTS, PLANS } = data;
  const pathOf = ({ icon, image, glyph }) => (icon ? `provider-icons/${icon}.svg` : `agent-icons/${image ? `${image}.png` : `${glyph}.svg`}`);
  // Act + Assert
  assert.equal(AGENTS.length, local.expected_agent_sources, "应覆盖全部本机工具");
  assert.equal(PLANS.length, local.expected_provider_sources, "应覆盖全部云端订阅");
  for (const list of [AGENTS, PLANS]) {
    assert.equal(new Set(list.map((row) => row.name)).size, list.length, "同一面图标墙内不应重名");
    for (const row of list) assert.ok(existsSync(join(siteRoot, "assets", pathOf(row))), `${row.name} 缺少图标 ${pathOf(row)}`);
  }
  assert.ok(headlines.includes(`本地汇聚 ${AGENTS.length} 种工具`), "标题中的工具数应等于名录条数");
  assert.ok(headlines.includes(`实时洞察 ${PLANS.length} 家订阅`), "标题中的订阅数应等于名录条数");
});

// @case: UT-website_contract-002
// @feature: FP-website_contract-02
// @scenario: boundary
test("UT-website_contract-002: 标题、关键元素与下载地址完整，仅提供 macOS 下载并列展示 Windows 预告", () => {
  assert.deepEqual(headlines, local.headlines, "八章标题应与设计一致");
  for (const id of local.required_ids) assert.ok(html.includes(`id="${id}"`), `index.html 缺少元素 ${id}`);

  const downloads = [...html.matchAll(/<a class="download"[^>]*href="([^"]+)"[^>]*>([\s\S]*?)<\/a>/g)];
  assert.equal(downloads.length, 2, "开头与页脚各有一个 macOS 下载按钮");
  for (const [, href, label] of downloads) {
    assert.equal(href, local.download_url);
    assert.equal(textOf(label), local.download_label);
  }
  const windowsSoon = [...html.matchAll(/<span class="download download--soon"[^>]*>([\s\S]*?)<\/span><\/span>/g)];
  assert.equal(windowsSoon.length, 2, "开头与页脚 macOS 下载右侧各有一个下载 Windows 版（悬停 Coming soon）预告");
  for (const [, markup] of windowsSoon) {
    assert.ok(markup.includes('href="#windows"'), "Windows 预告应带 Windows 图标");
    assert.ok(markup.includes("下载 Windows 版") && markup.includes("Coming soon"), "Windows 预告应写明下载 Windows 版且悬停提示 Coming soon");
    assert.ok(!markup.includes("正在路上"), "Windows 预告不应保留已移除的「正在路上」文案");
  }
  assert.deepEqual([...new Set(html.match(/\{\{[^{}]*\}\}/g))], ["{{VERSION}}"], "唯一占位符应为 {{VERSION}}");

  const unsupported = new RegExp(local.unsupported_platform_pattern);
  for (const file of ["index.html", "js/data.js"]) assert.doesNotMatch(read(file), unsupported, `${file} 不应包含未发布的安装包或托盘文案`);
});

// @case: UT-website_contract-003
// @feature: FP-website_contract-03
// @scenario: normal
test("UT-website_contract-003: 标题引用的数字与素材清单一致，各外观画面齐全且不超体积", () => {
  // Arrange
  const { peakHour, cacheHitPercent, usage, quota, clocks, skins } = manifest;
  const peak = `${String(peakHour).padStart(2, "0")}:00`;
  // Act + Assert
  assert.ok(headlines.some((text) => text.includes(peak)), `标题应写用量最高的小时「${peak}」`);
  assert.ok(cacheHitPercent > 0 && cacheHitPercent <= 100, `清单应记录有效缓存命中率，实测 ${cacheHitPercent}`);

  assert.equal(usage.length, local.day_frames);
  assert.equal(clocks.length, local.day_frames);
  assert.equal(quota.length, local.plan_frames);
  assert.deepEqual(Object.keys(skins).sort(), data.THEMES.map((theme) => theme.id).sort(), "清单应覆盖四套主题");
  const lastOf = { token: usage.length - 1, plan: quota.length - 1, agent: usage.length - 1 };
  const missing = [];
  const expect = (name) => existsSync(join(siteRoot, "assets/panel", `${name}.webp`)) || missing.push(name);
  for (const { id } of data.THEMES) {
    for (const mode of ["light", "dark"]) {
      const full = id === data.THEMES[0].id && mode === "light";
      for (const [card, last] of Object.entries(lastOf)) {
        for (let i = 0; i <= last; i += full ? 1 : last) expect(`${card}-${id}-${mode}-${String(i).padStart(2, "0")}`);
      }
      expect(`blocked-${id}-${mode}`);
      expect(`alarm-${id}-${mode}`);
    }
  }
  assert.deepEqual(missing, [], "面板画面缺失");
  for (const [, source] of html.matchAll(/<img src="([^"]+)"/g)) assert.ok(existsSync(join(siteRoot, source)), `缺少图片 ${source}`);

  const total = filesIn("assets").reduce((sum, path) => sum + statSync(path).size, 0);
  assert.ok(total <= local.asset_budget_bytes, `素材共 ${total} 字节，超过上限 ${local.asset_budget_bytes}`);
});

// @case: UT-website_contract-004
// @feature: FP-website_contract-04
// @scenario: boundary
test("UT-website_contract-004: 动效强制播放，且不引用任何外部脚本、样式、字体或图片", () => {
  const sources = [...filesIn("css"), ...filesIn("js")].map((path) => [path.slice(siteRoot.length + 1), readFileSync(path, "utf8")]);
  for (const [name, content] of [["index.html", html], ...sources]) {
    assert.ok(!content.includes("prefers-reduced-motion"), `${name} 不应读取系统的减弱动态效果设置`);
    assert.doesNotMatch(content, /(?:url\(|@import|import\(|from |fetch\()\s*["'`]?(?:https?:)?\/\//, `${name} 不应载入外部资源`);
  }
  for (const [tag] of html.matchAll(/<(?:script|link|img|source|iframe)\b[^>]*>/g)) {
    assert.doesNotMatch(tag, /(?:src|href)="(?:https?:)?\/\//, `外部资源: ${tag}`);
  }
});

// @case: UT-website_contract-005
// @feature: FP-website_contract-05
// @scenario: normal
test("UT-website_contract-005: 极简顶栏右侧含更新日志/历史版本/GitHub 项目主页，首页隐藏顶栏 Bruce 字标且全站英文使用 Times New Roman", () => {
  const topbar = html.slice(html.indexOf("<header"), html.indexOf("</header>"));
  assert.ok(topbar.includes('class="topbar is-home"'), "首帧停在首页时顶栏应默认带 is-home 类以隐藏 Bruce 字标");
  assert.ok(topbar.includes('class="topbar__wordmark"'), "顶栏左侧应保留 Bruce 字标并在离开首页后重新显示");
  assert.ok(!topbar.includes('id="menus"') && !existsSync(join(siteRoot, "js/menu.js")), "顶栏已清空看板/账目/数据源导航且不残留 menu.js");
  assert.ok(topbar.includes(`href="${local.repo_url}/blob/main/CHANGELOG.md"`), "顶栏右侧应提供更新日志链接");
  assert.ok(topbar.includes(`href="${local.repo_url}/releases"`), "顶栏右侧应提供历史版本链接");
  assert.ok(topbar.includes(`href="${local.repo_url}"`), "顶栏右侧 GitHub 图标应链接 GitHub 项目主页");
  assert.ok(!topbar.includes("下载"), "顶栏不应放置下载按钮");
  assert.ok(!topbar.includes('id="status"') && !topbar.includes('id="clock"') && !topbar.includes('class="sys"'), "顶栏不应保留仿 macOS 系统托盘或状态数值胶囊");
  const base = read("css/base.css");
  assert.match(base, /local\("Times New Roman"\)/, "base.css 应通过 @font-face 将全站拉丁字母映射到 Times New Roman");
  const hero = html.slice(html.indexOf('class="say say--hero"'), html.indexOf("</section>"));
  assert.ok(hero.includes("本地 Token、订阅、Agent 用量监控"), "首页副标题应为「本地 Token、订阅、Agent 用量监控」");
  const footer = html.slice(html.indexOf("<footer"), html.indexOf("</footer>"));
  assert.ok(footer.includes(`<a href="${local.author_site_url}">Sivan</a>`), "页脚应链接个人站点且 Sivan 首字母大写");
  assert.match(footer, /<a href="https:\/\/4eversivan\.github\.io\/">Sivan<\/a>\s*<\/nav>/, "页脚 Sivan 应位于右侧链接最末位");
  for (const tool of ["ad-flow", "test-anything", "knowledge-map"]) {
    assert.ok(footer.includes(`href="https://github.com/4everSivan/${tool}">${tool}</a>`), `页脚应包含 ${tool} 仓库链接`);
  }
  assert.ok(footer.includes("驱动开发"), "页脚应注明驱动开发");
});

// @case: UT-website_contract-006
// @feature: FP-website_contract-06
// @scenario: boundary
test("UT-website_contract-006: 标题字体覆盖全部标题与主题名用字", () => {
  const characters = charactersOf(readFileSync(join(siteRoot, "assets/fonts/song.woff2")));
  const needed = new Set([...headlines, ...data.THEMES.map((theme) => theme.name)].join("").replace(/\s/g, ""));
  const missing = [...needed].filter((character) => !characters.has(character));
  assert.deepEqual(missing, [], "字体缺字，请运行 scripts/site-render/subset-font.mjs");
  assert.ok(!characters.has("龘"), "字体应为子集，否则说明字符表读取有误");
  assert.ok(existsSync(join(siteRoot, "assets/fonts/OFL.txt")), "字体须附带许可文本");
});

// @case: UT-website_contract-007
// @feature: FP-website_contract-07
// @scenario: boundary
test("UT-website_contract-007: 样式与脚本共用的尺寸保持一致", () => {
  const chapters = read("css/chapters.css");
  const count = Object.keys(JSON.parse(read("js/chapters.js").match(/export const CHAPTER = (\{[^}]+\})/)[1].replace(/(\w+):/g, '"$1":'))).length;
  const pitch = Number(read("js/scroll.js").match(/innerHeight \* (0\.\d+)/)[1]) * 100;
  assert.equal(count, local.chapter_count);
  assert.equal(pitch, local.chapter_pitch_vh);
  assert.ok(chapters.includes(`${count - 1} * ${pitch}vh`), "滚动距离应等于章数 × 每章高度");

  const width = local.panel_width_px;
  const base = read("css/base.css");
  const desktop = read("css/desktop.css");
  assert.match(base, /--m:\s*max\(108px,\s*calc\(\(100vw - 1140px\) \/ 2\)\)/, "base.css 首帧应按舞台宽度计算 --m，避免加载抖动");
  assert.match(base, /@media\s*\(prefers-color-scheme:\s*dark\)/, "base.css 应自动检测系统深色模式，避免首帧白闪");
  assert.match(desktop, new RegExp(`\\.panel \\{[^}]*width: ${width}px`));
  assert.match(desktop, /\.topbar \{[^}]*padding:\s*14px 108px 0/, "顶栏左右留白应由纯 CSS 锁定，避免首次进入时长度抖动");
  assert.match(desktop, /\.topbar__inner \{[^}]*max-width:\s*1140px/, "顶栏胶囊应直接锁定 1140px 最大宽度，首帧零抖动");
  assert.match(desktop, /\.topbar__inner \{[^}]*backdrop-filter:\s*blur\(/, "悬浮玻璃胶囊顶栏应启用高斯模糊玻璃效果");
  const panelSource = read("js/panel.js");
  assert.ok(panelSource.includes(`const WIDTH = ${width};`), `面板宽应为 ${width}px`);
  assert.match(panelSource, /const MIN_MARGIN = 108;/, "panel.js 最小边距应与 CSS 108px 一致");
  assert.match(panelSource, /const MAX_STAGE = 1140;/, "panel.js 最大舞台宽度应与 CSS 1140px 一致");
  const chaptersSource = read("js/chapters.js");
  assert.match(chaptersSource, /matchMedia\("\(prefers-color-scheme: dark\)"\)/, "chapters.js 应自动监听系统深浅色切换");
  const egressBlock = chaptersSource.slice(chaptersSource.indexOf("await loadBlocked("), chaptersSource.indexOf("playCard(\"agent\""));
  assert.ok(egressBlock.includes('set("block", 1)'), "出口校验章应直接显示出口泄漏拦截态");
  assert.ok(!egressBlock.includes("spin()"), "出口校验章不应先等待刷新旋转再显示出口泄漏");
  assert.ok(!egressBlock.includes('mode: "dark"'), "出口校验章应保持当前深浅色，不再强制切入深色模式");
  const enterBlock = chaptersSource.slice(chaptersSource.indexOf("export const enter ="), chaptersSource.indexOf("export const focusedCard"));
  assert.ok(!enterBlock.includes("CHAPTER.egress"), "切入出口校验章不应强制切换页面深浅色");
  const chooseBlock = chaptersSource.slice(chaptersSource.indexOf("export const chooseTheme"), chaptersSource.indexOf("export const toggleMode"));
  assert.ok(chooseBlock.includes("step < CHAPTER.books"), "非看板章切换主题不得强行在账目/数据源/页脚弹出面板");
  for (const [style, skin] of Object.entries(manifest.skins)) {
    assert.equal(skin.cuts.at(-1), skin.height, `${style} 的切图应覆盖整张面板`);
    assert.ok(skin.cuts.every((cut, i) => i === 0 || cut > skin.cuts[i - 1]), `${style} 的切口应递增`);
  }

  // 设置窗口浅色与深色 2x WebP 像素尺寸应与 HTML 属性及账目章叠放高度系数一致
  const windowTags = [...html.matchAll(/<div class="window"[^>]*><img src="(assets\/windows\/[^"]+)" width="(\d+)" height="(\d+)"/g)];
  assert.equal(windowTags.length, 3, "账目章应包含三个设置窗口");
  const stepRatio = Number(read("js/windows.js").match(/width \* (0\.\d+) \* slot/)[1]);
  for (const [, source, widthAttr, heightAttr] of windowTags) {
    const [logicalW, logicalH] = [Number(widthAttr), Number(heightAttr)];
    const [pixelW, pixelH] = webpDimensionsOf(readFileSync(join(siteRoot, source)));
    assert.deepEqual([pixelW, pixelH], [logicalW * 2, logicalH * 2], `${source} 2x 尺寸应与 HTML 属性一致`);
    const darkSource = source.replace(/\.webp$/, "-dark.webp");
    assert.ok(existsSync(join(siteRoot, darkSource)), `缺少深色设置窗口 ${darkSource}`);
    assert.deepEqual(webpDimensionsOf(readFileSync(join(siteRoot, darkSource))), [logicalW * 2, logicalH * 2], `${darkSource} 2x 尺寸应与 HTML 属性一致`);
    const stackRatio = Number((logicalH / logicalW + stepRatio * 2).toFixed(3));
    assert.ok(chapters.includes(`/ ${stackRatio})`), `chapters.css 窗口宽度公式应使用叠放高度比 ${stackRatio}`);
    assert.ok(chapters.includes(`var(--w) * ${stackRatio}`), `chapters.css 桌面高度应使用叠放高度比 ${stackRatio}`);
  }
});

// @case: UT-website_contract-008
// @feature: FP-website_contract-08
// @scenario: exception
test("UT-website_contract-008: 构建注入版本号；--strict 在 Release 缺少 dmg 时失败", (t) => {
  // Arrange：在临时仓库里构建，发布信息用替身，不访问网络
  const root = mkdtempSync(join(tmpdir(), "bruce-site-"));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  mkdirSync(join(root, "scripts"));
  cpSync(join(repoRoot, "scripts/build-site.mjs"), join(root, "scripts/build-site.mjs"));
  for (const entry of ["index.html", "css", "js"]) cpSync(join(siteRoot, entry), join(root, "website", entry), { recursive: true });
  mkdirSync(join(root, "website/assets"));
  writeFileSync(join(root, "VERSION"), "9.8.7\n");
  const build = (assets, ...args) => spawnSync(process.execPath, [
    "--import", `data:text/javascript,globalThis.fetch=async()=>({ok:true,json:async()=>({assets:${JSON.stringify(assets)}})})`,
    join(root, "scripts/build-site.mjs"), ...args,
  ], { encoding: "utf8" });
  const output = join(root, "local/dist/site/index.html");

  // Act + Assert
  assert.equal(build([]).status, 0, "普通构建不依赖 Release");
  const page = readFileSync(output, "utf8");
  assert.ok(page.includes("/releases/download/v9.8.7/Bruce-9.8.7.dmg"), "下载地址应注入版本号");
  assert.ok(!page.includes("{{"), "产物不应残留占位符");

  const missing = build([{ name: "Bruce-9.8.6.dmg" }], "--strict");
  assert.equal(missing.status, 1, "缺少当前版本的 dmg 时应失败");
  assert.match(missing.stderr, /Bruce-9\.8\.7\.dmg/);
  assert.equal(build([{ name: "Bruce-9.8.7.dmg" }], "--strict").status, 0);
});
