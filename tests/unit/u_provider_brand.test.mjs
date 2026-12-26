// @managed-by: test-anything
// @module: provider_brand
// @type: unit_test
// @cases_doc: tests/docs/cases/u_provider_brand_cases.md
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import vm from "node:vm";

const here = dirname(fileURLToPath(import.meta.url));
const repoRoot = join(here, "..", "..");
const local = JSON.parse(
  readFileSync(join(here, "..", "fixtures", "provider_brand_fixtures.json"), "utf8")
);
const brand = JSON.parse(readFileSync(join(repoRoot, local.brand_cases_path), "utf8"));

const context = { window: {} };
vm.createContext(context);
vm.runInContext(readFileSync(join(repoRoot, local.provider_glyph_source), "utf8"), context);
const glyphs = context.window.BRUCE_PROVIDER_GLYPHS;

const registryContext = { window: {} };
vm.createContext(registryContext);
vm.runInContext(
  readFileSync(join(repoRoot, local.brand_registry_generated_path), "utf8"),
  registryContext
);
const registry = registryContext.window.BRUCE_BRAND_REGISTRY;
const registrySource = JSON.parse(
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
    assert.equal(typeof glyph.vb, "string", `${key}.vb`);
    assert.ok(glyph.vb.length > 0, `${key}.vb 为空`);
    assert.ok(Array.isArray(glyph.shapes), `${key}.shapes 必须是数组`);
    assert.ok(glyph.shapes.length > 0, `${key}.shapes 为空`);
    for (const shape of glyph.shapes) {
      assert.ok(Array.isArray(shape), `${key} shape 必须是数组`);
      assert.ok(
        shape.length === 2 || shape.length === 3,
        `${key} shape 必须是 [path, opacity] 或多色 [path, opacity, colorHex]`
      );
      assert.equal(typeof shape[0], "string", `${key} path`);
      assert.ok(shape[0].length > 0, `${key} path 为空`);
      assert.equal(typeof shape[1], "number", `${key} opacity`);
      assert.ok(Number.isFinite(shape[1]), `${key} opacity 必须是有限数`);
      if (shape.length === 3) {
        assert.equal(typeof shape[2], "string", `${key} colorHex`);
        assert.match(shape[2], /^#[0-9a-fA-F]{6}$/, `${key} colorHex 格式非法: ${shape[2]}`);
      }
    }
  }
  // T62: Google One AI 四色图形须携带 4 条原生十六进制路径, 其余单色图标保持 2 元组
  assert.equal(glyphs.googleOne.shapes.length, 4, "googleOne 应为 4 色路径");
  assert.deepEqual(
    Array.from(glyphs.googleOne.shapes, (shape) => shape[2]),
    ["#34a853", "#4285f4", "#ea4335", "#fbbc04"],
    "googleOne 四色路径顺序与官方色值须一致"
  );
  for (const [key, glyph] of entries) {
    if (key === "googleOne") continue;
    for (const shape of glyph.shapes) {
      assert.equal(shape.length, 2, `单色图标 ${key} 不应误带 colorHex`);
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
  const dataKeys = [
    "schemaVersion",
    "updatedAt",
    "nothingRamp",
    "agentTiers",
    "providerPrefixes",
    "providerDisplayNames",
    "statusLabels",
    "statusTones",
  ];
  const helperKeys = ["utf8Bytes", "fnv1a64"];
  // Act + Assert
  assert.ok(registry, "生成物应挂载 window.BRUCE_BRAND_REGISTRY");
  assert.equal(registry.schemaVersion, 1, "schemaVersion 应为 1");
  assert.deepEqual(
    Object.keys(registry).sort(),
    [...dataKeys, ...helperKeys].sort(),
    "生成物应只含 JSON 分区与两个散列辅助函数"
  );
  for (const key of dataKeys) {
    // vm 上下文的原型与宿主不同，先经 JSON 归一化再比较结构。
    assert.deepEqual(
      JSON.parse(JSON.stringify(registry[key])),
      registrySource[key],
      `${key} 与 config/brand-registry.json 不一致`
    );
  }
  for (const key of helperKeys) {
    assert.equal(typeof registry[key], "function", `${key} 应为可调用函数`);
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

// @case: UT-provider_brand-007
// @feature: FP-provider_brand-07
// @scenario: normal
test("UT-provider_brand-007: 未知身份散列与三端口径一致", () => {
  // Arrange
  const vectors = new Map([
    ["", 0xcbf29ce484222325n],
    ["a", 0xaf63dc4c8601ec8cn],
    ["foobar", 0x85944171f73967e8n],
  ]);
  const samples = ["", "a", "中", "😀", "claude-code", "未知-agent"];
  // Act + Assert
  for (const text of samples) {
    assert.deepEqual(
      Array.from(registry.utf8Bytes(text)),
      Array.from(new TextEncoder().encode(text)),
      `utf8Bytes(${JSON.stringify(text)}) 应与 UTF-8 编码一致`
    );
  }
  for (const [text, expected] of vectors) {
    assert.equal(registry.fnv1a64(text), expected, `fnv1a64(${JSON.stringify(text)}) 已知向量不匹配`);
  }
  const hash = registry.fnv1a64("claude-code");
  assert.equal(typeof hash, "bigint", "散列结果应为 BigInt");
  assert.ok(hash >= 0n && hash <= 0xffffffffffffffffn, "散列应落在 64 位无符号范围");
  assert.notEqual(registry.fnv1a64("claude-code"), registry.fnv1a64("claude"), "不同身份不得散列到同一值");
});
