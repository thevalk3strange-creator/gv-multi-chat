import AppKit
import Foundation
import GVMultiChatCore
import UserNotifications

/// Bridges web notifications and unread increases to macOS `UNUserNotificationCenter` and Dock badge.
@MainActor
final class NotificationBridge: NSObject, UNUserNotificationCenterDelegate {
    private enum ActionEvent: Sendable {
        case open(NotificationPayload)
        case quickReply(NotificationPayload, String)
        case muteAccount(UUID)
    }

    private let onOpenNotification: @MainActor (NotificationPayload) -> Void
    private let onQuickReply: @MainActor (NotificationPayload, String) async -> Void
    private let onMuteAccount: @MainActor (UUID) -> Void
    private let onAuthorizationDenied: @MainActor () -> Void
    private let onDeliveryStatus: @MainActor (String, Bool) -> Void

    private var unreadGate = UnreadNotificationGate()
    private var isConfigured = false
    private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined

    /// `UNUserNotificationCenter.current()` asserts if called from an unbundled binary without `.app` + bundle ID.
    var canUseNotificationCenter: Bool {
        NotificationCenterSupport.isAvailable(
            bundleURL: Bundle.main.bundleURL,
            bundleIdentifier: Bundle.main.bundleIdentifier
        )
    }

    init(
        onOpenNotification: @escaping @MainActor (NotificationPayload) -> Void,
        onQuickReply: @escaping @MainActor (NotificationPayload, String) async -> Void,
        onMuteAccount: @escaping @MainActor (UUID) -> Void,
        onAuthorizationDenied: @escaping @MainActor () -> Void,
        onDeliveryStatus: @escaping @MainActor (String, Bool) -> Void
    ) {
        self.onOpenNotification = onOpenNotification
        self.onQuickReply = onQuickReply
        self.onMuteAccount = onMuteAccount
        self.onAuthorizationDenied = onAuthorizationDenied
        self.onDeliveryStatus = onDeliveryStatus
        super.init()
    }

    func configure() {
        guard !isConfigured, canUseNotificationCenter else { return }
        isConfigured = true
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories(NotificationCategoryConfig.makeCategories())

        Task { @MainActor [weak self] in
            guard let self else { return }
            let initial = await Self.fetchAuthorizationStatus(from: center)
            self.authorizationStatus = initial
            if initial == .notDetermined {
                _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
                self.authorizationStatus = await Self.fetchAuthorizationStatus(from: center)
            }
        }
    }

    func markAccountMonitorStarted(accountID: UUID) {
        unreadGate.markMonitorStarted(for: accountID)
    }

    func resetAccountMonitor(accountID: UUID) {
        unreadGate.reset(for: accountID)
    }

    func updateDockBadge(totalUnread: Int) {
        NSApp.dockTile.badgeLabel = totalUnread > 0 ? "\(totalUnread)" : nil
    }

    func postWebNotificationIfEligible(
        for account: ChatAccount,
        signal: WebNotificationSignal,
        isAppWindowActive: Bool,
        isSelectedAccount: Bool
    ) {
        guard NotificationDeliveryPolicy.shouldDeliver(
            isAccountMuted: account.isMuted,
            isAppActive: isAppWindowActive,
            isSelectedAccount: isSelectedAccount
        ) else { return }

        guard unreadGate.shouldDeliverWebNotification(
            accountID: account.id,
            title: signal.title,
            body: signal.body
        ) else { return }

        let payload = NotificationPayload(
            accountID: account.id,
            notificationTitle: signal.title,
            notificationTag: signal.tag,
            channelTemplate: account.template.rawValue,
            notificationId: signal.notificationId,
            isUnreadSummary: false
        )
        deliver(
            account: account,
            rawTitle: signal.title,
            rawBody: signal.body,
            payload: payload,
            reportErrors: false
        )
    }

    func postUnreadIncreaseIfEligible(
        for account: ChatAccount,
        previousCount: Int,
        newCount: Int,
        isAppWindowActive: Bool,
        isSelectedAccount: Bool
    ) {
        guard NotificationDeliveryPolicy.shouldDeliver(
            isAccountMuted: account.isMuted,
            isAppActive: isAppWindowActive,
            isSelectedAccount: isSelectedAccount
        ) else { return }

        guard unreadGate.shouldDeliverUnreadDelta(
            accountID: account.id,
            previousCount: previousCount,
            newCount: newCount
        ) else { return }

        let delta = newCount - previousCount
        let body = delta == 1
            ? "New message (\(newCount) unread)"
            : "\(delta) new messages (\(newCount) unread)"
        let payload = NotificationPayload(
            accountID: account.id,
            notificationTitle: "",
            notificationTag: "",
            channelTemplate: account.template.rawValue,
            notificationId: "",
            isUnreadSummary: true
        )
        deliver(
            account: account,
            rawTitle: "",
            rawBody: body,
            payload: payload,
            reportErrors: false
        )
    }

    func sendTestNotification(for account: ChatAccount?) {
        guard canUseNotificationCenter else {
            onDeliveryStatus(
                "Desktop notifications require the bundled GVMultiChat.app (build via ./scripts/build-app.sh).",
                true
            )
            return
        }

        let targetAccount = account ?? ChatAccount(
            name: "GV MultiChat",
            template: .zalo
        )
        let payload = NotificationPayload(
            accountID: targetAccount.id,
            notificationTitle: "Test Contact",
            notificationTag: "gvmc-test-\(targetAccount.id.uuidString)",
            channelTemplate: targetAccount.template.rawValue,
            notificationId: "",
            isUnreadSummary: false
        )
        deliver(
            account: targetAccount,
            rawTitle: "Test Contact",
            rawBody: "Desktop notifications and Quick Reply are active for \(targetAccount.name).",
            payload: payload,
            reportErrors: true
        )
    }

