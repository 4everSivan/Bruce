import AppKit
import CoreGraphics
import Foundation

import BruceAppCore
import BruceOnboardingCore

/// 订阅品牌图形徽章 (C026) 的边界测试:
/// 全 provider 图形覆盖与兜底 (fail-closed), 生成数据的命令集纪律,
/// 画布适配的包围盒收敛, 以及品牌色板/深色集合的完整性。
private enum SubscriptionBrandGlyphFailure: Error, CustomStringConvertible {
    case expectation(String)

    var description: String {
        switch self {
        case .expectation(let message):
            return message
        }
    }
}

private func expect(
    _ condition: @autoclosure () -> Bool,
    _ message: String
) throws {
    if !condition() {
        throw SubscriptionBrandGlyphFailure.expectation(message)
    }
}

@MainActor
struct SubscriptionBrandGlyphHarness {
    static func main() throws {
        try glyphCoverage()
        try failClosedFallback()
        try paintingBounds()
        try commandSetDiscipline()
        try paletteCoverage()
        try darkBrandSet()
        try opacityPreservation()
        try menuIcons()
        try menuSpacingEffect()
        try agentBrandPaletteCoverage()
        try agentBrandAssetFiles()
        try agentBrandPaletteMatchesSharedParityFixture()
        try codingPlanVendorGlyphsAndDynamicFallback()
        if let directory = exportDirectory() {
            try exportMenuIcons(to: directory)
        }
        print("SubscriptionBrandGlyph tests passed: 13")
    }

