// swift-tools-version: 6.2

import PackageDescription

// T16: 共享策略 Rust 静态库 (design/08 第二期), 由 scripts/runtime-manifest.zsh 的
// Bruce_build_policy_ffi 预先构建 (verify-local / build-test-app 在 swift build 前调用)。
let policyLibraryDirectory = Context.packageDirectory + "/../../local/build/policy-ffi"

let package = Package(
    name: "BruceApp",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .executable(name: "BruceApp", targets: ["BruceApp"]),
    ],
    targets: [
        .target(
            name: "BruceOnboardingCore",
            dependencies: ["BrucePolicyFFI"],
            path: "Sources/BruceOnboardingCore",
            linkerSettings: [.unsafeFlags(["-L", policyLibraryDirectory])]
        ),
        .systemLibrary(
            name: "BrucePolicyFFI",
            path: "Sources/BrucePolicyFFI"
        ),
        .target(
            name: "BruceAppCore",
            dependencies: ["BruceOnboardingCore", "BrucePolicyFFI"],
            path: "Sources/BruceAppCore",
            linkerSettings: [.unsafeFlags(["-L", policyLibraryDirectory])]
        ),
        .target(
            name: "BruceGlassSurfaceCore",
            dependencies: ["BruceAppCore", "BruceOnboardingCore"],
            path: "Sources/BruceGlassSurfaceCore"
        ),
        .executableTarget(
            name: "BruceApp",
            dependencies: ["BruceAppCore", "BruceOnboardingCore", "BruceGlassSurfaceCore"]
        ),
        // 测试替身, 只被测试目标依赖, 不进入正式应用。
        .target(
            name: "BruceTestSupport",
            dependencies: ["BruceAppCore", "BruceOnboardingCore"],
            path: "Tests/Support"
        ),
        .testTarget(
            name: "BruceOnboardingCoreHarness",
            dependencies: ["BruceOnboardingCore", "BruceTestSupport"],
            path: "Tests/BruceOnboardingCoreHarness"
        ),
        .testTarget(
            name: "ArtifactStoreHarness",
            dependencies: ["BruceAppCore", "BruceOnboardingCore"],
            path: "Tests/Harnesses/ArtifactStoreHarness"
        ),
        .testTarget(
            name: "BruceRequestLogHarness",
            dependencies: ["BruceAppCore", "BruceOnboardingCore"],
            path: "Tests/Harnesses/RequestLogHarness"
        ),
        .testTarget(
            name: "CollectorRunnerHarness",
            dependencies: ["BruceAppCore", "BruceOnboardingCore", "BruceTestSupport"],
            path: "Tests/Harnesses/CollectorRunnerHarness"
        ),
        .testTarget(
            name: "RefreshSchedulerHarness",
            dependencies: ["BruceAppCore", "BruceOnboardingCore", "BruceTestSupport"],
            path: "Tests/Harnesses/RefreshSchedulerHarness"
        ),
        .testTarget(
            name: "NativeLifecycleHarness",
            dependencies: ["BruceAppCore", "BruceOnboardingCore", "BruceTestSupport"],
            path: "Tests/Harnesses/NativeLifecycleHarness"
        ),
        .testTarget(
            name: "DiagnosticsHarness",
            dependencies: ["BruceAppCore", "BruceOnboardingCore"],
            path: "Tests/Harnesses/DiagnosticsHarness"
        ),
        .testTarget(
            name: "LocalIntegrationHarness",
            dependencies: ["BruceAppCore", "BruceOnboardingCore", "BruceTestSupport"],
            path: "Tests/Harnesses/LocalIntegrationHarness"
        ),
        .testTarget(
            name: "PanelViewModelHarness",
            dependencies: ["BruceAppCore", "BruceOnboardingCore"],
            path: "Tests/Harnesses/PanelViewModelHarness"
        ),
        .testTarget(
            name: "PanelParityHarness",
            dependencies: ["BruceAppCore"],
            path: "Tests/Harnesses/PanelParityHarness"
        ),
        .testTarget(
            name: "SubscriptionCredentialsHarness",
            dependencies: ["BruceAppCore", "BruceOnboardingCore", "BruceTestSupport"],
            path: "Tests/Harnesses/SubscriptionCredentialsHarness"
        ),
        .testTarget(
            name: "GlobalHotkeyHarness",
            dependencies: ["BruceAppCore", "BruceOnboardingCore"],
            path: "Tests/Harnesses/GlobalHotkeyHarness"
        ),
        .testTarget(
            name: "AppModelCacheHarness",
            dependencies: ["BruceAppCore", "BruceOnboardingCore"],
            path: "Tests/Harnesses/AppModelCacheHarness"
        ),
        .testTarget(
            name: "DashboardGlassSurfaceHarness",
            dependencies: ["BruceAppCore", "BruceGlassSurfaceCore", "BruceOnboardingCore"],
            path: "Tests/Harnesses/DashboardGlassSurfaceHarness"
        ),
        .testTarget(
            name: "SubscriptionRefreshControlHarness",
            dependencies: ["BruceAppCore", "BruceOnboardingCore"],
            path: "Tests/Harnesses/SubscriptionRefreshControlHarness"
        ),
        .testTarget(
            name: "SubscriptionBrandGlyphHarness",
            dependencies: ["BruceAppCore", "BruceOnboardingCore"],
            path: "Tests/Harnesses/SubscriptionBrandGlyphHarness"
        ),
        .testTarget(
            name: "DashboardStatusToneHarness",
            dependencies: ["BruceAppCore", "BruceOnboardingCore"],
            path: "Tests/Harnesses/DashboardStatusToneHarness"
        ),
        .testTarget(
            name: "SoftwareUpdateHarness",
            dependencies: ["BruceAppCore"],
            path: "Tests/Harnesses/SoftwareUpdateHarness"
        ),
        .testTarget(
            name: "SettingsWindowMetricsHarness",
            dependencies: ["BruceAppCore", "BruceOnboardingCore"],
            path: "Tests/Harnesses/SettingsWindowMetricsHarness"
        ),
        .testTarget(
            name: "PricingCatalogSyncHarness",
            dependencies: ["BruceAppCore", "BruceOnboardingCore", "BruceTestSupport"],
            path: "Tests/Harnesses/PricingCatalogSyncHarness"
        ),
        .testTarget(
            name: "VisualBaselineHarness",
            dependencies: ["BruceApp", "BruceAppCore", "BruceGlassSurfaceCore", "BruceOnboardingCore", "BruceTestSupport"],
            path: "Tests/Harnesses/VisualBaselineHarness"
        ),
        .testTarget(
            name: "MonthlyBillingHarness",
            dependencies: ["BruceAppCore", "BruceOnboardingCore", "BruceTestSupport"],
            path: "Tests/Harnesses/MonthlyBillingHarness"
        ),
    ]
)
