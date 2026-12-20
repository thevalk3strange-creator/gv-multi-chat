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
    public var allowBackgroundAudio: Bool
    public var adBlockEnabled: Bool
    public var keepAliveInBackground: Bool
    public var sortOrder: Int
    public let createdAt: Date

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case template
        case urlString
        case colorHex
        case isMuted
        case allowBackgroundAudio
        case adBlockEnabled
        case keepAliveInBackground
        case sortOrder
        case createdAt
    }

    public init(
        id: UUID = UUID(),
        name: String,
        template: ChannelTemplate,
        urlString: String? = nil,
        colorHex: String? = nil,
        isMuted: Bool = false,
        allowBackgroundAudio: Bool? = nil,
        adBlockEnabled: Bool? = nil,
        keepAliveInBackground: Bool? = nil,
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
        self.allowBackgroundAudio = allowBackgroundAudio ?? template.defaultAllowBackgroundAudio
        self.adBlockEnabled = adBlockEnabled ?? template.supportsYouTubeAdBlock
        self.keepAliveInBackground = keepAliveInBackground ?? (!isMuted && template.defaultKeepAliveInBackground)
        self.sortOrder = sortOrder
        self.createdAt = createdAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        template = try container.decode(ChannelTemplate.self, forKey: .template)
        urlString = try container.decode(String.self, forKey: .urlString)
        colorHex = try container.decode(String.self, forKey: .colorHex)
        isMuted = try container.decodeIfPresent(Bool.self, forKey: .isMuted) ?? false
        allowBackgroundAudio = try container.decodeIfPresent(Bool.self, forKey: .allowBackgroundAudio)
            ?? template.defaultAllowBackgroundAudio
        adBlockEnabled = try container.decodeIfPresent(Bool.self, forKey: .adBlockEnabled)
            ?? template.supportsYouTubeAdBlock
        keepAliveInBackground = try container.decodeIfPresent(Bool.self, forKey: .keepAliveInBackground)
            ?? (!isMuted && template.defaultKeepAliveInBackground)
        sortOrder = try container.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }

    public var url: URL? {
        AccountURLValidator.normalizedURL(from: urlString)
    }
}
