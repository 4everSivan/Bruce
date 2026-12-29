#!/usr/bin/env node
// 官网同步门禁（T27，T67 更新）：让「网站源码」与「仓库唯一事实源」不再各说各话。
//
// 四条断言（每次 push / verify-local 同跑，规则见 docs/devel/design/13-官方网站.md）：
//   1. 网站的 HTML、CSS、JS 不得写死版本号——版本只允许以 `{{VERSION}}` 出现；
//   2. `website/index.html` 必须含 `{{VERSION}}`（下载地址）；
//   3. 图标必须与 `docs/assets/provider-icons/` 逐字节一致（`zai-mark.svg` 与 `pi.svg` 为手绘例外）；
//   4. README 的版本徽章与正文版本行必须等于根 `VERSION`。
//
// 用法：node scripts/check-site-sync.mjs [--fix]
//   --fix 从 docs/assets/provider-icons/ 覆盖网站内的图标副本（只同步、不反向写）。

import { copyFile, readFile, readdir } from "node:fs/promises";
import { dirname, join, relative } from "node:path";
import { fileURLToPath } from "node:url";

const repoRoot = join(dirname(fileURLToPath(import.meta.url)), "..");
const siteRoot = join(repoRoot, "website");
const fix = process.argv.includes("--fix");

// 图标副本 → 源目录。手绘图标在 docs/assets 没有源文件，只要求存在。
const ICON_SETS = [
  { key: "icon", ext: "svg", target: "provider-icons", source: "docs/assets/provider-icons", drawn: new Set(["zai-mark"]) },
  { key: "image", ext: "png", target: "agent-icons", source: "docs/assets/provider-icons/agent-icons", drawn: new Set() },
  { key: "glyph", ext: "svg", target: "agent-icons", source: "docs/assets/provider-icons", drawn: new Set(["pi"]) },
];

const problems = [];
const notes = [];
const problem = (message) => problems.push(message);
const note = (message) => notes.push(message);

const read = (path) => readFile(path, "utf8");
const version = (await read(join(repoRoot, "VERSION"))).trim();
if (!/^\d+\.\d+\.\d+$/.test(version)) problem(`VERSION 不是合法的 x.y.z 版本号: ${JSON.stringify(version)}`);

// ---------------------------------------------------------------- 1 & 2. 版本占位符
const SOURCE_FILES = (await readdir(siteRoot, { recursive: true }))
  .filter((name) => /\.(html|css|js)$/.test(name))
  .map((name) => `website/${name}`)
  .sort();
const SEMVER = /(?<![\d.])\d+\.\d+\.\d+(?![\d.])/g;
// 站内联 SVG 的 path 数据是数字串（如 `1.8.5`），不是版本号，扫描前先剥掉 d 属性。
const stripSvg = (source) => source.replace(/\sd="[^"]*"/g, ' d=""');

for (const file of SOURCE_FILES) {
  const text = stripSvg(await read(join(repoRoot, file)));
  for (const match of text.matchAll(SEMVER)) {
    const line = text.slice(0, match.index).split("\n").length;
    problem(`${file}:${line} 写死了版本号 ${match[0]}（应改用 {{VERSION}}，由 scripts/build-site.mjs 注入）`);
  }
}

if (!(await read(join(siteRoot, "index.html"))).includes("{{VERSION}}")) problem("website/index.html 缺少 {{VERSION}} 占位符");

// ---------------------------------------------------------------- 3. 图标同步
const siteData = await read(join(siteRoot, "js/data.js"));
let iconCount = 0;
for (const { key, ext, target, source, drawn } of ICON_SETS) {
  const names = [...new Set([...siteData.matchAll(new RegExp(`\\b${key}:\\s*"([^"]+)"`, "g"))].map((match) => match[1]))];
  if (names.length === 0) problem(`website/js/data.js 里没有解析到任何 ${key} 图标引用`);
  iconCount += names.length;
  for (const name of names) {
    const sitePath = join("website/assets", target, `${name}.${ext}`);
    const sourcePath = join(source, `${name}.${ext}`);
    const siteBytes = await readFile(join(repoRoot, sitePath)).catch(() => null);
    const sourceBytes = await readFile(join(repoRoot, sourcePath)).catch(() => null);
    if (drawn.has(name)) {
      if (!siteBytes) problem(`${sitePath} 缺失（手绘图标）`);
    } else if (!sourceBytes) {
      problem(`${sourcePath} 不存在，网站图标没有可追溯的源文件`);
    } else if (!siteBytes?.equals(sourceBytes)) {
      if (fix) {
        await copyFile(join(repoRoot, sourcePath), join(repoRoot, sitePath));
        note(`已同步 ${sourcePath} → ${sitePath}`);
      } else {
        problem(`${sitePath} ${siteBytes ? "与源文件不一致" : "缺失"}（运行 --fix 同步）`);
      }
    }
  }
}

// ---------------------------------------------------------------- 4. README 版本行
const readme = await read(join(repoRoot, "README.md"));
const badge = readme.match(/version-v(\d+\.\d+\.\d+)/);
const headline = readme.match(/当前版本 v(\d+\.\d+\.\d+)/);
for (const [match, label] of [[badge, "README 版本徽章"], [headline, "README 「当前版本」行"]]) {
  if (!match) {
    problem(`${label} 缺失，无法校验版本一致性`);
  } else if (match[1] !== version) {
    problem(`${label}写着 v${match[1]}，与根 VERSION ${version} 不一致`);
  }
}

// ---------------------------------------------------------------- 汇总
for (const message of notes) console.log(`note: ${message}`);
if (problems.length > 0) {
  for (const message of problems) console.error(`FAIL: ${message}`);
  console.error(`\n${problems.length} 项官网同步问题（规则见 docs/devel/design/13-官方网站.md）`);
  process.exit(1);
}
console.log(`ok: 官网同步检查通过（版本 ${version}，图标 ${iconCount} 个）`);
console.log(`  站点源 ${relative(repoRoot, siteRoot)}/ → 构建产物 local/dist/site/`);
