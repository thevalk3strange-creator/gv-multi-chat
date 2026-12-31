import Foundation

/// Logical grouping for built-in channels in the Add/Edit Chat Account picker.
public enum ChannelCategory: String, CaseIterable, Sendable, Identifiable {
    case messagingAndWork
    case socialAndSeller
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .messagingAndWork: return "Messaging & Work"
        case .socialAndSeller: return "Popular Socials & Seller Hubs"
        case .custom: return "Custom"
        }
    }
}

/// Built-in chat, work, social, media, and seller channel presets for GV MultiChat.
public enum ChannelTemplate: String, Codable, CaseIterable, Sendable, Identifiable {
    // Messaging & Work
    case zalo
    case zaloOA
    case messenger
    case lark
    case pancake
    case telegram
    case whatsapp
    case discord
    case slack
    case teams
    case gmail
    case muse

    // Popular Socials & Seller Hubs
    case facebook
    case instagram
    case tiktok
    case tiktokShop
    case threads
    case x
    case youtube
    case youtubeMusic
    case soundcloud
    case metaBusiness
    case shopeeSeller
    case lazadaSeller

    // Custom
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

    public static func templates(in category: ChannelCategory) -> [ChannelTemplate] {
        allCases.filter { $0.category == category }
    }

    public var category: ChannelCategory {
        switch self {
        case .zalo, .zaloOA, .messenger, .lark, .pancake,
             .telegram, .whatsapp, .discord, .slack, .teams, .gmail, .muse:
            return .messagingAndWork
        case .facebook, .instagram, .tiktok, .tiktokShop, .threads,
             .x, .youtube, .youtubeMusic, .soundcloud, .metaBusiness, .shopeeSeller, .lazadaSeller:
            return .socialAndSeller
        case .custom:
            return .custom
        }
    }

    public var displayName: String {
        switch self {
        case .zalo: return "Zalo"
        case .zaloOA: return "Zalo OA"
        case .messenger: return "Messenger"
        case .lark: return "Lark"
        case .pancake: return "Pancake"
        case .telegram: return "Telegram"
        case .whatsapp: return "WhatsApp"
        case .discord: return "Discord"
        case .slack: return "Slack"
        case .teams: return "Microsoft Teams"
        case .gmail: return "Gmail"
        case .muse: return "Muse"
        case .facebook: return "Facebook"
        case .instagram: return "Instagram"
        case .tiktok: return "TikTok"
        case .tiktokShop: return "TikTok Shop"
        case .threads: return "Threads"
        case .x: return "X"
        case .youtube: return "YouTube"
        case .youtubeMusic: return "YouTube Music"
        case .soundcloud: return "SoundCloud"
        case .metaBusiness: return "Meta Business"
        case .shopeeSeller: return "Shopee Seller"
        case .lazadaSeller: return "Lazada Seller"
        case .custom: return "Custom Website"
        }
    }

