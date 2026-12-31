import assert from "node:assert/strict";
import fs from "node:fs";
import test from "node:test";

const read = (path) => fs.readFileSync(path, "utf8");

test("UT-settings_modal_scrim: 设置页自定义模态遮罩明暗自适应契约 (C330)", () => {
  const chrome = read("apps/macos/Sources/BruceApp/Settings/FluentSettingsChrome.swift");
  const tokenStart = chrome.indexOf("static let modalScrim");
  const tokenEnd = chrome.indexOf("// MARK: - 自定义模态遮罩", tokenStart);
  assert.ok(tokenStart >= 0 && tokenEnd > tokenStart, "SettingsDemoTokens 应定义 modalScrim token");
  const token = chrome.slice(tokenStart, tokenEnd);
  assert.ok(token.includes("Color.adaptive("), "modalScrim 必须按明暗自适应");
  assert.ok(token.includes("light: Color.black.opacity(0.14)"), "浅色遮罩必须为 14% 黑");
  assert.ok(token.includes("dark: Color.black.opacity(0.38)"), "深色遮罩必须沿用 38% 黑");
  assert.ok(chrome.includes("struct SettingsModalScrim: View"), "应提供共享 SettingsModalScrim 组件");
  const scrimStart = chrome.indexOf("struct SettingsModalScrim: View");
  const scrimBlock = chrome.slice(scrimStart, scrimStart + 400);
  assert.ok(scrimBlock.includes("SettingsDemoTokens.modalScrim"), "SettingsModalScrim 必须复用 modalScrim token");
  assert.ok(scrimBlock.includes(".ignoresSafeArea()"), "共享遮罩应覆盖安全区");

  const sheet = read("apps/macos/Sources/BruceApp/Settings/ProviderConfigSheet.swift");
  const overlayStart = sheet.indexOf("struct SubscriptionConfirmationOverlay: View");
  const overlayEnd = sheet.indexOf("\n}", overlayStart);
  const overlay = sheet.slice(overlayStart, overlayEnd + 2);
  assert.ok(overlay.includes("SettingsModalScrim()"), "确认弹层必须使用共享自适应遮罩");
  assert.ok(!sheet.includes("Color.black.opacity(0.38)"), "设置页不得再写死 38% 黑遮罩");
  assert.ok(!overlay.includes("Color.black.opacity(0.38)"), "确认弹层不得保留旧 38% 黑遮罩");

  const pane = read("apps/macos/Sources/BruceApp/SettingsView+SubscriptionPane.swift");
  assert.ok(pane.includes("SubscriptionConfirmationOverlay("), "订阅服务主页面确认层应继续复用共享遮罩");
  assert.ok(!sheet.includes("SubscriptionConfirmationOverlay("), "添加账号弹窗已移除外部导入确认层 (C346)");
});
