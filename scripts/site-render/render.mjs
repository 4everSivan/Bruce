#!/usr/bin/env node
// 官网素材渲染：用应用自己的界面代码画出面板与设置窗口，切图后写入 website/assets/。
//
// 用法：node scripts/site-render/render.mjs [--app-version x.y.z] [--reuse]
//   --app-version  画面里显示的应用版本，默认取根 VERSION；为下一个版本备图时指定。
//   --reuse        沿用上次渲染的 PNG，只重新切图与编码。
// 需要 Xcode 命令行工具、Rust 工具链与 cwebp（brew install webp）。按需手动运行，不进 CI。
//
// 过程：样例数据 → 临时 Swift 包（local/build/site-render）→ 2x PNG → 切成卡片 → WebP + manifest.json。
// 默认外观保留逐帧画面，其余七种外观只留首末两帧。规则见 docs/devel/design/13-官方网站.md §3.3。

import { execFile, spawnSync } from "node:child_process";
import { mkdirSync, readFileSync, readdirSync, rmSync, statSync, writeFileSync } from "node:fs";
import { availableParallelism } from "node:os";
import { dirname, join, relative } from "node:path";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";
import { DAY_CLOCKS, highlights, planFrames, sampleAt, TODAY } from "./sample.mjs";
import { writePackage } from "./harness.mjs";

const repo = join(dirname(fileURLToPath(import.meta.url)), "../..");
const work = join(repo, "local/build/site-render");
const assets = join(repo, "website/assets");
const BUDGET = 6e6;
const WIDTH = 760;

const STYLES = ["nothing", "pine", "graphite", "native"];
const MODES = ["light", "dark"];
const LOOKS = STYLES.flatMap((style) => MODES.map((mode) => ({ style, mode })));
/** 逐帧播放的默认外观；其余外观只在换主题与深浅色时出现。 */
const isFull = ({ style, mode }) => style === "nothing" && mode === "light";
const WINDOWS = { usage: "agentUsage", billing: "modelPricing", log: "requestLog" };

const fail = (message) => {
  console.error(`FAIL: ${message}`);
  process.exit(1);
};
const run = (command, args, options = {}) => {
  const { status, error } = spawnSync(command, args, { stdio: "inherit", cwd: repo, ...options });
  if (error) fail(`${command} 无法运行: ${error.message}`);
  if (status !== 0) fail(`${command} ${args.join(" ")} 退出码 ${status}`);
};
const pad = (i) => String(i).padStart(2, "0");
const nameOf = (kind, { style, mode }, index) => [kind, style, mode, index === undefined ? null : pad(index)].filter(Boolean).join("-");

const option = process.argv.indexOf("--app-version");
const appVersion = option > 0 ? process.argv[option + 1] : readFileSync(join(repo, "VERSION"), "utf8").trim();
if (!/^\d+\.\d+\.\d+$/.test(appVersion ?? "")) fail(`应用版本不是 x.y.z: ${appVersion}`);
const reuse = process.argv.includes("--reuse");
if (spawnSync("cwebp", ["-version"]).status !== 0) fail("缺少 cwebp，请先安装 webp");

// ---------------------------------------------------------------- 1. 样例与渲染计划
const samples = join(work, "samples");
const png = join(work, "png");
for (const dir of [samples, png]) {
  if (!reuse) rmSync(dir, { recursive: true, force: true });
  mkdirSync(dir, { recursive: true });
}
const store = (name, sample) => {
  const path = join(samples, `${name}.json`);
  writeFileSync(path, JSON.stringify(sample));
  return path;
};
const days = DAY_CLOCKS.map((clock) => sampleAt(repo, clock));
const final = days.at(-1);
const finalClock = DAY_CLOCKS.at(-1);
const plans = planFrames(final);
const finalSample = store(`day-${pad(days.length - 1)}`, final);
/** 首末两帧渲染全部外观，中间帧只渲染默认外观。 */
const looksAt = (index, count) => (index === 0 || index === count - 1 ? LOOKS : LOOKS.filter(isFull));

