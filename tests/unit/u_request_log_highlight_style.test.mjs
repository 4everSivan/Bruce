import assert from "node:assert/strict";
import fs from "node:fs";
import test from "node:test";

const read = (path) => fs.readFileSync(path, "utf8");

test("UT-request_log_highlight_style: 请求日志新刷新行高亮直角全宽、左侧满高强调条与零占位滚动条契约 (C348)", () => {
  const src = read("apps/macos/Sources/BruceApp/Settings/RequestLogView.swift");

  // 1. 明细滚动容器必须接入 SlimOverlayScrollBridge + SlimOverlayScrollbar，压制 legacy 17pt 右侧槽位截断
  assert.ok(
    src.includes("SlimOverlayScrollController()")
      && src.includes("SlimOverlayScrollBridge(")
      && src.includes("SlimOverlayScrollbar("),
    "请求日志明细列表应挂载 SlimOverlayScrollBridge 与 SlimOverlayScrollbar，避免 legacy 滚动条截断高亮行右缘"
  );

  // 2. RequestLogEntryRow 背景必须显式指定 in: Rectangle()，禁止继承外层 tableCard 的 12pt 圆角
  const rowStart = src.indexOf("private struct RequestLogEntryRow: View");
  assert.ok(rowStart >= 0, "应存在 RequestLogEntryRow");
  const rowBlock = src.slice(rowStart);
  const bgStart = rowBlock.indexOf(".background(");
  const overlayStart = rowBlock.indexOf(".overlay(alignment: .leading)", bgStart);
  assert.ok(bgStart >= 0 && overlayStart > bgStart, "RequestLogEntryRow 应包含背景与左侧强调条");

  const bgBlock = rowBlock.slice(bgStart, overlayStart);
  assert.ok(
    bgBlock.includes("SettingsDemoTokens.accent.opacity(0.16)")
      && bgBlock.includes("in: Rectangle()"),
    "RequestLogEntryRow 高亮/悬停背景必须显式传入 in: Rectangle()，防止 macOS 26/27 继承外层卡片圆角"
  );
  assert.ok(
    rowBlock.includes(".frame(maxWidth: .infinity, alignment: .leading)"),
    "RequestLogEntryRow 应显式撑满父容器最大宽度"
  );

  // 3. 左侧蓝色强调条必须以直边 Rectangle 垂直填满整行高度，不得留上下 padding 或圆角
  const animStart = rowBlock.indexOf(".animation(", overlayStart);
  assert.ok(animStart > overlayStart, "左侧强调条后应保留高亮淡出动画");
  const leadingOverlay = rowBlock.slice(overlayStart, animStart);
  assert.ok(
    leadingOverlay.includes("Rectangle()")
      && leadingOverlay.includes(".fill(SettingsDemoTokens.accent)")
      && leadingOverlay.includes(".frame(width: 3)")
      && leadingOverlay.includes(".opacity(highlighted ? 1 : 0)"),
    "左侧蓝色强调条应为 3pt 宽满高直边 Rectangle 并随 highlighted 同步淡出"
  );
  assert.ok(
    !leadingOverlay.includes("RoundedRectangle(")
      && !leadingOverlay.includes(".padding("),
    "左侧蓝色强调条不得回退 RoundedRectangle 或垂直 padding 导致未填满行高"
  );
});
