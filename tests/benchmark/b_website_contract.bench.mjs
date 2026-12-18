// @managed-by: test-anything
// @module: website_contract
// @type: benchmark
// @cases_doc: tests/docs/cases/b_website_contract_cases.md
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import vm from "node:vm";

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
  let hits = 0;
  for (const token of local.required_placeholders) {
    if (!html.includes(token)) throw new Error(`missing placeholder ${token}`);
    hits += 1;
  }
  for (const id of local.required_anchor_ids) {
    if (!html.includes(`id="${id}"`)) throw new Error(`missing anchor ${id}`);
    hits += 1;
  }
  for (const phrase of local.forbidden_phrases) {
    if (html.includes(phrase)) throw new Error(`forbidden phrase ${phrase}`);
  }
  const context = { window: {} };
  vm.createContext(context);
  vm.runInContext(dataSource, context);
  const data = context.window.BRUCE_DATA;
  if (!data || !data.sources) throw new Error("BRUCE_DATA missing");
  if (data.sources.agents.length !== local.expected_agent_sources) throw new Error("agent sources");
  if (data.sources.providers.length !== local.expected_provider_sources) throw new Error("provider sources");
  return hits + data.sources.agents.length + data.sources.providers.length;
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
    workload: "index.html placeholders/anchors + data.js sources",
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
