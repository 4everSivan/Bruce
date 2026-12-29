import Foundation

/// Provider/model aggregate rows returned by `module=request-log` (design/17
/// §4.2.4–§4.2.5). All fields are additive across groups and align with the
/// Rust `ProviderStatRow` / `ModelStatRow` serialization.
package struct RequestLogStatsModel: Codable, Equatable, Sendable {
    package let providers: [RequestLogProviderStatRow]
    package let models: [RequestLogModelStatRow]

    package static let empty = RequestLogStatsModel(providers: [], models: [])

    package init(providers: [RequestLogProviderStatRow], models: [RequestLogModelStatRow]) {
        self.providers = providers
        self.models = models
    }
}

package struct RequestLogProviderStatRow: Codable, Equatable, Identifiable, Sendable {
    package let agentId: String
    package let providerId: String?
    package let requestCount: UInt64
    package let tokens: UInt64
    package let costUsd: Double
    package let pricedRequestCount: UInt64
    package let unpricedRequestCount: UInt64
    package let cacheReadTokens: UInt64
    package let cacheableInputTokens: UInt64
    package let speedOutputTokens: UInt64
    package let speedLatencyMs: UInt64
    package let nativeFirstTokenMedianMs: Int64?
    package let nativeFirstTokenSampleCount: UInt64
    package let estimatedFirstTokenMedianMs: Int64?
    package let estimatedFirstTokenSampleCount: UInt64

    package var id: String { "\(agentId)\u{0}\(providerId ?? "")" }
}

package struct RequestLogModelStatRow: Codable, Equatable, Identifiable, Sendable {
    package let model: String?
    package let requestCount: UInt64
    package let tokens: UInt64
    package let costUsd: Double
    package let pricedRequestCount: UInt64
    package let unpricedRequestCount: UInt64
    package let cacheReadTokens: UInt64
    package let cacheableInputTokens: UInt64
    package let speedOutputTokens: UInt64
    package let speedLatencyMs: UInt64
    package let nativeFirstTokenMedianMs: Int64?
    package let nativeFirstTokenSampleCount: UInt64
    package let estimatedFirstTokenMedianMs: Int64?
    package let estimatedFirstTokenSampleCount: UInt64

    package var id: String { model ?? "" }
}
