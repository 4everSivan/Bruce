import assert from "node:assert/strict";
import fs from "node:fs";
import test from "node:test";

const read = (path) => fs.readFileSync(path, "utf8");

test("UT-subscription_footer_spacing: 订阅卡底栏分隔线不叠加额外上游留白契约 (C331)", () => {
  const card = read("apps/macos/Sources/BruceApp/Views/SubscriptionCard.swift");
  const start = card.indexOf("private struct SubscriptionFooterView");
  assert.ok(start >= 0, "应存在 SubscriptionFooterView");
  const block = card.slice(start, card.indexOf("\n}\n", start) + 3);
  const dividerStart = block.indexOf("Rectangle()");
  const hstackStart = block.indexOf("HStack(alignment: .center", dividerStart);
  assert.ok(dividerStart >= 0 && hstackStart > dividerStart, "底栏应包含分隔线与图例行");
  const divider = block.slice(dividerStart, hstackStart);
  assert.ok(divider.includes(".frame(height: 1)"), "底栏分隔线应保持 1pt 高度");
  assert.ok(!divider.includes(".padding("), "底栏分隔线不得叠加上游额外留白（应直接承接段底 10pt 内边距）");
  assert.ok(!block.includes(".padding(.top, 11)"), "SubscriptionFooterView 不得回退 .padding(.top, 11)");
  assert.ok(block.includes(".padding(.top, 10)"), "图例与最后更新时间行保持 10pt 顶距");

  const section = read("apps/macos/Sources/BruceApp/Views/SubscriptionProviderSectionView.swift");
  assert.ok(
    section.includes(".padding(.bottom, isTinted ? 6 : 10)"),
    "provider 段底部内边距应继续为 10pt，作为底栏分隔线的前置间距"
  );
});
