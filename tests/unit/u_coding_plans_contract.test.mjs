// @module: coding_plans_contract
// @type: unit_test
// T56 (design/18 R1.2 / R1.4 / R1.6): config/coding-plans.json 契约与合规红线守卫
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import vm from "node:vm";

const here = dirname(fileURLToPath(import.meta.url));
const repoRoot = join(here, "..", "..");

const codingPlansRaw = readFileSync(join(repoRoot, "config/coding-plans.json"), "utf8");
const codingPlans = JSON.parse(codingPlansRaw);
const pricingCatalog = JSON.parse(
  readFileSync(join(repoRoot, "config/pricing-catalog.json"), "utf8")
);
const iconSources = JSON.parse(
  readFileSync(join(repoRoot, "docs/assets/provider-icons/SOURCES.json"), "utf8")
);

const glyphContext = { window: {} };
vm.createContext(glyphContext);
vm.runInContext(
  readFileSync(join(repoRoot, "apps/win/src/provider-brand.js"), "utf8"),
  glyphContext
);
const glyphs = glyphContext.window.BRUCE_PROVIDER_GLYPHS;

test("T56-R1.2: 顶层契约与 16+1 供应商分类口径完整", () => {
  assert.equal(codingPlans.schemaVersion, 1);
  assert.match(codingPlans.updatedAt, /^\d{4}-\d{2}-\d{2}(\.\d+)?$/);
  assert.equal(typeof codingPlans.fxRates?.USD_CNY, "number");
  assert.ok(Number.isFinite(codingPlans.fxRates.USD_CNY) && codingPlans.fxRates.USD_CNY > 0);
  assert.ok(Array.isArray(codingPlans.vendors));

  const subscriptions = codingPlans.vendors.filter((v) => v.billingKind === "subscription");
  const balances = codingPlans.vendors.filter((v) => v.billingKind === "balance");
  const domesticSubs = subscriptions.filter((v) => v.region === "domestic");
  const overseasSubs = subscriptions.filter((v) => v.region === "overseas");
  const integratedSubs = subscriptions.filter((v) => v.integratedProviderId !== null);

  assert.equal(subscriptions.length, 16, "Coding Plan 订阅厂商应为 16 家");
  assert.equal(domesticSubs.length, 7, "国内 Coding Plan 应为 7 家");
  assert.equal(overseasSubs.length, 9, "国外 Coding Plan 应为 9 家");
  assert.equal(integratedSubs.length, 10, "已接入额度监控的 Coding Plan 应为 10 家");
  assert.equal(balances.length, 1, "余额型厂商首批应为 1 家 (DeepSeek)");
  assert.equal(balances[0].id, "deepseek");
  assert.equal(balances[0].region, "domestic");
  assert.equal(balances[0].currency, "CNY");
});

test("T56-R1.2: 供应商与档位字段合法且 ID 全局唯一", () => {
  const hexColor = /^#[0-9a-fA-F]{6}$/;
  const seenVendorIds = new Set();

  for (const vendor of codingPlans.vendors) {
    const key = String(vendor.id).trim().toLowerCase();
    assert.ok(key.length > 0, "vendor.id 不得为空");
    assert.ok(!seenVendorIds.has(key), `vendor.id 重复: ${vendor.id}`);
    seenVendorIds.add(key);

    assert.ok(vendor.displayName && vendor.displayName.trim().length > 0, `${vendor.id}.displayName`);
    assert.ok(["domestic", "overseas"].includes(vendor.region), `${vendor.id}.region 非法`);
    assert.ok(["CNY", "USD"].includes(vendor.currency), `${vendor.id}.currency 非法`);
    assert.ok(["subscription", "balance"].includes(vendor.billingKind), `${vendor.id}.billingKind 非法`);
    assert.match(vendor.brandColor.light, hexColor, `${vendor.id}.brandColor.light`);
    assert.match(vendor.brandColor.dark, hexColor, `${vendor.id}.brandColor.dark`);

    if (vendor.billingKind === "subscription") {
      assert.ok(Array.isArray(vendor.tiers) && vendor.tiers.length > 0, `${vendor.id}.tiers 不得为空`);
    } else {
      assert.ok(Array.isArray(vendor.tiers), `${vendor.id}.tiers 必须为数组`);
    }

    const seenTierIds = new Set();
    for (const tier of vendor.tiers) {
      const tKey = String(tier.id).trim().toLowerCase();
      assert.ok(tKey.length > 0, `${vendor.id} tier.id 不得为空`);
      assert.ok(!seenTierIds.has(tKey), `${vendor.id} tier.id 重复: ${tier.id}`);
      seenTierIds.add(tKey);
      assert.ok(typeof tier.monthly === "number" && Number.isFinite(tier.monthly) && tier.monthly >= 0);
      assert.ok(
        typeof tier.annualMonthly === "number" &&
          Number.isFinite(tier.annualMonthly) &&
          tier.annualMonthly >= 0
      );
    }
  }
});

test("T56-R1.4: 全量 17 家供应商 brandIconId 均登记 SOURCES.json 且无字母回退", () => {
  for (const vendor of codingPlans.vendors) {
    const iconId = vendor.brandIconId;
    assert.ok(iconId in iconSources.icons, `${vendor.id} 的 brandIconId (${iconId}) 未登记 SOURCES.json`);
    assert.ok(iconId in glyphs, `${vendor.id} 的 brandIconId (${iconId}) 未生成矢量图形`);
  }
});

test("T56-R1.2/R2.1: modelMatching.vendors 全部对应真实 pricing-catalog.json 厂商名", () => {
  const realVendors = new Set(pricingCatalog.models.map((m) => m.vendor));
  for (const vendor of codingPlans.vendors) {
    for (const declaredVendor of vendor.modelMatching.vendors) {
      assert.ok(
        realVendors.has(declaredVendor),
        `${vendor.id} 声明了 pricing-catalog.json 中不存在的 vendor: ${declaredVendor}`
      );
    }
  }
});

test("T56-R1.6: Claude 价格来源合规红线守卫（严禁官方域名）", () => {
  const forbiddenDomains = ["anthropic.com", "claude.ai", "claude.com"];
  const lowerRaw = codingPlansRaw.toLowerCase();
  for (const domain of forbiddenDomains) {
    assert.ok(
      !lowerRaw.includes(domain),
      `config/coding-plans.json 违反 R1.6 合规红线，包含禁止域名: ${domain}`
    );
  }
  const claude = codingPlans.vendors.find((v) => v.id === "claude");
  assert.ok(claude, "缺少 claude 厂商定义");
  assert.ok(
    claude.priceSource.includes("第三方"),
    `claude.priceSource 必须明确标注第三方比价出处，实际: ${claude.priceSource}`
  );
});
