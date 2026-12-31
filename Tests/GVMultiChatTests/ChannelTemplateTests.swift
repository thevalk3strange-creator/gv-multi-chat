import Testing
import Foundation
@testable import GVMultiChatCore

@Suite("ChannelTemplate")
struct ChannelTemplateTests {
    @Test("Default presets match exact built-in chat and sales channels")
    func defaultPresetsMatchSpec() {
        let presets = ChannelTemplate.defaultPresets
        #expect(presets.map(\.displayName) == ["Zalo", "Zalo OA", "Messenger", "Lark", "Pancake"])
        #expect(presets.map(\.defaultURL.absoluteString) == [
            "https://chat.zalo.me",
            "https://oa.zalo.me/manage/oa",
            "https://www.messenger.com",
            "https://hjpfp47tqaja.jp.larksuite.com/next/messenger",
            "https://pancake.vn"
        ])
    }

    @Test("No AI channels are included in templates")
    func noAIChannelsExist() {
        let allNames = ChannelTemplate.allCases.map { $0.displayName.lowercased() }
        let forbidden = ["chatgpt", "claude", "gemini", "perplexity", "grok", "copilot", "openai", "anthropic", "deepseek"]
        for item in forbidden {
            #expect(!allNames.contains(where: { $0.contains(item) }))
        }
    }

    @Test("All 24 built-in channels bundle valid PNG brand logos and categories cover all cases")
    func bundledChannelIconsAndCategories() throws {
        let categorized = ChannelCategory.allCases.flatMap { ChannelTemplate.templates(in: $0) }
        #expect(categorized.count == ChannelTemplate.allCases.count)
        #expect(Set(categorized) == Set(ChannelTemplate.allCases))
        #expect(ChannelTemplate.allCases.count == 25)

        let pngSignature = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        for template in ChannelTemplate.allCases {
            if template == .custom {
                #expect(template.iconResourceName == nil)
                #expect(ChannelIconCatalog.iconURL(for: template) == nil)
            } else {
                let expectedIconName = template == .youtubeMusic ? "youtubemusic" : template.rawValue
                #expect(template.iconResourceName == expectedIconName)
                let iconURL = try #require(ChannelIconCatalog.iconURL(for: template))
                #expect(FileManager.default.fileExists(atPath: iconURL.path))
                let data = try Data(contentsOf: iconURL)
                #expect(data.prefix(8) == pngSignature)
            }
        }
    }

    @Test("DesktopUserAgent reflects modern Safari version instead of outdated hardcoded 18.3")
    func desktopUserAgentMatchesModernSafari() {
        #expect(DesktopUserAgent.safariApplicationName.hasPrefix("Version/"))
        #expect(DesktopUserAgent.safariApplicationName.hasSuffix("Safari/605.1.15"))
        #expect(DesktopUserAgent.safariMacOS.contains(DesktopUserAgent.safariApplicationName))
        if FileManager.default.fileExists(atPath: "/Applications/Safari.app/Contents/Info.plist") {
            #expect(DesktopUserAgent.installedSafariVersion != "18.3")
        }
        #expect(!DesktopUserAgent.safariMacOS.contains("GVMultiChat"))
    }

    @Test("TikTok and TikTok Shop templates include tiktokv.com SSO family and bridge JS skips OAuth popups")
    func tiktokFamilyAndPopupScriptGuard() {
        #expect(ChannelTemplate.tiktok.allowedHostSuffixes.contains("tiktok.com"))
        #expect(ChannelTemplate.tiktok.allowedHostSuffixes.contains("tiktokv.com"))
        #expect(ChannelTemplate.tiktokShop.allowedHostSuffixes.contains("tiktok.com"))
        #expect(ChannelTemplate.tiktokShop.allowedHostSuffixes.contains("tiktokv.com"))
        #expect(WebViewScripts.unreadAndNotificationBridgeJS.contains("window.opener"))
    }

    @Test("SoundCloud, YouTube, and YouTube Music templates expose media metadata, defaults, hosts, and bundled icons")
    func soundcloudAndYoutubeTemplates() {
        #expect(ChannelTemplate.soundcloud.displayName == "SoundCloud")
        #expect(ChannelTemplate.soundcloud.defaultURL.absoluteString == "https://soundcloud.com")
        #expect(ChannelTemplate.soundcloud.category == .socialAndSeller)
        #expect(ChannelTemplate.soundcloud.shortBadgeText == "SC")
        #expect(ChannelTemplate.soundcloud.allowedHostSuffixes.contains("soundcloud.com"))
        #expect(ChannelTemplate.soundcloud.allowedHostSuffixes.contains("sndcdn.com"))
        #expect(ChannelTemplate.soundcloud.isMediaChannel)
        #expect(ChannelTemplate.soundcloud.defaultAllowBackgroundAudio)
        #expect(!ChannelTemplate.soundcloud.supportsYouTubeAdBlock)

        #expect(ChannelTemplate.youtube.defaultURL.absoluteString == "https://www.youtube.com")
        #expect(ChannelTemplate.youtube.allowedHostSuffixes.contains("youtube-nocookie.com"))
        #expect(ChannelTemplate.youtube.allowedHostSuffixes.contains("googlevideo.com"))
        #expect(ChannelTemplate.youtube.isMediaChannel)
        #expect(!ChannelTemplate.youtube.defaultAllowBackgroundAudio)
        #expect(ChannelTemplate.youtube.supportsYouTubeAdBlock)

        #expect(ChannelTemplate.youtubeMusic.displayName == "YouTube Music")
        #expect(ChannelTemplate.youtubeMusic.defaultURL.absoluteString == "https://music.youtube.com")
        #expect(ChannelTemplate.youtubeMusic.category == .socialAndSeller)
        #expect(ChannelTemplate.youtubeMusic.shortBadgeText == "YM")
        #expect(ChannelTemplate.youtubeMusic.iconResourceName == "youtubemusic")
        #expect(ChannelTemplate.youtubeMusic.allowedHostSuffixes.contains("music.youtube.com"))
        #expect(ChannelTemplate.youtubeMusic.allowedHostSuffixes.contains("youtube.com"))
        #expect(ChannelTemplate.youtubeMusic.allowedHostSuffixes.contains("youtu.be"))
        #expect(ChannelTemplate.youtubeMusic.allowedHostSuffixes.contains("googlevideo.com"))
        #expect(ChannelTemplate.youtubeMusic.allowedHostSuffixes.contains("accounts.google.com"))
        #expect(ChannelTemplate.youtubeMusic.isMediaChannel)
        #expect(ChannelTemplate.youtubeMusic.defaultAllowBackgroundAudio)
        #expect(ChannelTemplate.youtubeMusic.supportsYouTubeAdBlock)

        #expect(!ChannelTemplate.zalo.isMediaChannel)
        #expect(!ChannelTemplate.zalo.defaultAllowBackgroundAudio)
        #expect(!ChannelTemplate.zalo.supportsYouTubeAdBlock)
        #expect(!ChannelTemplate.tiktok.defaultAllowBackgroundAudio)
        #expect(!ChannelTemplate.facebook.defaultAllowBackgroundAudio)
        #expect(!ChannelTemplate.instagram.defaultAllowBackgroundAudio)
        #expect(!ChannelTemplate.messenger.isMediaChannel)
        #expect(!ChannelTemplate.lark.isMediaChannel)
    }

    @Test("Meta channel templates include Facebook/Instagram/fbsbx/facebook.net/meta.com SSO family")
    func metaChannelHostFamilies() {
        for template in [ChannelTemplate.instagram, .facebook, .messenger, .metaBusiness, .threads, .muse] {
            #expect(template.allowedHostSuffixes.contains("facebook.com"))
            #expect(template.allowedHostSuffixes.contains("fb.com"))
            #expect(template.allowedHostSuffixes.contains("fbsbx.com"))
            #expect(template.allowedHostSuffixes.contains("facebook.net"))
            #expect(template.allowedHostSuffixes.contains("meta.com"))
        }
        #expect(ChannelTemplate.instagram.allowedHostSuffixes.contains("instagram.com"))
        #expect(ChannelTemplate.threads.allowedHostSuffixes.contains("instagram.com"))
        #expect(ChannelTemplate.muse.allowedHostSuffixes.contains("instagram.com"))
        #expect(ChannelTemplate.muse.allowedHostSuffixes.contains("muse.ai"))
        #expect(ChannelTemplate.muse.allowedHostSuffixes.contains("meta.ai"))
    }

    @Test("Muse template exposes official web URL, clean-room icon, and lightweight notification defaults")
    func museTemplateMetadataAndDefaults() {
        #expect(ChannelTemplate.muse.displayName == "Muse")
        #expect(ChannelTemplate.muse.defaultURL.absoluteString == "https://muse.ai")
        #expect(ChannelTemplate.muse.category == .messagingAndWork)
        #expect(ChannelTemplate.muse.defaultColorHex == "#0081FB")
        #expect(ChannelTemplate.muse.shortBadgeText == "MU")
        #expect(ChannelTemplate.muse.symbolName == "sparkles")
        #expect(ChannelTemplate.muse.iconResourceName == "muse")
        #expect(ChannelTemplate.muse.defaultKeepAliveInBackground == true)
        #expect(ChannelTemplate.muse.needsDomUnreadObserver == false)
        #expect(!ChannelTemplate.muse.isMediaChannel)
        #expect(!ChannelTemplate.muse.defaultAllowBackgroundAudio)
        #expect(!ChannelTemplate.muse.supportsYouTubeAdBlock)
        #expect(!ChannelTemplate.muse.allowedHostSuffixes.contains("metaaiusercontent.com"))
        #expect(!ChannelTemplate.muse.allowedHostSuffixes.contains("ecto1usercontent.com"))
    }
}
