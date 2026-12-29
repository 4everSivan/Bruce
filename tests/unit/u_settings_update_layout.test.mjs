import assert from "node:assert/strict";
import fs from "node:fs";
import test from "node:test";

const read = (path) => fs.readFileSync(path, "utf8");

test("UT-settings_update_layout: 软件更新固定状态槽、V2 紧凑横幅与说明弹层契约 (C329)", () => {
  const chrome = read("apps/macos/Sources/BruceApp/Settings/FluentSettingsChrome.swift");
  const slotStart = chrome.indexOf("struct FluentCardSlot");
  const slotEnd = chrome.indexOf("// MARK: - 分段选择器", slotStart);
  assert.ok(slotStart >= 0 && slotEnd > slotStart, "应存在 FluentCardSlot 组件");
  const slot = chrome.slice(slotStart, slotEnd);
  assert.ok(slot.includes("height: 64"), "FluentCardSlot 必须固定 64pt 高度");
  assert.ok(slot.includes(".padding(.vertical, 8)"), "FluentCardSlot 上下内边距应为 8pt（内容区 48pt）");
  assert.ok(slot.includes(".clipped()"), "FluentCardSlot 应裁切溢出内容，防止内容撑破固定槽");
  assert.ok(!slot.includes("minHeight: 64"), "FluentCardSlot 不得回退 minHeight 可增长语义");

  const update = read("apps/macos/Sources/BruceApp/Settings/SoftwareUpdateCard.swift");
  assert.ok(update.includes("@State private var showsNotesPopover"), "更新说明应使用 popover 状态");
  assert.ok(update.includes(".popover(isPresented: $showsNotesPopover"), "更新说明必须通过 popover 展示");
  assert.ok(update.includes("UpdateCopy.notesButton"), "更新说明按钮文案应来自 UpdateCopy.notesButton");
  assert.ok(update.includes("availableStage("), "available 态应使用紧凑 availableStage");
  for (const retired of ["notesExpanded", "notesToggleURL", "bannerView(", "notesText(", "bannerFill", "bannerBorder"]) {
    assert.ok(!update.includes(retired), `软件更新卡不应保留旧内联横幅实现: ${retired}`);
  }
  const availableStart = update.indexOf("private func availableStage");
  const notesStart = update.indexOf("private func notesButton", availableStart);
  assert.ok(availableStart >= 0 && notesStart > availableStart, "应存在 availableStage 与 notesButton");
  const available = update.slice(availableStart, notesStart);
  assert.ok(available.includes("versionFlow(banner)"), "第一行应展示标题 + 版本流");
  assert.ok(available.includes("sizeText(size)"), "包体尺寸应紧随版本流展示");
  assert.ok(available.includes("notesButton(banner)"), "更新说明入口应在动作行尾随");
  assert.ok(available.includes(".frame(height: 16)") && available.includes(".frame(height: 25)"), "紧凑横幅两行应固定 16pt + 25pt 高度");
  assert.ok(update.includes(".lineLimit(1)") && update.includes(".help(detail)"), "失败态说明应为单行省略并提供完整 tooltip");

  const pricing = read("apps/macos/Sources/BruceApp/Settings/PricingCatalogSyncCard.swift");
  assert.ok(pricing.includes(".help(detail)"), "模型价格表失败说明应提供完整 tooltip");
  assert.ok(pricing.includes(".truncationMode(.tail)"), "模型价格表失败说明应单行尾部省略");
  assert.ok(pricing.includes(".fixedSize(horizontal: true, vertical: false)"), "重试操作应固定单行固有宽度");

  const presentation = read("apps/macos/Sources/BruceAppCore/SoftwareUpdatePresentation.swift");
  assert.ok(presentation.includes('package static let notesButton = "更新说明"'), "共享文案应新增「更新说明」");
  assert.ok(!presentation.includes("expandNotes") && !presentation.includes("collapseNotes"), "内联展开/收起文案应退役");
});
