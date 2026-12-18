// @managed-by: test-anything
// @module: global
// @type: benchmark_runner
// @cases_doc: tests/docs/cases/b_*_cases.md
import { mkdirSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

import { run as runPricingCatalog, meta as metaPricingCatalog } from "./b_pricing_catalog.bench.mjs";
import { run as runPricingPresentation, meta as metaPricingPresentation } from "./b_pricing_presentation.bench.mjs";
import { run as runArtifactContract, meta as metaArtifactContract } from "./b_artifact_contract.bench.mjs";
import { run as runQuotaPolicyContract, meta as metaQuotaPolicyContract } from "./b_quota_policy_contract.bench.mjs";
import { run as runProviderBrand, meta as metaProviderBrand } from "./b_provider_brand.bench.mjs";
import { run as runWebsiteContract, meta as metaWebsiteContract } from "./b_website_contract.bench.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const repoRoot = join(here, "..", "..");
// 基准产物与其他运行产物一样写入 local/ (AGENTS.md 三.2, C242); 基准为手动入口, 不进门禁。
const outDir = join(repoRoot, "local/bench");

const suites = [
  { meta: metaPricingCatalog, run: runPricingCatalog },
  { meta: metaPricingPresentation, run: runPricingPresentation },
  { meta: metaArtifactContract, run: runArtifactContract },
  { meta: metaQuotaPolicyContract, run: runQuotaPolicyContract },
  { meta: metaProviderBrand, run: runProviderBrand },
  { meta: metaWebsiteContract, run: runWebsiteContract },
];

const started = performance.now();
const metrics = [];
for (const suite of suites) {
  for (const result of suite.run()) metrics.push(result);
}
const durationMs = performance.now() - started;

mkdirSync(outDir, { recursive: true });
const output = {
  run_id: new Date().toISOString().replace(/[-:T]/g, "").slice(0, 15),
  executed_at: new Date().toISOString(),
  duration_ms: Number(durationMs.toFixed(3)),
  total: metrics.length,
  metrics,
};
writeFileSync(join(outDir, "bench_latest.json"), `${JSON.stringify(output, null, 2)}\n`);
process.stdout.write(`${JSON.stringify(output, null, 2)}\n`);
