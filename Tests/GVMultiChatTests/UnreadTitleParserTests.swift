import Testing
@testable import GVMultiChatCore

@Suite("UnreadTitleParser")
struct UnreadTitleParserTests {
    @Test("Parses leading, trailing, bracketed, comma-formatted, and 99+ counts")
    func parsesValidCounts() {
        #expect(UnreadTitleParser.parseCount(from: "(3) Zalo") == 3)
        #expect(UnreadTitleParser.parseCount(from: "(12) Messenger") == 12)
        #expect(UnreadTitleParser.parseCount(from: "Lark (5)") == 5)
        #expect(UnreadTitleParser.parseCount(from: "[7] Pancake") == 7)
        #expect(UnreadTitleParser.parseCount(from: "(99+) Zalo") == 99)
        #expect(UnreadTitleParser.parseCount(from: "(1,250) Messenger") == 1250)
        #expect(UnreadTitleParser.parseCount(from: "(0) Messenger") == 0)
    }

    @Test("Ignores non-unread parenthetical labels and empty titles")
    func ignoresNonNumericLabels() {
        #expect(UnreadTitleParser.parseCount(from: "Zalo (Web)") == 0)
        #expect(UnreadTitleParser.parseCount(from: "Sales Chat (Team 2)") == 0)
        #expect(UnreadTitleParser.parseCount(from: "Messenger") == 0)
        #expect(UnreadTitleParser.parseCount(from: "") == 0)
        #expect(UnreadTitleParser.parseCount(from: nil) == 0)
    }

    @Test("Reconciles title and DOM badge counts safely")
    func reconcilesTitleAndDOM() {
        #expect(UnreadTitleParser.effectiveCount(title: "(4) Zalo", domCount: 0) == 4)
        #expect(UnreadTitleParser.effectiveCount(title: "Pancake", domCount: 6) == 6)
        #expect(UnreadTitleParser.effectiveCount(title: "(2) Lark", domCount: 5) == 5)
        #expect(UnreadTitleParser.effectiveCount(title: "(8) Messenger", domCount: 3) == 8)
    }

    @Test("Clamps oversized title and DOM counts to prevent overflow")
    func clampsOversizedCounts() {
        #expect(UnreadTitleParser.parseCount(from: "(9223372036854775807) Zalo") == UnreadTitleParser.maxUnreadCount)
        #expect(UnreadTitleParser.effectiveCount(title: "(999999999999999999999) Zalo", domCount: Int.max) == UnreadTitleParser.maxUnreadCount)
    }
}
