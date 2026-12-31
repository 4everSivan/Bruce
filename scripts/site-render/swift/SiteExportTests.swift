import AppKit
import XCTest
@testable import BruceApp
@testable import BruceAppCore
@testable import BruceOnboardingCore

/// 按 render.mjs 写出的计划渲染官网画面。每个画面输出一张 2x PNG 与一份同名 JSON
/// （高度、滚动区、卡片间隙、底色、状态项文本），切图位置由此推出，不在脚本里写死坐标。
/// 分成多个用例只为让 `swift test --parallel` 并行。
final class SiteExportTests: XCTestCase {
    private struct Batch: Decodable {
        struct Scene: Decodable {
            let name: String
            let style: String
            let mode: String
            let blocked: Bool?
            /// 设置窗口的分类；为空时渲染纵向级联的看板。
            let window: String?
        }
        let clock: String
        let sample: String
        let scenes: [Scene]
    }

    private struct Report: Encodable {
        let height: Int
        /// 滚动区在画面中的上下边界；设置窗口没有这一项。
        let viewport: [Int]?
        let gaps: [[Int]]
        let tone: [Int]
        let metric: String
        let ratio: Double?
    }

    private static let shards = 4
    @MainActor func testShard0() throws { try export(shard: 0) }
    @MainActor func testShard1() throws { try export(shard: 1) }
    @MainActor func testShard2() throws { try export(shard: 2) }
    @MainActor func testShard3() throws { try export(shard: 3) }

    @MainActor
    private func export(shard: Int) throws {
        let environment = ProcessInfo.processInfo.environment
        let plan = URL(fileURLWithPath: try XCTUnwrap(environment["BRUCE_SITE_PLAN"]))
        let output = plan.deletingLastPathComponent().appendingPathComponent("png")
        let batches = try JSONDecoder().decode([Batch].self, from: Data(contentsOf: plan))
        BaselineEnvironment.pinSystemPreferences()
        try BaselineEnvironment.withStandIns { directory, _ in
            for (index, batch) in batches.enumerated() where index % Self.shards == shard {
                try autoreleasepool { try render(batch, in: directory, to: output) }
            }
        }
    }

    @MainActor
    private func render(_ batch: Batch, in directory: URL, to output: URL) throws {
        BaselineSample.now = "2026-12-28T\(batch.clock):00+08:00"
        FrozenClock.instant = try XCTUnwrap(ISO8601DateFormatter().date(from: BaselineSample.now))
            .timeIntervalSinceReferenceDate
        let renderers = try batch.scenes.map { scene in
            BaselineRenderer(
                scene: BaselineScene(name: scene.name, kind: try Self.kind(of: scene)),
                sample: try BaselineSample(
                    directory: directory.appendingPathComponent(UUID().uuidString),
                    artifacts: URL(fileURLWithPath: batch.sample),
                    style: try XCTUnwrap(InterfaceStylePreference(rawValue: scene.style)),
                    appearance: try XCTUnwrap(AppearancePreference(rawValue: scene.mode)),
                    blocked: scene.blocked ?? false
                )
            )
        }
        for (scene, pair) in zip(batch.scenes, zip(renderers, BaselineRenderer.render(renderers))) {
            let (renderer, image) = pair
            let content = MenuBarStatusItemContentBuilder().build(
                metrics: MenuBarMetricConfiguration.defaultMetrics,
                summary: renderer.sample.model.makeMenuBarSummary(), isRefreshing: false
            )
            let gaps = image.gaps(atLeast: 12)
            let report = Report(
                height: image.height, viewport: scene.window == nil ? try Self.viewport(of: renderer.window) : nil,
                gaps: gaps, tone: gaps.count > 1 ? image.tone(row: (gaps[1][0] + gaps[1][1]) / 2) : [],
                metric: content.metricText, ratio: content.subscriptionQuotaRatio
            )
            try image.png.write(to: output.appendingPathComponent("\(scene.name).png"))
            try JSONEncoder().encode(report).write(to: output.appendingPathComponent("\(scene.name).json"))
            renderer.close()
        }
    }

    @MainActor
    private static func viewport(of window: NSWindow) throws -> [Int] {
        func find(_ view: NSView) -> NSScrollView? {
            (view as? NSScrollView) ?? view.subviews.lazy.compactMap(find).first
        }
        let root = try XCTUnwrap(window.contentView)
        let scroll = try XCTUnwrap(find(root), "看板里没有滚动区")
        let frame = scroll.convert(scroll.bounds, to: nil)
        return [root.bounds.height - frame.maxY, root.bounds.height - frame.minY].map { Int(($0 * 2).rounded()) }
    }

    private static func kind(of scene: Batch.Scene) throws -> BaselineScene.Kind {
        guard let window = scene.window else {
            return .dashboard(.stack, card: .usage, collapsed: false)
        }
        return .settings(
            try XCTUnwrap(SettingsCategory(rawValue: window)),
            height: SettingsWindowMetrics.defaultContentHeight
        )
    }
}

extension BaselineImage {
    /// 没有明暗台阶的连续行段（像素），即卡片之间与首尾的留白。
    func gaps(atLeast rows: Int) -> [[Int]] {
        var runs: [[Int]] = []
        var start: Int?
        for row in 0...height {
            if row < height, !hasEdge(row) {
                start = start ?? row
            } else if let from = start {
                if row - from >= rows { runs.append([from, row]) }
                start = nil
            }
        }
        return runs
    }

    func tone(row: Int) -> [Int] {
        let offset = (row * width + width / 2) * 4
        return (0..<3).map { Int(pixels[offset + $0]) }
    }

    /// 卡片边缘是陡的台阶，投影是缓的渐变：相隔两像素相差超过 3 级即视为有卡片。
    /// 不能按整行色差判断，原生主题的浅色卡片与底色只差 8 级，松绿的投影也接近 8 级。
    private func hasEdge(_ row: Int) -> Bool {
        let pixels = pixels
        for column in 8..<(width - 10) {
            let offset = (row * width + column) * 4
            for channel in 0..<3
            where abs(Int(pixels[offset + 8 + channel]) - Int(pixels[offset + channel])) > 3 {
                return true
            }
        }
        return false
    }
}