const batches = [
  ...days.map((sample, i) => ({
    clock: DAY_CLOCKS[i], sample: store(`day-${pad(i)}`, sample),
    scenes: looksAt(i, days.length).map((look) => ({ name: nameOf("day", look, i), ...look })),
  })),
  ...plans.map((sample, i) => ({
    clock: finalClock, sample: store(`plan-${pad(i)}`, sample),
    scenes: looksAt(i, plans.length).map((look) => ({ name: nameOf("plan", look, i), ...look })),
  })),
  { clock: finalClock, sample: finalSample, scenes: LOOKS.map((look) => ({ name: nameOf("blocked", look), ...look, blocked: true })) },
  {
    clock: finalClock, sample: finalSample,
    scenes: Object.entries(WINDOWS).flatMap(([name, window]) => MODES.map((mode) => ({
      name: mode === "light" ? `window-${name}` : `window-${name}-dark`,
      style: "nothing",
      mode,
      window,
    }))),
  },
];
const planFile = join(work, "plan.json");
writeFileSync(planFile, JSON.stringify(batches));

// ---------------------------------------------------------------- 2. 编译并渲染
if (!reuse) {
  const packageDir = join(work, "package");
  writePackage({ repo, dir: packageDir, appVersion });
  run("zsh", ["scripts/build-policy-ffi.sh"]);
  run("swift", ["test", "--package-path", packageDir, "--parallel"], {
    env: { ...process.env, BRUCE_REPO_ROOT: repo, BRUCE_SITE_PLAN: planFile },
  });
}

// ---------------------------------------------------------------- 3. 由间隙推出切图位置
const report = (name) => JSON.parse(readFileSync(join(png, `${name}.json`), "utf8"));
/** 看板应恰好有四段留白：顶栏下、两两卡片之间、底栏上。 */
const layoutOf = (name) => {
  const { height, gaps, viewport } = report(name);
  if (gaps.length !== 4) fail(`${name}: 应有 4 段留白，实测 ${JSON.stringify(gaps)}；看板版式已变，请核对切图规则`);
  const middle = ([from, to]) => Math.floor((from + to) / 4) * 2;
  return { height, viewport, gaps, cuts: [0, middle(gaps[1]), middle(gaps[2]), height] };
};
const aligned = (a, b) => JSON.stringify([a.viewport, a.cuts]) === JSON.stringify([b.viewport, b.cuts]);

const skins = {};
const crops = [];
for (const look of LOOKS) {
  const day = layoutOf(nameOf("day", look, days.length - 1));
  const blocked = layoutOf(nameOf("blocked", look));
  const frames = isFull(look) ? { day: days.map((_, i) => i), plan: plans.map((_, i) => i) } : { day: [0, days.length - 1], plan: [0, plans.length - 1] };
  for (const [kind, list] of Object.entries(frames)) {
    for (const i of list) {
      const own = layoutOf(nameOf(kind, look, i));
      if (!aligned(own, day)) fail(`${nameOf(kind, look, i)} 的卡片位置与终帧不同，逐帧画面无法对齐`);
    }
  }
  const [, tokenEnd, planEnd, height] = day.cuts;
  const grow = blocked.height - height;
  const add = (from, name, top, tall) => crops.push({ from, name, top, tall });
  for (const i of frames.day) {
    add(nameOf("day", look, i), nameOf("token", look, i), 0, tokenEnd);
    add(nameOf("day", look, i), nameOf("agent", look, i), planEnd, height - planEnd);
  }
  for (const i of frames.plan) add(nameOf("plan", look, i), nameOf("plan", look, i), tokenEnd, planEnd - tokenEnd);
  add(nameOf("blocked", look), nameOf("blocked", look), tokenEnd, planEnd + grow - tokenEnd);
  add(nameOf("blocked", look), nameOf("alarm", look), 0, Math.ceil(day.viewport[0] / 2) * 2);

  const known = skins[look.style];
  if (known && !aligned(known.source, day)) fail(`${look.style} 的深浅两种外观版式不同`);
  if (known) {
    known.tone[look.mode] = report(nameOf("day", look, days.length - 1)).tone;
    continue;
  }
  // 坐标换算成面板的逻辑像素。
  const [top, first, second, bottom] = day.gaps;
  const skin = {
    source: day,
    height: height / 2, head: day.viewport[0] / 2, foot: (height - day.viewport[1]) / 2, grow: grow / 2,
    cuts: day.cuts.map((v) => v / 2),
    cards: [[top[1], first[0]], [first[1], second[0]], [second[1], bottom[0]]].map((card) => card.map((v) => v / 2)),
  };
  skins[look.style] = { ...skin, tone: { [look.mode]: report(nameOf("day", look, days.length - 1)).tone } };
}

