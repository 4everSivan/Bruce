import Foundation
@testable import BruceOnboardingCore

/// C108: mac 设置页价卡由 pricing-catalog.json 生成, 与采集端计费同源。
@MainActor
func pricingCatalogMatchesCollectorRows() throws {
    let rows = Dictionary(
        uniqueKeysWithValues: BuiltinModelPricingCatalog.allModels.map { ($0.modelName, $0) }
    )
    try coreExpect(rows.count == BuiltinModelPricingCatalog.allModels.count, "价卡键不得重复")
    let opus = rows["claude-opus-5-5"]
    try coreExpect(
        opus?.inputPricePerMillion == 4.0 && opus?.outputPricePerMillion == 20.0
            && opus?.cacheReadPricePerMillion == 0.20,
        "Opus 5.5 展示单价须与采集端一致 ($4/$20/$0.20)"
    )
    let flash = rows["deepseek-v4.1-flash"]
    try coreExpect(
        flash?.inputPricePerMillion == 0.30 && flash?.outputPricePerMillion == 1.20
            && flash?.cacheReadPricePerMillion == 0.006,
        "deepseek-v4.1-flash 展示单价须与采集端 ClinePass 档一致"
    )
    try coreExpect(rows["claude-sonnet-5-5"] != nil, "现行 Claude 型号须在设置页列出")
    try coreExpect(rows["deepseek-flash"] == nil && rows["jev"] == nil, "listed=false 的别名不单列")

    // C280 / C333: 2026-12-29 价卡基准锁死断言
    try coreExpect(
        BuiltinModelPricingCatalog.builtinUpdatedAt == "2026-12-29.1",
        "内置价卡 updatedAt 须为 2026-12-29.1"
    )
    let claudeCases: [(String, Double, Double, Double?)] = [
        ("claude-fable-5-2", 8.0, 40.0, 0.20),
        ("claude-opus-5-6", 4.0, 20.0, 0.20),
        ("claude-sonnet-5-6", 2.0, 10.0, 0.10),
        ("claude-sonnet-5-5", 2.0, 10.0, 0.10),
        ("gemini-4-argon", 4.0, 20.0, 0.20),
        ("gemini-4-carbon", 4.0, 20.0, 0.20),
        // C333: 2026-12-29 补全的未定价与新发布主流模型
        ("kimi-k3.2-flash", 0.30, 1.20, 0.006),
        ("kimi-k3.1-pro", 2.0, 10.0, 0.20),
        ("kimi-k3.1-pro-highspeed", 4.0, 20.0, 0.20),
        ("gpt-6.3-astra", 8.0, 40.0, 0.40),
        ("gpt-5.5", 5.0, 30.0, 0.50),
        ("gemini-helium", 1.5, 7.5, 0.075),
        ("glm-5.4", 1.4, 4.4, 0.26),
        ("qwen4-max", 1.5, 4.5, 0.075),
        ("hy4", 0.834, 2.5, 0.042),
        ("hy4-flash", 0.07, 0.28, 0.003),
        ("grok-4.7", 2.0, 6.0, 0.50),
        ("minimax-m4", 0.8, 3.1, 0.05),
        ("mimo-v2.6-pro", 0.435, 0.87, 0.0036),
        ("mimo-v2.6-flash", 0.14, 0.28, 0.0028),
    ]
    for (name, input, output, cacheRead) in claudeCases {
        let row = rows[name]
        let cacheText = cacheRead.map { String($0) } ?? "nil"
        try coreExpect(
            row?.inputPricePerMillion == input && row?.outputPricePerMillion == output
                && row?.cacheReadPricePerMillion == cacheRead,
            "\(name) 展示单价须为 ($\(input)/$\(output)/$\(cacheText))"
        )
    }
    try coreExpect(rows["claude-mythos-5-2"] == nil, "listed=false 的受限型号不单列")
    try coreExpect(rows["gemini-4-helium"] == nil, "listed=false 的别名 gemini-4-helium 不单列")
    try coreExpect(
        BuiltinModelPricingCatalog.builtinModelAliases["gemini-4-helium"] == "gemini-helium",
        "gemini-4-helium 必须映射到 gemini-helium"
    )

    // C169: GPT-6.1 系列模型价格锁死断言
    let sol = rows["gpt-6.1-sol"]
    try coreExpect(
        sol?.inputPricePerMillion == 2.0 && sol?.outputPricePerMillion == 10.0
            && sol?.cacheReadPricePerMillion == 0.1,
        "GPT-6.1 Sol 单价须为 ($2.0/$10.0/$0.1)"
    )
    let terra = rows["gpt-6.1-terra"]
    try coreExpect(
        terra?.inputPricePerMillion == 1.0 && terra?.outputPricePerMillion == 5.0
            && terra?.cacheReadPricePerMillion == 0.05,
        "GPT-6.1 Terra 单价须为 ($1.0/$5.0/$0.05)"
    )
    let luna = rows["gpt-6.1-luna"]
    try coreExpect(
        luna?.inputPricePerMillion == 0.1 && luna?.outputPricePerMillion == 0.5
            && luna?.cacheReadPricePerMillion == 0.01,
        "GPT-6.1 Luna 单价须为 ($0.1/$0.5/$0.01)"
    )
}
