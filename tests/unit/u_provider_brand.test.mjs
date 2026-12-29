// @managed-by: test-anything
// @module: provider_brand
// @type: unit_test
// @cases_doc: tests/docs/cases/u_provider_brand_cases.md
import test from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const repoRoot = join(here, "..", "..");
const local = JSON.parse(
  readFileSync(join(here, "..", "fixtures", "provider_brand_fixtures.json"), "utf8")
);
const brand = JSON.parse(readFileSync(join(repoRoot, local.brand_cases_path), "utf8"));

// 图形数据由生成器归一化后输出, 与写入 Swift 产物的是同一份。
const glyphs = JSON.parse(
  execFileSync(process.execPath, [join(repoRoot, local.glyph_generator_path), "--dump-json"], {
    encoding: "utf8",
  })
);
const registry = JSON.parse(
  readFileSync(join(repoRoot, local.brand_registry_path), "utf8")
);

// @case: UT-provider_brand-001
// @feature: FP-provider_brand-01
// @scenario: normal
test("UT-provider_brand-001: Agent glyph 覆盖", () => {
  // Arrange
  const agents = brand.agents;
  // Act + Assert
  assert.deepEqual(Object.keys(glyphs).sort(), [...local.expected_glyph_keys].sort());
  for (const agent of agents) {
    if (!agent.glyph) continue;
    assert.ok(agent.glyph in glyphs, `${agent.id} 的 glyph 未登记: ${agent.glyph}`);
  }
});

// @case: UT-provider_brand-002
// @feature: FP-provider_brand-02
// @scenario: normal
test("UT-provider_brand-002: 模型 glyph 覆盖", () => {
  // Arrange
  const models = brand.models;
  // Act + Assert
  for (const model of models) {
    if (!model.glyph) continue;
    assert.ok(model.glyph in glyphs, `${model.key} 的 glyph 未登记: ${model.glyph}`);
  }
});

