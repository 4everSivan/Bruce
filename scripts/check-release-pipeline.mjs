#!/usr/bin/env node
// 发布流水线契约测试 (C036 / T09 / C324)。
// 背景: release 作业只在 tag 场景真正执行, 本机与 push 都验证不到; 这里把发布约束固化为
// 断言, 由 verify-local.sh 在每次 push 时执行:
//   1. 更新链资产齐全: 签名私钥注入、tauri-cli 钉版、签名与清单生成、资产全部上传后才公开;
//   2. 应用内置公钥有效, 安装器在替换前校验来源签名;
//   3. 签名私钥不得进入受跟踪文件;
//   4. prepare-update-assets.sh 与 latest.json 生成器实测: 正例与失败例, 全部不触网;
//   5. DMG 与 Universal 2 产物契约, 工件解包目录先建后用。
// 纯文本断言加本仓库脚本实跑, 无外部依赖。

import { createHash } from "node:crypto";
import { spawnSync } from "node:child_process";
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const repoRoot = join(dirname(fileURLToPath(import.meta.url)), "..");
const read = (relative) => readFileSync(join(repoRoot, relative), "utf8");

const workflow = read(".github/workflows/ci.yml");
const buildTestAppScript = read("scripts/build-test-app.sh");
const version = read("VERSION").trim();

let failed = false;
const fail = (message) => {
  console.error(`FAIL: ${message}`);
  failed = true;
};
const ok = (message) => console.log(`ok: ${message}`);

// 1. 更新链: 任一环节被裁撤, 已装客户端都收不到更新, 且自动检查失败是静默的。
const releaseJob = workflow.slice(workflow.indexOf("\n  release:\n"));
const stepIndex = (pattern) => releaseJob.search(pattern);
const order = [
  ["生成 SHA256SUMS", /shasum -a 256 Bruce\.zip Bruce-\*\.dmg > SHA256SUMS/],
  ["生成发布说明", /zsh scripts\/release-notes\.sh "\$\{GITHUB_REF_NAME#v\}"/],
  ["安装 tauri-cli", /cargo install tauri-cli --version "=[\d.]+" --locked/],
  ["签名并生成清单", /zsh scripts\/prepare-update-assets\.sh "\$GITHUB_REF_NAME"/],
  ["公开 Release", /gh release create "\$GITHUB_REF_NAME"/],
].map(([label, pattern]) => ({ label, at: stepIndex(pattern) }));
const missing = order.filter((step) => step.at < 0).map((step) => step.label);
if (missing.length > 0) {
  fail(`ci.yml release 作业缺少步骤: ${missing.join(", ")}`);
} else if (order.some((step, i) => i > 0 && step.at < order[i - 1].at)) {
  fail(`ci.yml release 作业步骤顺序错误, 应为: ${order.map((step) => step.label).join(" → ")}`);
} else {
  ok(`release 作业依次: ${order.map((step) => step.label).join(" → ")}`);
}
for (const name of ["TAURI_SIGNING_PRIVATE_KEY", "TAURI_SIGNING_PRIVATE_KEY_PASSWORD"]) {
  if (!releaseJob.includes(`${name}: \${{ secrets.${name} }}`)) fail(`release 作业未从 secrets 注入 ${name}`);
  else ok(`release 作业注入 ${name}`);
}
const createCommand = releaseJob.match(/gh release create [\s\S]*$/)?.[0] ?? "";
const requiredAssets = ["Bruce.zip", "Bruce.zip.sig", "Bruce-*.dmg", "SHA256SUMS", "latest.json", "release-notes-*.md"];
const absent = requiredAssets.filter((name) => !createCommand.includes(`local/dist/${name} \\`));
if (absent.length > 0) fail(`Release 未上传资产: ${absent.join(", ")}`);
else ok(`Release 上传 ${requiredAssets.join(", ")}`);
// gh 对带资产的非草稿发布先建草稿、传完再公开; 改回 --draft 会停在草稿, 客户端取不到清单。
if (/--draft/.test(createCommand) || !/--latest/.test(createCommand)) {
  fail("gh release create 必须不带 --draft 且带 --latest (客户端从 releases/latest 取清单)");
} else {
  ok("Release 传完资产后直接公开并标记 latest");
}
if (/windows/i.test(workflow)) fail("ci.yml 仍含 Windows 作业或步骤 (C324 已移除)");
else ok("ci.yml 不含 Windows 作业");

