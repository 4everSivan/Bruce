#!/usr/bin/env node
// 从供应商 Coding Plan 目录唯一事实源生成 mac 内置目录 (T56, design/18 R1.4)。
//
//   node scripts/gen-coding-plans.mjs          重新生成 Swift 数据文件
//   node scripts/gen-coding-plans.mjs --check  只校验已提交的生成文件是否与 JSON 一致 (verify-local 使用)
//
// 事实源: config/coding-plans.json
// 产物:   apps/macos/Sources/BruceOnboardingCore/BuiltinCodingPlanCatalog+Data.swift

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const sourcePath = path.join(root, "config/coding-plans.json");
const outputPath = path.join(
  root,
  "apps/macos/Sources/BruceOnboardingCore/BuiltinCodingPlanCatalog+Data.swift",
);

const FORBIDDEN_CLAUDE_DOMAINS = ["anthropic.com", "claude.ai", "claude.com"];

const swiftString = (value) => `"${String(value).replace(/\\/g, "\\\\").replace(/"/g, '\\"')}"`;
const swiftOptionalString = (value) =>
  value === null || value === undefined ? "nil" : swiftString(value);
const swiftNumber = (value, label) => {
  if (typeof value !== "number" || !Number.isFinite(value) || value < 0) {
    throw new Error(`非法数值 (${label}): ${value}`);
  }
  return Number.isInteger(value) ? `${value}.0` : String(value);
};
const swiftStringArray = (items) => `[${(items ?? []).map(swiftString).join(", ")}]`;

function validateCatalog(rawText, catalog) {
  const lower = rawText.toLowerCase();
  for (const domain of FORBIDDEN_CLAUDE_DOMAINS) {
    if (lower.includes(domain)) {
      throw new Error(`违反 Claude 合规红线 (R1.6): coding-plans.json 含禁止域名 ${domain}`);
    }
  }
  if (catalog.schemaVersion !== 1) {
    throw new Error(`coding-plans.json schemaVersion 必须为 1, 实际为: ${catalog.schemaVersion}`);
  }
  if (typeof catalog.updatedAt !== "string" || !/^\d{4}-\d{2}-\d{2}(\.\d+)?$/.test(catalog.updatedAt)) {
    throw new Error(`coding-plans.json updatedAt 格式不合法: ${catalog.updatedAt}`);
  }
  const usdCny = catalog.fxRates?.USD_CNY;
  if (typeof usdCny !== "number" || !Number.isFinite(usdCny) || usdCny <= 0) {
    throw new Error(`coding-plans.json fxRates.USD_CNY 非法: ${usdCny}`);
  }
  if (!Array.isArray(catalog.vendors) || catalog.vendors.length === 0 || catalog.vendors.length > 200) {
    throw new Error("coding-plans.json vendors 必须非空且不超过 200 条");
  }
  const seenVendorIds = new Set();
  for (const vendor of catalog.vendors) {
    const key = String(vendor.id ?? "").trim().toLowerCase();
    if (!key || seenVendorIds.has(key)) {
      throw new Error(`coding-plans.json 存在空或重复 vendor id: ${vendor.id}`);
    }
    seenVendorIds.add(key);
    if (!["domestic", "overseas"].includes(vendor.region)) {
      throw new Error(`vendor ${vendor.id} region 非法: ${vendor.region}`);
    }
    if (!["CNY", "USD"].includes(vendor.currency)) {
      throw new Error(`vendor ${vendor.id} currency 非法: ${vendor.currency}`);
    }
    if (!["subscription", "balance"].includes(vendor.billingKind)) {
      throw new Error(`vendor ${vendor.id} billingKind 非法: ${vendor.billingKind}`);
    }
    if (vendor.billingKind === "subscription" && (!Array.isArray(vendor.tiers) || vendor.tiers.length === 0)) {
      throw new Error(`subscription vendor ${vendor.id} 必须声明至少 1 个 tier`);
    }
    const seenTierIds = new Set();
    for (const tier of vendor.tiers ?? []) {
      const tKey = String(tier.id ?? "").trim().toLowerCase();
      if (!tKey || seenTierIds.has(tKey)) {
        throw new Error(`vendor ${vendor.id} 存在空或重复 tier id: ${tier.id}`);
      }
      seenTierIds.add(tKey);
      swiftNumber(tier.monthly, `${vendor.id}.${tier.id}.monthly`);
      swiftNumber(tier.annualMonthly, `${vendor.id}.${tier.id}.annualMonthly`);
    }
  }
}