    public var defaultURL: URL {
        switch self {
        case .zalo: return URL(string: "https://chat.zalo.me")!
        case .zaloOA: return URL(string: "https://oa.zalo.me/manage/oa")!
        case .messenger: return URL(string: "https://www.messenger.com")!
        case .lark: return URL(string: "https://hjpfp47tqaja.jp.larksuite.com/next/messenger")!
        case .pancake: return URL(string: "https://pancake.vn")!
        case .telegram: return URL(string: "https://web.telegram.org")!
        case .whatsapp: return URL(string: "https://web.whatsapp.com")!
        case .discord: return URL(string: "https://discord.com/app")!
        case .slack: return URL(string: "https://app.slack.com")!
        case .teams: return URL(string: "https://teams.microsoft.com")!
        case .gmail: return URL(string: "https://mail.google.com")!
        case .muse: return URL(string: "https://muse.ai")!
        case .facebook: return URL(string: "https://www.facebook.com")!
        case .instagram: return URL(string: "https://www.instagram.com")!
        case .tiktok: return URL(string: "https://www.tiktok.com")!
        case .tiktokShop: return URL(string: "https://seller-vn.tiktok.com")!
        case .threads: return URL(string: "https://www.threads.net")!
        case .x: return URL(string: "https://x.com")!
        case .youtube: return URL(string: "https://www.youtube.com")!
        case .youtubeMusic: return URL(string: "https://music.youtube.com")!
        case .soundcloud: return URL(string: "https://soundcloud.com")!
        case .metaBusiness: return URL(string: "https://business.facebook.com")!
        case .shopeeSeller: return URL(string: "https://banhang.shopee.vn")!
        case .lazadaSeller: return URL(string: "https://sellercenter.lazada.vn")!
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
        case .telegram: return "#229ED9"
        case .whatsapp: return "#25D366"
        case .discord: return "#5865F2"
        case .slack: return "#4A154B"
        case .teams: return "#6264A7"
        case .gmail: return "#EA4335"
        case .muse: return "#0081FB"
        case .facebook: return "#1877F2"
        case .instagram: return "#E4405F"
        case .tiktok: return "#0F0F0F"
        case .tiktokShop: return "#FE2C55"
        case .threads: return "#101010"
        case .x: return "#0F1419"
        case .youtube: return "#FF0000"
        case .youtubeMusic: return "#FF0000"
        case .soundcloud: return "#FF5500"
        case .metaBusiness: return "#0081FB"
        case .shopeeSeller: return "#EE4D2D"
        case .lazadaSeller: return "#0F146D"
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
        case .telegram: return "TG"
        case .whatsapp: return "WA"
        case .discord: return "DC"
        case .slack: return "SL"
        case .teams: return "TM"
        case .gmail: return "GM"
        case .muse: return "MU"
        case .facebook: return "FB"
        case .instagram: return "IG"
        case .tiktok: return "TT"
        case .tiktokShop: return "TS"
        case .threads: return "TH"
        case .x: return "X"
        case .youtube: return "YT"
        case .youtubeMusic: return "YM"
        case .soundcloud: return "SC"
        case .metaBusiness: return "MB"
        case .shopeeSeller: return "SP"
        case .lazadaSeller: return "LZ"
        case .custom: return "WB"
        }
    }

    public var symbolName: String {
        switch self {
        case .zalo, .messenger, .telegram, .whatsapp, .discord: return "message.fill"
        case .zaloOA, .metaBusiness: return "building.2.crop.circle.fill"
        case .lark, .slack, .teams: return "paperplane.fill"
        case .pancake, .tiktokShop, .shopeeSeller, .lazadaSeller: return "bag.fill"
        case .gmail: return "envelope.fill"
        case .muse: return "sparkles"
        case .facebook, .instagram, .threads, .x: return "at"
        case .tiktok, .youtube: return "play.rectangle.fill"
        case .youtubeMusic: return "music.note"
        case .soundcloud: return "waveform"
        case .custom: return "globe"
        }
    }

    /// Dedicated audio/video streaming channels where chat DOM conversation scraping should be skipped.
    public var isMediaChannel: Bool {
        self == .youtube || self == .youtubeMusic || self == .soundcloud
    }

    /// Music-streaming channels that default to keeping audio playing when switching to chat tabs.
    public var defaultAllowBackgroundAudio: Bool {
        self == .youtubeMusic || self == .soundcloud
    }

    /// Channels that support built-in YouTube ad-blocking and automatic ad skipping (enabled by default).
    public var supportsYouTubeAdBlock: Bool {
        self == .youtube || self == .youtubeMusic
    }

    /// Whether new/legacy accounts of this channel default to staying alive in the background
    /// (preloaded on launch and exempt from idle auto-sleep when not muted).
    /// Messaging & Work channels default to `true`; Social, Media, Seller, and Custom default to `false`.
    public var defaultKeepAliveInBackground: Bool {
        category == .messagingAndWork
    }

    /// Whether a live, unmuted WebView for this channel should run the DOM conversation-list
    /// MutationObserver + periodic unread polling loop.
    /// Heavy social feeds, media players, webmail (title-based), and arbitrary custom sites skip it to save CPU/RAM.
    public var needsDomUnreadObserver: Bool {
        switch self {
        case .zalo, .zaloOA, .messenger, .lark, .pancake,
             .telegram, .whatsapp, .discord, .slack, .teams,
             .tiktokShop, .metaBusiness, .shopeeSeller, .lazadaSeller:
            return true
        case .gmail, .muse, .facebook, .instagram, .tiktok, .threads,
             .x, .youtube, .youtubeMusic, .soundcloud, .custom:
            return false
        }
    }

