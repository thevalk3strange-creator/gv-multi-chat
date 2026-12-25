import CoreGraphics
import Foundation

/// Sidebar presentation mode persisted across launches.
public enum SidebarMode: String, Codable, CaseIterable, Equatable, Sendable {
    case expanded
    case compact

    public static let expandedWidth: CGFloat = 224
    public static let compactWidth: CGFloat = 60
    public static let userDefaultsKey = "gvMultiChat.sidebarMode"

    public var width: CGFloat {
        switch self {
        case .expanded:
            return Self.expandedWidth
        case .compact:
            return Self.compactWidth
        }
    }

    public var isCompact: Bool {
        self == .compact
    }

    public var toggled: SidebarMode {
        self == .expanded ? .compact : .expanded
    }

    public static func load(from defaults: UserDefaults = .standard) -> SidebarMode {
        guard let rawValue = defaults.string(forKey: userDefaultsKey),
              let mode = SidebarMode(rawValue: rawValue) else {
            return .expanded
        }
        return mode
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.userDefaultsKey)
    }
}

/// Shared presentation helpers for sidebar rows and compact rail items.
public enum SidebarLayoutHelper {
    public static func tooltip(
        for account: ChatAccount,
        oneBasedShortcutIndex: Int?,
        unreadCount: Int,
        isSleeping: Bool = false
    ) -> String {
        var parts: [String] = [account.name]
        if account.name.caseInsensitiveCompare(account.template.displayName) != .orderedSame {
            parts.append("· \(account.template.displayName)")
        }
        if let oneBasedShortcutIndex, (1...9).contains(oneBasedShortcutIndex) {
            parts.append("(⌘\(oneBasedShortcutIndex))")
        }
        if unreadCount > 0 {
            parts.append("— \(unreadCount) unread")
        }
        if account.isMuted {
            parts.append("[Muted]")
        }
        if BackgroundMediaPolicy.allowsBackgroundAudio(for: account) {
            parts.append("[Background Audio]")
        }
        if account.template.supportsYouTubeAdBlock && account.adBlockEnabled {
            parts.append("[Ad-Free]")
        }
        if isSleeping {
            parts.append("[Sleeping]")
        }
        return parts.joined(separator: " ")
    }
}
