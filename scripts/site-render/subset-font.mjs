#!/usr/bin/env node
// 标题字体裁切：把思源宋体（Noto Serif SC，SIL OFL 1.1）裁成页面标题与主题名用到的字，
// 写入 website/assets/fonts/song.woff2。改过 h1/h2 或主题名后必须重新运行，契约测试会核对缺字。
//
// 用法：node scripts/site-render/subset-font.mjs
// 首次运行会联网下载字体（约 25 MB，固定提交并核对摘要）与裁切工具，存放在 local/build/site-render/font。

import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const repo = join(dirname(fileURLToPath(import.meta.url)), "../..");
const cache = join(repo, "local/build/site-render/font");
const output = join(repo, "website/assets/fonts");
const SOURCE = "https://raw.githubusercontent.com/google/fonts/2e61f4355afd22b801791b0df176065082423b87/ofl/notoserifsc";
const FONT = { file: "NotoSerifSC[wght].ttf", sha256: "050080d9255a86808f2945bffac582b31ef32bc36411ce29563b4961670c66f9" };
const TOOL = "subset-font@2.10.0";

const fail = (message) => {
  console.error(`FAIL: ${message}`);
  process.exit(1);
};
const download = async (file) => {
  const response = await fetch(`${SOURCE}/${encodeURIComponent(file)}`);
  if (!response.ok) fail(`下载 ${file} 失败: HTTP ${response.status}`);
  return Buffer.from(await response.arrayBuffer());
};

mkdirSync(cache, { recursive: true });
mkdirSync(output, { recursive: true });
const fontPath = join(cache, "NotoSerifSC.ttf");
if (!existsSync(fontPath)) writeFileSync(fontPath, await download(FONT.file));
const font = readFileSync(fontPath);
if (createHash("sha256").update(font).digest("hex") !== FONT.sha256) fail(`${fontPath} 的摘要与登记值不符，请删除后重试`);
if (!existsSync(join(cache, "node_modules/subset-font"))) {
  const { status } = spawnSync("npm", ["install", "--no-save", "--ignore-scripts", "--prefix", cache, TOOL], { stdio: "inherit" });
  if (status !== 0) fail(`安装 ${TOOL} 失败`);
}

const html = readFileSync(join(repo, "website/index.html"), "utf8");
const headings = [...html.matchAll(/<h[12][^>]*>([\s\S]*?)<\/h[12]>/g)].map((match) => match[1].replace(/<[^>]+>/g, "")).join("");
// 仓库没有 package.json，.js 默认不按 ES 模块解析，故以 data: 地址载入
const siteData = readFileSync(join(repo, "website/js/data.js"));
const { THEMES } = await import(`data:text/javascript;base64,${siteData.toString("base64")}`);
const ascii = Array.from({ length: 95 }, (_, i) => String.fromCharCode(32 + i)).join("");
const characters = [...new Set(headings + THEMES.map((theme) => theme.name).join("") + ascii + "，。、·")].filter((c) => c >= " ").sort().join("");

const subset = createRequire(join(cache, "index.js"))("subset-font");
const woff2 = await subset(font, characters, { targetFormat: "woff2", variationAxes: { wght: { min: 400, max: 900 } } });
writeFileSync(join(output, "song.woff2"), woff2);
writeFileSync(join(output, "OFL.txt"), await download("OFL.txt"));
console.log(`ok: song.woff2 ${characters.length} 字, ${(woff2.length / 1024).toFixed(0)} KB`);