    private func deliver(
        account: ChatAccount,
        rawTitle: String,
        rawBody: String,
        payload: NotificationPayload,
        reportErrors: Bool
    ) {
        guard canUseNotificationCenter else { return }

        let cleanDisplayTitle = truncated(
            rawTitle.isEmpty ? account.name : "\(account.name) — \(rawTitle)",
            limit: 200
        )
        let cleanBody = truncated(rawBody.isEmpty ? "New message received" : rawBody, limit: 500)

        let content = UNMutableNotificationContent()
        content.title = cleanDisplayTitle
        content.body = cleanBody
        content.sound = .default
        payload.apply(to: content)

        let request = UNNotificationRequest(
            identifier: "gvmc-\(account.id.uuidString)-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )

        let center = UNUserNotificationCenter.current()
        center.setNotificationCategories(NotificationCategoryConfig.makeCategories())

        Task { @MainActor [weak self] in
            guard let self else { return }
            var status = await Self.fetchAuthorizationStatus(from: center)
            self.authorizationStatus = status

            if status == .notDetermined {
                _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
                status = await Self.fetchAuthorizationStatus(from: center)
                self.authorizationStatus = status
            }

            if status == .denied {
                if reportErrors {
                    self.onAuthorizationDenied()
                }
                return
            }

            do {
                try await center.add(request)
                if reportErrors {
                    self.onDeliveryStatus(
                        "Test notification delivered — check top-right banner or Notification Center.",
                        false
                    )
                }
            } catch {
                if reportErrors {
                    self.onDeliveryStatus(
                        "Failed to deliver notification: \(error.localizedDescription)",
                        true
                    )
                }
            }
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        guard let payload = NotificationPayload(userInfo: userInfo) else {
            return
        }

        let actionID = response.actionIdentifier
        let event: ActionEvent?
        if actionID == NotificationCategoryConfig.replyActionIdentifier,
           let textResponse = response as? UNTextInputNotificationResponse {
            event = .quickReply(payload, textResponse.userText)
        } else if actionID == NotificationCategoryConfig.muteActionIdentifier {
            event = .muteAccount(payload.accountID)
        } else if actionID == UNNotificationDefaultActionIdentifier {
            event = .open(payload)
        } else {
            event = nil
        }

        guard let event else { return }

        await MainActor.run {
            switch event {
            case .open(let payload):
                self.onOpenNotification(payload)
            case .quickReply(let payload, let text):
                Task { @MainActor in
                    await self.onQuickReply(payload, text)
                }
            case .muteAccount(let accountID):
                self.onMuteAccount(accountID)
            }
        }
    }

    func currentAuthorizationStatus() async -> UNAuthorizationStatus {
        guard canUseNotificationCenter else { return .notDetermined }
        let status = await Self.fetchAuthorizationStatus(from: UNUserNotificationCenter.current())
        authorizationStatus = status
        return status
    }

    func fetchDeliveredNotificationsSummary() async -> [[String: String]] {
        guard canUseNotificationCenter else { return [] }
        return await Self.fetchDeliveredSummary(from: UNUserNotificationCenter.current())
    }

    @discardableResult
    func deliverSyncForVerification(
        account: ChatAccount,
        title: String,
        body: String
    ) async -> (delivered: Bool, errorDescription: String?) {
        guard canUseNotificationCenter else {
            return (false, "NotificationCenter unavailable")
        }
        let center = UNUserNotificationCenter.current()
        center.setNotificationCategories(NotificationCategoryConfig.makeCategories())

        let payload = NotificationPayload(
            accountID: account.id,
            notificationTitle: title,
            notificationTag: "gvmc-live-verify",
            channelTemplate: account.template.rawValue,
            notificationId: "",
            isUnreadSummary: false
        )
        let content = UNMutableNotificationContent()
        content.title = "\(account.name) — \(title)"
        content.body = body
        content.sound = .default
        payload.apply(to: content)

        let request = UNNotificationRequest(
            identifier: "gvmc-verify-\(account.id.uuidString)-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        do {
            try await center.add(request)
            return (true, nil)
        } catch {
            return (false, error.localizedDescription)
        }
    }

    private nonisolated static func fetchAuthorizationStatus(
        from center: UNUserNotificationCenter
    ) async -> UNAuthorizationStatus {
        await withCheckedContinuation { continuation in
            center.getNotificationSettings { settings in
                continuation.resume(returning: settings.authorizationStatus)
            }
        }
    }

    private nonisolated static func fetchDeliveredSummary(
        from center: UNUserNotificationCenter
    ) async -> [[String: String]] {
        await withCheckedContinuation { continuation in
            center.getDeliveredNotifications { notifications in
                let mapped = notifications.map { notification in
                    let content = notification.request.content
                    return [
                        "identifier": notification.request.identifier,
                        "categoryIdentifier": content.categoryIdentifier,
                        "title": content.title,
                        "body": content.body,
                        "accountID": (content.userInfo[NotificationPayload.UserInfoKey.accountID] as? String) ?? ""
                    ]
                }
                continuation.resume(returning: mapped)
            }
        }
    }

    private func truncated(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(limit - 1)) + "…"
    }
}
