#!/usr/bin/env node
// 官方网站构建（T27，T67 重做）。
//
// 官网是纯静态页面，版本号不写死在源码里：`website/` 用 `{{VERSION}}` 占位，构建时注入根 `VERSION`，
// 用于下载地址。构建产物一律落在 `local/dist/site/`（见 AGENTS.md 第三节产物收拢纪律）。
//
// 用法：node scripts/build-site.mjs [--strict]
//   --strict  CI / 发布场景使用：要求该版本的 GitHub Release 已含 dmg，避免发布指向 404 的下载按钮。
// 规则与契约见 docs/devel/design/13-官方网站.md。

import { cp, mkdir, readdir, readFile, rm, stat, writeFile } from "node:fs/promises";
import { dirname, extname, join, relative } from "node:path";
import { fileURLToPath } from "node:url";

const repoRoot = join(dirname(fileURLToPath(import.meta.url)), "..");
const siteSrc = join(repoRoot, "website");
const outDir = join(repoRoot, "local", "dist", "site");
const strict = process.argv.includes("--strict");

const COPY = ["index.html", "css", "js", "assets"];
const TEXT_EXT = new Set([".html", ".js", ".css"]);

const fail = (message) => {
  console.error(`FAIL: ${message}`);
  process.exit(1);
};

const version = (await readFile(join(repoRoot, "VERSION"), "utf8")).trim();
if (!/^\d+\.\d+\.\d+$/.test(version)) fail(`VERSION 不是合法的 x.y.z 版本号: ${JSON.stringify(version)}`);
const dmg = `Bruce-${version}.dmg`;

async function requireReleaseAsset() {
  const token = process.env.GITHUB_TOKEN || process.env.GH_TOKEN;
  const headers = { Accept: "application/vnd.github+json", "User-Agent": "bruce-site-build" };
  if (token) headers.Authorization = `Bearer ${token}`;
  const response = await fetch(
    `https://api.github.com/repos/4everSivan/Bruce/releases/tags/v${version}`,
    { headers, signal: AbortSignal.timeout(8000) }
  );
  if (!response.ok) throw new Error(`GitHub API ${response.status}`);
  const release = await response.json();
  if (!(release.assets || []).some((asset) => asset.name === dmg)) throw new Error(`Release v${version} 不含 ${dmg}`);
}

if (strict) await requireReleaseAsset().catch((error) => fail(`--strict 要求下载文件已发布: ${error.message}`));

await rm(outDir, { recursive: true, force: true });
await mkdir(outDir, { recursive: true });
for (const entry of COPY) {
  const from = join(siteSrc, entry);
  await stat(from).catch(() => fail(`website/${entry} 不存在，站点源码不完整`));
  await cp(from, join(outDir, entry), { recursive: true });
}

const files = (await readdir(outDir, { recursive: true, withFileTypes: true }))
  .filter((entry) => entry.isFile())
  .map((entry) => join(entry.parentPath, entry.name));

let substituted = 0;
const leftovers = [];
for (const file of files.filter((path) => TEXT_EXT.has(extname(path)))) {
  const text = (await readFile(file, "utf8")).replaceAll("{{VERSION}}", () => {
    substituted += 1;
    return version;
  });
  await writeFile(file, text);
  for (const match of text.matchAll(/\{\{[^{}]*\}\}/g)) leftovers.push(`${relative(outDir, file)}: ${match[0]}`);
}
if (leftovers.length > 0) fail(`构建产物仍有未解析占位符:\n  ${leftovers.join("\n  ")}`);

const bytes = (await Promise.all(files.map((file) => stat(file)))).reduce((sum, info) => sum + info.size, 0);
console.log(`output   ${relative(repoRoot, outDir)}/  (${files.length} files, ${(bytes / 1e6).toFixed(2)} MB)`);
console.log(`version  ${version}  (${substituted} 处)`);
console.log(`download ${dmg}${strict ? "  已确认存在于 Release" : ""}`);
console.log("ok: site built");
