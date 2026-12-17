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
        let forbidden = ["chatgpt", "claude", "gemini", "perplexity", "grok", "copilot"]
        for item in forbidden {
            #expect(!allNames.contains(where: { $0.contains(item) }))
        }
    }
}