    /// Bundled PNG filename (without extension) under `Resources/ChannelIcons/`.
    public var iconResourceName: String? {
        switch self {
        case .custom:
            return nil
        case .youtubeMusic:
            return "youtubemusic"
        default:
            return rawValue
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
            return ["messenger.com", "facebook.com", "fb.com", "fbsbx.com", "facebook.net", "meta.com"]
        case .lark:
            return ["larksuite.com", "feishu.cn"]
        case .pancake:
            return ["pancake.vn", "pages.fm"]
        case .telegram:
            return ["telegram.org", "t.me"]
        case .whatsapp:
            return ["whatsapp.com", "whatsapp.net"]
        case .discord:
            return ["discord.com", "discordapp.com", "discord.gg"]
        case .slack:
            return ["slack.com", "slack-edge.com"]
        case .teams:
            return ["teams.microsoft.com", "teams.live.com", "cloud.microsoft", "microsoft.com", "live.com", "office.com", "microsoftonline.com"]
        case .gmail:
            return ["mail.google.com", "accounts.google.com"]
        case .muse:
            return ["muse.ai", "meta.ai", "meta.com", "facebook.com", "fb.com", "fbsbx.com", "facebook.net", "instagram.com"]
        case .facebook:
            return ["facebook.com", "fb.com", "messenger.com", "fbsbx.com", "facebook.net", "meta.com"]
        case .instagram:
            return ["instagram.com", "facebook.com", "fb.com", "fbsbx.com", "facebook.net", "meta.com"]
        case .tiktok:
            return ["tiktok.com", "tiktokcdn.com", "tiktokv.com"]
        case .tiktokShop:
            return ["tiktok.com", "tiktokglobalshop.com", "tiktokshop.com", "tiktokv.com"]
        case .threads:
            return ["threads.net", "threads.com", "instagram.com", "facebook.com", "fb.com", "fbsbx.com", "facebook.net", "meta.com"]
        case .x:
            return ["x.com", "twitter.com", "t.co"]
        case .youtube:
            return ["youtube.com", "youtu.be", "youtube-nocookie.com", "googlevideo.com", "accounts.google.com"]
        case .youtubeMusic:
            return ["music.youtube.com", "youtube.com", "youtu.be", "youtube-nocookie.com", "googlevideo.com", "accounts.google.com"]
        case .soundcloud:
            return ["soundcloud.com", "sndcdn.com", "accounts.google.com"]
        case .metaBusiness:
            return ["business.facebook.com", "facebook.com", "fb.com", "instagram.com", "fbsbx.com", "facebook.net", "meta.com"]
        case .shopeeSeller:
            return ["banhang.shopee.vn", "shopee.vn", "shopee.com"]
        case .lazadaSeller:
            return ["sellercenter.lazada.vn", "lazada.vn", "lazada.com"]
        case .custom:
            return []
        }
    }
}

/// Resolves bundled PNG brand icons for built-in channels across `.app` bundles and SwiftPM tests.
public enum ChannelIconCatalog {
    public static func iconURL(for template: ChannelTemplate) -> URL? {
        guard let name = template.iconResourceName else { return nil }

        if let appIconURL = Bundle.main.url(
            forResource: name,
            withExtension: "png",
            subdirectory: "ChannelIcons"
        ) {
            return appIconURL
        }

        if let coreBundleURL = Bundle.main.url(
            forResource: "GVMultiChat_GVMultiChatCore",
            withExtension: "bundle"
        ),
           let coreBundle = Bundle(url: coreBundleURL),
           let bundledIconURL = coreBundle.url(
               forResource: name,
               withExtension: "png",
               subdirectory: "ChannelIcons"
           ) {
            return bundledIconURL
        }

        return Bundle.module.url(
            forResource: name,
            withExtension: "png",
            subdirectory: "ChannelIcons"
        )
    }
}
