import AppKit
import SwiftUI
import XCTest
@testable import BruceApp
@testable import BruceAppCore
@testable import BruceOnboardingCore

/// 看板与设置页的渲染基线 (C310): 四主题 × 深浅色, 与 `tests/fixtures/visual-baseline` 逐像素比较。
///
/// 有意改变外观时, 先查看 `local/visual-baseline/` 下的差异图, 再重录:
/// `BRUCE_RECORD_VISUAL_BASELINE=1 BRUCE_REPO_ROOT=$PWD swift test --package-path apps/macos --filter VisualBaseline`
/// (重录须串行, 四个主题共用一份清单; 比较可加 `--parallel`)。
final class VisualBaselineHarnessTests: XCTestCase {
    private struct Manifest: Codable, Equatable {
        /// 文字与控件的绘制随系统版本变化, 只在录制环境内比较。
        var environment: [String: String]
        /// 画面 → 图片文件名 (不含扩展名)。
        var scenes: [String: String]
    }

    @MainActor func testNothing() throws { try check(.nothing) }
    @MainActor func testNative() throws { try check(.native) }
    @MainActor func testGraphite() throws { try check(.graphite) }
    @MainActor func testPine() throws { try check(.pine) }

    @MainActor
    private func check(_ style: InterfaceStylePreference) throws {
        let environment = ProcessInfo.processInfo.environment
        let root = URL(fileURLWithPath: environment["BRUCE_REPO_ROOT"].flatMap { $0.isEmpty ? nil : $0 }
            ?? FileManager.default.currentDirectoryPath)
        let recording = environment["BRUCE_RECORD_VISUAL_BASELINE"] == "1"
        let baseline = root.appendingPathComponent("tests/fixtures/visual-baseline")
        let manifestURL = baseline.appendingPathComponent("manifest.json")
        Self.pinSystemPreferences()
        let current = Self.environment()
        let stored = try? JSONDecoder().decode(Manifest.self, from: Data(contentsOf: manifestURL))
        let suffixes = ["-\(style.rawValue)-light", "-\(style.rawValue)-dark"]
        if recording {
            // 换了环境就整份重录, 否则只替换本主题的画面。
            let kept = stored?.environment == current ? stored!.scenes : [:]
            let others = kept.filter { name, _ in !suffixes.contains(where: name.hasSuffix) }
            var previous: [String: BaselineImage] = [:]
            let images = try Self.render(style, root: root) { name, image in
                defer { previous[name] = image }
                return previous[name] == image
            }
            XCTAssertTrue(images.accepted, "有画面无法连续两次渲染一致, 不能作为基线")
            try Self.record(images.all, environment: current, keeping: others, to: baseline)
            return
        }
        let expected = try XCTUnwrap(stored, "缺少基线清单 \(manifestURL.path)")
        guard expected.environment == current else {
            throw XCTSkip("基线录制于 \(expected.environment), 当前环境 \(current), 不比较渲染结果")
        }

        let references = expected.scenes.compactMapValues { file in
            BaselineImage(png: baseline.appendingPathComponent("\(file).png"))
        }
        let images = try Self.render(style, root: root) { references[$0] == $1 }.all
        let names = expected.scenes.keys.filter { name in suffixes.contains(where: name.hasSuffix) }
        XCTAssertEqual(Set(images.keys), Set(names), "画面清单与基线不一致")
        let output = root.appendingPathComponent("local/visual-baseline")
        for (name, image) in images.sorted(by: { $0.key < $1.key }) {
            guard let file = expected.scenes[name] else { continue }
            let reference = try XCTUnwrap(references[name], "缺少基线图片 \(file).png")
            guard reference != image else { continue }
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            try reference.png.write(to: output.appendingPathComponent("\(name).before.png"))
            try image.png.write(to: output.appendingPathComponent("\(name).after.png"))
            guard reference.width == image.width, reference.height == image.height else {
                XCTFail("""
                \(name): 尺寸由 \(reference.width)×\(reference.height) \
                变为 \(image.width)×\(image.height)
                """)
                continue
            }
            let (difference, marked) = image.difference(from: reference)
            try marked.png.write(to: output.appendingPathComponent("\(name).diff.png"))
            XCTFail("""
            \(name): \(difference.pixels) 个像素不同, 最大色差 \(difference.strongest), \
            范围 \(difference.area); 对照图见 \(output.path)
            """)
        }
    }

    // MARK: - 渲染

