import AppKit
import Foundation
import GVMultiChatCore
import UserNotifications

/// Bridges web notifications and unread increases to macOS `UNUserNotificationCenter` and Dock badge.
@MainActor
final class NotificationBridge: NSObject, UNUserNotificationCenterDelegate {
    private let onSelectAccount: @MainActor (UUID) -> Void
    private var recentNotificationsByAccount: [UUID: Date] = [:]
    private let dedupInterval: TimeInterval = 1.5
    private var isConfigured = false

    /// `UNUserNotificationCenter.current()` asserts if called from an unbundled binary without `.app` + bundle ID.
    private var canUseNotificationCenter: Bool {
        NotificationCenterSupport.isAvailable(
            bundleURL: Bundle.main.bundleURL,
            bundleIdentifier: Bundle.main.bundleIdentifier
        )
    }

    init(onSelectAccount: @escaping @MainActor (UUID) -> Void) {
        self.onSelectAccount = onSelectAccount
        super.init()
    }

    func configure() {
        guard !isConfigured, canUseNotificationCenter else { return }
        isConfigured = true
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        Task {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        }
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

        let cleanTitle = truncated(title.isEmpty ? account.name : "\(account.name) — \(title)", limit: 200)
        let cleanBody = truncated(body.isEmpty ? "New message received" : body, limit: 500)

        let content = UNMutableNotificationContent()
        content.title = cleanTitle
        content.body = cleanBody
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
            NSApp.activate()
            AppDelegate.restoreMainWindowIfPresent()
            self.onSelectAccount(accountID)
        }
    }

    private func truncated(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(limit - 1)) + "…"
    }
}
