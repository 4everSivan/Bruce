import AppKit
import ObjectiveC

/// 测试进程没有应用包: 按打包脚本的布局临时搭一份资源目录充当主包,
/// 使内置字体与 Agent 图标走与正式应用相同的加载路径。
@MainActor
enum AppBundleStandIn {
    nonisolated(unsafe) fileprivate static var bundle: Bundle?

    static func install(assets: URL, in directory: URL) throws {
        let app = directory.appendingPathComponent("Bruce.app")
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: contents.appendingPathComponent("Resources"), withDestinationURL: assets
        )
        let info = ["CFBundleIdentifier": "bruce.visual-baseline", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        bundle = Bundle(url: app)
        exchange()
    }

    static func remove() {
        exchange()
        bundle = nil
    }

    private static func exchange() {
        method_exchangeImplementations(
            class_getClassMethod(Bundle.self, #selector(getter: Bundle.main))!,
            class_getClassMethod(Bundle.self, #selector(Bundle.baselineMain))!
        )
        // 失焦的应用会让开关等控件变灰; 只改自报状态, 不真正激活应用。
        method_exchangeImplementations(
            class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.isActive))!,
            class_getInstanceMethod(NSApplication.self, #selector(NSApplication.baselineIsActive))!
        )
    }
}

private extension Bundle {
    @objc class func baselineMain() -> Bundle {
        AppBundleStandIn.bundle ?? baselineMain()
    }
}

private extension NSApplication {
    @objc func baselineIsActive() -> Bool { true }
}