// ---------------------------------------------------------------- 4. 切图转 WebP
const outputs = { panel: join(assets, "panel"), windows: join(assets, "windows") };
for (const dir of Object.values(outputs)) {
  rmSync(dir, { recursive: true, force: true });
  mkdirSync(dir, { recursive: true });
}
const jobs = [
  ...crops.map(({ from, name, top, tall }) => ["-q", "86", "-crop", "0", top, WIDTH, tall, join(png, `${from}.png`), "-o", join(outputs.panel, `${name}.webp`)]),
  ...Object.keys(WINDOWS).flatMap((name) => MODES.map((mode) => {
    const suffix = mode === "light" ? "" : "-dark";
    return ["-q", "88", join(png, `window-${name}${suffix}.png`), "-o", join(outputs.windows, `${name}${suffix}.webp`)];
  })),
];
const exec = promisify(execFile);
await Promise.all(Array.from({ length: Math.min(4, availableParallelism()) }, async () => {
  for (let job = jobs.pop(); job; job = jobs.pop()) await exec("cwebp", ["-quiet", "-alpha_q", "100", ...job.map(String)]);
}));

// ---------------------------------------------------------------- 5. 清单
/** 状态项文本为「最低余量 / 用量 / 费用」，由应用自身生成。 */
const metricOf = (name) => report(name).metric.split(" / ");
const base = { style: "nothing", mode: "light" };
const manifest = {
  appVersion, date: TODAY, clocks: DAY_CLOCKS,
  usage: days.map((_, i) => metricOf(nameOf("day", base, i)).slice(1)),
  quota: plans.map((_, i) => [metricOf(nameOf("plan", base, i))[0], Number(report(nameOf("plan", base, i)).ratio.toFixed(4))]),
  blockedRatio: Number(report(nameOf("blocked", base)).ratio.toFixed(4)),
  ...highlights(final),
  skins: Object.fromEntries(Object.entries(skins).map(([style, { source, ...skin }]) => [style, skin])),
};
// 每项一行：数字多，逐层缩进会让差异难以阅读。
const lines = Object.entries(manifest).map(([key, value]) => ` ${JSON.stringify(key)}: ${JSON.stringify(value)}`);
writeFileSync(join(outputs.panel, "manifest.json"), `{\n${lines.join(",\n")}\n}\n`);

const sizeOf = (dir) => readdirSync(dir, { withFileTypes: true, recursive: true })
  .filter((entry) => entry.isFile()).reduce((sum, entry) => sum + statSync(join(entry.parentPath, entry.name)).size, 0);
const total = sizeOf(assets);
console.log(`panel    ${readdirSync(outputs.panel).length} 个文件, ${(sizeOf(outputs.panel) / 1e6).toFixed(2)} MB`);
console.log(`windows  ${Object.keys(WINDOWS).length * MODES.length} 个文件, ${(sizeOf(outputs.windows) / 1e6).toFixed(2)} MB`);
console.log(`标题数字  用量峰值 ${manifest.peakHour} 时, 缓存命中 ${manifest.cacheHitPercent}%`);
if (total > BUDGET) fail(`${relative(repo, assets)} 共 ${(total / 1e6).toFixed(2)} MB，超过 ${BUDGET / 1e6} MB`);
console.log(`ok: 素材共 ${(total / 1e6).toFixed(2)} MB`);
