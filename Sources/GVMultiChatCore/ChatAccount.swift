import Foundation

/// Validates and normalizes account/navigation URLs to safe HTTP(S) destinations.
public enum AccountURLValidator {
    private static let blockedSchemes: Set<String> = [
        "javascript", "file", "data", "vbscript", "blob"
    ]

    public static func normalizedURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let lower = trimmed.lowercased()
        for scheme in blockedSchemes where lower.hasPrefix("\(scheme):") {
            return nil
        }

        let candidate: String
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            candidate = trimmed
        } else if trimmed.contains("://") {
            return nil
        } else if let colonIndex = trimmed.firstIndex(of: ":"),
                  isNonPortSchemePrefix(in: trimmed, colonIndex: colonIndex) {
            return nil
        } else {
            candidate = "https://\(trimmed)"
        }

        guard let components = URLComponents(string: candidate),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty else {
            return nil
        }

        return components.url
    }

    private static func isNonPortSchemePrefix(in raw: String, colonIndex: String.Index) -> Bool {
        let prefix = raw[..<colonIndex]
        guard !prefix.isEmpty,
              prefix.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == ".") }) else {
            return false
        }
        let afterColon = raw[raw.index(after: colonIndex)...]
        // Distinguish `localhost:3000/path` (host:port) from `mailto:user@example.com` or `tel:+123`.
        let portSegment = afterColon.prefix(while: { $0 != "/" && $0 != "?" && $0 != "#" })
        let isPort = !portSegment.isEmpty && portSegment.allSatisfy(\.isNumber)
        return !isPort
    }
}

/// Represents a configured chat account with its own isolated WebKit session.
public struct ChatAccount: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var template: ChannelTemplate
    public var urlString: String
    public var colorHex: String
    public var isMuted: Bool
    public var sortOrder: Int
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        template: ChannelTemplate,
        urlString: String? = nil,
        colorHex: String? = nil,
        isMuted: Bool = false,
        sortOrder: Int = 0,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? template.displayName
            : name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.template = template
        self.urlString = urlString ?? template.defaultURL.absoluteString
        self.colorHex = colorHex ?? template.defaultColorHex
        self.isMuted = isMuted
        self.sortOrder = sortOrder
        self.createdAt = createdAt
    }

    public var url: URL? {
        AccountURLValidator.normalizedURL(from: urlString)
    }
}
