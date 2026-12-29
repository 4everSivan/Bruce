#!/usr/bin/env node
// 生成品牌注册表产物 (C263)。
//
// 输入: config/brand-registry.json（Nothing 色阶 + 已知 Agent 固定档位）
// 输出:
//   - apps/macos/Sources/BruceAppCore/BrandRegistryGenerated.swift（Swift 常量）
//   - core/collector/crates/collector-policy/src/provider_registry_generated.rs（provider 前缀归一）
//
// 新增客户端时在文末 outputs 追加「目标路径 + 生成函数」，色值与档位只维护这一份 JSON。
// 未知 Agent 的落档散列为 UTF-8 字节上的 64-bit FNV-1a，各端须一致。
//
// 用法:
//   node scripts/gen-brand-registry.mjs            # 生成/刷新产物
//   node scripts/gen-brand-registry.mjs --check    # 校验产物与 JSON 一致 (verify-local / CI)

import { readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const repoRoot = join(dirname(fileURLToPath(import.meta.url)), "..");
const sourcePath = join(repoRoot, "config/brand-registry.json");
const swiftOut = join(repoRoot, "apps/macos/Sources/BruceAppCore/BrandRegistryGenerated.swift");
// C268: provider 前缀归一由共享策略 crate 直接消费同一份注册表。
const policyRustOut = join(
  repoRoot,
  "core/collector/crates/collector-policy/src/provider_registry_generated.rs"
);

const REGISTRY = JSON.parse(readFileSync(sourcePath, "utf8"));

function fail(message) {
  console.error(`品牌注册表无效: ${message}`);
  process.exit(1);
}

function validate() {
  if (REGISTRY.schemaVersion !== 1) fail(`schemaVersion 必须为 1，实际 ${REGISTRY.schemaVersion}`);
  for (const mode of ["dark", "light"]) {
    const ramp = REGISTRY.nothingRamp?.[mode];
    if (!Array.isArray(ramp) || ramp.length !== 5) fail(`nothingRamp.${mode} 必须恰好 5 档`);
    for (const color of ramp) {
      if (!/^#[0-9A-Fa-f]{6}$/.test(color)) fail(`nothingRamp.${mode} 含非法色值 ${color}`);
    }
  }
  const tiers = REGISTRY.agentTiers || {};
  for (const [agent, tier] of Object.entries(tiers)) {
    if (!agent.trim()) fail("agentTiers 含空 agent id");
    if (!Number.isInteger(tier) || tier < 0 || tier >= 5) {
      fail(`agentTiers.${agent} 必须为 0..4 的整数`);
    }
  }
  const prefixes = REGISTRY.providerPrefixes;
  if (!Array.isArray(prefixes) || prefixes.length === 0) {
    fail("providerPrefixes 必须是非空数组");
  }
  for (const entry of prefixes) {
    if (!entry.prefix || !entry.provider) fail("providerPrefixes 条目缺少 prefix/provider");
  }
  const names = REGISTRY.providerDisplayNames || {};
  for (const [provider, name] of Object.entries(names)) {
    if (!provider.trim() || !name.trim()) fail(`providerDisplayNames.${provider} 无效`);
  }
  const labels = REGISTRY.statusLabels || {};
  for (const [state, label] of Object.entries(labels)) {
    if (!state.trim() || !label.trim()) fail(`statusLabels.${state} 无效`);
  }
  const tones = REGISTRY.statusTones || {};
  const allowedTones = new Set(["ok", "warn", "error", "neutral"]);
  for (const table of ["collection", "collectionWithData", "section"]) {
    const entries = tones[table] || {};
    for (const [state, tone] of Object.entries(entries)) {
      if (!allowedTones.has(tone)) fail(`statusTones.${table}.${state} 非法灯色 ${tone}`);
    }
  }
}

function sortedMap(object) {
  return Object.entries(object || {}).sort(([left], [right]) =>
    left.localeCompare(right, "en")
  );
}

function sortedTiers() {
  return Object.entries(REGISTRY.agentTiers || {}).sort(([left], [right]) =>
    left.localeCompare(right, "en")
  );
}

function generatePolicyRust() {
  const prefixes = REGISTRY.providerPrefixes
    .map(({ prefix, provider }) => `    (${JSON.stringify(prefix)}, ${JSON.stringify(provider)}),`)
    .join("\n");
  return `//! 本文件由 scripts/gen-brand-registry.mjs 生成, 请勿手改 (C268)。
//!
//! 唯一事实源: \`config/brand-registry.json\` 的 \`providerPrefixes\`。
//! 修改后运行 \`node scripts/gen-brand-registry.mjs\`; verify-local 以 \`--check\` 拦截漂移。

/// service / section ID 前缀 -> provider rawValue (按序首个命中)。
pub(crate) const PROVIDER_PREFIXES: [(&str, &str); ${REGISTRY.providerPrefixes.length}] = [
${prefixes}
];
`;
}

function generateSwift() {
  const tiers = sortedTiers()
    .map(([agent, tier]) => `        "${agent}": ${tier},`)
    .join("\n");
  return `// 本文件由 scripts/gen-brand-registry.mjs 生成, 请勿手改 (C263)。
// 修改 config/brand-registry.json 后运行 node scripts/gen-brand-registry.mjs;
// verify-local 以 --check 拦截漂移。
package enum BrandRegistryGenerated {
    /// 注册表版本 (与 JSON schemaVersion 一致)。
    package static let schemaVersion = ${REGISTRY.schemaVersion}

    /// Nothing 深色档 (亮→暗)。
    package static let nothingRampDark: [String] = [
${REGISTRY.nothingRamp.dark.map((color) => `        "${color}",`).join("\n")}
    ]

    /// Nothing 浅色档 (杏色, 深→浅)。
    package static let nothingRampLight: [String] = [
${REGISTRY.nothingRamp.light.map((color) => `        "${color}",`).join("\n")}
    ]

    /// 已知 agent 的固定档位; 未知 agent 由调用方用 FNV-1a 散列落档。
    package static let nothingAgentTiers: [String: Int] = [
${tiers}
    ]

    /// service / section ID 前缀 -> provider rawValue (按序首个命中, C268)。
    package static let providerPrefixes: [(prefix: String, provider: String)] = [
${REGISTRY.providerPrefixes
  .map(({ prefix, provider }) => `        (${JSON.stringify(prefix)}, ${JSON.stringify(provider)}),`)
  .join("\n")}
    ]

    /// 多账号分组展示名 (C268)。
    package static let providerDisplayNames: [String: String] = [
${sortedMap(REGISTRY.providerDisplayNames)
  .map(([provider, name]) => `        ${JSON.stringify(provider)}: ${JSON.stringify(name)},`)
  .join("\n")}
    ]

    /// 状态码 -> 中文态名 (统一词表, C268)。
    package static let statusLabels: [String: String] = [
${sortedMap(REGISTRY.statusLabels)
  .map(([state, label]) => `        ${JSON.stringify(state)}: ${JSON.stringify(label)},`)
  .join("\n")}
    ]

    /// 采集态基础灯色。
    package static let collectionTones: [String: String] = [
${sortedMap(REGISTRY.statusTones.collection)
  .map(([state, tone]) => `        ${JSON.stringify(state)}: ${JSON.stringify(tone)},`)
  .join("\n")}
    ]

    /// 有数据时 idle / refreshing / loading 的灯色覆盖。
    package static let collectionTonesWithData: [String: String] = [
${sortedMap(REGISTRY.statusTones.collectionWithData)
  .map(([state, tone]) => `        ${JSON.stringify(state)}: ${JSON.stringify(tone)},`)
  .join("\n")}
    ]

    /// 订阅 section 状态 -> 灯色。
    package static let sectionTones: [String: String] = [
${sortedMap(REGISTRY.statusTones.section)
  .map(([state, tone]) => `        ${JSON.stringify(state)}: ${JSON.stringify(tone)},`)
  .join("\n")}
    ]
}
`;
}

function readIfExists(path) {
  try {
    return readFileSync(path, "utf8");
  } catch {
    return null;
  }
}

validate();
const outputs = [
  [swiftOut, generateSwift()],
  [policyRustOut, generatePolicyRust()],
];

if (process.argv.includes("--check")) {
  const drift = outputs
    .filter(([path, content]) => readIfExists(path) !== content)
    .map(([path]) => path.replace(`${repoRoot}/`, ""));
  if (drift.length) {
    console.error(
      `品牌注册表产物与 config/brand-registry.json 不一致, 请运行 scripts/gen-brand-registry.mjs:\n  ${drift.join("\n  ")}`
    );
    process.exit(1);
  }
  console.log("ok: 品牌注册表产物与 config/brand-registry.json 一致");
} else {
  for (const [path, content] of outputs) writeFileSync(path, content);
  console.log(`已生成品牌注册表产物: ${outputs.map(([path]) => path.replace(`${repoRoot}/`, "")).join(", ")}`);
}
