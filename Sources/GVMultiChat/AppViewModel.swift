import AppKit
import Foundation
import GVMultiChatCore
import Observation
import SwiftUI
import WebKit

enum StatusBannerAction: Equatable {
    case openNotificationSettings
}

struct StatusBanner: Identifiable, Equatable {
    let id = UUID()
    let message: String
    let isError: Bool
    var actionTitle: String? = nil
    var actionKind: StatusBannerAction? = nil
}

struct QuickReplyFallbackBanner: Identifiable, Equatable {
    let id = UUID()
    let accountName: String
    let senderTitle: String
    let replyText: String
    let reasonMessage: String
}

@MainActor
@Observable
final class AppViewModel {
    private let accountStore: AccountStore
    private let userDefaults: UserDefaults
    let webViewPool: WebViewPool
    private(set) var notificationBridge: NotificationBridge!

    var accounts: [ChatAccount] = []
    var selectedAccountID: UUID?
    var unreadCounts: [UUID: Int] = [:]
    var navigationStates: [UUID: WebNavigationState] = [:]
    var activePopup: PopupSession?
    var statusBanner: StatusBanner?
    var quickReplyFallbackBanner: QuickReplyFallbackBanner?

    var sidebarMode: SidebarMode
    var isAddingAccount: Bool = false
    var editingAccount: ChatAccount?
    var accountPendingDeletion: ChatAccount?

    private var bannerDismissTask: Task<Void, Never>?
    private var pendingPopupTask: Task<Void, Never>?
    private var didRunVerificationProbe = false

    init(
        accountStore: AccountStore = AccountStore(),
        userDefaults: UserDefaults = .standard
    ) {
        self.accountStore = accountStore
        self.userDefaults = userDefaults
        self.sidebarMode = SidebarMode.load(from: userDefaults)
        self.webViewPool = WebViewPool()
        self.notificationBridge = NotificationBridge(
            onOpenNotification: { [weak self] payload in
                self?.handleOpenNotification(payload: payload)
            },
            onQuickReply: { [weak self] payload, text in
                await self?.handleQuickReply(payload: payload, rawReplyText: text)
            },
            onMuteAccount: { [weak self] accountID in
                self?.muteAccountFromNotification(accountID: accountID)
            },
            onAuthorizationDenied: { [weak self] in
                self?.showStatus(
                    "macOS notifications are disabled for GV MultiChat.",
                    isError: true,
                    actionTitle: "Open Settings",
                    actionKind: .openNotificationSettings
                )
            },
            onDeliveryStatus: { [weak self] message, isError in
                self?.showStatus(message, isError: isError)
            }
        )
        loadAccounts()
        if ProcessInfo.processInfo.environment["GVMULTICHAT_SEED_UNREAD"] == "1" {
            let sampleCounts = [28, 9, 105, 4, 0]
            for (idx, account) in accounts.enumerated() where idx < sampleCounts.count {
                if sampleCounts[idx] > 0 {
                    unreadCounts[account.id] = sampleCounts[idx]
                }
            }
        }
    }

    var selectedAccount: ChatAccount? {
        guard let selectedAccountID else { return nil }
        return accounts.first(where: { $0.id == selectedAccountID })
    }

    var selectedNavigationState: WebNavigationState {
        guard let selectedAccountID else { return WebNavigationState() }
        return navigationStates[selectedAccountID] ?? WebNavigationState()
    }

    var totalUnreadCount: Int {
        accounts.reduce(0) { partial, account in
            guard !account.isMuted else { return partial }
            let count = unreadCounts[account.id] ?? 0
            return min(partial + max(0, count), UnreadTitleParser.maxUnreadCount)
        }
    }

    var isAppWindowActive: Bool {
        NSApp.isActive && (NSApp.keyWindow != nil || NSApp.mainWindow != nil)
    }

    func account(withID id: UUID) -> ChatAccount? {
        accounts.first(where: { $0.id == id })
    }

    func unreadCount(for accountID: UUID) -> Int {
        unreadCounts[accountID] ?? 0
    }