function renderPlanAliases(planAliases) {
  const entries = Object.entries(planAliases ?? {});
  if (entries.length === 0) return "[:]";
  const body = entries
    .map(([tierId, aliases]) => `                ${swiftString(tierId)}: ${swiftStringArray(aliases)},`)
    .join("\n");
  return `[\n${body}\n            ]`;
}

function renderTiers(tiers) {
  if (!tiers || tiers.length === 0) return "[]";
  const rows = tiers.map(
    (tier) =>
      `                CodingPlanTier(\n` +
      `                    id: ${swiftString(tier.id)},\n` +
      `                    name: ${swiftString(tier.name)},\n` +
      `                    monthly: ${swiftNumber(tier.monthly, `${tier.id}.monthly`)},\n` +
      `                    annualMonthly: ${swiftNumber(tier.annualMonthly, `${tier.id}.annualMonthly`)},\n` +
      `                    note: ${swiftString(tier.note ?? "")}\n` +
      `                ),`,
  );
  return `[\n${rows.join("\n")}\n            ]`;
}

function renderVendor(vendor) {
  const aliases = vendor.aliasProviderIds ?? [];
  return [
    "        CodingPlanVendor(",
    `            id: ${swiftString(vendor.id)},`,
    `            displayName: ${swiftString(vendor.displayName)},`,
    `            region: .${vendor.region},`,
    `            currency: .${vendor.currency.toLowerCase()},`,
    `            billingKind: .${vendor.billingKind},`,
    `            integratedProviderId: ${swiftOptionalString(vendor.integratedProviderId)},`,
    `            aliasProviderIds: ${swiftStringArray(aliases)},`,
    `            brandIconId: ${swiftString(vendor.brandIconId)},`,
    `            brandColor: CodingPlanBrandColor(light: ${swiftString(vendor.brandColor.light)}, dark: ${swiftString(vendor.brandColor.dark)}),`,
    "            modelMatching: CodingPlanModelMatching(",
    `                vendors: ${swiftStringArray(vendor.modelMatching?.vendors)},`,
    `                modelPrefixes: ${swiftStringArray(vendor.modelMatching?.modelPrefixes)},`,
    `                agentIds: ${swiftStringArray(vendor.modelMatching?.agentIds)}`,
    "            ),",
    `            planAliases: ${renderPlanAliases(vendor.planAliases)},`,
    `            quotaRule: ${swiftString(vendor.quotaRule ?? "")},`,
    `            priceSource: ${swiftString(vendor.priceSource ?? "")},`,
    `            tiers: ${renderTiers(vendor.tiers)}`,
    "        ),",
  ].join("\n");
}

function render(catalog) {
  return [
    "// 本文件由 scripts/gen-coding-plans.mjs 生成, 请勿手改 (T56, design/18 R1.4)。",
    "// 事实源: config/coding-plans.json (与 Rust collector-domain 同源);",
    "// 修改目录后运行 `node scripts/gen-coding-plans.mjs`, verify-local 以 --check 拦截漂移。",
    "",
    "extension BuiltinCodingPlanCatalog {",
    `    public static let builtinSchemaVersion: Int = ${catalog.schemaVersion}`,
    `    public static let builtinUpdatedAt: String = ${swiftString(catalog.updatedAt)}`,
    `    public static let builtinFxRates = CodingPlanFxRates(usdCny: ${swiftNumber(catalog.fxRates.USD_CNY, "fxRates.USD_CNY")})`,
    "    public static let builtinVendors: [CodingPlanVendor] = [",
    ...catalog.vendors.map(renderVendor),
    "    ]",
    "}",
    "",
  ].join("\n");
}

const rawText = fs.readFileSync(sourcePath, "utf8");
const catalog = JSON.parse(rawText);
validateCatalog(rawText, catalog);
const expected = render(catalog);

if (process.argv.includes("--check")) {
  const actual = fs.existsSync(outputPath) ? fs.readFileSync(outputPath, "utf8") : "";
  if (actual !== expected) {
    console.error(
      "mac 内置 Coding Plan 目录与 config/coding-plans.json 不一致: 请运行 node scripts/gen-coding-plans.mjs 并提交生成文件",
    );
    process.exit(1);
  }
  const subCount = catalog.vendors.filter((v) => v.billingKind === "subscription").length;
  const balCount = catalog.vendors.filter((v) => v.billingKind === "balance").length;
  console.log(`Coding plans catalog check passed: ${subCount} subscription + ${balCount} balance vendors`);
} else {
  fs.writeFileSync(outputPath, expected);
  console.log(`Wrote ${path.relative(root, outputPath)}`);
}
