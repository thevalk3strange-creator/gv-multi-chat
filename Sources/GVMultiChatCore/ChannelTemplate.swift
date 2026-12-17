import Foundation

/// Built-in chat and sales channel presets for GV MultiChat (strictly chat/sales channels; no AI providers).
public enum ChannelTemplate: String, Codable, CaseIterable, Sendable, Identifiable {
    case zalo
    case zaloOA
    case messenger
    case lark
    case pancake
    case custom

    public var id: String { rawValue }

    /// The five built-in chat and sales channel presets seeded on first launch.
    public static let defaultPresets: [ChannelTemplate] = [
        .zalo,
        .zaloOA,
        .messenger,
        .lark,
        .pancake
    ]

    public var displayName: String {
        switch self {
        case .zalo: return "Zalo"
        case .zaloOA: return "Zalo OA"
        case .messenger: return "Messenger"
        case .lark: return "Lark"
        case .pancake: return "Pancake"
        case .custom: return "Custom Channel"
        }
    }

    public var defaultURL: URL {
        switch self {
        case .zalo: return URL(string: "https://chat.zalo.me")!
        case .zaloOA: return URL(string: "https://oa.zalo.me/manage/oa")!
        case .messenger: return URL(string: "https://www.messenger.com")!
        case .lark: return URL(string: "https://hjpfp47tqaja.jp.larksuite.com/next/messenger")!
        case .pancake: return URL(string: "https://pancake.vn")!
        case .custom: return URL(string: "https://example.com")!
        }
    }

    public var defaultColorHex: String {
        switch self {
        case .zalo: return "#0068FF"
        case .zaloOA: return "#0052CC"
        case .messenger: return "#0084FF"
        case .lark: return "#1456F0"
        case .pancake: return "#FF6B2C"
        case .custom: return "#5E5CE6"
        }
    }

    public var shortBadgeText: String {
        switch self {
        case .zalo: return "ZL"
        case .zaloOA: return "OA"
        case .messenger: return "MS"
        case .lark: return "LK"
        case .pancake: return "PK"
        case .custom: return "CH"
        }
    }

    public var symbolName: String {
        switch self {
        case .zalo: return "message.fill"
        case .zaloOA: return "building.2.crop.circle.fill"
        case .messenger: return "bubble.left.and.bubble.right.fill"
        case .lark: return "paperplane.fill"
        case .pancake: return "bag.fill"
        case .custom: return "globe"
        }
    }

    /// Host suffixes considered part of this channel's native web application family.
    public var allowedHostSuffixes: [String] {
        switch self {
        case .zalo:
            return ["zalo.me", "zaloapp.com", "zing.vn"]
        case .zaloOA:
            return ["oa.zalo.me", "zalo.me", "zaloapp.com"]
        case .messenger:
            return ["messenger.com"]
        case .lark:
            return ["larksuite.com", "feishu.cn"]
        case .pancake:
            return ["pancake.vn", "pages.fm"]
        case .custom:
            return []
        }
    }
}