    func webViewForAccount(_ account: ChatAccount) -> WKWebView {
        notificationBridge.markAccountMonitorStarted(accountID: account.id)
        return webViewPool.webView(
            for: account,
            accountProvider: { [weak self] id in
                self?.account(withID: id)
            },
            onUnreadSignal: { [weak self] id, title, domCount in
                self?.handleUnreadSignal(accountID: id, title: title, domCount: domCount)
            },
            onWebNotification: { [weak self] id, signal in
                self?.handleWebNotification(accountID: id, signal: signal)
            },
            onOpenPopup: { [weak self] id, popupWebView in
                self?.presentPopup(accountID: id, webView: popupWebView)
            },
            onStatusMessage: { [weak self] message, isError in
                self?.showStatus(message, isError: isError)
            },
            onNavigationStateChange: { [weak self] id, state in
                self?.navigationStates[id] = state
            }
        )
    }

    func loadAccounts() {
        let result = accountStore.loadWithRecovery()
        accounts = result.accounts
        if selectedAccountID == nil || !accounts.contains(where: { $0.id == selectedAccountID }) {
            selectedAccountID = accounts.first?.id
        }
        if let err = result.recoveryErrorDescription {
            if let backupURL = result.backupURL {
                showStatus(
                    "Recovered from unreadable accounts.json (backup: \(backupURL.lastPathComponent)).",
                    isError: true
                )
            } else {
                showStatus("Failed to read accounts.json: \(err)", isError: true)
            }
        }
    }

    func persistAccounts() {
        for index in accounts.indices {
            accounts[index].sortOrder = index
        }
        do {
            try accountStore.save(accounts)
        } catch {
            showStatus("Failed to save accounts: \(error.localizedDescription)", isError: true)
        }
    }

    func addAccount(
        name: String,
        template: ChannelTemplate,
        urlString: String,
        colorHex: String,
        isMuted: Bool
    ) {
        let normalizedURL = AccountURLValidator.normalizedURL(from: urlString)?.absoluteString
            ?? template.defaultURL.absoluteString
        let newAccount = ChatAccount(
            name: name,
            template: template,
            urlString: normalizedURL,
            colorHex: colorHex,
            isMuted: isMuted,
            sortOrder: accounts.count
        )
        accounts.append(newAccount)
        persistAccounts()
        selectedAccountID = newAccount.id
    }

    func updateAccount(
        id: UUID,
        name: String,
        template: ChannelTemplate,
        urlString: String,
        colorHex: String,
        isMuted: Bool
    ) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        let normalizedURL = AccountURLValidator.normalizedURL(from: urlString)?.absoluteString
            ?? accounts[index].urlString

        accounts[index].name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? template.displayName
            : name.trimmingCharacters(in: .whitespacesAndNewlines)
        accounts[index].template = template
        accounts[index].urlString = normalizedURL
        accounts[index].colorHex = colorHex
        accounts[index].isMuted = isMuted