// @case: UT-provider_brand-003
// @feature: FP-provider_brand-03
// @scenario: boundary
test("UT-provider_brand-003: 几何结构合法", () => {
  // Arrange
  const entries = Object.entries(glyphs);
  // Act + Assert
  assert.equal(entries.length, local.expected_glyph_keys.length);
  for (const [key, glyph] of entries) {
    assert.equal(typeof glyph.viewBox, "string", `${key}.viewBox`);
    assert.ok(glyph.viewBox.length > 0, `${key}.viewBox 为空`);
    assert.ok(Array.isArray(glyph.shapes), `${key}.shapes 必须是数组`);
    assert.ok(glyph.shapes.length > 0, `${key}.shapes 为空`);
    for (const shape of glyph.shapes) {
      assert.equal(typeof shape.d, "string", `${key} path`);
      assert.ok(shape.d.length > 0, `${key} path 为空`);
      assert.ok(Number.isFinite(shape.opacity), `${key} opacity 必须是有限数`);
      if (shape.colorHex != null) {
        assert.match(shape.colorHex, /^#[0-9a-fA-F]{6}$/, `${key} colorHex 格式非法: ${shape.colorHex}`);
      }
    }
  }
  // T62: Google One AI 四色图形须携带 4 条原生十六进制路径, 其余图标不带颜色
  assert.equal(glyphs.googleOne.shapes.length, 4, "googleOne 应为 4 色路径");
  assert.deepEqual(
    glyphs.googleOne.shapes.map((shape) => shape.colorHex),
    ["#34a853", "#4285f4", "#ea4335", "#fbbc04"],
    "googleOne 四色路径顺序与官方色值须一致"
  );
  for (const [key, glyph] of entries) {
    if (key === "googleOne") continue;
    for (const shape of glyph.shapes) {
      assert.ok(shape.colorHex == null, `单色图标 ${key} 不应误带 colorHex`);
    }
  }
});

// @case: UT-provider_brand-004
// @feature: FP-provider_brand-04
// @scenario: exception
test("UT-provider_brand-004: 未知身份不回退到假图标", () => {
  // Arrange
  const unknown = new Set([...brand.unknownAgents, ...brand.unknownModels, ...local.unknown_identifiers]);
  // Act + Assert
  assert.ok(unknown.size > 0);
  for (const id of unknown) {
    assert.equal(glyphs[id], undefined, `未登记身份不应出现在 glyph 表: ${id}`);
  }
});

// @case: UT-provider_brand-005
// @feature: FP-provider_brand-05
// @scenario: normal
test("UT-provider_brand-005: 注册表生成产物与 JSON 单源一致", () => {
  // Arrange
  const swift = readFileSync(join(repoRoot, local.brand_registry_generated_path), "utf8");
  const policy = readFileSync(join(repoRoot, local.brand_registry_policy_path), "utf8");
  // Act + Assert
  assert.equal(registry.schemaVersion, 1, "schemaVersion 应为 1");
  assert.ok(swift.includes(`static let schemaVersion = ${registry.schemaVersion}`), "Swift 产物 schemaVersion 不一致");
  for (const [agent, tier] of Object.entries(registry.agentTiers)) {
    assert.ok(swift.includes(`"${agent}": ${tier},`), `Swift 产物缺少 agent 档位: ${agent}`);
  }
  for (const color of [...registry.nothingRamp.dark, ...registry.nothingRamp.light]) {
    assert.ok(swift.includes(`"${color}",`), `Swift 产物缺少色值: ${color}`);
  }
  for (const { prefix, provider } of registry.providerPrefixes) {
    const row = `("${prefix}", "${provider}"),`;
    assert.ok(swift.includes(row), `Swift 产物缺少前缀: ${prefix}`);
    assert.ok(policy.includes(row), `策略 crate 产物缺少前缀: ${prefix}`);
  }
});

// @case: UT-provider_brand-006
// @feature: FP-provider_brand-06
// @scenario: boundary
test("UT-provider_brand-006: 注册表结构边界", () => {
  // Arrange
  const hex = /^#[0-9a-fA-F]{6}$/;
  const allowedTones = new Set(["ok", "warn", "error", "neutral"]);
  // Act + Assert
  for (const mode of ["dark", "light"]) {
    const ramp = registry.nothingRamp[mode];
    assert.equal(ramp.length, 5, `nothingRamp.${mode} 应为 5 阶`);
    for (const color of ramp) assert.match(color, hex, `nothingRamp.${mode} 含非法色值: ${color}`);
  }

  for (const [agent, tier] of Object.entries(registry.agentTiers)) {
    assert.ok(agent.length > 0, "agent 档位键不得为空");
    assert.ok(Number.isInteger(tier) && tier >= 0 && tier <= 4, `${agent} 档位越界: ${tier}`);
  }
  for (const agent of brand.agents) {
    assert.ok(agent.id in registry.agentTiers, `品牌表 agent 缺少档位: ${agent.id}`);
  }

  const prefixes = registry.providerPrefixes.map((row) => row.prefix);
  assert.ok(prefixes.length > 0, "providerPrefixes 不得为空");
  assert.equal(new Set(prefixes).size, prefixes.length, "providerPrefixes.prefix 必须唯一");
  for (const row of registry.providerPrefixes) {
    assert.ok(row.prefix.length > 0, "prefix 不得为空");
    assert.ok(row.provider.length > 0, "provider 不得为空");
    assert.ok(row.provider in registry.providerDisplayNames, `provider 缺少展示名: ${row.provider}`);
  }
  for (const [provider, name] of Object.entries(registry.providerDisplayNames)) {
    assert.ok(provider.length > 0 && name.length > 0, "展示名键值不得为空");
  }
  for (const [code, label] of Object.entries(registry.statusLabels)) {
    assert.ok(code.length > 0 && label.length > 0, "状态词键值不得为空");
  }
  for (const group of ["collection", "collectionWithData", "section"]) {
    assert.ok(registry.statusTones[group], `statusTones 缺少分组 ${group}`);
    for (const [code, tone] of Object.entries(registry.statusTones[group])) {
      assert.ok(code in registry.statusLabels, `statusTones.${group} 的状态 ${code} 未登记词表`);
      assert.ok(allowedTones.has(tone), `statusTones.${group}.${code} 灯色非法: ${tone}`);
    }
  }
});
