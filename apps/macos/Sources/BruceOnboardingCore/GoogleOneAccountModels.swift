import Foundation

/// Bruce records identity metadata only. Authentication belongs to the official client.
public struct GoogleOneIdentity: Equatable, Sendable {
    public let email: String
    public var accountID: String { ProviderAccountIDGenerator.googleOneAccountID(email: email) }
    public var defaultShortLabel: String { String(email.prefix(while: { $0 != "@" })) }

    public init?(email: String) {
        let normalized = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parts = normalized.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[1].contains("."),
              !parts[1].hasPrefix("."), !parts[1].hasSuffix("."),
              normalized.utf8.count <= 254, normalized.allSatisfy({
                  $0.isASCII && ($0.isLetter || $0.isNumber || ".-_+@%".contains($0))
              }) else { return nil }
        self.email = normalized
    }

    public func toStoredJSON() -> String {
        #"{"email":"\#(email)"}"#
    }

    public static func parseStoredJSON(_ raw: String) -> Self? {
        struct Metadata: Decodable { let email: String }
        guard let value = try? JSONDecoder().decode(Metadata.self, from: Data(raw.utf8)) else { return nil }
        return Self(email: value.email)
    }
}
