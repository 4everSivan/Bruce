// 组装渲染用的临时 Swift 包：应用源码原样复制，渲染基线（C310）的代码改成 2x 输出与官网样例。
//
// 只改副本，不动 apps/macos。每处改动都要求锚点存在且唯一；基线代码改版后锚点对不上，
// 这里会直接报错，而不是悄悄渲染出另一种画面。

import { cpSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const HARNESS = "apps/macos/Tests/Harnesses/VisualBaselineHarness";

/** 在 text 中把 from 换成 to；from 必须恰好出现一次。 */
const swap = (file, text, from, to) => {
  const parts = text.split(from);
  if (parts.length !== 2) throw new Error(`${file}: 锚点出现 ${parts.length - 1} 次，应为 1 次:\n${from}`);
  return parts.join(to);
};

/** 删去从 start 到 end（不含）的一段，用于移除由 SiteSample.swift 接管的定义。 */
const drop = (file, text, start, end) => {
  const from = text.indexOf(start);
  const to = text.indexOf(end, from);
  if (from < 0 || to < 0) throw new Error(`${file}: 找不到要替换的一段: ${start}`);
  return text.slice(0, from) + text.slice(to);
};

const PATCHES = {
  "BaselineImage.swift": (text, edit) => [
    ["    init(size: CGSize) {\n        width = Int(size.width)\n        height = Int(size.height)",
      "    private let logical: CGSize\n\n    init(size: CGSize, scale: CGFloat = 1) {\n        logical = size\n        width = Int(size.width * scale)\n        height = Int(size.height * scale)"],
    ["            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue\n        )!\n    }",
      "            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue\n        )!\n        context.scaleBy(x: scale, y: scale)\n    }"],
    ["body(NSRect(x: 0, y: 0, width: width, height: height))", "body(NSRect(origin: .zero, size: logical))"],
  ].reduce(edit, text),

  // 设置窗口连标题栏一起取图；看板只取内容。
  "BaselineRenderer.swift": (text, edit) => [
    ["let view = window.contentView!\n        view.layoutSubtreeIfNeeded()\n        let image = BaselineImage(size: view.bounds.size)",
      "var view = window.contentView!\n        if case .settings = scene.kind { view = view.superview! }\n        view.layoutSubtreeIfNeeded()\n        let image = BaselineImage(size: view.bounds.size, scale: 2)"],
    ["pixelsWide: Int(size.width), pixelsHigh: Int(size.height)", "pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2)"],
  ].reduce(edit, text),

  "BaselineSample.swift": (text, edit, file, { appVersion }) => {
    text = [
      ['static let now = "2026-08-03T10:05:00+08:00"', 'nonisolated(unsafe) static var now = "2026-12-28T17:20:00+08:00"'],
      ["        appearance: AppearancePreference\n    ) throws {\n        // 先固定目录", "        appearance: AppearancePreference,\n        blocked: Bool = false\n    ) throws {\n        // 先固定目录"],
      ["try Self.artifact(at: artifacts)", "try Self.artifact(at: artifacts, blocked: blocked)"],
      ["Self.requestLogResponse()", "try Self.requestLogResponse(for: artifacts)"],
      ["MonthlyBillingStore(transport: FixedBilling())", "MonthlyBillingStore(transport: try SiteBilling(sample: artifacts))"],
      ['SemanticVersion("1.0.0")', `SemanticVersion("${appVersion}")`],
      ['try configuration.egressGroups.assign(.claude, to: "SG")', 'try configuration.egressGroups.assign(.claude, to: "SG")\n        try assignEgress(&configuration.egressGroups)'],
      ['            model.setProviderAccountSummaries(accounts, for: provider)\n        }', '            model.setProviderAccountSummaries(accounts, for: provider)\n        }\n        Self.populateExtraAccounts(on: model)'],
    ].reduce(edit, text);
    text = drop(file, text, "    /// 固定价格与套餐目录", "    private static func configuration(");
    text = drop(file, text, "    /// 仓库内的工作台样例", "}\n\n// MARK: - 替身");
    return text.slice(0, text.indexOf("@MainActor\nprivate final class FixedBilling"));
  },
  "BaselineEnvironment.swift": (text) => text,
  "AppBundleStandIn.swift": (text) => text,
  "FrozenClock.swift": (text) => text,
};

/**
 * 生成临时包。保留上次的 .build，重复运行时只重新编译变化的部分。
 * @param {{repo: string, dir: string, appVersion: string}} options
 */
export const writePackage = ({ repo, dir, appVersion }) => {
  const own = join(repo, "scripts/site-render/swift");
  const tests = join(dir, "Tests/SiteExport");
  for (const part of ["Sources", "Tests"]) rmSync(join(dir, part), { recursive: true, force: true });
  mkdirSync(tests, { recursive: true });
  cpSync(join(repo, "apps/macos/Sources"), join(dir, "Sources"), { recursive: true, preserveTimestamps: true });
  cpSync(join(repo, "apps/macos/Tests/Support"), join(dir, "Tests/Support"), { recursive: true, preserveTimestamps: true });
  cpSync(join(own, "Package.swift"), join(dir, "Package.swift"));
  for (const file of ["SiteSample.swift", "SiteExportTests.swift"]) cpSync(join(own, file), join(tests, file));
  for (const [file, patch] of Object.entries(PATCHES)) {
    const edit = (text, [from, to]) => swap(file, text, from, to);
    writeFileSync(join(tests, file), patch(readFileSync(join(repo, HARNESS, file), "utf8"), edit, file, { appVersion }));
  }
};
