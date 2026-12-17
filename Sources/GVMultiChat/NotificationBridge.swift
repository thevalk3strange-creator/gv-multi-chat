import AppKit
import Foundation
import GVMultiChatCore
import UserNotifications

/// Bridges web notifications and unread increases to macOS `UNUserNotificationCenter` and Dock badge.
@MainActor
final class NotificationBridge: NSObject, UNUserNotificationCenterDelegate {
    private let onSelectAccount: (UUID) -> Void
    private var recentNotificationsByAccount: [UUID: Date] = [:]
    private let dedupInterval: TimeInterval = 1.5

    /// `UNUserNotificationCenter.current()` asserts if called from an unbundled binary without `.app` + bundle ID.
    private var canUseNotificationCenter: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    init(onSelectAccount: @escaping (UUID) -> Void) {
        self.onSelectAccount = onSelectAccount
        super.init()
    }

    func configure() {
        guard canUseNotificationCenter else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func updateDockBadge(totalUnread: Int) {
        NSApp.dockTile.badgeLabel = totalUnread > 0 ? "\(totalUnread)" : nil
    }

    func postWebNotificationIfEligible(
        for account: ChatAccount,
        title: String,
        body: String,
        isAppWindowActive: Bool
    ) {
        guard !account.isMuted, !isAppWindowActive else { return }
        guard shouldDeliverNotification(for: account.id) else { return }
        deliver(account: account, title: title, body: body)
    }

    func postUnreadIncreaseIfEligible(
        for account: ChatAccount,
        previousCount: Int,
        newCount: Int,
        isAppWindowActive: Bool
    ) {
        guard newCount > previousCount, !account.isMuted, !isAppWindowActive else { return }
        guard shouldDeliverNotification(for: account.id) else { return }
        let delta = newCount - previousCount
        let body = delta == 1
            ? "You have 1 new unread message (\(newCount) total)."
            : "You have \(delta) new unread messages (\(newCount) total)."
        deliver(account: account, title: account.name, body: body)
    }

    private func shouldDeliverNotification(for accountID: UUID) -> Bool {
        let now = Date()
        if let last = recentNotificationsByAccount[accountID], now.timeIntervalSince(last) < dedupInterval {
            return false
        }
        recentNotificationsByAccount[accountID] = now
        return true
    }

    private func deliver(account: ChatAccount, title: String, body: String) {
        guard canUseNotificationCenter else { return }

        let content = UNMutableNotificationContent()
        content.title = title.isEmpty ? account.name : "\(account.name) — \(title)"
        content.body = body.isEmpty ? "New message received" : body
        content.sound = .default
        content.userInfo = ["accountID": account.id.uuidString]

        let request = UNNotificationRequest(
            identifier: "gvmc-\(account.id.uuidString)-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    // MARK: - UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        guard let rawID = userInfo["accountID"] as? String,
              let accountID = UUID(uuidString: rawID) else {
            return
        }
        await MainActor.run {
            NSApp.activate(ignoringOtherApps: true)
            self.onSelectAccount(accountID)
        }
    }
}
