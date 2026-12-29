// @managed-by: test-anything
// @module: website_contract
// @type: unit_test
// @cases_doc: tests/docs/cases/u_website_contract_cases.md
import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const source = readFileSync(join(here, "..", "..", "website", "js", "gesture.js"));
const { createGesture } = await import(`data:text/javascript;base64,${source.toString("base64")}`);

/** 依次送入 [间隔毫秒, 位移] 并返回每次翻章的方向。 */
const turnsOf = (events) => {
  const recognize = createGesture();
  let time = 1000;
  return events.map(([gap, delta]) => recognize(delta, (time += gap))).filter(Boolean);
};

/** 触控板一扫：手指推约 80ms，随后 1.4 秒惯性衰减，带少许抖动。 */
const flick = (peak, { direction = 1, after = 300 } = {}) => [
  ...[0.1, 0.3, 0.6, 0.85, 1].map((ratio, i) => [i ? 16 : after, Math.max(1, Math.round(peak * ratio)) * direction]),
  ...Array.from({ length: 84 }, (_, i) => [16, Math.max(1, Math.round(peak * Math.exp(-i / 17) * (1 + 0.12 * Math.sin(i * 2.3)))) * direction]),
];
/** 鼠标滚轮连拨：系统加速使每格位移递增，数值不是整数。 */
const wheel = (count, { gap = 35, after = 400 } = {}) => Array.from({ length: count }, (_, i) => [i ? gap : after, 4.000244140625 * (1 + Math.min(i, 6) * 3)]);

// @case: UT-website_contract-009
// @feature: FP-website_contract-09
// @scenario: normal
test("UT-website_contract-009: 触控板一扫只翻一章，力度大小与惯性长短都不影响", () => {
  for (const peak of [24, 90, 200, 420, 900]) assert.deepEqual(turnsOf(flick(peak)), [1], `峰值 ${peak}`);
  assert.deepEqual(turnsOf(flick(140, { direction: -1 })), [-1], "向上一扫翻回前一章");
});

// @case: UT-website_contract-010
// @feature: FP-website_contract-09
// @scenario: boundary
test("UT-website_contract-010: 惯性未停时再甩或反向，各只多翻一章", () => {
  const coasting = flick(140).slice(0, 50);
  assert.deepEqual(turnsOf([...coasting, ...flick(140, { after: 16 })]), [1, 1]);
  assert.deepEqual(turnsOf([...coasting, ...flick(140, { direction: -1, after: 16 })]), [1, -1]);
});

// @case: UT-website_contract-011
// @feature: FP-website_contract-09
// @scenario: normal
test("UT-website_contract-011: 滚轮拨一格即翻，连续快拨仍只翻一章，停顿后再拨才继续", () => {
  assert.deepEqual(turnsOf(wheel(1)), [1]);
  assert.deepEqual(turnsOf(wheel(10)), [1]);
  assert.deepEqual(turnsOf([...wheel(5), ...wheel(5, { after: 620 }), ...wheel(5, { after: 620 })]), [1, 1, 1]);
});

// @case: UT-website_contract-012
// @feature: FP-website_contract-09
// @scenario: boundary
test("UT-website_contract-012: 手指轻碰不翻章，慢速拖动累计到位后翻一章", () => {
  assert.deepEqual(turnsOf([[300, 1], [16, 1], [16, 2], [16, 1]]), []);
  assert.deepEqual(turnsOf(Array.from({ length: 14 }, () => [16, 2])), [1]);
});
