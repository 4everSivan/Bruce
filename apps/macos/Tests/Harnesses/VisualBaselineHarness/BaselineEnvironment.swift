import AppKit
import BruceAppCore
import XCTest
@testable import BruceApp

/// 离屏运行真实界面所需的替身: 固定的时钟、时区、系统偏好与应用资源。
@MainActor
enum BaselineEnvironment {
    static var root: URL {
        let path = ProcessInfo.processInfo.environment["BRUCE_REPO_ROOT"] ?? ""
        return URL(
            fileURLWithPath: path.isEmpty ? FileManager.default.currentDirectoryPath : path
        )
    }

    /// 只在本进程内固定会影响绘制的系统偏好 (强调色、滚动条样式、语言), 不写入用户设置。
    static func pinSystemPreferences() {
        var domain = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        domain["AppleShowScrollBars"] = "WhenScrolling"
        domain["AppleAccentColor"] = 4
        domain["AppleHighlightColor"] = "0.698039 0.843137 1.000000 Blue"
        domain["AppleLanguages"] = ["zh-Hans-CN"]
        domain["AppleLocale"] = "zh_CN"
        UserDefaults.standard.setVolatileDomain(domain, forName: UserDefaults.argumentDomain)
    }

    /// `directory` 为临时目录, 结束后删除; `artifacts` 为样例数据。
    static func withStandIns<Result>(
        _ body: (_ directory: URL, _ artifacts: URL) throws -> Result
    ) throws -> Result {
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
        return try body(directory, root.appendingPathComponent(
            "tests/fixtures/artifacts/agent-usage/workbench.json"
        ))
    }
}