    /// 机器繁忙时 SwiftUI 偶尔沿用输入框首次测得的高度, 使局部错位 1–2 点。未被接受的画面
    /// 从头重建, 最多渲染三次: 真实的外观变化每次都不同于基线, 不会因此漏报。
    @MainActor
    private static func render(
        _ style: InterfaceStylePreference, root: URL,
        accept: (String, BaselineImage) -> Bool
    ) throws -> (all: [String: BaselineImage], accepted: Bool) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let zone = getenv("TZ").map { String(cString: $0) }
        setenv("TZ", "Asia/Shanghai", 1)
        NSTimeZone.resetSystemTimeZone()
        FrozenClock.instant = ISO8601DateFormatter().date(from: BaselineSample.now)!
            .timeIntervalSinceReferenceDate
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("bruce-visual-baseline-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try AppBundleStandIn.install(
            assets: root.appendingPathComponent("apps/macos/Assets"), in: directory
        )
        defer {
            AppBundleStandIn.remove()
            FrozenClock.instant = nil
            if let zone { setenv("TZ", zone, 1) } else { unsetenv("TZ") }
            NSTimeZone.resetSystemTimeZone()
            try? FileManager.default.removeItem(at: directory)
        }
        NothingFont.activate()

        let artifacts = root.appendingPathComponent(
            "tests/fixtures/artifacts/agent-usage/workbench.json"
        )

        var images: [String: BaselineImage] = [:]
        var accepted = true
        for appearance in [AppearancePreference.light, .dark] {
            var pending = BaselineScene.all
            for attempt in 1...3 where !pending.isEmpty {
                let renderers = try pending.map { scene in
                    BaselineRenderer(scene: scene, sample: try BaselineSample(
                        directory: directory.appendingPathComponent(UUID().uuidString),
                        artifacts: artifacts, style: style, appearance: appearance
                    ))
                }
                pending = []
                for (renderer, image) in zip(renderers, BaselineRenderer.render(renderers)) {
                    let scene = renderer.scene
                    XCTAssertTrue(renderer.window.isKeyWindow, scene.name)
                    XCTAssertEqual(
                        renderer.window.hasShadow,
                        scene.name.hasPrefix("settings") || style != .nothing,
                        "\(scene.name)-\(style): Nothing 看板无投影, 其余都应有"
                    )
                    let name = "\(scene.name)-\(style.rawValue)-\(appearance.rawValue)"
                    images[name] = image
                    if !accept(name, image) { pending.append(scene) }
                    renderer.close()
                }
                if !pending.isEmpty {
                    print("第 \(attempt) 次渲染未通过: \(style)-\(appearance) \(pending.map(\.name))")
                }
            }
            accepted = accepted && pending.isEmpty
        }
        return (images, accepted)
    }

    @MainActor
    private static func record(
        _ images: [String: BaselineImage], environment: [String: String],
        keeping others: [String: String], to directory: URL
    ) throws {
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let scenes = images.mapValues(\.digest)
        for (name, image) in images {
            let url = directory.appendingPathComponent("\(scenes[name]!).png")
            if !files.fileExists(atPath: url.path) { try image.png.write(to: url) }
        }
        let all = others.merging(scenes) { _, new in new }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try (encoder.encode(Manifest(environment: environment, scenes: all)) + Data("\n".utf8))
            .write(to: directory.appendingPathComponent("manifest.json"))
        let used = Set(all.values)
        for url in try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        where url.pathExtension == "png"
            && !used.contains(url.deletingPathExtension().lastPathComponent) {
            try files.removeItem(at: url)
        }
    }

    // MARK: - 环境

    /// 只在本进程内固定会影响绘制的系统偏好 (强调色、滚动条样式、语言), 不写入用户设置。
    @MainActor
    private static func pinSystemPreferences() {
        var domain = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        domain["AppleShowScrollBars"] = "WhenScrolling"
        domain["AppleAccentColor"] = 4
        domain["AppleHighlightColor"] = "0.698039 0.843137 1.000000 Blue"
        domain["AppleLanguages"] = ["zh-Hans-CN"]
        domain["AppleLocale"] = "zh_CN"
        UserDefaults.standard.setVolatileDomain(domain, forName: UserDefaults.argumentDomain)
    }

    @MainActor
    private static func environment() -> [String: String] {
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        let workspace = NSWorkspace.shared
        let system = ProcessInfo.processInfo.operatingSystemVersion
        return [
            "macOS": "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)",
            "architecture": architecture,
            "backingScale": "\(NSScreen.main?.backingScaleFactor ?? 0)",
            "reduceTransparency": "\(workspace.accessibilityDisplayShouldReduceTransparency)",
            "increaseContrast": "\(workspace.accessibilityDisplayShouldIncreaseContrast)",
        ]
    }
}
