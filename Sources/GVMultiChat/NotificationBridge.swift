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
    private let onSettingsIssueChange: @MainActor (NotificationSettingsIssue?) -> Void

    private var unreadGate: UnreadNotificationGate
    private let dedupStore: NotificationDedupStore?
    private var isConfigured = false
    private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined
    private(set) var settingsIssue: NotificationSettingsIssue?
    private(set) var acceptedDeliveryRecords: [(identifier: String, title: String, body: String, accountID: UUID)] = []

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
        onDeliveryStatus: @escaping @MainActor (String, Bool) -> Void,
        onSettingsIssueChange: @escaping @MainActor (NotificationSettingsIssue?) -> Void = { _ in },
        dedupStore: NotificationDedupStore? = NotificationBridge.makeDefaultDedupStore()
    ) {
        self.onOpenNotification = onOpenNotification
        self.onQuickReply = onQuickReply
        self.onMuteAccount = onMuteAccount
        self.onAuthorizationDenied = onAuthorizationDenied
        self.onDeliveryStatus = onDeliveryStatus
        self.onSettingsIssueChange = onSettingsIssueChange
        self.dedupStore = dedupStore
        self.unreadGate = UnreadNotificationGate(persistentStore: dedupStore)
        super.init()
    }

    private static func makeDefaultDedupStore() -> NotificationDedupStore {
        if let customPath = ProcessInfo.processInfo.environment["GVMULTICHAT_DEDUP_STORE_PATH"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !customPath.isEmpty {
            return NotificationDedupStore(storageURL: URL(fileURLWithPath: customPath))
        }
        return NotificationDedupStore()
    }

    func configure() {
        guard !isConfigured, canUseNotificationCenter else { return }
        isConfigured = true
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories(NotificationCategoryConfig.makeCategories())

        Task { @MainActor [weak self] in
            guard let self else { return }
            var snapshot = await Self.fetchSettingsSnapshot(from: center)
            self.applySettingsSnapshot(snapshot)
            if snapshot.authorizationStatus == .notDetermined {
                _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
                snapshot = await Self.fetchSettingsSnapshot(from: center)
                self.applySettingsSnapshot(snapshot)
            }
        }
    }

    func refreshNotificationSettings() {
        guard canUseNotificationCenter else { return }
        let center = UNUserNotificationCenter.current()
        Task { @MainActor [weak self] in
            guard let self else { return }
            let snapshot = await Self.fetchSettingsSnapshot(from: center)
            self.applySettingsSnapshot(snapshot)
        }
    }

    private func applySettingsSnapshot(_ snapshot: NotificationSettingsSnapshot) {
        authorizationStatus = snapshot.authorizationStatus
        let issue = NotificationCenterSupport.diagnose(
            authorizationStatus: snapshot.authorizationStatus,
            alertStyle: snapshot.alertStyle,
            notificationCenterSetting: snapshot.notificationCenterSetting
        )
        if settingsIssue != issue {
            settingsIssue = issue
            onSettingsIssueChange(issue)
        }
    }

    func markAccountMonitorStarted(accountID: UUID) {
        unreadGate.markMonitorStarted(for: accountID)
    }

    func resetAccountMonitor(accountID: UUID, clearHistory: Bool = true) {
        unreadGate.reset(for: accountID, clearHistory: clearHistory)
    }

    func recordBaselineSeen(accountID: UUID, items: [BaselineSeenItem]) {
        unreadGate.recordBaselineSeen(accountID: accountID, items: items)
    }

    func flushDedupStore() {
        dedupStore?.flush()
    }

    func isPastSettleWindow(for accountID: UUID) -> Bool {
        unreadGate.isPastSettleWindow(for: accountID)
    }

    func hasRecentRichNotification(for accountID: UUID, within interval: TimeInterval = 3.0) -> Bool {
        unreadGate.hasRecentRichNotification(for: accountID, within: interval)
    }

    func updateDockBadge(totalUnread: Int) {
        NSApp.dockTile.badgeLabel = totalUnread > 0 ? "\(totalUnread)" : nil
    }

    func postWebNotificationIfEligible(
        for account: ChatAccount,
        signal: WebNotificationSignal,
        isAppWindowActive: Bool,
        isSelectedAccount: Bool,
        activeConversationMatchesSender: Bool = false
    ) {
        let hasSender = !signal.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard NotificationDeliveryPolicy.shouldDeliver(
            isAccountMuted: account.isMuted,
            isAppActive: isAppWindowActive,
            isSelectedAccount: isSelectedAccount,
            hasSpecificSender: hasSender,
            activeConversationMatchesSender: activeConversationMatchesSender
        ) else { return }

        let convKey = signal.conversationId ?? signal.conversationHref
        guard unreadGate.shouldDeliverWebNotification(
            accountID: account.id,
            title: signal.title,
            body: signal.body,
            conversationKey: convKey
        ) else { return }

        let payload = NotificationPayload(
            accountID: account.id,
            notificationTitle: signal.title,
            notificationTag: signal.tag,
            channelTemplate: account.template.rawValue,
            notificationId: signal.notificationId,
            isUnreadSummary: false,
            conversationHref: signal.conversationHref,
            conversationId: signal.conversationId
        )
        let requestID = NotificationContentFormatter.deterministicRequestIdentifier(
            accountID: account.id,
            conversationKey: convKey,
            senderTitle: signal.title,
            messageBody: signal.body
        )
        deliver(
            account: account,
            rawTitle: signal.title,
            rawBody: signal.body,
            payload: payload,
            requestIdentifier: requestID,
            reportErrors: false
        )
    }

    func postDomIncomingMessageIfEligible(
        for account: ChatAccount,
        signal: IncomingDomMessageSignal,
        isAppWindowActive: Bool,
        isSelectedAccount: Bool,
        activeConversationMatchesSender: Bool = false
    ) {
        let hasSender = !signal.sender.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard NotificationDeliveryPolicy.shouldDeliver(
            isAccountMuted: account.isMuted,
            isAppActive: isAppWindowActive,
            isSelectedAccount: isSelectedAccount,
            hasSpecificSender: hasSender,
            activeConversationMatchesSender: activeConversationMatchesSender
        ) else { return }

        let convKey = signal.conversationId
            ?? signal.conversationHref
            ?? NotificationPayload.normalizedOptional(signal.rowKey)
        guard unreadGate.shouldDeliverDomMessage(
            accountID: account.id,
            sender: signal.sender,
            body: signal.body,
            conversationKey: convKey
        ) else { return }

        let payload = NotificationPayload(
            accountID: account.id,
            notificationTitle: signal.sender,
            notificationTag: signal.rowKey,
            channelTemplate: account.template.rawValue,
            notificationId: "",
            isUnreadSummary: false,
            conversationHref: signal.conversationHref,
            conversationId: signal.conversationId ?? NotificationPayload.normalizedOptional(signal.rowKey)
        )
        let requestID = NotificationContentFormatter.deterministicRequestIdentifier(
            accountID: account.id,
            conversationKey: convKey,
            senderTitle: signal.sender,
            messageBody: signal.body
        )
        deliver(
            account: account,
            rawTitle: signal.sender,
            rawBody: signal.body,
            payload: payload,
            requestIdentifier: requestID,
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
        requestIdentifier: String? = nil,
        reportErrors: Bool
    ) {
        guard canUseNotificationCenter else { return }

        let formatted = NotificationContentFormatter.format(
            accountName: account.name,
            senderTitle: rawTitle,
            messageBody: rawBody,
            isUnreadSummary: payload.isUnreadSummary
        )

        let content = UNMutableNotificationContent()
        content.title = formatted.title
        if !formatted.subtitle.isEmpty {
            content.subtitle = formatted.subtitle
        }
        content.body = formatted.body
        content.threadIdentifier = NotificationContentFormatter.threadIdentifier(
            accountID: account.id,
            conversationKey: payload.conversationId ?? payload.conversationHref,
            senderTitle: rawTitle
        )
        content.sound = .default
        content.interruptionLevel = .active
        content.relevanceScore = 1.0
        payload.apply(to: content)

        let resolvedIdentifier = requestIdentifier
            ?? "gvmc-\(account.id.uuidString)-\(UUID().uuidString)"
        if !reportErrors {
            if acceptedDeliveryRecords.count >= 100 {
                acceptedDeliveryRecords.removeFirst(acceptedDeliveryRecords.count - 99)
            }
            acceptedDeliveryRecords.append((
                identifier: resolvedIdentifier,
                title: formatted.title,
                body: formatted.body,
                accountID: account.id
            ))
        }
        let request = UNNotificationRequest(
            identifier: resolvedIdentifier,
            content: content,
            trigger: nil
        )

        let center = UNUserNotificationCenter.current()
        center.setNotificationCategories(NotificationCategoryConfig.makeCategories())

        Task { @MainActor [weak self] in
            guard let self else { return }
            var snapshot = await Self.fetchSettingsSnapshot(from: center)
            self.applySettingsSnapshot(snapshot)

            if snapshot.authorizationStatus == .notDetermined {
                _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
                snapshot = await Self.fetchSettingsSnapshot(from: center)
                self.applySettingsSnapshot(snapshot)
            }

            if snapshot.authorizationStatus == .denied {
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
        let formatted = NotificationContentFormatter.format(
            accountName: account.name,
            senderTitle: title,
            messageBody: body,
            isUnreadSummary: false
        )
        let content = UNMutableNotificationContent()
        content.title = formatted.title
        if !formatted.subtitle.isEmpty {
            content.subtitle = formatted.subtitle
        }
        content.body = formatted.body
        content.threadIdentifier = NotificationContentFormatter.threadIdentifier(
            accountID: account.id,
            conversationKey: payload.conversationId ?? payload.conversationHref,
            senderTitle: title
        )
        content.sound = .default
        content.interruptionLevel = .active
        content.relevanceScore = 1.0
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

    private struct NotificationSettingsSnapshot: Sendable {
        let authorizationStatus: UNAuthorizationStatus
        let alertStyle: UNAlertStyle
        let notificationCenterSetting: UNNotificationSetting
    }

    private nonisolated static func fetchAuthorizationStatus(
        from center: UNUserNotificationCenter
    ) async -> UNAuthorizationStatus {
        await fetchSettingsSnapshot(from: center).authorizationStatus
    }

    private nonisolated static func fetchSettingsSnapshot(
        from center: UNUserNotificationCenter
    ) async -> NotificationSettingsSnapshot {
        await withCheckedContinuation { continuation in
            center.getNotificationSettings { settings in
                continuation.resume(
                    returning: NotificationSettingsSnapshot(
                        authorizationStatus: settings.authorizationStatus,
                        alertStyle: settings.alertStyle,
                        notificationCenterSetting: settings.notificationCenterSetting
                    )
                )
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
                        "subtitle": content.subtitle,
                        "body": content.body,
                        "threadIdentifier": content.threadIdentifier,
                        "accountID": (content.userInfo[NotificationPayload.UserInfoKey.accountID] as? String) ?? "",
                        "conversationHref": (content.userInfo[NotificationPayload.UserInfoKey.conversationHref] as? String) ?? "",
                        "conversationId": (content.userInfo[NotificationPayload.UserInfoKey.conversationId] as? String) ?? "",
                        "notificationTag": (content.userInfo[NotificationPayload.UserInfoKey.notificationTag] as? String) ?? "",
                        "channelTemplate": (content.userInfo[NotificationPayload.UserInfoKey.channelTemplate] as? String) ?? ""
                    ]
                }
                continuation.resume(returning: mapped)
            }
        }
    }
}
