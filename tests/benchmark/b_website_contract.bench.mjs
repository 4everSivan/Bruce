// @managed-by: test-anything
// @module: website_contract
// @type: benchmark
// @cases_doc: tests/docs/cases/b_website_contract_cases.md
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const repoRoot = join(here, "..", "..");
const local = JSON.parse(
  readFileSync(join(here, "..", "fixtures", "website_contract_fixtures.json"), "utf8")
);
const siteRoot = join(repoRoot, local.site_root);
const html = readFileSync(join(siteRoot, "index.html"), "utf8");
const dataSource = readFileSync(join(siteRoot, "js", "data.js"), "utf8");

const benches = [];
function bench(name, fn) {
  benches.push({ name, fn });
}

export const meta = {
  module: "website_contract",
  cases: ["BM-website_contract-001"],
};

function scanContracts() {
  if (!html.includes(local.download_url)) throw new Error("missing download url");
  for (const id of local.required_ids) {
    if (!html.includes(`id="${id}"`)) throw new Error(`missing element ${id}`);
  }
  const headlines = [...html.matchAll(/<h([12])>([\s\S]*?)<\/h\1>/g)].map((match) => match[2].replace(/<[^>]+>/g, "").trim());
  if (headlines.length !== local.headlines.length) throw new Error("headlines");
  const icons = [...dataSource.matchAll(/\b(?:icon|image|glyph): "([^"]+)"/g)];
  if (icons.length !== local.expected_agent_sources + local.expected_provider_sources) throw new Error("sources");
  return headlines.length + icons.length;
}

// @case: BM-website_contract-001
// @feature: FP-website_contract-02
// @scenario: hotspot
bench("BM-website_contract-001: 官网源码契约扫描", () => {
  const iterations = 2000;
  for (let i = 0; i < 100; i += 1) scanContracts();
  const start = performance.now();
  for (let i = 0; i < iterations; i += 1) scanContracts();
  const totalMs = performance.now() - start;
  return {
    id: "BM-website_contract-001",
    module: "website_contract",
    workload: "index.html download/elements/headlines + data.js sources",
    iterations,
    total_ms: Number(totalMs.toFixed(3)),
    avg_us: Number(((totalMs * 1000) / iterations).toFixed(3)),
    avg_ns: Number(((totalMs * 1_000_000) / iterations).toFixed(1)),
    ops_per_sec: Number(((iterations * 1000) / totalMs).toFixed(1)),
  };
});

export function run() {
  return benches.map((entry) => entry.fn());
}