        persistAccounts()
        webViewPool.updateAccountURLIfNeeded(for: accounts[index])
        notificationBridge.updateDockBadge(totalUnread: totalUnreadCount)
    }

    func removeAccount(id: UUID, clearSessionData: Bool = true) {
        let removedIndex = accounts.firstIndex(where: { $0.id == id })
        accounts.removeAll(where: { $0.id == id })
        unreadCounts.removeValue(forKey: id)
        navigationStates.removeValue(forKey: id)
        notificationBridge.resetAccountMonitor(accountID: id)
        if activePopup?.accountID == id {
            dismissPopup()
        }
        webViewPool.removeWebView(for: id, clearSessionData: clearSessionData)
        persistAccounts()
        notificationBridge.updateDockBadge(totalUnread: totalUnreadCount)

        if selectedAccountID == id {
            if let removedIndex, !accounts.isEmpty {
                let nextIndex = min(removedIndex, accounts.count - 1)
                selectedAccountID = accounts[nextIndex].id
            } else {
                selectedAccountID = accounts.first?.id
            }
        }
    }

    func toggleMute(accountID: UUID) {
        guard let index = accounts.firstIndex(where: { $0.id == accountID }) else { return }
        accounts[index].isMuted.toggle()
        persistAccounts()
        notificationBridge.updateDockBadge(totalUnread: totalUnreadCount)
    }

    func muteAccountFromNotification(accountID: UUID) {
        guard let index = accounts.firstIndex(where: { $0.id == accountID }) else { return }
        if !accounts[index].isMuted {
            accounts[index].isMuted = true
            persistAccounts()
            notificationBridge.updateDockBadge(totalUnread: totalUnreadCount)
        }
        showStatus("Muted notifications for \(accounts[index].name).", isError: false)
    }

    func moveAccounts(from source: IndexSet, to destination: Int) {
        accounts.move(fromOffsets: source, toOffset: destination)
        persistAccounts()
    }

    func moveAccount(id: UUID, offset: Int) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard accounts.indices.contains(target) else { return }
        accounts.swapAt(index, target)
        persistAccounts()
    }

    func selectAccount(id: UUID) {
        guard accounts.contains(where: { $0.id == id }) else { return }
        selectedAccountID = id
    }

    func selectAccount(atOneBasedIndex index: Int) {
        let zeroBased = index - 1
        guard accounts.indices.contains(zeroBased) else { return }
        selectedAccountID = accounts[zeroBased].id
    }

    func toggleSidebar() {
        withAnimation(.easeInOut(duration: 0.2)) {
            sidebarMode = sidebarMode.toggled
        }
        sidebarMode.save(to: userDefaults)
    }

    func reloadSelectedAccount(bypassCache: Bool = false) {
        guard let selectedAccountID else { return }
        if bypassCache {
            notificationBridge.resetAccountMonitor(accountID: selectedAccountID)
            notificationBridge.markAccountMonitorStarted(accountID: selectedAccountID)
        }
        webViewPool.reload(accountID: selectedAccountID, bypassCache: bypassCache)
    }

    func goBackSelectedAccount() {
        guard let selectedAccountID else { return }
        webViewPool.existingWebView(for: selectedAccountID)?.goBack()
    }

    func goForwardSelectedAccount() {
        guard let selectedAccountID else { return }
        webViewPool.existingWebView(for: selectedAccountID)?.goForward()
    }

    func openSelectedAccountInBrowser() {
        guard let account = selectedAccount,
              let url = selectedNavigationState.currentURL ?? account.url else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    func sendTestNotification(for account: ChatAccount? = nil) {
        notificationBridge.sendTestNotification(for: account ?? selectedAccount ?? accounts.first)
    }

    func performBannerAction(_ action: StatusBannerAction) {
        switch action {
        case .openNotificationSettings:
            openSystemNotificationSettings()
        }
    }

    func openSystemNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    func copyQuickReplyFallback() {
        guard let banner = quickReplyFallbackBanner else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(banner.replyText, forType: .string)
        quickReplyFallbackBanner = nil
        showStatus("Copied reply to clipboard for \(banner.accountName).", isError: false)
    }

    func dismissQuickReplyFallback() {
        quickReplyFallbackBanner = nil
    }

    func dismissPopup() {
        pendingPopupTask?.cancel()
        pendingPopupTask = nil
        if let popup = activePopup {
            popup.webView.stopLoading()
            popup.webView.uiDelegate = nil
            popup.webView.navigationDelegate = nil
            popup.delegate.teardown()
        }
        activePopup = nil
    }

    func showStatus(
        _ message: String,
        isError: Bool,
        actionTitle: String? = nil,
        actionKind: StatusBannerAction? = nil
    ) {
        bannerDismissTask?.cancel()
        statusBanner = StatusBanner(
            message: message,
            isError: isError,
            actionTitle: actionTitle,
            actionKind: actionKind
        )
        let dismissDelay: Duration = actionKind == nil ? .seconds(4) : .seconds(8)
        bannerDismissTask = Task { [weak self] in
            try? await Task.sleep(for: dismissDelay)
            guard !Task.isCancelled else { return }
            self?.statusBanner = nil
        }
    }

    // MARK: - Notification Click & Quick Reply

    private func handleOpenNotification(payload: NotificationPayload) {
        NSApp.activate()
        AppDelegate.restoreMainWindowIfPresent()
        selectAccount(id: payload.accountID)

        guard !payload.isUnreadSummary,
              let webView = webViewPool.existingWebView(for: payload.accountID) else {
            return
        }
        Task { @MainActor in
            await triggerStoredWebNotificationClick(in: webView, payload: payload)
        }
    }

    func handleQuickReply(payload: NotificationPayload, rawReplyText: String) async {
        let replyText = rawReplyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !replyText.isEmpty else { return }

        guard let account = account(withID: payload.accountID) else {
            presentQuickReplyFallback(
                accountID: nil,
                accountName: "Channel",
                senderTitle: payload.notificationTitle,
                replyText: replyText,
                reasonMessage: "The originating channel account is no longer available."
            )
            return
        }

        if payload.isUnreadSummary {
            presentQuickReplyFallback(
                accountID: account.id,
                accountName: account.name,
                senderTitle: account.name,
                replyText: replyText,
                reasonMessage: QuickReplyUncertaintyReason.unreadSummaryWithoutSender.userMessage
            )
            return
        }

        guard let webView = webViewPool.existingWebView(for: account.id) else {
            presentQuickReplyFallback(
                accountID: account.id,
                accountName: account.name,
                senderTitle: payload.notificationTitle,
                replyText: replyText,
                reasonMessage: QuickReplyUncertaintyReason.noLoadedWebView.userMessage
            )
            return
        }

        var matchResult = await evaluateConversationMatch(
            in: webView,
            payload: payload,
            account: account
        )

        // If the open chat doesn't match yet, try triggering the stored Web Notification's
        // onclick handler so the SPA navigates directly to the notification's conversation.
        if !matchResult.isMatched {
            let triggered = await triggerStoredWebNotificationClick(in: webView, payload: payload)
            if triggered {
                for delayMs in [450, 350] {
                    try? await Task.sleep(for: .milliseconds(delayMs))
                    matchResult = await evaluateConversationMatch(
                        in: webView,
                        payload: payload,
                        account: account
                    )
                    if matchResult.isMatched {
                        break
                    }
                }
            }
        }

        switch matchResult {
        case .matched:
            let execResult = await insertAndSubmitReply(
                text: replyText,
                in: webView,
                template: account.template
            )
            if execResult.ok {
                quickReplyFallbackBanner = nil
                if isAppWindowActive {
                    let targetName = payload.notificationTitle.isEmpty ? account.name : payload.notificationTitle
                    showStatus("Reply sent to \(targetName).", isError: false)
                }
            } else {
                let reason = QuickReplyUncertaintyReason(rawValue: execResult.reason)?.userMessage
                    ?? QuickReplyUncertaintyReason.submissionFailed.userMessage
                presentQuickReplyFallback(
                    accountID: account.id,
                    accountName: account.name,
                    senderTitle: payload.notificationTitle,
                    replyText: replyText,
                    reasonMessage: reason
                )
            }

        case .uncertain(let reason):
            presentQuickReplyFallback(
                accountID: account.id,
                accountName: account.name,
                senderTitle: payload.notificationTitle,
                replyText: replyText,
                reasonMessage: reason.userMessage
            )

        case .mismatch(let expected, let observedHeaders):
            let activeLabel = observedHeaders.first ?? "another conversation"
            presentQuickReplyFallback(
                accountID: account.id,
                accountName: account.name,
                senderTitle: expected,
                replyText: replyText,
                reasonMessage: "Active chat (\"\(activeLabel)\") did not match \"\(expected)\"."
            )
        }
    }

    private func presentQuickReplyFallback(
        accountID: UUID?,
        accountName: String,
        senderTitle: String,
        replyText: String,
        reasonMessage: String
    ) {
        NSApp.activate()
        AppDelegate.restoreMainWindowIfPresent()
        if let accountID {
            selectAccount(id: accountID)
        }
        quickReplyFallbackBanner = QuickReplyFallbackBanner(
            accountName: accountName,
            senderTitle: senderTitle,
            replyText: replyText,
            reasonMessage: reasonMessage
        )
    }

    @discardableResult
    private func triggerStoredWebNotificationClick(
        in webView: WKWebView,
        payload: NotificationPayload
    ) async -> Bool {
        let js = QuickReplyScriptBuilder.triggerNotificationClickJS(
            notificationId: payload.notificationId,
            tag: payload.notificationTag,
            title: payload.notificationTitle
        )
        guard let result = try? await webView.evaluateJavaScript(js) else {
            return false
        }
        return (result as? Bool) ?? (result as? NSNumber)?.boolValue ?? false
    }

    private func evaluateConversationMatch(
        in webView: WKWebView,
        payload: NotificationPayload,
        account: ChatAccount
    ) async -> ConversationMatchResult {
        let js = QuickReplyScriptBuilder.inspectActiveConversationJS(for: account.template)
        guard let raw = try? await webView.evaluateJavaScript(js) as? [String: Any],
              let snapshot = ActiveConversationSnapshot(dictionary: raw) else {
            return .uncertain(reason: .missingConversationHeader)
        }
        return ConversationMatcher.evaluate(
            payload: payload,
            snapshot: snapshot,
            accountName: account.name,
            templateDisplayName: account.template.displayName
        )
    }

    private func insertAndSubmitReply(
        text: String,
        in webView: WKWebView,
        template: ChannelTemplate
    ) async -> QuickReplyExecutionResult {
        await withCheckedContinuation { continuation in
            webView.callAsyncJavaScript(
                QuickReplyScriptBuilder.insertAndSubmitReplyAsyncScript,
                arguments: [
                    "replyText": text,
                    "template": template.rawValue
                ],
                in: nil,
                in: .page
            ) { result in
                switch result {
                case .success(let raw):
                    if let dict = raw as? [String: Any],
                       let parsed = QuickReplyExecutionResult(dictionary: dict) {
                        continuation.resume(returning: parsed)
                    } else {
                        continuation.resume(
                            returning: QuickReplyExecutionResult(
                                ok: false,
                                reason: QuickReplyUncertaintyReason.submissionFailed.rawValue
                            )
                        )
                    }
                case .failure:
                    continuation.resume(
                        returning: QuickReplyExecutionResult(
                            ok: false,
                            reason: QuickReplyUncertaintyReason.submissionFailed.rawValue
                        )
                    )
                }
            }
        }
    }

    // MARK: - Bridge Callbacks

    private func handleUnreadSignal(accountID: UUID, title: String?, domCount: Int) {
        let previous = unreadCounts[accountID] ?? 0
        let updated = UnreadTitleParser.effectiveCount(title: title, domCount: domCount)
        if previous != updated {
            unreadCounts[accountID] = updated
            notificationBridge.updateDockBadge(totalUnread: totalUnreadCount)
            if let account = account(withID: accountID) {
                notificationBridge.postUnreadIncreaseIfEligible(
                    for: account,
                    previousCount: previous,
                    newCount: updated,
                    isAppWindowActive: isAppWindowActive,
                    isSelectedAccount: selectedAccountID == accountID
                )
            }
        }
    }

    private func handleWebNotification(accountID: UUID, signal: WebNotificationSignal) {
        guard let account = account(withID: accountID) else { return }
        notificationBridge.postWebNotificationIfEligible(
            for: account,
            signal: signal,
            isAppWindowActive: isAppWindowActive,
            isSelectedAccount: selectedAccountID == accountID
        )
    }

    private func presentPopup(accountID: UUID, webView popupWebView: WKWebView) {
        let hadActivePopup = activePopup != nil
        dismissPopup()
        let sessionID = UUID()
        let delegate = PopupWebViewDelegate(
            accountProvider: { [weak self] in
                self?.account(withID: accountID)
            },
            onTitleChange: { [weak self] newTitle in
                guard let self, self.activePopup?.id == sessionID else { return }
                if !newTitle.isEmpty {
                    self.activePopup?.title = newTitle
                }
            },
            onClose: { [weak self] in
                self?.dismissPopup()
            }
        )
        popupWebView.uiDelegate = delegate
        popupWebView.navigationDelegate = delegate
        delegate.observe(webView: popupWebView)

        let title = account(withID: accountID)?.name ?? "Sign In"
        let session = PopupSession(
            id: sessionID,
            accountID: accountID,
            webView: popupWebView,
            delegate: delegate,
            title: title
        )
        if hadActivePopup {
            // Yield a turn so SwiftUI's .sheet(item:) finishes dismissing the prior sheet before presenting the new one.
            pendingPopupTask = Task { @MainActor [weak self] in
                guard let self,
                      !Task.isCancelled,
                      self.activePopup == nil,
                      self.account(withID: accountID) != nil else {
                    popupWebView.stopLoading()
                    popupWebView.uiDelegate = nil
                    popupWebView.navigationDelegate = nil
                    delegate.teardown()
                    return
                }
                self.pendingPopupTask = nil
                self.activePopup = session
            }
        } else {
            activePopup = session
        }
    }

    func runVerificationProbeIfRequested() {
        guard !didRunVerificationProbe,
              let outputPath = ProcessInfo.processInfo.environment["GVMULTICHAT_VERIFY_OUTPUT"],
              !outputPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        didRunVerificationProbe = true

        Task { @MainActor [weak self] in
            guard let self, let account = self.accounts.first else { return }
            let webView = self.webViewForAccount(account)

            let mockHTML = """
            <!doctype html>
            <html>
            <head><title>Zalo Test</title></head>
            <body>
              <header><h1 class="header-title">Nguyễn Văn Ánh</h1></header>
              <main>
                <div id="sent-log"></div>
                <div id="richInput" contenteditable="true" role="textbox" style="width:300px;height:40px;border:1px solid #ccc;"></div>
                <button data-id="btn_Send_Msg" onclick="var r=document.getElementById('richInput'); var log=document.getElementById('sent-log'); var d=document.createElement('div'); d.textContent=r.textContent; log.appendChild(d); r.textContent='';">Send</button>
              </main>
            </body>
            </html>
            """
            webView.loadHTMLString(mockHTML, baseURL: account.url)
            try? await Task.sleep(for: .milliseconds(700))

            let authStatus = await self.notificationBridge.currentAuthorizationStatus()
            let deliveryResult = await self.notificationBridge.deliverSyncForVerification(
                account: account,
                title: "Nguyễn Văn Ánh",
                body: "Kiểm tra thông báo và Quick Reply trực tiếp"
            )
            try? await Task.sleep(for: .milliseconds(500))
            let delivered = await self.notificationBridge.fetchDeliveredNotificationsSummary()

            let matchedPayload = NotificationPayload(
                accountID: account.id,
                notificationTitle: "Nguyễn Văn Ánh",
                channelTemplate: account.template.rawValue
            )
            await self.handleQuickReply(
                payload: matchedPayload,
                rawReplyText: "Chào anh Ánh, đơn hàng đã sẵn sàng nhé!"
            )
            let sentCount = (try? await webView.evaluateJavaScript("document.getElementById('sent-log').children.length") as? NSNumber)?.intValue ?? -1
            let sentText = (try? await webView.evaluateJavaScript("document.getElementById('sent-log').textContent") as? String) ?? ""
            let matchedFallbackTriggered = (self.quickReplyFallbackBanner != nil)

            let mismatchPayload = NotificationPayload(
                accountID: account.id,
                notificationTitle: "Trần Thị B",
                channelTemplate: account.template.rawValue
            )
            await self.handleQuickReply(
                payload: mismatchPayload,
                rawReplyText: "KHÔNG ĐƯỢC GỬI NHẦM"
            )
            let sentCountAfterMismatch = (try? await webView.evaluateJavaScript("document.getElementById('sent-log').children.length") as? NSNumber)?.intValue ?? -1
            let mismatchFallbackTriggered = (self.quickReplyFallbackBanner != nil)
            let mismatchFallbackReason = self.quickReplyFallbackBanner?.reasonMessage ?? ""

            let report: [String: Any] = [
                "authorizationStatusRaw": authStatus.rawValue,
                "notificationDelivered": deliveryResult.delivered,
                "notificationError": deliveryResult.errorDescription ?? "",
                "deliveredNotificationsCount": delivered.count,
                "deliveredCategoryIdentifiers": delivered.compactMap { $0["categoryIdentifier"] },
                "matchedReplySentCount": sentCount,
                "matchedReplySentText": sentText,
                "matchedFallbackTriggered": matchedFallbackTriggered,
                "sentCountAfterMismatch": sentCountAfterMismatch,
                "mismatchFallbackTriggered": mismatchFallbackTriggered,
                "mismatchFallbackReason": mismatchFallbackReason
            ]
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: outputPath), options: .atomic)
            }
        }
    }
}
