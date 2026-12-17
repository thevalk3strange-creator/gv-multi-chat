import Foundation
import Testing
@testable import GVMultiChatCore

@Suite("SidebarMode & Layout")
struct SidebarModeTests {
    @Test("Expanded and compact widths match rail design bounds")
    func widthBounds() {
        #expect((210...230).contains(SidebarMode.expanded.width))
        #expect((56...64).contains(SidebarMode.compact.width))
        #expect(!SidebarMode.expanded.isCompact)
        #expect(SidebarMode.compact.isCompact)
    }

    @Test("Toggle switches cleanly between expanded and compact")
    func toggleBehavior() {
        #expect(SidebarMode.expanded.toggled == .compact)
        #expect(SidebarMode.compact.toggled == .expanded)
    }

    @Test("Persists sidebar mode across launches in UserDefaults")
    func userDefaultsPersistence() {
        let suiteName = "GVMultiChatTests.SidebarMode.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(SidebarMode.load(from: defaults) == .expanded)

        SidebarMode.compact.save(to: defaults)
        #expect(SidebarMode.load(from: defaults) == .compact)

        SidebarMode.expanded.save(to: defaults)
        #expect(SidebarMode.load(from: defaults) == .expanded)
    }

    @Test("Formats hover tooltips with account name, channel, shortcut, unread count, and mute state")
    func tooltipFormatting() {
        let account = ChatAccount(name: "Zalo Sales 1", template: .zalo, isMuted: true)
        let tip = SidebarLayoutHelper.tooltip(for: account, oneBasedShortcutIndex: 2, unreadCount: 14)

        #expect(tip.contains("Zalo Sales 1"))
        #expect(tip.contains("Zalo"))
        #expect(tip.contains("⌘2"))
        #expect(tip.contains("14 unread"))
        #expect(tip.contains("[Muted]"))

        let simple = ChatAccount(name: "Messenger", template: .messenger, isMuted: false)
        let simpleTip = SidebarLayoutHelper.tooltip(for: simple, oneBasedShortcutIndex: 10, unreadCount: 0)
        #expect(simpleTip == "Messenger")
    }
}
