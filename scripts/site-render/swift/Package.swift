// swift-tools-version: 6.2
// 官网素材渲染用的临时包：由 render.mjs 复制到 local/build/site-render/package，
// 目标与 apps/macos/Package.swift 一致，只多一个导出图片的测试目标。
import PackageDescription

let policyLibraryDirectory = Context.packageDirectory + "/../../policy-ffi"

let package = Package(
    name: "BruceSiteRender",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "BruceOnboardingCore",
            dependencies: ["BrucePolicyFFI"],
            linkerSettings: [.unsafeFlags(["-L", policyLibraryDirectory])]
        ),
        .systemLibrary(name: "BrucePolicyFFI"),
        .target(
            name: "BruceAppCore",
            dependencies: ["BruceOnboardingCore", "BrucePolicyFFI"],
            linkerSettings: [.unsafeFlags(["-L", policyLibraryDirectory])]
        ),
        .target(name: "BruceGlassSurfaceCore", dependencies: ["BruceAppCore", "BruceOnboardingCore"]),
        .executableTarget(
            name: "BruceApp",
            dependencies: ["BruceAppCore", "BruceOnboardingCore", "BruceGlassSurfaceCore"]
        ),
        .target(
            name: "BruceTestSupport",
            dependencies: ["BruceAppCore", "BruceOnboardingCore"],
            path: "Tests/Support"
        ),
        .testTarget(
            name: "SiteExport",
            dependencies: [
                "BruceApp", "BruceAppCore", "BruceGlassSurfaceCore", "BruceOnboardingCore", "BruceTestSupport",
            ],
            path: "Tests/SiteExport"
        ),
    ]
)
