import Foundation

/// Extracts unread message counts from page titles and DOM badge signals.
public enum UnreadTitleParser {
    public static let maxUnreadCount = 99_999

    private static let leadingRegex = try! NSRegularExpression(
        pattern: #"^\s*[\(\[]\s*([0-9][0-9,]*)\+?\s*[\)\]]"#
    )
    private static let trailingRegex = try! NSRegularExpression(
        pattern: #"[\(\[]\s*([0-9][0-9,]*)\+?\s*[\)\]]\s*$"#
    )

    public static func parseCount(from title: String?) -> Int {
        guard let title, !title.isEmpty else { return 0 }
        let range = NSRange(title.startIndex..<title.endIndex, in: title)

        if let count = matchInteger(regex: leadingRegex, in: title, range: range) {
            return min(count, maxUnreadCount)
        }
        if let count = matchInteger(regex: trailingRegex, in: title, range: range) {
            return min(count, maxUnreadCount)
        }
        return 0
    }

    public static func effectiveCount(title: String?, domCount: Int) -> Int {
        let clampedDom = min(max(0, domCount), maxUnreadCount)
        return max(parseCount(from: title), clampedDom)
    }

    public static func formatBadgeText(_ count: Int) -> String {
        let clamped = max(0, count)
        return clamped > 99 ? "99+" : "\(clamped)"
    }

    private static func matchInteger(
        regex: NSRegularExpression,
        in text: String,
        range: NSRange
    ) -> Int? {
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges > 1,
              let captureRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        let digits = text[captureRange].replacingOccurrences(of: ",", with: "")
        return Int(digits) ?? maxUnreadCount
    }
}