    /// 开发期导出开关 (不参与断言): `--write-icons <dir>` 把菜单图标导出为 PNG,
    /// 供人工核对图形方向与配色 (菜单项方向错误是肉眼才可见的缺陷)。
    private static func exportDirectory() -> URL? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--write-icons"),
              arguments.index(after: index) < arguments.endIndex else { return nil }
        return URL(fileURLWithPath: arguments[arguments.index(after: index)])
    }

    private static func exportMenuIcons(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for provider in SubscriptionProviderID.allCases where provider != .jev {
            for size in [16, 64] as [CGFloat] {
                guard let image = ProviderBrandGlyph.menuImage(for: provider.rawValue, size: size),
                      let tiff = image.tiffRepresentation,
                      let rep = NSBitmapImageRep(data: tiff),
                      let png = rep.representation(using: .png, properties: [:]) else {
                    throw SubscriptionBrandGlyphFailure.expectation(
                        "\(provider.rawValue) 菜单图标导出失败"
                    )
                }
                let url = directory.appendingPathComponent("\(provider.rawValue)-\(Int(size)).png")
                try png.write(to: url)
            }
        }
        try exportPickerSamples(to: directory)
        print("菜单图标已导出: \(directory.path)")
    }

    /// 导出不同 trailingGap 下的下拉按钮面 (与菜单项同一 cell 绘制逻辑), 供量测图标与标题间距。
    private static func exportPickerSamples(to directory: URL) throws {
        for gap in [0, 6] as [CGFloat] {
            let button = NSPopUpButton(
                frame: NSRect(x: 0, y: 0, width: 240, height: 25),
                pullsDown: false
            )
            button.addItem(withTitle: "占位")
            for provider in [SubscriptionProviderID.kimi, .volcengine, .claude, .grok] {
                let item = NSMenuItem(title: provider.displayName, action: nil, keyEquivalent: "")
                item.image = ProviderBrandGlyph.menuImage(for: provider.rawValue, trailingGap: gap)
                button.menu?.addItem(item)
            }
            button.selectItem(at: 2)
            guard let rep = button.bitmapImageRepForCachingDisplay(in: button.bounds) else {
                throw SubscriptionBrandGlyphFailure.expectation("下拉样例位图创建失败 (gap=\(gap))")
            }
            button.cacheDisplay(in: button.bounds, to: rep)
            guard let png = rep.representation(using: .png, properties: [:]) else {
                throw SubscriptionBrandGlyphFailure.expectation("下拉样例编码失败 (gap=\(gap))")
            }
            try png.write(to: directory.appendingPathComponent("picker-gap\(Int(gap)).png"))
        }
    }

    /// 全 provider (12 家) 除 Jev (界面暂时隐藏, 且全部图标库无覆盖) 外
    /// 必须都有图形数据, 且 grokBot 拥有独立球形图形而不复用 grok。
    private static func glyphCoverage() throws {
        for provider in SubscriptionProviderID.allCases {
            let hasGlyph = ProviderBrandGlyphData.glyphs[provider.rawValue] != nil
            if provider == .jev {
                try expect(!hasGlyph, "jev 无图形数据, 应保持首字母兜底")
            } else {
                try expect(hasGlyph, "\(provider.rawValue) 缺少品牌图形数据")
                try expect(
                    !ProviderBrandGlyphData.glyphs[provider.rawValue]!.source.isEmpty,
                    "\(provider.rawValue) 图形必须登记来源 (指示性使用审计)"
                )
            }
        }
        try expect(
            ProviderBrandGlyphData.glyphs["grokBot"]?.shapes.first?.path
                != ProviderBrandGlyphData.glyphs["grok"]?.shapes.first?.path,
            "grokBot 必须使用专属白色球形图标, 不得复用 grok 图形"
        )
    }

    /// 未知 provider 与非法尺寸必须 fail-closed 返回 nil, 由视图回退首字母。
    private static func failClosedFallback() throws {
        try expect(
            ProviderBrandGlyph.resolvedShapes(for: "unknown-provider", size: 15) == nil,
            "未知 provider 必须返回 nil"
        )
        try expect(
            ProviderBrandGlyph.resolvedShapes(for: "kimi", size: 0) == nil,
            "非法尺寸必须返回 nil"
        )
    }

    /// 适配后的图形必须落在徽章画布内且非退化 (观感包围盒约 58% 瓷砖)。
    private static func paintingBounds() throws {
        let size: CGFloat = 15
        for provider in SubscriptionProviderID.allCases where provider != .jev {
            guard let shapes = ProviderBrandGlyph.resolvedShapes(
                for: provider.rawValue, size: size
            ) else {
                throw SubscriptionBrandGlyphFailure.expectation(
                    "\(provider.rawValue) 图形解析失败"
                )
            }
            try expect(!shapes.isEmpty, "\(provider.rawValue) 图形不应为空")

            let union = shapes.reduce(CGRect.null) { partial, shape in
                partial.union(shape.path.boundingBoxOfPath)
            }
            try expect(
                union.width > 2 && union.height > 2,
                "\(provider.rawValue) 图形退化 (bbox \(union))"
            )
            try expect(
                union.minX >= -0.001 && union.minY >= -0.001
                    && union.maxX <= size + 0.001 && union.maxY <= size + 0.001,
                "\(provider.rawValue) 图形越出徽章画布 (bbox \(union))"
            )
            let box = size * ProviderBrandGlyph.glyphBoxFraction
            try expect(
                union.width <= box + 0.001 && union.height <= box + 0.001,
                "\(provider.rawValue) 图形超出设计占位 (bbox \(union), box \(box))"
            )
        }
    }

    /// 生成数据只允许绝对 M/L/C/Z —— 这是 SVGPathBuilder 的唯一支持集,
    /// 防止后续手工修改源文件引入圆弧/相对命令后静默渲染错误。
    private static func commandSetDiscipline() throws {
        let allowed = Set("MLCZ0123456789 .,-+")
        for (provider, glyph) in ProviderBrandGlyphData.glyphs {
            for shape in glyph.shapes {
                try expect(
                    shape.path.allSatisfy { allowed.contains($0) },
                    "\(provider) 路径含非法命令字符 (仅支持绝对 M/L/C/Z)"
                )
                try expect(!shape.path.isEmpty, "\(provider) 路径不得为空")
                try expect(
                    (0...1).contains(shape.opacity),
                    "\(provider) 不透明度必须在 [0, 1]"
                )
            }
        }
    }

    /// 全部 provider 都有品牌色; 未知 provider 返回中性灰。
    private static func paletteCoverage() throws {
        let fallback = ProviderBrandPalette.hex(for: "unknown-provider")
        for provider in SubscriptionProviderID.allCases {
            let hex = ProviderBrandPalette.hex(for: provider.rawValue)
            try expect(
                hex != fallback,
                "\(provider.rawValue) 缺少品牌色 (落回默认灰 \(fallback))"
            )
            try expect(
                hex.hasPrefix("#") && hex.count == 7,
                "\(provider.rawValue) 品牌色格式非法: \(hex)"
            )
        }
        // C026 定稿: Z.ai 改用官方锁版深色, Cline 补齐品牌色。
        try expect(
            ProviderBrandPalette.hex(for: "zhipu") == "#2D2D2D",
            "zhipu 应为 Z.ai 官方锁版深色 #2D2D2D"
        )
        try expect(
            ProviderBrandPalette.hex(for: "cline") == "#18181b",
            "cline 品牌色应为 #18181b"
        )
        try expect(
            ProviderBrandPalette.hex(for: "claude") == "#191919",
            "claude 品牌色应为官方炭黑 #191919 (C297)"
        )
        try expect(
            ProviderBrandPalette.hex(for: "ollama") == "#000000",
            "ollama 品牌色应为 #000000"
        )
    }

    /// 深色品牌色集合: Nothing 主题下退回 secondary 灰的唯一依据; grokBot 保持纯白 #FFFFFF, claude 取高对比暖白 #EAE6DF。
    private static func darkBrandSet() throws {
        for provider in ["claude", "grok", "grokBot", "zhipu", "cline", "ollama"] {
            try expect(
                ProviderBrandPalette.isDarkBrand(provider),
                "\(provider) 属于深色品牌色, 必须进兜底集合"
            )
        }
        try expect(
            ProviderBrandPalette.nothingDarkHex(for: "claude") == "#EAE6DF",
            "claude 在 Nothing 深色主题下应取高对比暖白 #EAE6DF (C297)"
        )
        try expect(
            ProviderBrandPalette.nothingDarkHex(for: "grokBot") == "#FFFFFF",
            "grokBot 在 Nothing 深色主题下应保持白色 #FFFFFF"
        )
        try expect(
            ProviderBrandPalette.nothingDarkHex(for: "grok") == "#999999",
            "grok 在 Nothing 深色主题下应退回 #999999"
        )
        try expect(
            ProviderBrandPalette.nothingDarkHex(for: "ollama") == "#999999",
            "ollama 在 Nothing 深色主题下应退回 #999999"
        )
        for provider in ["kimi", "deepseek", "volcengine", "codex", "opencodeGo", "stepfun", "jev"] {
            try expect(
                !ProviderBrandPalette.isDarkBrand(provider),
                "\(provider) 不应进深色兜底集合"
            )
            try expect(
                ProviderBrandPalette.nothingDarkHex(for: provider) == nil,
                "\(provider) 非深色品牌色, nothingDarkHex 应为 nil"
            )
        }
    }

    /// volcengine 的多层次品牌图形必须保留 50% 辅助面 (原始 SVG: 2 个 50% + 3 个实心)。
    private static func opacityPreservation() throws {
        guard let shapes = ProviderBrandGlyph.resolvedShapes(for: "volcengine", size: 15) else {
            throw SubscriptionBrandGlyphFailure.expectation("volcengine 图形解析失败")
        }
        try expect(shapes.count == 5, "volcengine 应为 5 个子路径, 实际 \(shapes.count)")
        try expect(
            shapes.filter { $0.opacity == 0.5 }.count == 2,
            "volcengine 应有 2 个 50% 辅助面"
        )
        try expect(
            shapes.filter { $0.opacity == 1 }.count == 3,
            "volcengine 应有 3 个实心面"
        )
    }

    /// 设置中心下拉菜单图标 (C026): 除 Jev 外每家都产出非模板位图并真实绘制;
    /// 未知 provider 返回 nil (菜单项仅显示文字)。
    private static func menuIcons() throws {
        for provider in SubscriptionProviderID.allCases {
            let image = ProviderBrandGlyph.menuImage(for: provider.rawValue, size: 16)
            if provider == .jev {
                try expect(image == nil, "jev 无图形, 菜单图标应为 nil")
                continue
            }
            guard let image else {
                throw SubscriptionBrandGlyphFailure.expectation(
                    "\(provider.rawValue) 菜单图标渲染失败"
                )
            }
            try expect(
                image.size == NSSize(width: 16, height: 16),
                "\(provider.rawValue) 菜单图标尺寸应为 16x16, 实际 \(image.size)"
            )
            try expect(
                !image.isTemplate,
                "\(provider.rawValue) 菜单图标不得为模板 (否则菜单渲染会丢失品牌色)"
            )
            // 真实绘制校验: 中心像素必须着色 (瓷砖 + 图形), 左上角圆角外必须透明。
            guard let rep = tiffBitmap(of: image) else {
                throw SubscriptionBrandGlyphFailure.expectation(
                    "\(provider.rawValue) 菜单图标无法位图化"
                )
            }
            let center = rep.colorAt(x: 8, y: 8)
            try expect(
                (center?.alphaComponent ?? 0) > 0.9,
                "\(provider.rawValue) 菜单图标中心未绘制"
            )
            let corner = rep.colorAt(x: 0, y: 0)
            try expect(
                (corner?.alphaComponent ?? 1) < 0.1,
                "\(provider.rawValue) 菜单图标圆角外应透明"
            )
        }
        try expect(
            ProviderBrandGlyph.menuImage(for: "unknown-provider", size: 16) == nil,
            "未知 provider 菜单图标应为 nil"
        )
    }

    private static func tiffBitmap(of image: NSImage) -> NSBitmapImageRep? {
        guard let tiff = image.tiffRepresentation else { return nil }
        return NSBitmapImageRep(data: tiff)
    }

    /// 菜单项图标右侧留白必须真正把标题右移: AppKit 菜单标题位置由图像列宽决定
    /// (NSMenuItemCell.titleRect), 这是「图标与名称不挤在一起」的实现契约。
    private static func menuSpacingEffect() throws {
        let bounds = NSRect(x: 0, y: 0, width: 240, height: 25)

        func titleOrigin(trailingGap: CGFloat) -> CGFloat? {
            guard let image = ProviderBrandGlyph.menuImage(
                for: "kimi", trailingGap: trailingGap
            ) else { return nil }
            let item = NSMenuItem(title: "Kimi", action: nil, keyEquivalent: "")
            item.image = image
            let cell = NSMenuItemCell(textCell: "Kimi")
            cell.menuItem = item
            cell.imagePosition = .imageLeft
            return cell.titleRect(forBounds: bounds).origin.x
        }

        guard let base = titleOrigin(trailingGap: 0),
              let spaced = titleOrigin(trailingGap: 6) else {
            throw SubscriptionBrandGlyphFailure.expectation("菜单项 cell 布局取值失败")
        }
        let delta = spaced - base
        try expect(
            delta >= 4,
            "图标留白 6pt 应把标题右移至少 4pt, 实际 \(delta) (base=\(base), spaced=\(spaced))"
        )
        print("菜单标题位移量测: 无留白 x=\(base) -> 留白 6pt x=\(spaced) (右移 \(delta)pt)")
    }