// 2. mac 安装器以内置公钥校验 Bruce.zip 的签名 (C174)。换钥会让已装用户拒绝全部后续更新。
const macSignatureSource = read("apps/macos/Sources/BruceAppCore/UpdateSignature.swift");
const macInstallerSource = read("apps/macos/Sources/BruceAppCore/SoftwareUpdateInstaller.swift");
const macPubkey = macSignatureSource.match(/trustedPublicKey =\s*"([A-Za-z0-9+/=]+)"/)?.[1] ?? "";
if (!Buffer.from(macPubkey, "base64").toString("utf8").startsWith("untrusted comment: minisign public key: 3C89880C672D7C33")) {
  fail("UpdateSignature.trustedPublicKey 缺失、不是 minisign 公钥, 或已不是发布所用的那一把 (C174)");
} else if (!/UpdateSignature\.verify\(/.test(macInstallerSource)) {
  fail("SoftwareUpdateInstaller 未调用 UpdateSignature.verify (C174: 安装前必须校验来源签名)");
} else {
  ok("内置更新公钥为发布所用密钥, 安装器校验来源签名");
}

// 3. 私钥绝不入仓库: 扫描受跟踪文件中的 minisign 私钥特征 (原文注释头, 或 Tauri 私钥整体 base64 后的
// 固定开头; 注释头长度为 3 的倍数, base64 开头与后续内容无关)。本文件自身含特征文本, 跳过。
const secretKeyHeaders = ["rsign", "minisign"].map((tool) => `untrusted comment: ${tool} encrypted secret key`);
const secretKeyMarkers = [...secretKeyHeaders, ...secretKeyHeaders.map((h) => Buffer.from(h).toString("base64"))];
const tracked = spawnSync("git", ["ls-files", "-z"], { cwd: repoRoot, encoding: "utf8" });
if (tracked.status !== 0) {
  fail(`无法列出受跟踪文件以扫描签名私钥: ${tracked.stderr.trim()}`);
} else {
  const leaks = tracked.stdout.split("\0").filter((path) => path && path !== "scripts/check-release-pipeline.mjs")
    .filter((path) => {
      try {
        const content = readFileSync(join(repoRoot, path));
        return secretKeyMarkers.some((marker) => content.includes(marker));
      } catch {
        return false; // 已删除未提交等不可读条目
      }
    });
  if (leaks.length) fail(`受跟踪文件疑似含 minisign 签名私钥: ${leaks.join(", ")}`);
  else ok("受跟踪文件不含 minisign 签名私钥特征");
}

// 4. 生成器与签名脚本实测: 临时夹具, 不触网。失败例同时核对 stderr 关键字, 确认是因
//    预期原因被拒而非夹具自身出错。
const dir = mkdtempSync(join(tmpdir(), "bruce-update-manifest-"));
try {
  const zipBytes = Buffer.from("fake-universal-zip-payload");
  const zipSha = createHash("sha256").update(zipBytes).digest("hex");
  const macSigPayload = "dW50cnVzdGVkIG1hYyBzaWduYXR1cmU=";
  writeFileSync(join(dir, "VERSION"), "0.13.0\n");
  writeFileSync(join(dir, "Bruce.zip"), zipBytes);
  writeFileSync(join(dir, "SHA256SUMS"), `${zipSha}  Bruce.zip\n`);
  writeFileSync(join(dir, "Bruce.zip.sig"), `${macSigPayload}\n`);
  // 发布说明按 CHANGELOG 真实形态: `- **标题 (卡号)**：面向开发者的说明`, 部分条目正文全在
  // 嵌套子要点里; 新功能 6 条 + 调整 1 条 + 修复 3 条, 覆盖卡号剥离 (纯文本与链接两种写法, C326) 与按小节轮转分配名额。
  const notesText = [
    "## Bruce 0.13.0 发布说明",
    "",
    "### 新功能 (Added)",
    "- **软件更新（[T09](docs/devel/task/T09.json) / [T10](docs/devel/task/T10.json)）**：应用内检查更新, 清单含 `platforms.darwin-universal`",
    "- **看板 Tab 切换（两种密度，[C066](docs/devel/change/C066.json)）**：",
    "  - 嵌套子要点不入摘要",
    "- **锁屏暂停订阅刷新 (C091–C093)**：持久化至 `OnboardingConfiguration.pauseSubscriptionRefreshOnScreenLock`",
    "- **品牌图形徽章**：无卡号条目保留标题",
    "- **第五条新功能 (C094)**：超出名额",
    "- **第六条新功能 (C095)**：超出名额",
    "### 调整与优化 (Changed)",
    "- **看板顶部零输出 (C080)**：移除 `#dashboard-status`",
    "### 修复 (Fixed)",
    "- **诊断码不再直出 (C078)**：`SNAPSHOT_RESTORED` 映射为中文",
    "- **订阅额度按 provider 独立门控 (C077)**：补齐 429 冷却",
    "- **断网闸门 (C076)**：断网时不再退避重试",
    "",
  ].join("\n");
  writeFileSync(join(dir, "notes.md"), notesText);

  const runGen = (extra) => spawnSync(process.execPath, [join(repoRoot, "scripts/generate-update-manifest.mjs"),
    "--version-file", join(dir, "VERSION"),
    "--mac-zip", join(dir, "Bruce.zip"),
    "--mac-sums", join(dir, "SHA256SUMS"),
    "--mac-sig", join(dir, "Bruce.zip.sig"),
    "--notes", join(dir, "notes.md"),
    ...extra], { encoding: "utf8" });
  const expectRejected = (result, keyword, label) => {
    if (result.status === 0) fail(`失败例未被拒绝: ${label}`);
    else if (!result.stderr.includes(keyword)) fail(`${label}: 非零退出但原因不符: ${result.stderr.trim()}`);
    else ok(`失败例: ${label}`);
  };
  const expectManifest = (label, result, path, checks) => {
    if (result.status !== 0) {
      fail(`${label}失败: ${result.stderr.trim()}`);
      return;
    }
    const manifest = JSON.parse(readFileSync(path, "utf8"));
    const bad = checks(manifest).filter(([, pass]) => !pass).map(([name]) => name);
    if (bad.length > 0) fail(`${label}字段不符: ${bad.join(", ")}`);
    else ok(label);
  };

  // 4a. 正例: 固定 pub_date 便于断言; 未传 Windows 参数时清单只有 darwin 条目
  expectManifest("生成器正例: 仅含 darwin-universal, 哈希/签名/URL 与摘要符合 07 §4.2 R1.1",
    runGen(["--tag", "v0.13.0", "--out", join(dir, "latest.json"), "--pub-date", "2026-10-24T00:00:00.000Z"]),
    join(dir, "latest.json"), (m) => [
      ["version", m.version === "0.13.0"],
      ["pub_date 固定", m.pub_date === "2026-10-24T00:00:00.000Z"],
      ["platforms", Object.keys(m.platforms).join() === "darwin-universal"],
      ["sha256", m.platforms["darwin-universal"].sha256 === zipSha],
      ["signature", m.platforms["darwin-universal"].signature === macSigPayload],
      ["url", m.platforms["darwin-universal"].url === "https://github.com/4everSivan/Bruce/releases/download/v0.13.0/Bruce.zip"],
      ["notes 摘要", m.notes === "软件更新; 看板 Tab 切换（两种密度）; 锁屏暂停订阅刷新; 品牌图形徽章; 看板顶部零输出; 诊断码不再直出; 订阅额度按 provider 独立门控; 断网闸门"],
    ]);

  // 4b. 保留接口: 成对传入 --win-setup / --win-sig 时追加 windows-x86_64。末段用反斜杠拼接,
  //     在 POSIX 上是含反斜杠的文件名, 复现 Windows runner 传入整条路径的情形。
  const setupName = "Bruce_0.13.0_x64-setup.exe";
  const setupPath = `${join(dir, "nsis")}\\${setupName}`;
  if (process.platform === "win32") mkdirSync(join(dir, "nsis"));
  writeFileSync(setupPath, Buffer.from("fake-nsis-setup"));
  writeFileSync(`${setupPath}.sig`, "dW50cnVzdGVkIHNpZ25hdHVyZQ==\n");
  expectManifest("生成器保留 Windows 条目接口 (反斜杠路径只取文件名)",
    runGen(["--win-setup", setupPath, "--win-sig", `${setupPath}.sig`, "--out", join(dir, "latest-win.json")]),
    join(dir, "latest-win.json"), (m) => [
      ["url", m.platforms["windows-x86_64"]?.url === `https://github.com/4everSivan/Bruce/releases/download/v0.13.0/${setupName}`],
      ["signature", m.platforms["windows-x86_64"]?.signature === "dW50cnVzdGVkIHNpZ25hdHVyZQ=="],
      ["darwin 条目仍在", m.platforms["darwin-universal"]?.sha256 === zipSha],
    ]);

  // 4c. 失败例
  expectRejected(runGen(["--tag", "v0.13.1", "--out", join(dir, "bad.json")]), "发版 tag",
    "发版 tag 与 VERSION 不一致时拒绝产出");
  expectRejected(runGen(["--win-setup", setupPath, "--out", join(dir, "bad.json")]), "--win-sig",
    "只传 Windows 安装包不传签名时拒绝产出");
  writeFileSync(join(dir, "Bruce.zip.sig"), "\n");
  expectRejected(runGen(["--out", join(dir, "bad.json")]), "Bruce.zip.sig", "空签名拒绝产出清单");
  writeFileSync(join(dir, "Bruce.zip.sig"), `${macSigPayload}\n`);
  writeFileSync(join(dir, "SHA256SUMS"), `${"0".repeat(64)}  Bruce.zip\n`);
  expectRejected(runGen(["--out", join(dir, "bad.json")]), "实算 sha256", "zip 实算哈希与 SHA256SUMS 不一致时拒绝产出");
  if (existsSync(join(dir, "bad.json"))) fail("失败例仍写出了清单文件");

  // 4d. 签名脚本 (依赖 zsh, 仅在 macOS 门禁执行): 以替身 cargo 实跑, 不接触真实私钥
  if (process.platform === "darwin") {
    const dist = join(dir, "dist");
    const bin = join(dir, "bin");
    mkdirSync(dist);
    mkdirSync(bin);
    writeFileSync(join(dist, "Bruce.zip"), zipBytes);
    writeFileSync(join(dist, "SHA256SUMS"), `${zipSha}  Bruce.zip\n`);
    writeFileSync(join(dist, `release-notes-${version}.md`), notesText);
    writeFileSync(join(bin, "cargo"),
      '#!/bin/sh\n[ "$1 $2 $3" = "tauri signer sign" ] || exit 9\nprintf "%s" "$FAKE_SIGNATURE" > "$4.sig"\n');
    chmodSync(join(bin, "cargo"), 0o755);
    const runPrepare = (tag, extraEnv) => {
      const env = { ...process.env, PATH: `${bin}:${process.env.PATH}`, FAKE_SIGNATURE: macSigPayload, ...extraEnv };
      if (!("TAURI_SIGNING_PRIVATE_KEY" in extraEnv)) delete env.TAURI_SIGNING_PRIVATE_KEY;
      return spawnSync("/bin/zsh", [join(repoRoot, "scripts/prepare-update-assets.sh"), tag, dist], { encoding: "utf8", env });
    };
    const manifestPath = join(dist, "latest.json");
    const withKey = { TAURI_SIGNING_PRIVATE_KEY: "placeholder" };
    expectManifest("签名脚本正例: 产出 Bruce.zip.sig 与 latest.json",
      runPrepare(`v${version}`, withKey), manifestPath, (m) => [
        ["version", m.version === version],
        ["signature 取自签名文件", m.platforms["darwin-universal"].signature === macSigPayload],
        ["sha256", m.platforms["darwin-universal"].sha256 === zipSha],
      ]);
    expectRejected(runPrepare(`v${version}`, { ...withKey, FAKE_SIGNATURE: "" }), "签名文件缺失或为空",
      "签名为空时签名脚本失败");
    if (existsSync(manifestPath)) fail("签名失败后仍留有上一轮 latest.json");
    else ok("签名失败时不保留旧清单");
    expectRejected(runPrepare(`v${version}`, {}), "缺少 TAURI_SIGNING_PRIVATE_KEY", "缺私钥时签名脚本失败");
    writeFileSync(join(dist, "release-notes-99.0.0.md"), notesText);
    expectRejected(runPrepare("v99.0.0", withKey), "发版 tag", "tag 与 VERSION 不一致时签名脚本失败");
  }
} finally {
  rmSync(dir, { recursive: true, force: true });
}

// 5. (C114) macOS DMG 磁盘镜像发布契约: 用户初装直观体验 + Release 资产齐备
let packageDmgScript = "";
try {
  packageDmgScript = read("scripts/package-dmg.sh");
} catch {}

if (!packageDmgScript) {
  fail("缺少 scripts/package-dmg.sh (macOS DMG 打包脚本)");
} else {
  ok("scripts/package-dmg.sh 存在");
}
if (!/--dmg/.test(buildTestAppScript)) {
  fail("scripts/build-test-app.sh 未支持 --dmg 参数");
} else {
  ok("build-test-app.sh 支持 --dmg 选项");
}
if (!/build-test-app\.sh --universal --dmg/.test(workflow)) {
  fail("ci.yml 未在 build-release-app 传入 --universal --dmg 构建");
} else {
  ok("ci.yml 流水线已接入 Universal 2 与 DMG 联动构建");
}
if (!/gh release create [^]*dist\/Bruce-\*\.dmg/.test(workflow)) {
  fail("ci.yml release 作业未上传 dist/Bruce-*.dmg 资产");
} else {
  ok("ci.yml release 作业已将 dist/Bruce-*.dmg 纳入 Release 上传清单");
}
if (!/shasum -a 256 Bruce\.zip Bruce-\*\.dmg > SHA256SUMS/.test(workflow)) {
  fail("ci.yml 未将 Bruce-*.dmg 写入 SHA256SUMS");
} else {
  ok("ci.yml 已将 Bruce.zip 与 Bruce-*.dmg 统一写入 SHA256SUMS 校验和");
}

// 6. (C266) 工件解包目标目录必须先创建: tag 场景的新 runner 上 local/ 被 gitignore,
//    `tar -C <dir>` 不会自建目录, 缺 mkdir 会让发版在解包一步失败 (本机与 push 都验证不到)。
const extracts = [...workflow.matchAll(/tar -C (\S+) -xf/g)];
if (extracts.length === 0) {
  fail("ci.yml release 作业未解包 build-release-app 工件 (C266 复用产物链路缺失)");
}
for (const match of extracts) {
  const target = match[1];
  const before = workflow.slice(0, match.index);
  const step = before.slice(before.lastIndexOf("- name:"));
  if (!step.includes(`mkdir -p ${target}`)) {
    fail(`ci.yml 解包 \`tar -C ${target}\` 前未在同一步骤 \`mkdir -p ${target}\` (新 runner 上目录不存在)`);
  } else {
    ok(`解包前创建目标目录 ${target}`);
  }
}

if (failed) {
  process.exit(1);
}
console.log("发布流水线契约测试通过");
