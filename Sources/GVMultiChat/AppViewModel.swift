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
    var popupStack: [PopupSession] = []
    var statusBanner: StatusBanner?
    var quickReplyFallbackBanner: QuickReplyFallbackBanner?
    var notificationSettingsIssue: NotificationSettingsIssue?

    var sidebarMode: SidebarMode
    var activePopup: PopupSession? {
        popupStack.last
    }
    var isAddingAccount: Bool = false
    var editingAccount: ChatAccount?
    var accountPendingDeletion: ChatAccount?
    private(set) var preloadedWebViewCount: Int = 0

    private var bannerDismissTask: Task<Void, Never>?
    private var preloadTask: Task<Void, Never>?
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
            },
            onSettingsIssueChange: { [weak self] issue in
                self?.notificationSettingsIssue = issue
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
        preloadAccountsIfNeeded()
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
        let window = NSApp.keyWindow ?? NSApp.mainWindow
        return NotificationDeliveryPolicy.isWindowActive(
            isAppActive: NSApp.isActive,
            isWindowVisible: window?.isVisible ?? false,
            isWindowMiniaturized: window?.isMiniaturized ?? false,
            isWindowOccluded: !(window?.occlusionState.contains(.visible) ?? false)
        )
    }

    func account(withID id: UUID) -> ChatAccount? {
        accounts.first(where: { $0.id == id })
    }

    func unreadCount(for accountID: UUID) -> Int {
        unreadCounts[accountID] ?? 0
    }

    func allLoadedWebViews() -> [WKWebView] {
        accounts.compactMap { webViewPool.existingWebView(for: $0.id) }
    }

    func preloadAccountsIfNeeded() {
        preloadTask?.cancel()
        preloadTask = Task { @MainActor [weak self] in
            // Yield once so SwiftUI mounts MainWindowView / WebViewHostNSView before attaching background tabs.
            await Task.yield()
            guard let self, !Task.isCancelled else { return }
            for account in self.accounts {
                guard !Task.isCancelled else { return }
                if self.webViewPool.existingWebView(for: account.id) == nil {
                    _ = self.webViewForAccount(account)
                    self.preloadedWebViewCount += 1
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        }
    }

    func webViewForAccount(_ account: ChatAccount) -> WKWebView {
        notificationBridge.markAccountMonitorStarted(accountID: account.id)
        return webViewPool.webView(
            for: account,
            accountProvider: { [weak self] id in
                self?.account(withID: id)
            },
            canOpenPopup: { [weak self] id in
                self?.selectedAccountID == id
            },
            onUnreadSignal: { [weak self] id, title, domCount in
                self?.handleUnreadSignal(accountID: id, title: title, domCount: domCount)
            },
            onWebNotification: { [weak self] id, signal in
                self?.handleWebNotification(accountID: id, signal: signal)
            },
            onDomIncomingMessage: { [weak self] id, signal in
                self?.handleDomIncomingMessage(accountID: id, signal: signal)
            },
            onOpenPopup: { [weak self] id, popupWebView, preferredSize in
                self?.presentPopup(accountID: id, webView: popupWebView, preferredSize: preferredSize)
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

    func dismissPopup(id: UUID? = nil) {
        if let id {
            guard let index = popupStack.lastIndex(where: { $0.id == id }) else { return }
            let popup = popupStack.remove(at: index)
            teardownPopupSession(popup)
        } else {
            let popups = popupStack
            popupStack.removeAll()
            for popup in popups.reversed() {
                teardownPopupSession(popup)
            }
        }
    }

    private func teardownPopupSession(_ popup: PopupSession) {
        popup.webView.stopLoading()
        popup.webView.uiDelegate = nil
        popup.webView.navigationDelegate = nil
        popup.delegate.teardown()
        popup.webView.removeFromSuperview()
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
        evaluateSenderAndDeliver(accountID: accountID, senderTitle: signal.title) { [weak self] account, active, selected, matched in
            self?.notificationBridge.postWebNotificationIfEligible(
                for: account,
                signal: signal,
                isAppWindowActive: active,
                isSelectedAccount: selected,
                activeConversationMatchesSender: matched
            )
        }
    }

    private func handleDomIncomingMessage(accountID: UUID, signal: IncomingDomMessageSignal) {
        evaluateSenderAndDeliver(accountID: accountID, senderTitle: signal.sender) { [weak self] account, active, selected, matched in
            self?.notificationBridge.postDomIncomingMessageIfEligible(
                for: account,
                signal: signal,
                isAppWindowActive: active,
                isSelectedAccount: selected,
                activeConversationMatchesSender: matched
            )
        }
    }

    private func evaluateSenderAndDeliver(
        accountID: UUID,
        senderTitle: String,
        deliver: @escaping @MainActor (ChatAccount, Bool, Bool, Bool) -> Void
    ) {
        guard let account = account(withID: accountID) else { return }
        let active = isAppWindowActive
        let selected = (selectedAccountID == accountID)
        let trimmedSender = senderTitle.trimmingCharacters(in: .whitespacesAndNewlines)

        guard active, selected, !account.isMuted, !trimmedSender.isEmpty,
              let webView = webViewPool.existingWebView(for: accountID) else {
            deliver(account, active, selected, false)
            return
        }

        Task { @MainActor [weak self] in
            guard let self, let freshAccount = self.account(withID: accountID) else { return }
            let payload = NotificationPayload(
                accountID: freshAccount.id,
                notificationTitle: trimmedSender,
                channelTemplate: freshAccount.template.rawValue
            )
            let matchResult = await self.evaluateConversationMatch(
                in: webView,
                payload: payload,
                account: freshAccount
            )
            deliver(
                freshAccount,
                self.isAppWindowActive,
                self.selectedAccountID == accountID,
                matchResult.isMatched
            )
        }
    }

    private func presentPopup(accountID: UUID, webView popupWebView: WKWebView, preferredSize: CGSize) {
        guard accountID == selectedAccountID else {
            popupWebView.stopLoading()
            return
        }
        if let existingAccountID = popupStack.first?.accountID, existingAccountID != accountID {
            dismissPopup()
        }
        let sessionID = UUID()
        let delegate = PopupWebViewDelegate(
            accountProvider: { [weak self] in
                self?.account(withID: accountID)
            },
            canOpenPopup: { [weak self] in
                self?.selectedAccountID == accountID
            },
            onOpenPopup: { [weak self] id, childWebView, childSize in
                self?.presentPopup(accountID: id, webView: childWebView, preferredSize: childSize)
            },
            onClose: { [weak self] in
                self?.dismissPopup(id: sessionID)
            }
        )
        let title = account(withID: accountID)?.name ?? "Sign In"
        let session = PopupSession(
            id: sessionID,
            accountID: accountID,
            webView: popupWebView,
            delegate: delegate,
            preferredSize: preferredSize,
            title: title
        )
        delegate.session = session
        popupWebView.uiDelegate = delegate
        popupWebView.navigationDelegate = delegate
        delegate.observe(webView: popupWebView)

        popupStack.append(session)
    }

    func runVerificationProbeIfRequested() {
        guard !didRunVerificationProbe else { return }

        if let realtimePath = ProcessInfo.processInfo.environment["GVMULTICHAT_VERIFY_REALTIME_OUTPUT"],
           !realtimePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            didRunVerificationProbe = true
            runRealtimeVerificationProbe(outputPath: realtimePath)
            return
        }

        guard let outputPath = ProcessInfo.processInfo.environment["GVMULTICHAT_VERIFY_OUTPUT"],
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

    private func runRealtimeVerificationProbe(outputPath: String) {
        Task { @MainActor [weak self] in
            guard let self, let selectedAccount = self.accounts.first else { return }

            // Wait up to 3s for all background tabs to finish preloading and attach to WebViewHostNSView.
            for _ in 0..<30 {
                if self.allLoadedWebViews().count >= self.accounts.count {
                    break
                }
                try? await Task.sleep(for: .milliseconds(100))
            }

            let backgroundAccount = self.accounts.first(where: { $0.id != selectedAccount.id && $0.template == .messenger })
                ?? self.accounts.first(where: { $0.id != selectedAccount.id })
                ?? selectedAccount

            self.selectAccount(id: selectedAccount.id)
            try? await Task.sleep(for: .milliseconds(300))

            let selectedWebView = self.webViewForAccount(selectedAccount)
            let backgroundWebView = self.webViewForAccount(backgroundAccount)

            let zaloMockHTML = """
            <!doctype html>
            <html>
            <head><title>(99+) Zalo</title></head>
            <body>
              <div style="display:flex;height:600px;">
                <aside id="conv-list" style="width:280px;">
                  <div class="conv-item unread" data-id="conv-hoa" data-unread="true">
                    <div class="conv-item-title__name">Lê Thị Hoa</div>
                    <div class="conv-item-body__main">Tin nhắn cũ trước khi mở app</div>
                    <span class="conv-unread">1</span>
                  </div>
                </aside>
                <main style="flex:1;">
                  <header><h1 class="header-title">Nguyễn Văn Ánh</h1></header>
                  <div id="richInput" contenteditable="true" role="textbox" style="width:300px;height:40px;"></div>
                </main>
              </div>
            </body>
            </html>
            """

            let messengerMockHTML = """
            <!doctype html>
            <html>
            <head><title>Messenger</title></head>
            <body>
              <div style="display:flex;height:600px;">
                <div role="navigation" aria-label="Chats" style="width:300px;">
                  <div role="row" data-thread-id="thread-bot">
                    <span style="font-weight:400;">Support Bot</span>
                    <span style="font-weight:400;">Đã giải quyết xong</span>
                  </div>
                </div>
                <div role="main" style="flex:1;">
                  <header><h1>Team Chat</h1></header>
                  <div role="textbox" contenteditable="true" style="width:300px;height:40px;"></div>
                </div>
              </div>
            </body>
            </html>
            """

            selectedWebView.stopLoading()
            selectedWebView.loadHTMLString(zaloMockHTML, baseURL: selectedAccount.url)
            if backgroundWebView !== selectedWebView {
                backgroundWebView.stopLoading()
                backgroundWebView.loadHTMLString(messengerMockHTML, baseURL: backgroundAccount.url)
            }

            try? await Task.sleep(for: .milliseconds(1200))

            let authStatus = await self.notificationBridge.currentAuthorizationStatus()
            let initialDelivered = await self.notificationBridge.fetchDeliveredNotificationsSummary()
            var seenIdentifiers = Set(initialDelivered.compactMap { $0["identifier"] })

            // 1. Trigger incoming message from "Phúc Vinh" on the SELECTED tab while "Nguyễn Văn Ánh" is open.
            let tStartSameTab = Date()
            let injectSelectedJS = """
            (function() {
              var list = document.getElementById('conv-list');
              var row = document.createElement('div');
              row.className = 'conv-item unread';
              row.setAttribute('data-id', 'conv-phuc-vinh-1');
              row.setAttribute('data-unread', 'true');
              row.innerHTML = '<div class="conv-item-title__name">Phúc Vinh</div>' +
                '<div class="conv-item-body__main">Chào shop, tin nhắn mới của Phúc Vinh đây!</div>' +
                '<span class="conv-unread">1</span>';
              list.insertBefore(row, list.firstChild);
            })();
            """
            _ = try? await selectedWebView.evaluateJavaScript(injectSelectedJS)

            var sameTabMatch: [String: String]?
            var sameTabLatencyMs = -1
            for _ in 0..<25 {
                try? await Task.sleep(for: .milliseconds(100))
                let current = await self.notificationBridge.fetchDeliveredNotificationsSummary()
                if let hit = current.first(where: {
                    let id = $0["identifier"] ?? ""
                    return !seenIdentifiers.contains(id) &&
                        ($0["title"] ?? "").contains("Phúc Vinh") &&
                        ($0["accountID"] ?? "") == selectedAccount.id.uuidString
                }) {
                    sameTabMatch = hit
                    sameTabLatencyMs = Int(Date().timeIntervalSince(tStartSameTab) * 1000)
                    for item in current {
                        if let id = item["identifier"] { seenIdentifiers.insert(id) }
                    }
                    break
                }
            }

            // 2. Trigger incoming message from "Phúc Vinh" on the BACKGROUND Messenger tab while Zalo is active.
            let tStartBackground = Date()
            let injectBackgroundJS = """
            (function() {
              var nav = document.querySelector('[role="navigation"]');
              var row = document.createElement('div');
              row.setAttribute('role', 'row');
              row.setAttribute('data-thread-id', 'thread-phuc-vinh-bg');
              row.setAttribute('aria-label', '1 unread message');
              row.innerHTML = '<span style="font-weight:700;">Phúc Vinh</span><br>' +
                '<span style="font-weight:700;">Tin nhắn Messenger mới từ Phúc Vinh!</span>';
              nav.insertBefore(row, nav.firstChild);
            })();
            """
            _ = try? await backgroundWebView.evaluateJavaScript(injectBackgroundJS)

            var backgroundMatch: [String: String]?
            var backgroundLatencyMs = -1
            for _ in 0..<25 {
                try? await Task.sleep(for: .milliseconds(100))
                let current = await self.notificationBridge.fetchDeliveredNotificationsSummary()
                if let hit = current.first(where: {
                    let id = $0["identifier"] ?? ""
                    return !seenIdentifiers.contains(id) &&
                        ($0["title"] ?? "").contains("Phúc Vinh") &&
                        ($0["accountID"] ?? "") == backgroundAccount.id.uuidString
                }) {
                    backgroundMatch = hit
                    backgroundLatencyMs = Int(Date().timeIntervalSince(tStartBackground) * 1000)
                    for item in current {
                        if let id = item["identifier"] { seenIdentifiers.insert(id) }
                    }
                    break
                }
            }

            // 3. Verify same-conversation suppression when viewing "Nguyễn Văn Ánh" actively.
            NSApp.activate()
            try? await Task.sleep(for: .milliseconds(150))
            let injectSameThreadJS = """
            (function() {
              var list = document.getElementById('conv-list');
              var row = document.createElement('div');
              row.className = 'conv-item unread';
              row.setAttribute('data-id', 'conv-anh-active');
              row.setAttribute('data-unread', 'true');
              row.innerHTML = '<div class="conv-item-title__name">Nguyễn Văn Ánh</div>' +
                '<div class="conv-item-body__main">Đang xem trực tiếp hội thoại này</div>' +
                '<span class="conv-unread">1</span>';
              list.insertBefore(row, list.firstChild);
            })();
            """
            _ = try? await selectedWebView.evaluateJavaScript(injectSameThreadJS)
            try? await Task.sleep(for: .milliseconds(900))
            let afterSameThread = await self.notificationBridge.fetchDeliveredNotificationsSummary()
            let sameThreadDelivered = afterSameThread.contains(where: {
                let id = $0["identifier"] ?? ""
                return !seenIdentifiers.contains(id) && ($0["title"] ?? "").contains("Nguyễn Văn Ánh")
            })

            let report: [String: Any] = [
                "authorizationStatusRaw": authStatus.rawValue,
                "totalAccounts": self.accounts.count,
                "preloadedWebViewsCount": self.allLoadedWebViews().count,
                "backgroundWebViewAttached": backgroundWebView.superview != nil,
                "backgroundWebViewHidden": backgroundWebView.isHidden,
                "backgroundWebViewWidth": Double(backgroundWebView.frame.width),
                "isAppWindowActive": self.isAppWindowActive,
                "sameTabDifferentThreadDelivered": sameTabMatch != nil,
                "sameTabDifferentThreadLatencyMs": sameTabLatencyMs,
                "sameTabTitle": sameTabMatch?["title"] ?? "",
                "sameTabBody": sameTabMatch?["body"] ?? "",
                "sameTabCategory": sameTabMatch?["categoryIdentifier"] ?? "",
                "backgroundTabDelivered": backgroundMatch != nil,
                "backgroundTabLatencyMs": backgroundLatencyMs,
                "backgroundTabTitle": backgroundMatch?["title"] ?? "",
                "backgroundTabBody": backgroundMatch?["body"] ?? "",
                "backgroundTabCategory": backgroundMatch?["categoryIdentifier"] ?? "",
                "sameThreadSuppressed": self.isAppWindowActive ? !sameThreadDelivered : true
            ]
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: outputPath), options: .atomic)
            }
        }
    }
}
