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

    package init(
        agentId: String,
        providerId: String?,
        requestCount: UInt64,
        tokens: UInt64,
        costUsd: Double,
        pricedRequestCount: UInt64,
        unpricedRequestCount: UInt64,
        cacheReadTokens: UInt64,
        cacheableInputTokens: UInt64,
        speedOutputTokens: UInt64,
        speedLatencyMs: UInt64,
        nativeFirstTokenMedianMs: Int64?,
        nativeFirstTokenSampleCount: UInt64,
        estimatedFirstTokenMedianMs: Int64?,
        estimatedFirstTokenSampleCount: UInt64
    ) {
        self.agentId = agentId
        self.providerId = providerId
        self.requestCount = requestCount
        self.tokens = tokens
        self.costUsd = costUsd
        self.pricedRequestCount = pricedRequestCount
        self.unpricedRequestCount = unpricedRequestCount
        self.cacheReadTokens = cacheReadTokens
        self.cacheableInputTokens = cacheableInputTokens
        self.speedOutputTokens = speedOutputTokens
        self.speedLatencyMs = speedLatencyMs
        self.nativeFirstTokenMedianMs = nativeFirstTokenMedianMs
        self.nativeFirstTokenSampleCount = nativeFirstTokenSampleCount
        self.estimatedFirstTokenMedianMs = estimatedFirstTokenMedianMs
        self.estimatedFirstTokenSampleCount = estimatedFirstTokenSampleCount
    }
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

    package init(
        model: String?,
        requestCount: UInt64,
        tokens: UInt64,
        costUsd: Double,
        pricedRequestCount: UInt64,
        unpricedRequestCount: UInt64,
        cacheReadTokens: UInt64,
        cacheableInputTokens: UInt64,
        speedOutputTokens: UInt64,
        speedLatencyMs: UInt64,
        nativeFirstTokenMedianMs: Int64?,
        nativeFirstTokenSampleCount: UInt64,
        estimatedFirstTokenMedianMs: Int64?,
        estimatedFirstTokenSampleCount: UInt64
    ) {
        self.model = model
        self.requestCount = requestCount
        self.tokens = tokens
        self.costUsd = costUsd
        self.pricedRequestCount = pricedRequestCount
        self.unpricedRequestCount = unpricedRequestCount
        self.cacheReadTokens = cacheReadTokens
        self.cacheableInputTokens = cacheableInputTokens
        self.speedOutputTokens = speedOutputTokens
        self.speedLatencyMs = speedLatencyMs
        self.nativeFirstTokenMedianMs = nativeFirstTokenMedianMs
        self.nativeFirstTokenSampleCount = nativeFirstTokenSampleCount
        self.estimatedFirstTokenMedianMs = estimatedFirstTokenMedianMs
        self.estimatedFirstTokenSampleCount = estimatedFirstTokenSampleCount
    }
}