// MARK: - C161 Agent 品牌身份

    /// 已知 Agent / 模型厂商的身份表必须完整: 图形键真实存在, 字标非空,
    /// 未知 Agent 返回 nil 由调用方兜底 (fail-closed)。
    private static func agentBrandPaletteCoverage() throws {
        let knownAgents = [
            "zcode", "claude-code", "codex", "kimi-code-cli", "kimi-work",
            "opencode", "codebuddy", "grok", "pi", "dsh",
        ]
        for agentID in knownAgents {
            guard let asset = AgentBrandPalette.asset(forAgent: agentID) else {
                throw SubscriptionBrandGlyphFailure.expectation("\(agentID) 缺少品牌身份登记")
            }
            try expect(!asset.monogram.isEmpty, "\(agentID) 字标为空")
            if let glyphID = asset.glyphID {
                try expect(
                    ProviderBrandGlyphData.glyphs[glyphID] != nil,
                    "\(agentID) 引用了不存在的图形键 \(glyphID)"
                )
            }
            try expect(
                asset.imageName != nil || asset.glyphID != nil || !asset.monogram.isEmpty,
                "\(agentID) 三档素材全缺"
            )
        }
        try expect(
            AgentBrandPalette.asset(forAgent: "unknown-agent") == nil,
            "未知 Agent 不应凭空造品牌图形"
        )

        let modelCases: [(String, String)] = [
            ("claude-opus-5-5", "claude"),
            ("claude-haiku-4-5", "claude"),
            ("fable-5-2", "claude"),
            ("mythos-1", "claude"),
            ("anthropic/claude-4", "claude"),
            ("deepseek-v4.1-flash", "deepseek"),
            ("glm-5.3", "zhipu"),
            ("gpt-6.1-terra", "codex"),
            ("gemini-4-neon", "gemini"),
            ("kimi-k3", "kimi"),
        ]
        // C297: claude-code Agent 独占菊花纹 (claudeCode), Claude 订阅与全部模型采用 Anthropic A\ (claude), 两者几何不同。
        try expect(
            AgentBrandPalette.asset(forAgent: "claude-code")?.glyphID == "claudeCode",
            "claude-code Agent 必须保持菊花纹图形 claudeCode"
        )
        try expect(
            ProviderBrandGlyphData.glyphs["claude"]?.shapes.first?.path
                != ProviderBrandGlyphData.glyphs["claudeCode"]?.shapes.first?.path,
            "claude (Anthropic A\\) 与 claudeCode (菊花纹) 图形几何必须不同"
        )
        for (key, expectedGlyph) in modelCases {
            guard let asset = AgentBrandPalette.asset(forModelKey: key) else {
                throw SubscriptionBrandGlyphFailure.expectation("\(key) 缺少模型品牌图形")
            }
            try expect(
                asset.glyphID == expectedGlyph,
                "\(key) 应映射到 \(expectedGlyph), 实际 \(asset.glyphID ?? "nil")"
            )
        }
        try expect(
            AgentBrandPalette.asset(forModelKey: "qwen3-coder") == nil,
            "未登记厂商应返回 nil, 由调用方保留原色点"
        )
        print("Agent 品牌身份表: \(knownAgents.count) 个 Agent + \(modelCases.count) 个模型厂商通过")
    }

    /// C166: Agent / 模型厂商身份表与 Windows agent-brand.js 共享对拍 (tests/fixtures/agent-brand-parity);
    /// C161 两端手抄同一张表, Windows 漏了 cline, 由此 fixture 逐字段锁定.
    private static func agentBrandPaletteMatchesSharedParityFixture() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("tests/fixtures/agent-brand-parity/cases.json")
        let fixture = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        guard let agents = fixture?["agents"] as? [[String: Any]],
              let models = fixture?["models"] as? [[String: Any]],
              let unknownAgents = fixture?["unknownAgents"] as? [String],
              let unknownModels = fixture?["unknownModels"] as? [String] else {
            throw SubscriptionBrandGlyphFailure.expectation("agent brand parity fixture 格式无效")
        }
        func check(_ asset: AgentBrandAsset?, _ item: [String: Any], _ name: String) throws {
            guard let asset else {
                throw SubscriptionBrandGlyphFailure.expectation("\(name) 缺少品牌身份登记")
            }
            try expect(asset.imageName == item["image"] as? String, "\(name) image \(asset.imageName ?? "nil")")
            try expect(asset.glyphID == item["glyph"] as? String, "\(name) glyph \(asset.glyphID ?? "nil")")
            try expect(asset.tileHex == item["tile"] as? String, "\(name) tile \(asset.tileHex)")
            try expect(asset.markHex == item["mark"] as? String, "\(name) mark \(asset.markHex)")
            try expect(asset.monogram == item["monogram"] as? String, "\(name) monogram \(asset.monogram)")
        }
        for item in agents {
            let id = item["id"] as? String ?? "?"
            try check(AgentBrandPalette.asset(forAgent: id), item, "agent \(id)")
        }
        for item in models {
            let key = item["key"] as? String ?? "?"
            try check(AgentBrandPalette.asset(forModelKey: key), item, "model \(key)")
        }
        for id in unknownAgents {
            try expect(AgentBrandPalette.asset(forAgent: id) == nil, "未登记 Agent \(id) 不应返回素材")
        }
        for key in unknownModels {
            try expect(AgentBrandPalette.asset(forModelKey: key) == nil, "未登记厂商 \(key) 不应返回素材")
        }
        print("Agent 品牌身份双端对拍: \(agents.count) 个 Agent + \(models.count) 个模型键通过")
    }

    /// 真彩档引用的位图必须真实入库 (生成器投放目标), 防止改名后运行时静默退回矢量。
    private static func agentBrandAssetFiles() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let iconDirectory = repoRoot.appendingPathComponent("apps/macos/Assets/AgentIcons")
        let agentIDs = [
            "zcode", "claude-code", "codex", "kimi-code-cli", "kimi-work",
            "opencode", "codebuddy", "grok", "pi", "dsh",
        ]
        for agentID in agentIDs {
            guard let name = AgentBrandPalette.asset(forAgent: agentID)?.imageName else { continue }
            let file = iconDirectory.appendingPathComponent(name + ".png")
            try expect(
                FileManager.default.fileExists(atPath: file.path),
                "\(agentID) 的位图缺失: \(file.path)"
            )
        }
        print("Agent 位图入库校验通过: \(iconDirectory.path)")
    }

    /// T56 (design/18 R1.4/R1.5): 新增 5 家供应商官方 SVG 与 evenodd 标志均入库且可渲染，
    /// 未内置图形的远端动态新供应商自动回落声明的 brandColor，不回退中性灰。
    private static func codingPlanVendorGlyphsAndDynamicFallback() throws {
        let addedVendors = ["bailian", "minimax", "tencent", "copilot", "cursor"]
        for vendorID in addedVendors {
            guard let glyph = ProviderBrandGlyphData.glyphs[vendorID] else {
                throw SubscriptionBrandGlyphFailure.expectation("缺少新增供应商图标: \(vendorID)")
            }
            try expect(!glyph.source.isEmpty, "\(vendorID) 图标缺少来源审计")
            guard let shapes = ProviderBrandGlyph.resolvedShapes(for: vendorID, size: 18) else {
                throw SubscriptionBrandGlyphFailure.expectation("\(vendorID) 图形解析失败")
            }
            try expect(!shapes.isEmpty, "\(vendorID) 图形形状为空")
            let union = shapes.reduce(CGRect.null) { $0.union($1.path.boundingBoxOfPath) }
            try expect(
                union.width > 2 && union.height > 2
                    && union.minX >= -0.001 && union.minY >= -0.001
                    && union.maxX <= 18.001 && union.maxY <= 18.001,
                "\(vendorID) 图形包围盒越界或退化 (bbox \(union))"
            )
            try expect(
                ProviderBrandPalette.hex(for: vendorID) != ProviderBrandPalette.neutralFallbackHex,
                "\(vendorID) 缺少专属品牌色"
            )
        }

        // bailian / tencentcloud 声明了 fill-rule="evenodd"
        let tencentShapes = ProviderBrandGlyph.resolvedShapes(for: "tencent", size: 18) ?? []
        try expect(tencentShapes.allSatisfy(\.eoFill), "tencent 图标须保留 evenodd 填充标志")

        // T62: Google One AI 四色图形保留每路径 colorHex, 既有单色图形不带 colorHex
        guard let googleOneShapes = ProviderBrandGlyph.resolvedShapes(for: "googleOne", size: 18) else {
            throw SubscriptionBrandGlyphFailure.expectation("googleOne 图形解析失败")
        }
        try expect(googleOneShapes.count == 4, "googleOne 应为 4 条彩色路径")
        try expect(ProviderBrandGlyph.isMulticolor(googleOneShapes), "googleOne 必须识别为多色图标")
        try expect(
            googleOneShapes.compactMap(\.colorHex) == ["#34a853", "#4285f4", "#ea4335", "#fbbc04"],
            "googleOne 四色路径颜色须为官方绿/蓝/红/黄"
        )
        try expect(
            ProviderBrandGlyph.menuImage(for: "googleOne", size: 16) != nil,
            "googleOne 菜单图标须正常渲染"
        )
        let claudeShapes = ProviderBrandGlyph.resolvedShapes(for: "claude", size: 18) ?? []
        try expect(!ProviderBrandGlyph.isMulticolor(claudeShapes), "既有单色图标 claude 不得带 colorHex")

        // 远端新供应商动态品牌色回落 (R1.4/R1.5)
        try expect(
            ProviderBrandGlyph.resolvedShapes(for: "acme_custom_missing_glyph", size: 18) == nil,
            "未内置图标的新供应商应返回 nil 以便视图退回品牌色首字母"
        )
        try expect(
            ProviderBrandPalette.resolvedHex(
                for: "acme_ai",
                isDark: false,
                fallbackLightHex: "#00b894",
                fallbackDarkHex: "#55efc4"
            ) == "#00b894",
            "浅色模式新供应商须采用声明的 light brandColor"
        )
        try expect(
            ProviderBrandPalette.resolvedHex(
                for: "acme_ai",
                isDark: true,
                fallbackLightHex: "#00b894",
                fallbackDarkHex: "#55efc4"
            ) == "#55efc4",
            "深色模式新供应商须采用声明的 dark brandColor"
        )
        try expect(
            ProviderBrandPalette.resolvedHex(
                for: "acme_ai",
                isDark: true,
                fallbackLightHex: "invalid",
                fallbackDarkHex: nil
            ) == ProviderBrandPalette.neutralFallbackHex,
            "非法十六进制回退色须 fail-closed 退回中性灰"
        )
    }
}
