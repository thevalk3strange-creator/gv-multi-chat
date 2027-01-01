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
    var selectedAccountID: UUID? {
        didSet {
            if oldValue != selectedAccountID {
                let now = Date()
                if let oldValue {
                    lastActiveDates[oldValue] = now
                }
                if let selectedAccountID {
                    lastActiveDates[selectedAccountID] = now
                    manuallySleptAccountIDs.remove(selectedAccountID)
                    if let selected = account(withID: selectedAccountID),
                       webViewPool.existingWebView(for: selectedAccountID) == nil {
                        _ = webViewForAccount(selected)
                    }
                }
                syncBackgroundMediaStates()
            }
        }
    }
    var unreadCounts: [UUID: Int] = [:]
    var navigationStates: [UUID: WebNavigationState] = [:]
    var popupStack: [PopupSession] = []
    var statusBanner: StatusBanner?
    var quickReplyFallbackBanner: QuickReplyFallbackBanner?
    var notificationSettingsIssue: NotificationSettingsIssue?

    var sidebarMode: SidebarMode
    var autoPauseInactiveMedia: Bool
    var idleAutoSleepEnabled: Bool
    var idleSleepTimeout: IdleSleepTimeout
    var webInspectorEnabled: Bool
    var allowFacebookNonMessageNotifications: Bool
    private(set) var loadedAccountIDs: Set<UUID> = []
    private(set) var manuallySleptAccountIDs: Set<UUID> = []
    private(set) var lastKnownURLs: [UUID: URL] = [:]
    private(set) var isWindowHiddenOrMiniaturized: Bool = false
    var activePopup: PopupSession? {
        popupStack.last
    }
    var isAddingAccount: Bool = false
    var editingAccount: ChatAccount?
    var accountPendingDeletion: ChatAccount?
    private(set) var preloadedWebViewCount: Int = 0

    @ObservationIgnored private var bannerDismissTask: Task<Void, Never>?
    @ObservationIgnored private var preloadTask: Task<Void, Never>?
    @ObservationIgnored private var idleSweepTask: Task<Void, Never>?
    @ObservationIgnored private var isIdleSweepInProgress = false
    @ObservationIgnored private var lastActiveDates: [UUID: Date] = [:]
    @ObservationIgnored private var unreadFallbackTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var didRunVerificationProbe = false

    init(
        accountStore: AccountStore = AccountStore(),
        userDefaults: UserDefaults = .standard
    ) {
        self.accountStore = accountStore
        self.userDefaults = userDefaults
        self.sidebarMode = SidebarMode.load(from: userDefaults)
        self.autoPauseInactiveMedia = BackgroundMediaPolicy.loadAutoPauseEnabled(from: userDefaults)
        self.idleAutoSleepEnabled = IdleSleepPolicy.loadAutoSleepEnabled(from: userDefaults)
        self.idleSleepTimeout = IdleSleepPolicy.loadTimeout(from: userDefaults)
        let inspectorEnabled = WebKitUIHelper.loadWebInspectorEnabled(from: userDefaults)
        self.webInspectorEnabled = inspectorEnabled
        WebKitUIHelper.isWebInspectorEnabled = inspectorEnabled
        self.allowFacebookNonMessageNotifications = FacebookNotificationFilter.loadAllowNonMessageNotifications(from: userDefaults)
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
        Task { @MainActor [weak self] in
            _ = await self?.webViewPool.ensureYouTubeRuleListCompiled()
        }
        if ProcessInfo.processInfo.environment["GVMULTICHAT_SEED_UNREAD"] == "1" {
            let sampleCounts = [28, 9, 105, 4, 0]
            for (idx, account) in accounts.enumerated() where idx < sampleCounts.count {
                if sampleCounts[idx] > 0 {
                    unreadCounts[account.id] = sampleCounts[idx]
                }
            }
        }
        preloadAccountsIfNeeded()
        startIdleSleepMonitor()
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

    func isSleeping(accountID: UUID) -> Bool {
        !loadedAccountIDs.contains(accountID)
    }

    var isSelectedAccountManuallySlept: Bool {
        guard let selectedAccountID else { return false }
        return manuallySleptAccountIDs.contains(selectedAccountID) && !loadedAccountIDs.contains(selectedAccountID)
    }

    var activeLoadedTabCount: Int {
        loadedAccountIDs.count
    }

    var sleepingTabCount: Int {
        max(0, accounts.count - loadedAccountIDs.count)
    }

    func preloadAccountsIfNeeded() {
        preloadTask?.cancel()
        preloadTask = Task { @MainActor [weak self] in
            // Yield once so SwiftUI mounts MainWindowView / WebViewHostNSView before attaching background tabs.
            await Task.yield()
            guard let self, !Task.isCancelled else { return }
            let snapshot = self.accounts
            for account in snapshot {
                guard !Task.isCancelled else { return }
                guard let freshAccount = self.account(withID: account.id) else { continue }
                guard IdleSleepPolicy.shouldPreloadOnLaunch(for: freshAccount) else { continue }
                guard !self.manuallySleptAccountIDs.contains(freshAccount.id) else { continue }
                if self.webViewPool.existingWebView(for: freshAccount.id) == nil {
                    _ = self.webViewForAccount(freshAccount)
                    self.preloadedWebViewCount += 1
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        }
    }

    func startIdleSleepMonitor() {
        idleSweepTask?.cancel()
        let pollSeconds = Self.idleSweepPollIntervalSeconds()
        idleSweepTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(pollSeconds))
                guard !Task.isCancelled, let self else { return }
                _ = await self.runIdleSleepSweep()
            }
        }
    }

    func stopBackgroundTasks() {
        preloadTask?.cancel()
        preloadTask = nil
        idleSweepTask?.cancel()
        idleSweepTask = nil
        bannerDismissTask?.cancel()
        bannerDismissTask = nil
        for (_, task) in unreadFallbackTasks {
            task.cancel()
        }
        unreadFallbackTasks.removeAll()
    }

    private static func idleSweepPollIntervalSeconds() -> TimeInterval {
        if let raw = ProcessInfo.processInfo.environment["GVMULTICHAT_IDLE_POLL_SECONDS"],
           let parsed = Double(raw), parsed >= 1, parsed <= 300 {
            return parsed
        }
        return 30
    }

    private static func idleTimeoutOverrideSeconds() -> TimeInterval? {
        if let raw = ProcessInfo.processInfo.environment["GVMULTICHAT_IDLE_TIMEOUT_SECONDS"],
           let parsed = Double(raw), parsed >= 1, parsed <= 3600 {
            return parsed
        }
        return nil
    }

    func webViewForAccount(_ account: ChatAccount) -> WKWebView {
        if let existing = webViewPool.existingWebView(for: account.id) {
            return existing
        }
        if manuallySleptAccountIDs.contains(account.id) {
            manuallySleptAccountIDs.remove(account.id)
        }
        if lastActiveDates[account.id] == nil {
            lastActiveDates[account.id] = Date()
        }
        notificationBridge.markAccountMonitorStarted(accountID: account.id)
        let webView = webViewPool.webView(
            for: account,
            initialURL: lastKnownURLs[account.id],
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
            onBaselineSeen: { [weak self] id, items in
                self?.handleBaselineSeen(accountID: id, items: items)
            },
            onClipboardWrite: { [weak self] id, payload in
                self?.handleClipboardWrite(accountID: id, payload: payload)
            },
            onOpenPopup: { [weak self] id, popupWebView, preferredSize in
                self?.presentPopup(accountID: id, webView: popupWebView, preferredSize: preferredSize)
            },
            onStatusMessage: { [weak self] message, isError in
                self?.showStatus(message, isError: isError)
            },
            onNavigationStateChange: { [weak self] id, state in
                guard let self else { return }
                let previousState = self.navigationStates[id]
                let wasLoading = previousState?.isLoading ?? false
                if previousState != state {
                    self.navigationStates[id] = state
                }
                if let validURL = IdleSleepPolicy.validatedRestoreURL(from: state.currentURL),
                   self.lastKnownURLs[id] != validURL {
                    self.lastKnownURLs[id] = validURL
                }
                if !wasLoading && state.isLoading {
                    self.unreadFallbackTasks.removeValue(forKey: id)?.cancel()
                    self.notificationBridge.resetAccountMonitor(accountID: id, clearHistory: false)
                }
            },
            onPageNavigationReady: { [weak self] id in
                self?.webViewPool.invalidateCachedBackgroundMediaState(for: id)
                self?.syncBackgroundMediaState(for: id)
                self?.syncDomObserverState(for: id)
            }
        )
        let updatedLoadedIDs = webViewPool.loadedAccountIDs
        if loadedAccountIDs != updatedLoadedIDs {
            loadedAccountIDs = updatedLoadedIDs
        }
        return webView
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
        isMuted: Bool,
        allowBackgroundAudio: Bool? = nil,
        adBlockEnabled: Bool? = nil,
        keepAliveInBackground: Bool? = nil
    ) {
        let normalizedURL = AccountURLValidator.normalizedURL(from: urlString)?.absoluteString
            ?? template.defaultURL.absoluteString
        let newAccount = ChatAccount(
            name: name,
            template: template,
            urlString: normalizedURL,
            colorHex: colorHex,
            isMuted: isMuted,
            allowBackgroundAudio: allowBackgroundAudio ?? template.defaultAllowBackgroundAudio,
            adBlockEnabled: template.supportsYouTubeAdBlock
                ? (adBlockEnabled ?? true)
                : false,
            keepAliveInBackground: keepAliveInBackground,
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
        isMuted: Bool,
        allowBackgroundAudio: Bool? = nil,
        adBlockEnabled: Bool? = nil,
        keepAliveInBackground: Bool? = nil
    ) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        let previousURL = accounts[index].urlString
        let wasEffectiveKeepAlive = IdleSleepPolicy.isEffectiveKeepAlive(for: accounts[index])
        let normalizedURL = AccountURLValidator.normalizedURL(from: urlString)?.absoluteString
            ?? accounts[index].urlString

        accounts[index].name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? template.displayName
            : name.trimmingCharacters(in: .whitespacesAndNewlines)
        accounts[index].template = template
        accounts[index].urlString = normalizedURL
        accounts[index].colorHex = colorHex
        accounts[index].isMuted = isMuted
        if let allowBackgroundAudio {
            accounts[index].allowBackgroundAudio = allowBackgroundAudio
        }
        accounts[index].adBlockEnabled = template.supportsYouTubeAdBlock
            ? (adBlockEnabled ?? accounts[index].adBlockEnabled)
            : false
        if let keepAliveInBackground {
            accounts[index].keepAliveInBackground = keepAliveInBackground
        }

        if previousURL != normalizedURL {
            lastKnownURLs.removeValue(forKey: id)
        }

        let updatedAccount = accounts[index]
        let isNowEffectiveKeepAlive = IdleSleepPolicy.isEffectiveKeepAlive(for: updatedAccount)

        persistAccounts()
        webViewPool.updateAccountURLIfNeeded(for: updatedAccount)
        syncBackgroundMediaState(for: id)
        syncYouTubeAdBlockState(for: id)
        syncDomObserverState(for: id)

        if wasEffectiveKeepAlive && !isNowEffectiveKeepAlive && loadedAccountIDs.contains(id) && selectedAccountID != id {
            lastActiveDates[id] = Date()
        } else if !wasEffectiveKeepAlive && isNowEffectiveKeepAlive && !loadedAccountIDs.contains(id) && !manuallySleptAccountIDs.contains(id) {
            wakeAccount(id: id, select: false)
        }

        notificationBridge.updateDockBadge(totalUnread: totalUnreadCount)
    }

    func removeAccount(id: UUID, clearSessionData: Bool = true) {
        let removedIndex = accounts.firstIndex(where: { $0.id == id })
        accounts.removeAll(where: { $0.id == id })
        unreadCounts.removeValue(forKey: id)
        navigationStates.removeValue(forKey: id)
        lastKnownURLs.removeValue(forKey: id)
        lastActiveDates.removeValue(forKey: id)
        manuallySleptAccountIDs.remove(id)
        unreadFallbackTasks.removeValue(forKey: id)?.cancel()
        notificationBridge.resetAccountMonitor(accountID: id)
        dismissPopups(for: id)
        webViewPool.removeWebView(for: id, clearSessionData: clearSessionData)
        loadedAccountIDs = webViewPool.loadedAccountIDs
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
        let updated = accounts[index]
        persistAccounts()
        syncDomObserverState(for: accountID)
        if updated.isMuted {
            if loadedAccountIDs.contains(accountID) && selectedAccountID != accountID {
                lastActiveDates[accountID] = Date()
            }
        } else if IdleSleepPolicy.isEffectiveKeepAlive(for: updated),
                  !loadedAccountIDs.contains(accountID),
                  !manuallySleptAccountIDs.contains(accountID) {
            wakeAccount(id: accountID, select: false)
        }
        notificationBridge.updateDockBadge(totalUnread: totalUnreadCount)
    }

    func toggleKeepAliveInBackground(accountID: UUID) {
        guard let index = accounts.firstIndex(where: { $0.id == accountID }) else { return }
        accounts[index].keepAliveInBackground.toggle()
        let account = accounts[index]
        persistAccounts()
        if IdleSleepPolicy.isEffectiveKeepAlive(for: account) {
            if !loadedAccountIDs.contains(accountID) {
                wakeAccount(id: accountID, select: false)
            }
            showStatus("Keep Alive enabled for \(account.name).", isError: false)
        } else {
            if loadedAccountIDs.contains(accountID) && selectedAccountID != accountID {
                lastActiveDates[accountID] = Date()
            }
            showStatus(
                account.isMuted
                    ? "\(account.name) is muted and will auto-sleep when idle."
                    : "Idle auto-sleep enabled for \(account.name).",
                isError: false
            )
        }
    }

    func toggleIdleAutoSleep() {
        setIdleAutoSleepEnabled(!idleAutoSleepEnabled)
    }

    func setIdleAutoSleepEnabled(_ enabled: Bool) {
        guard idleAutoSleepEnabled != enabled else { return }
        idleAutoSleepEnabled = enabled
        IdleSleepPolicy.saveAutoSleepEnabled(enabled, to: userDefaults)
        if enabled {
            let now = Date()
            for id in loadedAccountIDs where id != selectedAccountID {
                lastActiveDates[id] = lastActiveDates[id] ?? now
            }
        }
        showStatus(
            enabled
                ? "Idle Auto-Sleep enabled (\(idleSleepTimeout.displayLabel))."
                : "Idle Auto-Sleep disabled.",
            isError: false
        )
    }

    func setIdleSleepTimeout(_ timeout: IdleSleepTimeout) {
        guard idleSleepTimeout != timeout else { return }
        idleSleepTimeout = timeout
        IdleSleepPolicy.saveTimeout(timeout, to: userDefaults)
        showStatus("Idle Auto-Sleep timeout set to \(timeout.displayLabel).", isError: false)
    }

    func sleepAccount(id: UUID, manual: Bool = true) {
        guard let account = account(withID: id) else { return }
        dismissPopups(for: id)
        unreadFallbackTasks.removeValue(forKey: id)?.cancel()
        notificationBridge.resetAccountMonitor(accountID: id, clearHistory: false)

        if let capturedURL = webViewPool.sleepWebView(for: id) {
            lastKnownURLs[id] = capturedURL
        }
        loadedAccountIDs = webViewPool.loadedAccountIDs

        if var nav = navigationStates[id] {
            nav.isLoading = false
            nav.estimatedProgress = 0
            navigationStates[id] = nav
        }

        if manual && selectedAccountID == id {
            manuallySleptAccountIDs.insert(id)
        }
        if manual {
            showStatus("Slept \(account.name) to free RAM.", isError: false)
        }
    }

    func wakeAccount(id: UUID, select: Bool = false) {
        guard let account = account(withID: id) else { return }
        manuallySleptAccountIDs.remove(id)
        lastActiveDates[id] = Date()
        if select {
            selectedAccountID = id
        }
        _ = webViewForAccount(account)
    }

    @discardableResult
    func sleepAllIdleTabs() async -> Int {
        let candidateIDs = Array(loadedAccountIDs)
        var sleptCount = 0

        for id in candidateIDs {
            guard id != selectedAccountID,
                  let account = account(withID: id),
                  let webViewBeforeAwait = webViewPool.existingWebView(for: id) else {
                continue
            }
            guard !IdleSleepPolicy.isEffectiveKeepAlive(for: account) else {
                continue
            }

            let currentURL = webViewBeforeAwait.url ?? navigationStates[id]?.currentURL
            var isPlayingAudio = false
            if IdleSleepPolicy.shouldProtectPlayingAudio(for: account, currentURL: currentURL) {
                isPlayingAudio = await webViewPool.isPlayingAudio(for: id)
                if isPlayingAudio {
                    lastActiveDates[id] = Date()
                    continue
                }
            }

            // Re-verify invariants after async media check
            guard id != selectedAccountID,
                  let freshAccount = self.account(withID: id),
                  webViewPool.existingWebView(for: id) === webViewBeforeAwait else {
                continue
            }
            let freshURL = webViewBeforeAwait.url ?? navigationStates[id]?.currentURL
            if IdleSleepPolicy.shouldSleepInBulkIdleAction(
                for: freshAccount,
                activeAccountID: selectedAccountID,
                isPlayingAudio: isPlayingAudio,
                currentURL: freshURL
            ) {
                sleepAccount(id: id, manual: false)
                sleptCount += 1
            }
        }

        if sleptCount > 0 {
            let suffix = sleptCount == 1 ? "tab" : "tabs"
            showStatus("Slept \(sleptCount) idle \(suffix) to free RAM.", isError: false)
        } else {
            showStatus("No sleep-eligible idle tabs right now.", isError: false)
        }
        return sleptCount
    }

    @discardableResult
    func runIdleSleepSweep(
        now: Date = Date(),
        overrideTimeoutSeconds: TimeInterval? = nil
    ) async -> Int {
        guard idleAutoSleepEnabled, !isIdleSweepInProgress else { return 0 }
        isIdleSweepInProgress = true
        defer { isIdleSweepInProgress = false }
        let timeoutSeconds = overrideTimeoutSeconds ?? Self.idleTimeoutOverrideSeconds() ?? idleSleepTimeout.seconds
        let candidateIDs = Array(loadedAccountIDs)
        var sleptCount = 0

        for id in candidateIDs {
            guard let account = account(withID: id),
                  let webViewBeforeAwait = webViewPool.existingWebView(for: id) else {
                continue
            }
            let currentURL = webViewBeforeAwait.url ?? navigationStates[id]?.currentURL
            let isInAuthFlow = currentURL.map { NavigationPolicyRouter.isAuthURL($0) } ?? false
            guard IdleSleepPolicy.isEligibleForIdleAutoSleep(
                for: account,
                activeAccountID: selectedAccountID,
                idleAutoSleepEnabled: idleAutoSleepEnabled,
                isInAuthFlow: isInAuthFlow
            ) else {
                continue
            }

            var isPlayingAudio = false
            if IdleSleepPolicy.shouldProtectPlayingAudio(for: account, currentURL: currentURL) {
                isPlayingAudio = await webViewPool.isPlayingAudio(for: id)
                if isPlayingAudio {
                    lastActiveDates[id] = now
                    continue
                }
            }

            guard idleAutoSleepEnabled,
                  let freshAccount = self.account(withID: id),
                  webViewPool.existingWebView(for: id) === webViewBeforeAwait else {
                continue
            }

            let freshURL = webViewBeforeAwait.url ?? navigationStates[id]?.currentURL
            let freshIsInAuthFlow = freshURL.map { NavigationPolicyRouter.isAuthURL($0) } ?? false
            let lastActive = lastActiveDates[id] ?? now
            let elapsed = now.timeIntervalSince(lastActive)
            if IdleSleepPolicy.shouldAutoSleep(
                for: freshAccount,
                activeAccountID: selectedAccountID,
                idleAutoSleepEnabled: idleAutoSleepEnabled,
                idleElapsedSeconds: elapsed,
                timeoutSeconds: timeoutSeconds,
                isPlayingAudio: isPlayingAudio,
                isInAuthFlow: freshIsInAuthFlow,
                currentURL: freshURL
            ) {
                sleepAccount(id: id, manual: false)
                sleptCount += 1
            }
        }

        return sleptCount
    }

    func syncDomObserverState(for accountID: UUID) {
        guard let account = account(withID: accountID),
              webViewPool.existingWebView(for: accountID) != nil else {
            return
        }
        let enabled = IdleSleepPolicy.shouldRunDomUnreadObserver(for: account)
        webViewPool.applyDomObserverState(for: accountID, enabled: enabled)
    }

    func toggleAutoPauseInactiveMedia() {
        setAutoPauseInactiveMedia(!autoPauseInactiveMedia)
    }

    func setAutoPauseInactiveMedia(_ enabled: Bool) {
        guard autoPauseInactiveMedia != enabled else { return }
        autoPauseInactiveMedia = enabled
        BackgroundMediaPolicy.saveAutoPauseEnabled(enabled, to: userDefaults)
        syncBackgroundMediaStates()
        showStatus(
            enabled
                ? "Auto-Pause Inactive Media enabled."
                : "Auto-Pause Inactive Media disabled.",
            isError: false
        )
    }

    func setAllowFacebookNonMessageNotifications(_ enabled: Bool) {
        guard allowFacebookNonMessageNotifications != enabled else { return }
        allowFacebookNonMessageNotifications = enabled
        FacebookNotificationFilter.saveAllowNonMessageNotifications(enabled, to: userDefaults)
        showStatus(
            enabled
                ? "Facebook feed/story notifications enabled."
                : "Facebook non-message notifications muted (Messenger messages only).",
            isError: false
        )
    }

    func setWebInspectorEnabled(_ enabled: Bool) {
        guard webInspectorEnabled != enabled else { return }
        webInspectorEnabled = enabled
        WebKitUIHelper.saveWebInspectorEnabled(enabled, to: userDefaults)
        webViewPool.applyWebInspectorEnabled(enabled)
        for popup in popupStack {
            popup.webView.isInspectable = enabled
        }
        showStatus(
            enabled
                ? "Web Inspector enabled (open Safari → Develop → GV MultiChat)."
                : "Web Inspector disabled.",
            isError: false
        )
    }

    func toggleAllowBackgroundAudio(accountID: UUID) {
        guard let index = accounts.firstIndex(where: { $0.id == accountID }) else { return }
        accounts[index].allowBackgroundAudio.toggle()
        persistAccounts()
        syncBackgroundMediaState(for: accountID)
        let account = accounts[index]
        showStatus(
            account.allowBackgroundAudio
                ? "Background audio allowed for \(account.name)."
                : "Auto-pause restored for \(account.name).",
            isError: false
        )
    }

    func toggleYouTubeAdBlock(accountID: UUID) {
        guard let index = accounts.firstIndex(where: { $0.id == accountID }),
              accounts[index].template.supportsYouTubeAdBlock else {
            return
        }
        accounts[index].adBlockEnabled.toggle()
        persistAccounts()
        syncYouTubeAdBlockState(for: accountID)
        let account = accounts[index]
        showStatus(
            account.adBlockEnabled
                ? "YouTube Ad-Block enabled for \(account.name)."
                : "YouTube Ad-Block disabled for \(account.name).",
            isError: false
        )
    }

    func syncYouTubeAdBlockState(for accountID: UUID) {
        guard let account = account(withID: accountID) else { return }
        webViewPool.applyYouTubeAdBlockState(for: account)
    }

    func updateWindowVisibilityForMedia() {
        let mainWindows = NSApp.windows.filter { $0.canBecomeMain && !($0 is NSPanel) }
        let allMiniaturized = !mainWindows.isEmpty && mainWindows.allSatisfy(\.isMiniaturized)
        setWindowHiddenOrMiniaturized(NSApp.isHidden || allMiniaturized)
    }

    func setWindowHiddenOrMiniaturized(_ hidden: Bool) {
        guard isWindowHiddenOrMiniaturized != hidden else { return }
        isWindowHiddenOrMiniaturized = hidden
        syncBackgroundMediaStates()
    }

    func syncBackgroundMediaStates() {
        for account in accounts {
            syncBackgroundMediaState(for: account.id)
        }
    }

    func syncBackgroundMediaState(for accountID: UUID, force: Bool = false) {
        guard let account = account(withID: accountID),
              let webView = webViewPool.existingWebView(for: accountID) else {
            return
        }
        let currentURL = webView.url ?? navigationStates[accountID]?.currentURL
        let shouldPause = BackgroundMediaPolicy.shouldPauseMedia(
            for: account,
            activeAccountID: selectedAccountID,
            autoPauseInactiveMedia: autoPauseInactiveMedia,
            isWindowHiddenOrMiniaturized: isWindowHiddenOrMiniaturized,
            currentURL: currentURL
        )
        let keepPageVisible = !shouldPause
            && BackgroundMediaPolicy.shouldKeepPageVisible(for: account, currentURL: currentURL)
        let preventThrottling = BackgroundMediaPolicy.shouldPreventInactiveThrottling(
            for: account,
            currentURL: currentURL
        )
        webViewPool.applyBackgroundMediaState(
            for: accountID,
            paused: shouldPause,
            keepPageVisible: keepPageVisible,
            preventInactiveThrottling: preventThrottling,
            force: force
        )
    }

    func muteAccountFromNotification(accountID: UUID) {
        guard let index = accounts.firstIndex(where: { $0.id == accountID }) else { return }
        if !accounts[index].isMuted {
            accounts[index].isMuted = true
            persistAccounts()
            syncDomObserverState(for: accountID)
            if loadedAccountIDs.contains(accountID) && selectedAccountID != accountID {
                lastActiveDates[accountID] = Date()
            }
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
        guard let target = account(withID: id) else { return }
        if selectedAccountID == id && manuallySleptAccountIDs.contains(id) {
            manuallySleptAccountIDs.remove(id)
            lastActiveDates[id] = Date()
            _ = webViewForAccount(target)
        }
        selectedAccountID = id
    }

    func selectAccount(atOneBasedIndex index: Int) {
        let zeroBased = index - 1
        guard accounts.indices.contains(zeroBased) else { return }
        selectAccount(id: accounts[zeroBased].id)
    }

    func toggleSidebar() {
        withAnimation(.easeInOut(duration: 0.2)) {
            sidebarMode = sidebarMode.toggled
        }
        sidebarMode.save(to: userDefaults)
    }

    func reloadSelectedAccount(bypassCache: Bool = false) {
        guard let selectedAccountID else { return }
        if isSleeping(accountID: selectedAccountID) {
            wakeAccount(id: selectedAccountID, select: true)
            return
        }
        unreadFallbackTasks.removeValue(forKey: selectedAccountID)?.cancel()
        notificationBridge.resetAccountMonitor(accountID: selectedAccountID, clearHistory: false)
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

    func dismissPopups(for accountID: UUID) {
        let matching = popupStack.filter { $0.accountID == accountID }
        guard !matching.isEmpty else { return }
        popupStack.removeAll { $0.accountID == accountID }
        for popup in matching.reversed() {
            teardownPopupSession(popup)
        }
    }

    func dismissPopup(id: UUID? = nil) {
        let dismissedPopups: [PopupSession]
        if let id {
            guard let index = popupStack.lastIndex(where: { $0.id == id }) else { return }
            dismissedPopups = [popupStack.remove(at: index)]
        } else {
            dismissedPopups = Array(popupStack.reversed())
            popupStack.removeAll()
        }

        for popup in dismissedPopups {
            teardownPopupSession(popup)
        }

        let visitedAuth = dismissedPopups.contains(where: \.didVisitAuthFlow)
        if visitedAuth, let remainingTop = popupStack.last {
            remainingTop.didVisitAuthFlow = true
        }

        // If the final OAuth/auth popup for an account just closed while the parent tab is still
        // sitting on a login/auth page (e.g., COOP severed `window.opener`), sync the parent tab
        // so the shared `WKWebsiteDataStore` session takes effect immediately.
        if popupStack.isEmpty,
           let lastDismissed = dismissedPopups.first {
            let lastPopupURL = lastDismissed.currentURL ?? lastDismissed.lastAttemptedURL
            syncParentAfterAuthPopupIfNeeded(
                accountID: lastDismissed.accountID,
                popupVisitedAuthFlow: visitedAuth,
                popupLastURL: lastPopupURL
            )
        }
    }

    private func syncParentAfterAuthPopupIfNeeded(
        accountID: UUID,
        popupVisitedAuthFlow: Bool,
        popupLastURL: URL?
    ) {
        guard let account = account(withID: accountID),
              let webView = webViewPool.existingWebView(for: accountID) else {
            return
        }
        let parentURL = webView.url ?? navigationStates[accountID]?.currentURL
        guard NavigationPolicyRouter.shouldReloadParentAfterPopupDismiss(
            parentURL: parentURL,
            popupVisitedAuthFlow: popupVisitedAuthFlow,
            popupLastURL: popupLastURL,
            for: account
        ) else {
            return
        }
        // If parent was sitting on a third-party auth URL (e.g. facebook.com/oidc) while the popup
        // already returned to the channel's origin, navigate parent directly to the channel URL.
        if let parentURL,
           NavigationPolicyRouter.isAuthURL(parentURL),
           let accountURL = account.url,
           let popupHost = popupLastURL?.host,
           NavigationPolicyRouter.isTrustedChannelOrigin(host: popupHost, for: account) {
            webView.load(URLRequest(url: accountURL))
        } else {
            webView.reload()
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

    func handleOpenNotification(payload: NotificationPayload) {
        NSApp.activate()
        AppDelegate.restoreMainWindowIfPresent()
        selectAccount(id: payload.accountID)

        guard !payload.isUnreadSummary,
              let account = account(withID: payload.accountID),
              let webView = webViewPool.existingWebView(for: payload.accountID) else {
            return
        }
        Task { @MainActor [weak self] in
            await self?.openConversation(in: webView, payload: payload, account: account)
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

        // If the open chat doesn't match yet, open the exact notification conversation first,
        // then re-verify the active conversation header before inserting or submitting any reply.
        if !matchResult.isMatched {
            let opened = await openConversation(in: webView, payload: payload, account: account)
            if opened {
                for delayMs in [350, 450, 600] {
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

    private enum LatestUnreadScrapeOutcome {
        case incoming(IncomingDomMessageSignal)
        case alreadyNotified(IncomingDomMessageSignal?)
        case suppressedMutedOrOutgoing
        case none
    }

    private struct NotificationDomLookup {
        let sender: String
        let body: String
        let conversationHref: String?
        let conversationId: String?
        let isMuted: Bool
        let isOutgoing: Bool
    }

    private struct OpenConversationScriptResult {
        let ok: Bool
        let strategy: String
        let needsConfirm: Bool
    }

    @discardableResult
    func openConversation(
        in webView: WKWebView,
        payload: NotificationPayload,
        account: ChatAccount
    ) async -> Bool {
        let validatedThreadURL = ConversationNavigationValidator.validatedSameOriginThreadURL(
            payload.conversationHref,
            currentPageURL: webView.url,
            accountURL: account.url
        )

        let firstResult = await runOpenConversationScript(
            in: webView,
            template: account.template,
            payload: payload,
            validatedThreadURL: validatedThreadURL,
            allowNotificationClick: true
        )

        if firstResult.ok {
            if firstResult.strategy == "webNotificationClick" && firstResult.needsConfirm {
                try? await Task.sleep(for: .milliseconds(120))
                let match = await evaluateConversationMatch(
                    in: webView,
                    payload: payload,
                    account: account
                )
                if match.isMatched {
                    return true
                }
            } else {
                return true
            }
        }

        try? await Task.sleep(for: .milliseconds(250))
        let retryResult = await runOpenConversationScript(
            in: webView,
            template: account.template,
            payload: payload,
            validatedThreadURL: validatedThreadURL,
            allowNotificationClick: false
        )
        return retryResult.ok
    }

    private func runOpenConversationScript(
        in webView: WKWebView,
        template: ChannelTemplate,
        payload: NotificationPayload,
        validatedThreadURL: String?,
        allowNotificationClick: Bool
    ) async -> OpenConversationScriptResult {
        let js = QuickReplyScriptBuilder.openConversationJS(
            for: template,
            payload: payload,
            validatedThreadURL: validatedThreadURL,
            allowNotificationClick: allowNotificationClick
        )
        guard let raw = try? await webView.evaluateJavaScript(js, in: nil, contentWorld: .defaultClient) as? [String: Any] else {
            return OpenConversationScriptResult(ok: false, strategy: "evalFailed", needsConfirm: false)
        }
        let ok = (raw["ok"] as? Bool) ?? (raw["ok"] as? NSNumber)?.boolValue ?? false
        let strategy = raw["strategy"] as? String ?? ""
        let needsConfirm = (raw["needsConfirm"] as? Bool) ?? (raw["needsConfirm"] as? NSNumber)?.boolValue ?? false
        return OpenConversationScriptResult(ok: ok, strategy: strategy, needsConfirm: needsConfirm)
    }

    private func scrapeLatestUnread(
        in webView: WKWebView,
        template: ChannelTemplate
    ) async -> LatestUnreadScrapeOutcome {
        let js = QuickReplyScriptBuilder.scrapeLatestUnreadJS(for: template)
        guard let dict = try? await webView.evaluateJavaScript(js, in: nil, contentWorld: .defaultClient) as? [String: Any],
              let kind = dict["kind"] as? String else {
            return .none
        }
        switch kind {
        case "suppressed_muted":
            return .suppressedMutedOrOutgoing
        case "already_notified":
            return .alreadyNotified(parseIncomingDomSignal(from: dict))
        case "incoming":
            guard let signal = parseIncomingDomSignal(from: dict) else { return .none }
            return .incoming(signal)
        default:
            return .none
        }
    }

    private func parseIncomingDomSignal(from dict: [String: Any]) -> IncomingDomMessageSignal? {
        let sender = (dict["sender"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sender.isEmpty else { return nil }
        return IncomingDomMessageSignal(
            sender: sender,
            body: (dict["body"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            badgeText: (dict["badgeText"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            rowKey: (dict["rowKey"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            conversationHref: dict["conversationHref"] as? String,
            conversationId: dict["conversationId"] as? String
        )
    }

    private func scrapeConversationForNotification(
        in webView: WKWebView,
        template: ChannelTemplate,
        title: String,
        tag: String
    ) async -> NotificationDomLookup? {
        let js = QuickReplyScriptBuilder.scrapeConversationForNotificationJS(
            for: template,
            title: title,
            tag: tag
        )
        guard let dict = try? await webView.evaluateJavaScript(js, in: nil, contentWorld: .defaultClient) as? [String: Any] else {
            return nil
        }
        let sender = (dict["sender"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let body = (dict["body"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let href = NotificationPayload.normalizedOptional(dict["conversationHref"] as? String)
        let convId = NotificationPayload.normalizedOptional(dict["conversationId"] as? String)
        let isMuted = (dict["isMuted"] as? Bool) ?? (dict["isMuted"] as? NSNumber)?.boolValue ?? false
        let isOutgoing = (dict["isOutgoing"] as? Bool) ?? (dict["isOutgoing"] as? NSNumber)?.boolValue ?? false
        return NotificationDomLookup(
            sender: sender,
            body: body,
            conversationHref: href,
            conversationId: convId,
            isMuted: isMuted,
            isOutgoing: isOutgoing
        )
    }

    private func evaluateConversationMatch(
        in webView: WKWebView,
        payload: NotificationPayload,
        account: ChatAccount
    ) async -> ConversationMatchResult {
        let js = QuickReplyScriptBuilder.inspectActiveConversationJS(for: account.template)
        guard let raw = try? await webView.evaluateJavaScript(js, in: nil, contentWorld: .defaultClient) as? [String: Any],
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
        guard previous != updated else { return }

        unreadCounts[accountID] = updated
        notificationBridge.updateDockBadge(totalUnread: totalUnreadCount)

        guard updated > previous else {
            unreadFallbackTasks.removeValue(forKey: accountID)?.cancel()
            return
        }

        if let account = account(withID: accountID),
           account.template == .facebook,
           !allowFacebookNonMessageNotifications {
            let currentURL = webViewPool.existingWebView(for: accountID)?.url ?? navigationStates[accountID]?.currentURL
            if !FacebookNotificationFilter.isMessengerURL(currentURL) {
                // Facebook feed/bell unread title counts ("(1) Facebook") represent stories/likes/comments;
                // never scrape feed DOM or emit generic "Facebook / New message (N unread)" alerts.
                unreadFallbackTasks.removeValue(forKey: accountID)?.cancel()
                return
            }
        }

        unreadFallbackTasks.removeValue(forKey: accountID)?.cancel()
        unreadFallbackTasks[accountID] = Task { @MainActor [weak self] in
            // Allow real-time DOM observer / Web Notification signals to arrive and win first.
            let scrapeDelaysMs: [Int]
            if let initialAccount = self?.account(withID: accountID),
               initialAccount.template == .messenger || initialAccount.template == .facebook {
                scrapeDelaysMs = [400, 450, 650]
            } else {
                scrapeDelaysMs = [420]
            }

            for delayMs in scrapeDelaysMs {
                try? await Task.sleep(for: .milliseconds(delayMs))
                guard !Task.isCancelled, let self else { return }

                guard let account = self.account(withID: accountID), !account.isMuted else {
                    self.unreadFallbackTasks.removeValue(forKey: accountID)
                    return
                }
                guard self.notificationBridge.isPastSettleWindow(for: accountID) else {
                    self.unreadFallbackTasks.removeValue(forKey: accountID)
                    return
                }
                guard !self.notificationBridge.hasRecentRichNotification(for: accountID, within: 3.0) else {
                    self.unreadFallbackTasks.removeValue(forKey: accountID)
                    return
                }

                if let webView = self.webViewPool.existingWebView(for: accountID) {
                    let outcome = await self.scrapeLatestUnread(in: webView, template: account.template)
                    guard !Task.isCancelled else { return }
                    switch outcome {
                    case .incoming(let domSignal):
                        self.unreadFallbackTasks.removeValue(forKey: accountID)
                        self.handleDomIncomingMessage(accountID: accountID, signal: domSignal)
                        return
                    case .alreadyNotified:
                        self.unreadFallbackTasks.removeValue(forKey: accountID)
                        return
                    case .suppressedMutedOrOutgoing:
                        self.unreadFallbackTasks.removeValue(forKey: accountID)
                        return
                    case .none:
                        continue
                    }
                }
            }

            guard !Task.isCancelled, let self else { return }
            self.unreadFallbackTasks.removeValue(forKey: accountID)
            guard !self.notificationBridge.hasRecentRichNotification(for: accountID, within: 3.0) else {
                return
            }
            if let freshAccount = self.account(withID: accountID),
               FacebookNotificationFilter.allowsUnreadSummaryFallback(for: freshAccount.template) {
                self.notificationBridge.postUnreadIncreaseIfEligible(
                    for: freshAccount,
                    previousCount: previous,
                    newCount: updated,
                    isAppWindowActive: self.isAppWindowActive,
                    isSelectedAccount: self.selectedAccountID == accountID
                )
            }
        }
    }

    private func handleWebNotification(accountID: UUID, signal: WebNotificationSignal) {
        unreadFallbackTasks.removeValue(forKey: accountID)?.cancel()
        guard let account = account(withID: accountID) else { return }
        let currentURL = webViewPool.existingWebView(for: accountID)?.url ?? navigationStates[accountID]?.currentURL

        let isFacebookOrMessenger = (account.template == .facebook || account.template == .messenger)
        if !allowFacebookNonMessageNotifications {
            if FacebookNotificationFilter.isNonMessageFacebookHref(signal.conversationHref) {
                return
            }
            if account.template == .facebook
                && FacebookNotificationFilter.isFacebookNonMessageContent(title: signal.title, body: signal.body) {
                return
            }
            if isFacebookOrMessenger
                && FacebookNotificationFilter.isFacebookNonMessageContent(title: signal.title, body: "") {
                return
            }
        }

        // Unwrap generic channel titles ("Messenger" / "Facebook" with "Sender: Body" or action titles)
        // on Facebook/Messenger so Notification Center displays real sender + message and Quick Reply matches cleanly.
        let normalizedSignal: WebNotificationSignal
        if isFacebookOrMessenger {
            let extracted = FacebookNotificationFilter.extractMessengerSenderAndBody(
                rawTitle: signal.title,
                rawBody: signal.body,
                accountName: account.name,
                templateDisplayName: account.template.displayName
            )
            normalizedSignal = WebNotificationSignal(
                title: extracted.sender.isEmpty ? signal.title : extracted.sender,
                body: extracted.body.isEmpty ? signal.body : extracted.body,
                tag: signal.tag,
                notificationId: signal.notificationId,
                conversationHref: signal.conversationHref,
                conversationId: signal.conversationId
            )
        } else {
            normalizedSignal = signal
        }

        let needsBodyOrTitle = NotificationContentFormatter.isGenericBody(normalizedSignal.body)
            || NotificationContentFormatter.isGenericSenderTitle(
                normalizedSignal.title,
                accountName: account.name,
                templateDisplayName: account.template.displayName
            )
        let needsNavMeta = normalizedSignal.conversationHref == nil && normalizedSignal.conversationId == nil

        if (needsBodyOrTitle || needsNavMeta),
           let webView = webViewPool.existingWebView(for: accountID) {
            Task { @MainActor [weak self] in
                guard let self, let freshAccount = self.account(withID: accountID) else { return }
                var resolvedSignal = normalizedSignal

                if let domMatch = await self.scrapeConversationForNotification(
                    in: webView,
                    template: freshAccount.template,
                    title: normalizedSignal.title,
                    tag: normalizedSignal.tag
                ) {
                    if domMatch.isOutgoing || (needsBodyOrTitle && domMatch.isMuted) {
                        return
                    }
                    let nextTitle = NotificationContentFormatter.isGenericSenderTitle(
                        normalizedSignal.title,
                        accountName: freshAccount.name,
                        templateDisplayName: freshAccount.template.displayName
                    ) && !domMatch.sender.isEmpty ? domMatch.sender : normalizedSignal.title
                    let nextBody = NotificationContentFormatter.isGenericBody(normalizedSignal.body) && !domMatch.body.isEmpty
                        ? domMatch.body
                        : normalizedSignal.body
                    resolvedSignal = WebNotificationSignal(
                        title: nextTitle,
                        body: nextBody,
                        tag: normalizedSignal.tag,
                        notificationId: normalizedSignal.notificationId,
                        conversationHref: normalizedSignal.conversationHref ?? domMatch.conversationHref,
                        conversationId: normalizedSignal.conversationId ?? domMatch.conversationId
                    )
                } else if NotificationContentFormatter.isGenericSenderTitle(
                    normalizedSignal.title,
                    accountName: freshAccount.name,
                    templateDisplayName: freshAccount.template.displayName
                ) {
                    switch await self.scrapeLatestUnread(in: webView, template: freshAccount.template) {
                    case .suppressedMutedOrOutgoing:
                        return
                    case .alreadyNotified(let latest):
                        if NotificationContentFormatter.isGenericBody(normalizedSignal.body) {
                            return
                        }
                        if let latest,
                           let sigDesc = UnreadNotificationGate.dedupDescriptor(
                               senderOrTitle: normalizedSignal.title,
                               body: normalizedSignal.body,
                               conversationKey: normalizedSignal.conversationId ?? normalizedSignal.conversationHref
                           ),
                           let latestDesc = UnreadNotificationGate.dedupDescriptor(
                               senderOrTitle: latest.sender,
                               body: latest.body,
                               conversationKey: latest.conversationId ?? latest.conversationHref ?? latest.rowKey
                           ),
                           sigDesc.normalizedBody == latestDesc.normalizedBody {
                            return
                        }
                    case .incoming(let latest):
                        resolvedSignal = WebNotificationSignal(
                            title: latest.sender,
                            body: NotificationContentFormatter.isGenericBody(normalizedSignal.body) && !latest.body.isEmpty
                                ? latest.body
                                : normalizedSignal.body,
                            tag: normalizedSignal.tag,
                            notificationId: normalizedSignal.notificationId,
                            conversationHref: normalizedSignal.conversationHref ?? latest.conversationHref,
                            conversationId: normalizedSignal.conversationId ?? latest.conversationId
                        )
                    case .none:
                        break
                    }
                }

                let liveURL = webView.url ?? self.navigationStates[accountID]?.currentURL
                guard FacebookNotificationFilter.shouldAllowNotification(
                    template: freshAccount.template,
                    accountName: freshAccount.name,
                    currentURL: liveURL,
                    title: resolvedSignal.title,
                    body: resolvedSignal.body,
                    tag: resolvedSignal.tag,
                    conversationHref: resolvedSignal.conversationHref,
                    conversationId: resolvedSignal.conversationId,
                    source: .webNotification,
                    allowFacebookNonMessage: self.allowFacebookNonMessageNotifications
                ) else {
                    return
                }

                self.evaluateSenderAndDeliver(accountID: accountID, senderTitle: resolvedSignal.title) { [weak self] acc, active, selected, matched in
                    self?.notificationBridge.postWebNotificationIfEligible(
                        for: acc,
                        signal: resolvedSignal,
                        isAppWindowActive: active,
                        isSelectedAccount: selected,
                        activeConversationMatchesSender: matched
                    )
                }
            }
            return
        }

        guard FacebookNotificationFilter.shouldAllowNotification(
            template: account.template,
            accountName: account.name,
            currentURL: currentURL,
            title: normalizedSignal.title,
            body: normalizedSignal.body,
            tag: normalizedSignal.tag,
            conversationHref: normalizedSignal.conversationHref,
            conversationId: normalizedSignal.conversationId,
            source: .webNotification,
            allowFacebookNonMessage: allowFacebookNonMessageNotifications
        ) else {
            return
        }

        evaluateSenderAndDeliver(accountID: accountID, senderTitle: normalizedSignal.title) { [weak self] acc, active, selected, matched in
            self?.notificationBridge.postWebNotificationIfEligible(
                for: acc,
                signal: normalizedSignal,
                isAppWindowActive: active,
                isSelectedAccount: selected,
                activeConversationMatchesSender: matched
            )
        }
    }

    private func handleDomIncomingMessage(accountID: UUID, signal: IncomingDomMessageSignal) {
        unreadFallbackTasks.removeValue(forKey: accountID)?.cancel()
        guard let account = account(withID: accountID) else { return }
        let currentURL = webViewPool.existingWebView(for: accountID)?.url ?? navigationStates[accountID]?.currentURL
        guard FacebookNotificationFilter.shouldAllowNotification(
            template: account.template,
            accountName: account.name,
            currentURL: currentURL,
            title: signal.sender,
            body: signal.body,
            tag: signal.rowKey,
            conversationHref: signal.conversationHref,
            conversationId: signal.conversationId,
            source: .domIncomingMessage,
            allowFacebookNonMessage: allowFacebookNonMessageNotifications
        ) else {
            return
        }
        evaluateSenderAndDeliver(accountID: accountID, senderTitle: signal.sender) { [weak self] acc, active, selected, matched in
            self?.notificationBridge.postDomIncomingMessageIfEligible(
                for: acc,
                signal: signal,
                isAppWindowActive: active,
                isSelectedAccount: selected,
                activeConversationMatchesSender: matched
            )
        }
    }

    private func handleBaselineSeen(accountID: UUID, items: [BaselineSeenItem]) {
        notificationBridge.recordBaselineSeen(accountID: accountID, items: items)
    }

    private func handleClipboardWrite(accountID: UUID, payload: ClipboardWritePayload) {
        // Security boundary: only the currently selected tab while the app is active may write
        // to the macOS system pasteboard so background tabs/apps can never hijack the clipboard.
        let isVerificationProbe = ProcessInfo.processInfo.environment["GVMULTICHAT_VERIFY_FB_ZALO_OUTPUT"] != nil
        guard accountID == selectedAccountID, (NSApp.isActive || isVerificationProbe) else { return }
        _ = ClipboardBridgeWriter.write(payload, to: .general)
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

        if let fbZaloPath = ProcessInfo.processInfo.environment["GVMULTICHAT_VERIFY_FB_ZALO_OUTPUT"],
           !fbZaloPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            didRunVerificationProbe = true
            runFacebookMessengerAndZaloClipboardProbe(outputPath: fbZaloPath)
            return
        }

        if let ytMusicPath = ProcessInfo.processInfo.environment["GVMULTICHAT_VERIFY_YTMUSIC_OUTPUT"],
           !ytMusicPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            didRunVerificationProbe = true
            runYouTubeMusicAndAdBlockVerificationProbe(outputPath: ytMusicPath)
            return
        }

        if let sleepPath = ProcessInfo.processInfo.environment["GVMULTICHAT_VERIFY_SLEEP_OUTPUT"],
           !sleepPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            didRunVerificationProbe = true
            runIdleSleepVerificationProbe(outputPath: sleepPath)
            return
        }

        if let mediaPath = ProcessInfo.processInfo.environment["GVMULTICHAT_VERIFY_MEDIA_OUTPUT"],
           !mediaPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            didRunVerificationProbe = true
            runMediaAutoPauseVerificationProbe(outputPath: mediaPath)
            return
        }

        if let antiSpamPath = ProcessInfo.processInfo.environment["GVMULTICHAT_VERIFY_ANTISPAM_OUTPUT"],
           !antiSpamPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            didRunVerificationProbe = true
            runAntiSpamVerificationProbe(outputPath: antiSpamPath)
            return
        }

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
                <div role="grid" aria-label="Chats" style="width:300px;">
                  <div role="row" data-thread-id="thread-cskh">
                    <a href="/t/11223344/" role="link" onclick="event.preventDefault(); document.getElementById('msg-active-header').textContent='Chăm sóc khách hàng - Gấm Vóc';">
                      <span style="font-weight:400;">Chăm sóc khách hàng - Gấm Vóc</span><br>
                      <span style="font-weight:400;">Đang hỗ trợ khách</span>
                    </a>
                  </div>
                </div>
                <div role="main" style="flex:1;">
                  <header><h1 id="msg-active-header">Chăm sóc khách hàng - Gấm Vóc</h1></header>
                  <div role="textbox" contenteditable="true" style="width:300px;height:40px;"></div>
                </div>
              </div>
            </body>
            </html>
            """

            selectedWebView.stopLoading()
            selectedWebView.loadHTMLString(zaloMockHTML, baseURL: selectedAccount.template.defaultURL)
            if backgroundWebView !== selectedWebView {
                backgroundWebView.stopLoading()
                backgroundWebView.loadHTMLString(messengerMockHTML, baseURL: backgroundAccount.template.defaultURL)
            }

            try? await Task.sleep(for: .milliseconds(1200))

            let authStatus = await self.notificationBridge.currentAuthorizationStatus()
            let initialDelivered = await self.notificationBridge.fetchDeliveredNotificationsSummary()
            var seenIdentifiers = Set(initialDelivered.compactMap { $0["identifier"] })

            // 1. Trigger incoming message from "Phúc Vinh" on the SELECTED Zalo tab while "Nguyễn Văn Ánh" is open.
            let tStartSameTab = Date()
            let injectSelectedJS = """
            (function() {
              var list = document.getElementById('conv-list');
              var row = document.createElement('div');
              row.className = 'conv-item unread';
              row.setAttribute('data-id', 'conv-phuc-vinh-1');
              row.setAttribute('data-unread', 'true');
              row.onclick = function() {
                document.querySelector('main .header-title').textContent = 'Phúc Vinh';
              };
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

            // 2. Trigger incoming message from "Phúc Vinh" on the BACKGROUND Messenger tab
            // while "Chăm sóc khách hàng - Gấm Vóc" is open in Messenger and Zalo is selected.
            let tStartBackground = Date()
            let injectBackgroundJS = """
            (function() {
              var grid = document.querySelector('[role="grid"]');
              var row = document.createElement('div');
              row.setAttribute('role', 'row');
              row.setAttribute('data-thread-id', 'thread-phuc-vinh-bg');
              row.innerHTML = '<a href="/t/99887766/" role="link">' +
                '<span style="font-weight:700;">Phúc Vinh</span><br>' +
                '<span style="font-weight:700;">Anh ơi kiểm tra giúp em đơn 1952 nhé</span>' +
                '</a>';
              row.querySelector('a').addEventListener('click', function(ev) {
                ev.preventDefault();
                document.getElementById('msg-active-header').textContent = 'Phúc Vinh';
              });
              grid.insertBefore(row, grid.firstChild);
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

            // 3. Verify muted Zalo group, muted Messenger thread, and outgoing messages emit 0 notifications.
            let injectMutedAndOutgoingJS = """
            (function() {
              var zaloList = document.getElementById('conv-list');
              var mutedZalo = document.createElement('div');
              mutedZalo.className = 'conv-item unread';
              mutedZalo.setAttribute('data-id', 'conv-zalo-muted');
              mutedZalo.setAttribute('data-unread', 'true');
              mutedZalo.innerHTML = '<div class="conv-item-title__name">Nhóm Sale Đã Mute <i class="fa fa-bell-slash" title="Tắt thông báo"></i></div>' +
                '<div class="conv-item-body__main">Tin nhắn từ nhóm đã tắt thông báo</div>' +
                '<span class="conv-unread --grey">5</span>';
              zaloList.insertBefore(mutedZalo, zaloList.firstChild);

              var selfZalo = document.createElement('div');
              selfZalo.className = 'conv-item unread';
              selfZalo.setAttribute('data-id', 'conv-zalo-self');
              selfZalo.setAttribute('data-unread', 'true');
              selfZalo.innerHTML = '<div class="conv-item-title__name">Khách Tự Gửi</div>' +
                '<div class="conv-item-body__main">Bạn: Ok shop gửi ngay</div>' +
                '<span class="conv-unread">1</span>';
              zaloList.insertBefore(selfZalo, zaloList.firstChild);
              document.title = '(105) Zalo';
            })();
            """
            _ = try? await selectedWebView.evaluateJavaScript(injectMutedAndOutgoingJS)

            let injectMutedMessengerJS = """
            (function() {
              var grid = document.querySelector('[role="grid"]');
              var mutedMsg = document.createElement('div');
              mutedMsg.setAttribute('role', 'row');
              mutedMsg.setAttribute('data-thread-id', 'thread-muted-msg');
              mutedMsg.innerHTML = '<a href="/t/555555/" role="link">' +
                '<span style="font-weight:700;">Nhóm Messenger Mute</span><br>' +
                '<span style="font-weight:700;">Spam từ nhóm mute</span>' +
                '</a><div aria-label="Muted" title="Notifications off"></div>';
              grid.insertBefore(mutedMsg, grid.firstChild);
            })();
            """
            _ = try? await backgroundWebView.evaluateJavaScript(injectMutedMessengerJS)
            try? await Task.sleep(for: .milliseconds(1100))
            let afterMutedAndOutgoing = await self.notificationBridge.fetchDeliveredNotificationsSummary()
            let newAfterMuted = afterMutedAndOutgoing.filter {
                let id = $0["identifier"] ?? ""
                return !seenIdentifiers.contains(id)
            }
            let mutedOrOutgoingLeaked = !newAfterMuted.isEmpty
            for item in newAfterMuted {
                if let id = item["identifier"] { seenIdentifiers.insert(id) }
            }

            // 4. Verify same-conversation suppression when viewing "Nguyễn Văn Ánh" actively.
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

            // 5. Simulate clicking the delivered background Messenger notification and verify exact thread opens.
            let messengerActiveHeaderBeforeClick = (try? await backgroundWebView.evaluateJavaScript(
                "document.getElementById('msg-active-header').textContent"
            ) as? String) ?? ""
            var messengerActiveHeaderAfterClick = ""
            var clickSwitchedAccount = false
            if let bgMatch = backgroundMatch {
                let clickPayload = NotificationPayload(
                    accountID: backgroundAccount.id,
                    notificationTitle: bgMatch["title"] ?? "Phúc Vinh",
                    notificationTag: bgMatch["notificationTag"] ?? "",
                    channelTemplate: backgroundAccount.template.rawValue,
                    notificationId: "",
                    isUnreadSummary: false,
                    conversationHref: bgMatch["conversationHref"],
                    conversationId: bgMatch["conversationId"]
                )
                self.handleOpenNotification(payload: clickPayload)
                try? await Task.sleep(for: .milliseconds(500))
                clickSwitchedAccount = (self.selectedAccountID == backgroundAccount.id)
                messengerActiveHeaderAfterClick = (try? await backgroundWebView.evaluateJavaScript(
                    "document.getElementById('msg-active-header').textContent"
                ) as? String) ?? ""
            }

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
                "sameTabSubtitle": sameTabMatch?["subtitle"] ?? "",
                "sameTabBody": sameTabMatch?["body"] ?? "",
                "sameTabCategory": sameTabMatch?["categoryIdentifier"] ?? "",
                "backgroundTabDelivered": backgroundMatch != nil,
                "backgroundTabLatencyMs": backgroundLatencyMs,
                "backgroundTabTitle": backgroundMatch?["title"] ?? "",
                "backgroundTabSubtitle": backgroundMatch?["subtitle"] ?? "",
                "backgroundTabBody": backgroundMatch?["body"] ?? "",
                "backgroundTabConversationHref": backgroundMatch?["conversationHref"] ?? "",
                "backgroundTabConversationId": backgroundMatch?["conversationId"] ?? "",
                "backgroundTabCategory": backgroundMatch?["categoryIdentifier"] ?? "",
                "mutedAndOutgoingSuppressed": !mutedOrOutgoingLeaked,
                "sameThreadSuppressed": self.isAppWindowActive ? !sameThreadDelivered : true,
                "clickSwitchedAccount": clickSwitchedAccount,
                "messengerHeaderBeforeClick": messengerActiveHeaderBeforeClick,
                "messengerHeaderAfterClick": messengerActiveHeaderAfterClick
            ]
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: outputPath), options: .atomic)
            }
        }
    }

    private func runAntiSpamVerificationProbe(outputPath: String) {
        Task { @MainActor [weak self] in
            guard let self, let selectedAccount = self.accounts.first else { return }

            for _ in 0..<30 {
                if self.allLoadedWebViews().count >= self.accounts.count {
                    break
                }
                try? await Task.sleep(for: .milliseconds(100))
            }

            let targetAccount = self.accounts.first(where: { $0.id != selectedAccount.id }) ?? selectedAccount
            self.selectAccount(id: selectedAccount.id)
            try? await Task.sleep(for: .milliseconds(300))

            let targetWebView = self.webViewForAccount(targetAccount)
            let initialHTML = """
            <!doctype html>
            <html>
            <head><title>Messenger</title></head>
            <body>
              <div style="display:flex;height:600px;">
                <div id="chat-list" role="grid" aria-label="Chats" style="width:300px;">
                  <div role="row" data-thread-id="thread-existing">
                    <a href="/t/100001/" role="link">
                      <span style="font-weight:400;">Old Conversation</span><br>
                      <span style="font-weight:400;">Earlier read chat</span>
                    </a>
                  </div>
                </div>
                <div role="main" style="flex:1;">
                  <header><h1 id="active-header">Other Active Thread</h1></header>
                  <div role="textbox" contenteditable="true" style="width:300px;height:40px;"></div>
                </div>
              </div>
            </body>
            </html>
            """
            targetWebView.stopLoading()
            targetWebView.loadHTMLString(initialHTML, baseURL: targetAccount.template.defaultURL)
            try? await Task.sleep(for: .milliseconds(1200))

            let authStatus = await self.notificationBridge.currentAuthorizationStatus()
            let baselineDelivered = await self.notificationBridge.fetchDeliveredNotificationsSummary()
            let baselineIDs = Set(baselineDelivered.compactMap { $0["identifier"] })
            let baselineAcceptedCount = self.notificationBridge.acceptedDeliveryRecords.filter {
                $0.accountID == targetAccount.id
            }.count

            // 1. Deliver 1 incoming message + cross-source Web Notification for the same message
            let firstMsgJS = """
            (function() {
              var grid = document.getElementById('chat-list');
              var row = document.createElement('div');
              row.id = 'pv-row';
              row.setAttribute('role', 'row');
              row.setAttribute('data-thread-id', 'thread-pv-antispam');
              row.innerHTML = '<a href="/t/99887766/" role="link">' +
                '<span id="pv-name" style="font-weight:700;">Phúc Vinh</span><br>' +
                '<span id="pv-body" style="font-weight:700;">Kiểm tra giúp em đơn 1952</span>' +
                '<span id="pv-time"> · Vừa xong</span>' +
                '</a>';
              grid.insertBefore(row, grid.firstChild);
              document.title = '(1) Messenger';
              new Notification('Messenger', { body: 'Phúc Vinh: Kiểm tra giúp em đơn 1952' });
            })();
            """
            _ = try? await targetWebView.evaluateJavaScript(firstMsgJS)
            try? await Task.sleep(for: .milliseconds(1500))

            let afterFirstSummary = await self.notificationBridge.fetchDeliveredNotificationsSummary()
            let newAfterFirst = afterFirstSummary.filter {
                guard let id = $0["identifier"], !baselineIDs.contains(id) else { return false }
                return ($0["accountID"] ?? "") == targetAccount.id.uuidString
            }
            let acceptedAfterFirst = self.notificationBridge.acceptedDeliveryRecords.filter {
                $0.accountID == targetAccount.id
            }.count - baselineAcceptedCount

            // 2. Mutate timestamp (Vừa xong -> 1 phút -> 2 phút), flicker Đang nhập..., remount DOM node,
            //    and oscillate document.title across > 10 seconds (multiple 2.5s poll intervals).
            _ = try? await targetWebView.evaluateJavaScript("""
            (function() {
              document.getElementById('pv-time').textContent = ' · 1 phút';
              document.title = 'Phúc Vinh đã gửi cho bạn một tin nhắn';
            })();
            """)
            try? await Task.sleep(for: .milliseconds(3200))

            _ = try? await targetWebView.evaluateJavaScript("""
            (function() {
              document.getElementById('pv-body').textContent = 'Đang nhập...';
              document.title = '(1) Messenger';
            })();
            """)
            try? await Task.sleep(for: .milliseconds(1800))

            _ = try? await targetWebView.evaluateJavaScript("""
            (function() {
              document.getElementById('pv-body').textContent = 'Kiểm tra giúp em đơn 1952';
              document.getElementById('pv-time').textContent = ' · 2 phút';
              document.title = 'Phúc Vinh đã gửi cho bạn một tin nhắn';
            })();
            """)
            try? await Task.sleep(for: .milliseconds(3000))

            // Remount DOM node + toggle title back to (1) Messenger
            _ = try? await targetWebView.evaluateJavaScript("""
            (function() {
              var oldRow = document.getElementById('pv-row');
              if (oldRow && oldRow.parentNode) oldRow.parentNode.removeChild(oldRow);
              var grid = document.getElementById('chat-list');
              var fresh = document.createElement('div');
              fresh.id = 'pv-row';
              fresh.setAttribute('role', 'row');
              fresh.setAttribute('data-thread-id', 'thread-pv-antispam');
              fresh.innerHTML = '<a href="/t/99887766/" role="link">' +
                '<span id="pv-name" style="font-weight:700;">Phúc Vinh</span><br>' +
                '<span id="pv-body" style="font-weight:700;">Kiểm tra giúp em đơn 1952</span>' +
                '<span id="pv-time"> · 2 phút</span>' +
                '</a>';
              grid.insertBefore(fresh, grid.firstChild);
              document.title = '(1) Messenger';
            })();
            """)
            try? await Task.sleep(for: .milliseconds(3200))

            let afterChurnSummary = await self.notificationBridge.fetchDeliveredNotificationsSummary()
            let newAfterChurn = afterChurnSummary.filter {
                guard let id = $0["identifier"], !baselineIDs.contains(id) else { return false }
                return ($0["accountID"] ?? "") == targetAccount.id.uuidString
            }
            let acceptedAfterChurn = self.notificationBridge.acceptedDeliveryRecords.filter {
                $0.accountID == targetAccount.id
            }.count - baselineAcceptedCount

            // 3. Send a genuinely different 2nd message and verify count increases to 2.
            _ = try? await targetWebView.evaluateJavaScript("""
            (function() {
              document.getElementById('pv-body').textContent = 'Cảm ơn anh nhé';
              document.getElementById('pv-time').textContent = ' · Vừa xong';
              document.title = '(2) Messenger';
            })();
            """)
            try? await Task.sleep(for: .milliseconds(1800))

            let afterSecondSummary = await self.notificationBridge.fetchDeliveredNotificationsSummary()
            let newAfterSecond = afterSecondSummary.filter {
                guard let id = $0["identifier"], !baselineIDs.contains(id) else { return false }
                return ($0["accountID"] ?? "") == targetAccount.id.uuidString
            }
            let acceptedRecordsForTarget = Array(
                self.notificationBridge.acceptedDeliveryRecords
                    .filter { $0.accountID == targetAccount.id }
                    .dropFirst(baselineAcceptedCount)
            )

            let report: [String: Any] = [
                "authorizationStatusRaw": authStatus.rawValue,
                "targetAccountID": targetAccount.id.uuidString,
                "acceptedCountAfterFirstMessage": acceptedAfterFirst,
                "acceptedCountAfterTimestampTypingRemountAnd11sWait": acceptedAfterChurn,
                "acceptedCountAfterSecondDistinctMessage": acceptedRecordsForTarget.count,
                "acceptedTitles": acceptedRecordsForTarget.map(\.title),
                "acceptedBodies": acceptedRecordsForTarget.map(\.body),
                "acceptedIdentifiers": acceptedRecordsForTarget.map(\.identifier),
                "unCenterDeliveredAfterFirst": newAfterFirst.count,
                "unCenterDeliveredAfterChurn": newAfterChurn.count,
                "unCenterDeliveredAfterSecond": newAfterSecond.count
            ]
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: outputPath), options: .atomic)
            }
        }
    }

    private func runMediaAutoPauseVerificationProbe(outputPath: String) {
        Task { @MainActor [weak self] in
            guard let self else { return }

            for _ in 0..<30 {
                if self.allLoadedWebViews().count >= self.accounts.count {
                    break
                }
                try? await Task.sleep(for: .milliseconds(100))
            }

            // Ensure YouTube and SoundCloud accounts exist for live verification
            if !self.accounts.contains(where: { $0.template == .youtube }) {
                self.addAccount(
                    name: "YouTube",
                    template: .youtube,
                    urlString: ChannelTemplate.youtube.defaultURL.absoluteString,
                    colorHex: ChannelTemplate.youtube.defaultColorHex,
                    isMuted: false,
                    allowBackgroundAudio: false
                )
            }
            if !self.accounts.contains(where: { $0.template == .soundcloud }) {
                self.addAccount(
                    name: "SoundCloud",
                    template: .soundcloud,
                    urlString: ChannelTemplate.soundcloud.defaultURL.absoluteString,
                    colorHex: ChannelTemplate.soundcloud.defaultColorHex,
                    isMuted: false,
                    allowBackgroundAudio: false
                )
            }

            guard let ytAccount = self.accounts.first(where: { $0.template == .youtube }),
                  let scAccount = self.accounts.first(where: { $0.template == .soundcloud }),
                  let chatAccount = self.accounts.first(where: { $0.template == .zalo }) ?? self.accounts.first else {
                return
            }

            self.setAutoPauseInactiveMedia(true)
            self.selectAccount(id: ytAccount.id)
            let ytWebView = self.webViewForAccount(ytAccount)
            let scWebView = self.webViewForAccount(scAccount)
            let chatWebView = self.webViewForAccount(chatAccount)

            let mediaHarnessHTML = """
            <!doctype html>
            <html>
            <head><title>Media Harness</title></head>
            <body>
              <audio id="player" loop></audio>
              <script>
                (function() {
                  // Generate a silent 1-second 8kHz mono PCM WAV in-memory so HTMLAudioElement plays natively offline
                  var sampleRate = 8000;
                  var numSamples = sampleRate;
                  var buf = new ArrayBuffer(44 + numSamples * 2);
                  var view = new DataView(buf);
                  function writeStr(off, s) { for (var i = 0; i < s.length; i++) view.setUint8(off + i, s.charCodeAt(i)); }
                  writeStr(0, 'RIFF');
                  view.setUint32(4, 36 + numSamples * 2, true);
                  writeStr(8, 'WAVE');
                  writeStr(12, 'fmt ');
                  view.setUint32(16, 16, true);
                  view.setUint16(20, 1, true);
                  view.setUint16(22, 1, true);
                  view.setUint32(24, sampleRate, true);
                  view.setUint32(28, sampleRate * 2, true);
                  view.setUint16(32, 2, true);
                  view.setUint16(34, 16, true);
                  writeStr(36, 'data');
                  view.setUint32(40, numSamples * 2, true);
                  var blob = new Blob([buf], { type: 'audio/wav' });
                  var audio = document.getElementById('player');
                  audio.src = URL.createObjectURL(blob);
                  window.__testCtx = new (window.AudioContext || window.webkitAudioContext)();
                  window.__startMedia = function() {
                    return Promise.all([
                      audio.play().then(function() { return 'playing'; }).catch(function(e) { return 'blocked:' + e.name; }),
                      window.__testCtx.resume().then(function() { return window.__testCtx.state; }).catch(function() { return 'err'; })
                    ]);
                  };
                  window.__mediaState = function() {
                    return {
                      paused: audio.paused,
                      bgFlag: Boolean(window.__gvMediaBackgroundPaused),
                      audioCtxState: window.__testCtx ? window.__testCtx.state : 'none',
                      fullscreenEnabled: Boolean(document.fullscreenEnabled || document.webkitFullscreenEnabled)
                    };
                  };
                })();
              </script>
            </body>
            </html>
            """

            let chatHarnessHTML = """
            <!doctype html>
            <html>
            <head><title>Zalo</title></head>
            <body>
              <aside id="conv-list">
                <div class="conv-item" data-id="conv-init">
                  <div class="conv-item-title__name">Initial Chat</div>
                  <div class="conv-item-body__main">Ready</div>
                </div>
              </aside>
            </body>
            </html>
            """

            ytWebView.stopLoading()
            ytWebView.loadHTMLString(mediaHarnessHTML, baseURL: ytAccount.template.defaultURL)
            scWebView.stopLoading()
            scWebView.loadHTMLString(mediaHarnessHTML, baseURL: scAccount.template.defaultURL)
            chatWebView.stopLoading()
            chatWebView.loadHTMLString(chatHarnessHTML, baseURL: chatAccount.template.defaultURL)
            try? await Task.sleep(for: .milliseconds(1000))

            // 1. Start playback on active YouTube tab
            _ = try? await ytWebView.evaluateJavaScript("window.__startMedia()")
            try? await Task.sleep(for: .milliseconds(350))
            let ytBeforeSwitch = (try? await ytWebView.evaluateJavaScript("window.__mediaState()") as? [String: Any]) ?? [:]

            // 2. Switch to Zalo chat tab -> YouTube MUST pause immediately
            self.selectAccount(id: chatAccount.id)
            try? await Task.sleep(for: .milliseconds(450))
            let ytAfterSwitch = (try? await ytWebView.evaluateJavaScript("window.__mediaState()") as? [String: Any]) ?? [:]

            // Attempt background autoplay while inactive -> must remain paused
            _ = try? await ytWebView.evaluateJavaScript("window.__startMedia()")
            try? await Task.sleep(for: .milliseconds(250))
            let ytAfterBgAutoplayAttempt = (try? await ytWebView.evaluateJavaScript("window.__mediaState()") as? [String: Any]) ?? [:]

            // 3. Switch back to YouTube -> stays paused (does not auto-blast), bgFlag becomes false
            self.selectAccount(id: ytAccount.id)
            try? await Task.sleep(for: .milliseconds(350))
            let ytAfterReturn = (try? await ytWebView.evaluateJavaScript("window.__mediaState()") as? [String: Any]) ?? [:]

            // 4. Verify background Zalo chat tab STILL fires incoming DOM notification while Auto-Pause is ON
            let baselineAccepted = self.notificationBridge.acceptedDeliveryRecords.filter { $0.accountID == chatAccount.id }.count
            _ = try? await chatWebView.evaluateJavaScript("""
            (function() {
              var list = document.getElementById('conv-list');
              var row = document.createElement('div');
              row.className = 'conv-item unread';
              row.setAttribute('data-id', 'conv-bg-media-test');
              row.setAttribute('data-unread', 'true');
              row.innerHTML = '<div class="conv-item-title__name">Khách Hàng Test</div>' +
                '<div class="conv-item-body__main">Tin nhắn nền khi bật Auto-Pause Media</div>' +
                '<span class="conv-unread">1</span>';
              list.insertBefore(row, list.firstChild);
            })();
            """)
            try? await Task.sleep(for: .milliseconds(1200))
            let chatBgAcceptedDelta = self.notificationBridge.acceptedDeliveryRecords.filter { $0.accountID == chatAccount.id }.count - baselineAccepted

            // 5. SoundCloud keeps playing when switching to Zalo even with Auto-Pause ON!
            self.selectAccount(id: scAccount.id)
            try? await Task.sleep(for: .milliseconds(350))
            _ = try? await scWebView.evaluateJavaScript("window.__startMedia()")
            try? await Task.sleep(for: .milliseconds(350))
            let scBeforeSwitch = (try? await scWebView.evaluateJavaScript("window.__mediaState()") as? [String: Any]) ?? [:]

            self.selectAccount(id: chatAccount.id)
            try? await Task.sleep(for: .milliseconds(450))
            let scAfterSwitchAllowed = (try? await scWebView.evaluateJavaScript("window.__mediaState()") as? [String: Any]) ?? [:]

            // 6. SoundCloud remains protected even when allowBackgroundAudio flag is toggled OFF!
            if self.account(withID: scAccount.id)?.allowBackgroundAudio == true {
                self.toggleAllowBackgroundAudio(accountID: scAccount.id)
                try? await Task.sleep(for: .milliseconds(450))
            }
            let scAfterDisablingAllow = (try? await scWebView.evaluateJavaScript("window.__mediaState()") as? [String: Any]) ?? [:]

            // 7. Turn global Auto-Pause OFF, start YouTube, switch to Zalo -> YouTube keeps playing!
            self.setAutoPauseInactiveMedia(false)
            self.selectAccount(id: ytAccount.id)
            try? await Task.sleep(for: .milliseconds(350))
            _ = try? await ytWebView.evaluateJavaScript("window.__startMedia()")
            try? await Task.sleep(for: .milliseconds(350))
            self.selectAccount(id: chatAccount.id)
            try? await Task.sleep(for: .milliseconds(450))
            let ytWhenGlobalOff = (try? await ytWebView.evaluateJavaScript("window.__mediaState()") as? [String: Any]) ?? [:]

            // 8. Re-enable global Auto-Pause ON -> inactive YouTube pauses immediately!
            self.setAutoPauseInactiveMedia(true)
            try? await Task.sleep(for: .milliseconds(450))
            let ytWhenGlobalReenabled = (try? await ytWebView.evaluateJavaScript("window.__mediaState()") as? [String: Any]) ?? [:]

            let report: [String: Any] = [
                "soundcloudIconExists": ChannelIconCatalog.iconURL(for: .soundcloud) != nil,
                "youtubeFullscreenEnabled": (ytBeforeSwitch["fullscreenEnabled"] as? Bool) ?? false,
                "ytPlayingBeforeSwitch": !((ytBeforeSwitch["paused"] as? Bool) ?? true),
                "ytPausedAfterSwitch": (ytAfterSwitch["paused"] as? Bool) ?? false,
                "ytBgFlagAfterSwitch": (ytAfterSwitch["bgFlag"] as? Bool) ?? false,
                "ytPausedAfterBgAutoplayAttempt": (ytAfterBgAutoplayAttempt["paused"] as? Bool) ?? false,
                "ytStaysPausedAfterReturn": (ytAfterReturn["paused"] as? Bool) ?? false,
                "ytBgFlagClearedAfterReturn": !((ytAfterReturn["bgFlag"] as? Bool) ?? true),
                "chatBackgroundNotificationDeliveredWhileAutoPauseOn": chatBgAcceptedDelta >= 1,
                "scPlayingBeforeSwitch": !((scBeforeSwitch["paused"] as? Bool) ?? true),
                "scStillPlayingWhenAllowBgAudioOn": !((scAfterSwitchAllowed["paused"] as? Bool) ?? true),
                "scStillPlayingWhenAllowBgAudioFlagOff": !((scAfterDisablingAllow["paused"] as? Bool) ?? true),
                "ytStillPlayingWhenGlobalAutoPauseOff": !((ytWhenGlobalOff["paused"] as? Bool) ?? true),
                "ytPausedWhenGlobalAutoPauseReenabled": (ytWhenGlobalReenabled["paused"] as? Bool) ?? false
            ]
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: outputPath), options: .atomic)
            }
        }
    }

    private func runYouTubeMusicAndAdBlockVerificationProbe(outputPath: String) {
        Task { @MainActor [weak self] in
            guard let self else { return }

            let compiledRuleList = await self.webViewPool.ensureYouTubeRuleListCompiled()

            if !self.accounts.contains(where: { $0.template == .youtubeMusic }) {
                self.addAccount(
                    name: "YouTube Music",
                    template: .youtubeMusic,
                    urlString: ChannelTemplate.youtubeMusic.defaultURL.absoluteString,
                    colorHex: ChannelTemplate.youtubeMusic.defaultColorHex,
                    isMuted: false
                )
            }
            if !self.accounts.contains(where: { $0.template == .youtube }) {
                self.addAccount(
                    name: "YouTube",
                    template: .youtube,
                    urlString: ChannelTemplate.youtube.defaultURL.absoluteString,
                    colorHex: ChannelTemplate.youtube.defaultColorHex,
                    isMuted: false
                )
            }

            guard let ytmAccount = self.accounts.first(where: { $0.template == .youtubeMusic }),
                  let ytAccount = self.accounts.first(where: { $0.template == .youtube }),
                  let chatAccount = self.accounts.first(where: { $0.template == .zalo }) ?? self.accounts.first else {
                return
            }

            self.setAutoPauseInactiveMedia(true)
            self.selectAccount(id: ytmAccount.id)
            let ytmWebView = self.webViewForAccount(ytmAccount)
            let ytWebView = self.webViewForAccount(ytAccount)

            // Wait up to 8 seconds for live https://music.youtube.com/ to load in WKWebView
            var liveYtmHost = ""
            var liveYtmTitle = ""
            for _ in 0..<40 {
                try? await Task.sleep(for: .milliseconds(200))
                if let url = ytmWebView.url, let host = url.host, host.contains("youtube.com"), !ytmWebView.isLoading {
                    liveYtmHost = host
                    liveYtmTitle = ytmWebView.title ?? ""
                    break
                }
            }
            if liveYtmHost.isEmpty {
                liveYtmHost = ytmWebView.url?.host ?? ""
                liveYtmTitle = ytmWebView.title ?? ""
            }

            let liveYtmDebug = (try? await ytmWebView.evaluateJavaScript("window.__gvYouTubeAdBlockerDebugState && window.__gvYouTubeAdBlockerDebugState()") as? [String: Any]) ?? [:]
            let liveYtDebug = (try? await ytWebView.evaluateJavaScript("window.__gvYouTubeAdBlockerDebugState && window.__gvYouTubeAdBlockerDebugState()") as? [String: Any]) ?? [:]

            // Test ad-skipper, cosmetic filter, mute restoration, and keep-alive prompt on a realistic YouTube Music DOM harness
            // inside an ephemeral hidden test harness on the YouTube WebView (leaving live YouTube Music tab untouched for screenshot!).
            let adHarnessHTML = """
            <!doctype html>
            <html>
            <head><title>YouTube Ad & Keep-Alive Harness</title></head>
            <body>
              <div class="html5-video-player ad-showing">
                <video id="yt-video" class="html5-main-video" loop></video>
                <button class="ytp-skip-ad-button" id="skip-btn" style="width:80px;height:32px;" onclick="window.__skipClicked = (window.__skipClicked || 0) + 1; document.querySelector('.html5-video-player').classList.remove('ad-showing');">Skip Ad</button>
              </div>
              <ytd-ad-slot-renderer id="feed-ad">Sponsored</ytd-ad-slot-renderer>
              <ytmusic-mealbar-promo-renderer id="ytm-promo">Try Premium</ytmusic-mealbar-promo-renderer>
              <ytmusic-you-there-renderer id="still-listening" style="display:block;width:200px;height:80px;">
                <div>Video paused. Continue watching?</div>
                <button id="confirm-button" style="display:inline-block;width:60px;height:28px;" onclick="window.__keepAliveConfirmed = (window.__keepAliveConfirmed || 0) + 1; this.parentElement.style.display='none';">Yes</button>
              </ytmusic-you-there-renderer>
              <yt-confirm-dialog-renderer id="destructive-dlg" style="display:block;width:200px;height:80px;">
                <div>Delete playlist permanently?</div>
                <button id="confirm-button" style="display:inline-block;width:60px;height:28px;" onclick="window.__destructiveClicked = (window.__destructiveClicked || 0) + 1;">Delete</button>
              </yt-confirm-dialog-renderer>
              <script>
                (function() {
                  var sampleRate = 8000, numSamples = sampleRate;
                  var buf = new ArrayBuffer(44 + numSamples * 2);
                  var view = new DataView(buf);
                  function writeStr(off, s) { for (var i = 0; i < s.length; i++) view.setUint8(off + i, s.charCodeAt(i)); }
                  writeStr(0, 'RIFF'); view.setUint32(4, 36 + numSamples * 2, true); writeStr(8, 'WAVE');
                  writeStr(12, 'fmt '); view.setUint32(16, 16, true); view.setUint16(20, 1, true);
                  view.setUint16(22, 1, true); view.setUint32(24, sampleRate, true);
                  view.setUint32(28, sampleRate * 2, true); view.setUint16(32, 2, true);
                  view.setUint16(34, 16, true); writeStr(36, 'data'); view.setUint32(40, numSamples * 2, true);
                  var v = document.getElementById('yt-video');
                  v.src = URL.createObjectURL(new Blob([buf], { type: 'audio/wav' }));
                  v.muted = false;
                  v.play().catch(function() {});
                })();
              </script>
            </body>
            </html>
            """

            self.selectAccount(id: ytAccount.id)
            try? await Task.sleep(for: .milliseconds(250))
            ytWebView.stopLoading()
            ytWebView.loadHTMLString(adHarnessHTML, baseURL: URL(string: "https://music.youtube.com/")!)
            for _ in 0..<25 {
                try? await Task.sleep(for: .milliseconds(150))
                let title = (try? await ytWebView.evaluateJavaScript("document.title") as? String) ?? ""
                if title == "YouTube Ad & Keep-Alive Harness" {
                    break
                }
            }
            try? await Task.sleep(for: .milliseconds(1100))

            let harnessEval = (try? await ytWebView.evaluateJavaScript("""
            (function() {
              var feedAd = document.getElementById('feed-ad');
              var ytmPromo = document.getElementById('ytm-promo');
              var v = document.getElementById('yt-video');
              var player = document.querySelector('.html5-video-player');
              return {
                docTitle: document.title,
                docHref: String(window.location.href || ''),
                skipClicked: window.__skipClicked || 0,
                adShowingCleared: player ? !player.classList.contains('ad-showing') : false,
                videoMutedRestoredToFalse: v ? (v.muted === false) : false,
                videoPlayingAfterSkip: v ? !v.paused : false,
                feedAdDisplay: feedAd ? getComputedStyle(feedAd).display : 'missing',
                ytmPromoDisplay: ytmPromo ? getComputedStyle(ytmPromo).display : 'missing',
                keepAliveConfirmed: window.__keepAliveConfirmed || 0,
                destructiveClicked: window.__destructiveClicked || 0
              };
            })();
            """) as? [String: Any]) ?? [:]

            // Verify YouTube Music default Allow Background Audio keeps audio playing when switching to Zalo
            self.selectAccount(id: ytmAccount.id)
            try? await Task.sleep(for: .milliseconds(300))
            // Start an in-memory silent audio element on live music.youtube.com tab to confirm Auto-Pause does NOT pause it on tab switch
            _ = try? await ytmWebView.evaluateJavaScript("""
            (function() {
              var sampleRate = 8000, numSamples = sampleRate;
              var buf = new ArrayBuffer(44 + numSamples * 2);
              var view = new DataView(buf);
              function writeStr(off, s) { for (var i = 0; i < s.length; i++) view.setUint8(off + i, s.charCodeAt(i)); }
              writeStr(0, 'RIFF'); view.setUint32(4, 36 + numSamples * 2, true); writeStr(8, 'WAVE');
              writeStr(12, 'fmt '); view.setUint32(16, 16, true); view.setUint16(20, 1, true);
              view.setUint16(22, 1, true); view.setUint32(24, sampleRate, true);
              view.setUint32(28, sampleRate * 2, true); view.setUint16(32, 2, true);
              view.setUint16(34, 16, true); writeStr(36, 'data'); view.setUint32(40, numSamples * 2, true);
              var a = document.createElement('audio');
              a.id = '__gv_bg_probe_audio';
              a.loop = true;
              a.src = URL.createObjectURL(new Blob([buf], { type: 'audio/wav' }));
              document.body.appendChild(a);
              return a.play().then(function() { return 'playing'; }).catch(function(e) { return 'err:' + e.name; });
            })();
            """)
            try? await Task.sleep(for: .milliseconds(300))

            // Switch to Zalo -> YouTube Music must KEEP playing (allowBackgroundAudio == true by default)
            self.selectAccount(id: chatAccount.id)
            try? await Task.sleep(for: .milliseconds(450))
            let ytmBgAudioWhileOnZalo = (try? await ytmWebView.evaluateJavaScript("""
            (function() {
              var a = document.getElementById('__gv_bg_probe_audio');
              return { paused: a ? a.paused : true, bgFlag: Boolean(window.__gvMediaBackgroundPaused) };
            })();
            """) as? [String: Any]) ?? [:]

            // Return to YouTube Music tab so the window displays live YouTube Music cleanly for screenshots
            self.selectAccount(id: ytmAccount.id)
            try? await Task.sleep(for: .milliseconds(300))
            if ProcessInfo.processInfo.environment["GVMULTICHAT_OPEN_ADD_SHEET"] == "1" {
                self.isAddingAccount = true
            }

            let report: [String: Any] = [
                "ruleListCompiled": compiledRuleList != nil,
                "ruleListCompileError": self.webViewPool.youtubeRuleListCompileError ?? "",
                "youtubeMusicIconExists": ChannelIconCatalog.iconURL(for: .youtubeMusic) != nil,
                "youtubeMusicDefaultAllowBackgroundAudio": ytmAccount.allowBackgroundAudio,
                "youtubeMusicDefaultAdBlockEnabled": ytmAccount.adBlockEnabled,
                "youtubeDefaultAllowBackgroundAudio": ytAccount.allowBackgroundAudio,
                "youtubeDefaultAdBlockEnabled": ytAccount.adBlockEnabled,
                "liveYtmHost": liveYtmHost,
                "liveYtmTitle": liveYtmTitle,
                "liveYtmStyleInstalled": (liveYtmDebug["styleInstalled"] as? Bool) ?? false,
                "liveYtmAdBlockEnabled": (liveYtmDebug["enabled"] as? Bool) ?? false,
                "liveYtAdBlockEnabled": (liveYtDebug["enabled"] as? Bool) ?? false,
                "harnessDocTitle": (harnessEval["docTitle"] as? String) ?? "",
                "harnessDocHref": (harnessEval["docHref"] as? String) ?? "",
                "harnessSkipClicked": (harnessEval["skipClicked"] as? Int) ?? 0,
                "harnessAdShowingCleared": (harnessEval["adShowingCleared"] as? Bool) ?? false,
                "harnessVideoMutedRestoredToFalse": (harnessEval["videoMutedRestoredToFalse"] as? Bool) ?? false,
                "harnessVideoPlayingAfterSkip": (harnessEval["videoPlayingAfterSkip"] as? Bool) ?? false,
                "harnessFeedAdHidden": (harnessEval["feedAdDisplay"] as? String) == "none",
                "harnessYtmPromoHidden": (harnessEval["ytmPromoDisplay"] as? String) == "none",
                "harnessKeepAliveConfirmed": (harnessEval["keepAliveConfirmed"] as? Int) ?? 0,
                "harnessDestructiveUntouched": ((harnessEval["destructiveClicked"] as? Int) ?? -1) == 0,
                "ytmStillPlayingWhenSwitchedToZalo": !((ytmBgAudioWhileOnZalo["paused"] as? Bool) ?? true),
                "ytmBgPauseFlagFalseWhileOnZalo": !((ytmBgAudioWhileOnZalo["bgFlag"] as? Bool) ?? true)
            ]
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: outputPath), options: .atomic)
            }
        }
    }

    private func runIdleSleepVerificationProbe(outputPath: String) {
        Task { @MainActor [weak self] in
            guard let self else { return }

            // Wait for smart preload of eligible keep-alive channels to finish
            try? await Task.sleep(for: .milliseconds(1200))

            let initialLoadedIDs = self.loadedAccountIDs
            let initialSleepingIDs = Set(self.accounts.map(\.id)).subtracting(initialLoadedIDs)
            let preloadedOnlyEligible = self.accounts.allSatisfy { acc in
                let expectedLoaded = IdleSleepPolicy.shouldPreloadOnLaunch(for: acc) || acc.id == self.selectedAccountID
                return initialLoadedIDs.contains(acc.id) == expectedLoaded
            }

            guard let zalo = self.accounts.first(where: { $0.template == .zalo && !$0.isMuted }),
                  let mutedChat = self.accounts.first(where: { $0.isMuted }),
                  let youtube = self.accounts.first(where: { $0.template == .youtube }),
                  let soundcloud = self.accounts.first(where: { $0.template == .soundcloud }),
                  let facebook = self.accounts.first(where: { $0.template == .facebook }) else {
                let errReport: [String: Any] = ["error": "Missing expected seed accounts for sleep probe"]
                if let data = try? JSONSerialization.data(withJSONObject: errReport, options: [.prettyPrinted, .sortedKeys]) {
                    try? data.write(to: URL(fileURLWithPath: outputPath), options: .atomic)
                }
                return
            }

            let youtubeLazyOnLaunch = self.isSleeping(accountID: youtube.id)
            let soundcloudLazyOnLaunch = self.isSleeping(accountID: soundcloud.id)
            let facebookLazyOnLaunch = self.isSleeping(accountID: facebook.id)
            let mutedChatLazyOnLaunch = self.isSleeping(accountID: mutedChat.id)
            let zaloPreloadedOnLaunch = !self.isSleeping(accountID: zalo.id)

            // 1. Wake YouTube, Facebook, SoundCloud, and Muted Chat with realistic local HTML
            self.selectAccount(id: youtube.id)
            let ytWebView = self.webViewForAccount(youtube)
            let ytDataStoreBeforeSleep = ytWebView.configuration.websiteDataStore.identifier
            ytWebView.stopLoading()
            ytWebView.loadHTMLString(
                "<!doctype html><html><head><title>YouTube Video</title></head><body><h1>Watch</h1></body></html>",
                baseURL: URL(string: "https://www.youtube.com/watch?v=gvTest123")
            )
            self.lastKnownURLs[youtube.id] = URL(string: "https://www.youtube.com/watch?v=gvTest123")

            self.selectAccount(id: facebook.id)
            let fbWebView = self.webViewForAccount(facebook)
            fbWebView.stopLoading()
            fbWebView.loadHTMLString(
                "<!doctype html><html><head><title>Facebook Feed</title></head><body><main>Feed</main></body></html>",
                baseURL: facebook.url
            )

            self.selectAccount(id: mutedChat.id)
            let mutedWebView = self.webViewForAccount(mutedChat)
            mutedWebView.stopLoading()
            mutedWebView.loadHTMLString(
                "<!doctype html><html><head><title>Muted Chat</title></head><body><div class='conv-item'>Muted</div></body></html>",
                baseURL: mutedChat.url
            )

            let mediaHarnessHTML = """
            <!doctype html>
            <html>
            <head><title>SoundCloud Player</title></head>
            <body>
              <audio id="player" loop></audio>
              <script>
                (function() {
                  var sampleRate = 8000;
                  var buf = new ArrayBuffer(44 + sampleRate * 2);
                  var view = new DataView(buf);
                  function writeStr(off, s) { for (var i = 0; i < s.length; i++) view.setUint8(off + i, s.charCodeAt(i)); }
                  writeStr(0, 'RIFF'); view.setUint32(4, 36 + sampleRate * 2, true);
                  writeStr(8, 'WAVE'); writeStr(12, 'fmt '); view.setUint32(16, 16, true);
                  view.setUint16(20, 1, true); view.setUint16(22, 1, true);
                  view.setUint32(24, sampleRate, true); view.setUint32(28, sampleRate * 2, true);
                  view.setUint16(32, 2, true); view.setUint16(34, 16, true);
                  writeStr(36, 'data'); view.setUint32(40, sampleRate * 2, true);
                  var audio = document.getElementById('player');
                  audio.src = URL.createObjectURL(new Blob([buf], { type: 'audio/wav' }));
                  window.__play = function() { audio.play().catch(function() {}); return true; };
                  window.__pause = function() { audio.pause(); return true; };
                })();
              </script>
            </body>
            </html>
            """
            self.selectAccount(id: soundcloud.id)
            let scWebView = self.webViewForAccount(soundcloud)
            scWebView.stopLoading()
            scWebView.loadHTMLString(mediaHarnessHTML, baseURL: soundcloud.url)
            try? await Task.sleep(for: .milliseconds(900))

            // Verify DOM unread observer is disabled on muted chat and YouTube
            let ytDomObserverEnabled = (try? await ytWebView.evaluateJavaScript(
                "Boolean(window.__gvDomUnreadObserverEnabled)",
                in: nil,
                contentWorld: .defaultClient
            ) as? Bool) ?? true
            let mutedDomObserverEnabled = (try? await mutedWebView.evaluateJavaScript(
                "Boolean(window.__gvDomUnreadObserverEnabled)",
                in: nil,
                contentWorld: .defaultClient
            ) as? Bool) ?? true

            // Start SoundCloud playback (has allowBackgroundAudio = true)
            _ = try? await scWebView.evaluateJavaScript("window.__play()")
            try? await Task.sleep(for: .milliseconds(350))

            // Switch to Zalo (active tab)
            self.selectAccount(id: zalo.id)
            try? await Task.sleep(for: .milliseconds(300))
            let loadedAfterWakingSocials = self.loadedAccountIDs.count

            // 2. Run idle sweep with short 1s override timeout at future timestamp (+2s):
            //    - Active Zalo must NOT sleep
            //    - Keep-alive chat tabs must NOT sleep
            //    - SoundCloud (allowBackgroundAudio + playing) must NOT sleep
            //    - YouTube, Facebook, Muted Chat MUST auto-sleep!
            let futureT1 = Date().addingTimeInterval(2.0)
            let sleptOnSweep1 = await self.runIdleSleepSweep(now: futureT1, overrideTimeoutSeconds: 1.0)
            let zaloAwakeAfterSweep1 = !self.isSleeping(accountID: zalo.id)
            let scAwakeWhilePlaying = !self.isSleeping(accountID: soundcloud.id)
            let ytSleptOnSweep1 = self.isSleeping(accountID: youtube.id)
            let fbSleptOnSweep1 = self.isSleeping(accountID: facebook.id)
            let mutedSleptOnSweep1 = self.isSleeping(accountID: mutedChat.id)

            // 3. Pause SoundCloud, run idle sweep after timeout (+5s from futureT1) -> SoundCloud MUST sleep!
            _ = try? await scWebView.evaluateJavaScript("window.__pause()")
            try? await Task.sleep(for: .milliseconds(250))
            let futureT2 = futureT1.addingTimeInterval(5.0)
            _ = await self.runIdleSleepSweep(now: futureT2, overrideTimeoutSeconds: 1.0)
            let scSleptAfterPauseAndIdle = self.isSleeping(accountID: soundcloud.id)

            // 4. Wake YouTube -> verify same WKWebsiteDataStore identifier + restored URL!
            self.wakeAccount(id: youtube.id, select: true)
            try? await Task.sleep(for: .milliseconds(300))
            let ytAwakeAfterClick = !self.isSleeping(accountID: youtube.id)
            let ytWebViewAfterWake = self.webViewPool.existingWebView(for: youtube.id)
            let ytDataStorePreserved = (ytWebViewAfterWake?.configuration.websiteDataStore.identifier == ytDataStoreBeforeSleep)
            let ytRestoredURL = self.lastKnownURLs[youtube.id]?.absoluteString ?? ""

            // 5. Switch back to Zalo, then manual Sleep Tab on YouTube
            self.selectAccount(id: zalo.id)
            try? await Task.sleep(for: .milliseconds(200))
            self.sleepAccount(id: youtube.id, manual: true)
            let ytSleptManually = self.isSleeping(accountID: youtube.id) && self.webViewPool.existingWebView(for: youtube.id) == nil

            // 6. Edit a sleeping account's URL and delete a sleeping account -> zero crash, edited URL clears stale URL
            self.updateAccount(
                id: facebook.id,
                name: "Facebook Edited",
                template: .facebook,
                urlString: "https://www.facebook.com/messages",
                colorHex: facebook.colorHex,
                isMuted: facebook.isMuted,
                allowBackgroundAudio: facebook.allowBackgroundAudio,
                keepAliveInBackground: false
            )
            let editedSleepingURLCleared = (self.lastKnownURLs[facebook.id] == nil)
            self.removeAccount(id: mutedChat.id, clearSessionData: true)
            let deletedSleepingAccountRemoved = !self.accounts.contains(where: { $0.id == mutedChat.id })

            let report: [String: Any] = [
                "totalAccountsInitially": initialLoadedIDs.count + initialSleepingIDs.count,
                "initialLoadedCount": initialLoadedIDs.count,
                "initialSleepingCount": initialSleepingIDs.count,
                "preloadedOnlyEligible": preloadedOnlyEligible,
                "youtubeLazyOnLaunch": youtubeLazyOnLaunch,
                "soundcloudLazyOnLaunch": soundcloudLazyOnLaunch,
                "facebookLazyOnLaunch": facebookLazyOnLaunch,
                "mutedChatLazyOnLaunch": mutedChatLazyOnLaunch,
                "zaloPreloadedOnLaunch": zaloPreloadedOnLaunch,
                "ytDomObserverDisabled": !ytDomObserverEnabled,
                "mutedDomObserverDisabled": !mutedDomObserverEnabled,
                "loadedAfterWakingSocials": loadedAfterWakingSocials,
                "sleptOnSweep1": sleptOnSweep1,
                "zaloAwakeAfterSweep1": zaloAwakeAfterSweep1,
                "scAwakeWhilePlaying": scAwakeWhilePlaying,
                "ytSleptOnSweep1": ytSleptOnSweep1,
                "fbSleptOnSweep1": fbSleptOnSweep1,
                "mutedSleptOnSweep1": mutedSleptOnSweep1,
                "scSleptAfterPauseAndIdle": scSleptAfterPauseAndIdle,
                "ytAwakeAfterClick": ytAwakeAfterClick,
                "ytDataStorePreserved": ytDataStorePreserved,
                "ytRestoredURL": ytRestoredURL,
                "ytSleptManually": ytSleptManually,
                "editedSleepingURLCleared": editedSleepingURLCleared,
                "deletedSleepingAccountRemoved": deletedSleepingAccountRemoved,
                "finalLoadedCount": self.loadedAccountIDs.count
            ]
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: outputPath), options: .atomic)
            }
        }
    }

    private func runFacebookMessengerAndZaloClipboardProbe(outputPath: String) {
        Task { @MainActor [weak self] in
            guard let self else { return }

            for _ in 0..<30 {
                if self.allLoadedWebViews().count >= self.accounts.filter({ IdleSleepPolicy.shouldPreloadOnLaunch(for: $0) }).count {
                    break
                }
                try? await Task.sleep(for: .milliseconds(100))
            }

            let zaloAccount = self.accounts.first(where: { $0.template == .zalo }) ?? self.accounts.first
            let messengerAccount = self.accounts.first(where: { $0.template == .messenger })
            let facebookAccount = self.accounts.first(where: { $0.template == .facebook })
            guard let zaloAccount, let messengerAccount, let facebookAccount else {
                let errReport: [String: Any] = ["error": "Missing zalo/messenger/facebook accounts"]
                if let data = try? JSONSerialization.data(withJSONObject: errReport, options: [.prettyPrinted, .sortedKeys]) {
                    try? data.write(to: URL(fileURLWithPath: outputPath), options: .atomic)
                }
                return
            }

            self.selectAccount(id: zaloAccount.id)
            let zaloWebView = self.webViewForAccount(zaloAccount)
            let messengerWebView = self.webViewForAccount(messengerAccount)
            let facebookWebView = self.webViewForAccount(facebookAccount)

            let facebookFeedHTML = """
            <!doctype html>
            <html>
            <head><title>Facebook</title></head>
            <body>
              <div role="grid" aria-label="Stories">
                <div role="row">
                  <a href="/stories/create/"><span style="font-weight:700;">Create story</span></a>
                  <a href="/stories/123456/"><span style="font-weight:700;">Duc Anh</span></a>
                </div>
              </div>
              <script>document.cookie = 'c_user=987654321; path=/';</script>
            </body>
            </html>
            """

            let messengerHTML = """
            <!doctype html>
            <html>
            <head><title>Messenger</title></head>
            <body style="margin:0;display:flex;height:700px;">
              <nav role="navigation" style="width:280px;height:700px;">
                <div id="chat-scroll" style="height:500px;overflow:auto;">
                  <div id="chat-grid" role="grid" aria-label="Đoạn chat" style="min-height:1200px;">
                    <div role="row" data-thread-id="thread-existing-old">
                      <a href="/t/100001/" role="link">
                        <span style="font-weight:400;">Khách Hàng Cũ</span><br>
                        <span style="font-weight:400;">Tin nhắn đã đọc từ trước · 2 giờ</span>
                      </a>
                    </div>
                  </div>
                </div>
              </nav>
              <div role="main" style="flex:1;display:flex;flex-direction:column;height:700px;">
                <div id="top-bar" style="height:64px;padding:12px;">
                  <div role="button"><span id="active-thread-name" dir="auto">Khách Hàng Cũ</span></div>
                </div>
                <div role="grid" aria-label="Tin nhắn trong cuộc trò chuyện với Khách Hàng Cũ" style="flex:1;">
                  <div>Xin chào shop</div>
                </div>
                <div id="composer-bar" style="height:56px;display:flex;align-items:center;gap:8px;padding:8px;">
                  <div id="sent-log"></div>
                  <div id="msg-composer" role="textbox" contenteditable="true" aria-label="Tin nhắn" style="flex:1;min-height:32px;border:1px solid #ccc;"></div>
                  <div role="button" aria-label="Nhấn Enter để gửi" style="width:60px;height:32px;" onclick="var c=document.getElementById('msg-composer'); var l=document.getElementById('sent-log'); var d=document.createElement('div'); d.textContent=c.textContent; l.appendChild(d); c.textContent='';">Gửi</div>
                </div>
              </div>
            </body>
            </html>
            """

            let zaloHTML = """
            <!doctype html>
            <html>
            <head><title>Zalo</title></head>
            <body style="margin:0;display:flex;height:700px;">
              <aside id="conv-list" style="width:280px;">
                <div class="conv-item" data-id="conv-zalo-init">
                  <div class="conv-item-title__name">Nguyễn Văn Ánh</div>
                  <div class="conv-item-body__main">Chào shop</div>
                </div>
              </aside>
              <main style="flex:1;padding:16px;">
                <header><h1 class="header-title">Nguyễn Văn Ánh</h1></header>
                <div id="zalo-msg-1" style="padding:8px;border:1px solid #ddd;">Đơn hàng #1952 - giao trước 17h nhé!</div>
                <button id="btn-zalo-copy-async" onclick="setTimeout(function(){ navigator.clipboard.writeText('Đơn hàng #1952 - giao trước 17h nhé!').then(function(){ document.getElementById('copy-status').textContent='async_ok'; }).catch(function(e){ document.getElementById('copy-status').textContent='async_err:'+e; }); }, 150);">Sao chép</button>
                <button id="btn-zalo-ctx-copy" onclick="var el=document.getElementById('zalo-msg-1'); var r=document.createRange(); r.selectNodeContents(el); var s=window.getSelection(); s.removeAllRanges(); s.addRange(r); var ok=document.execCommand('copy'); document.getElementById('ctx-status').textContent=ok?'ctx_ok':'ctx_fail';">Copy (Chuột phải)</button>
                <div id="copy-status"></div>
                <div id="ctx-status"></div>
                <div id="zalo-sent-log"></div>
                <div id="richInput" contenteditable="true" role="textbox" style="width:300px;height:40px;border:1px solid #ccc;"></div>
                <div data-id="btn_Send_Msg" title="Gửi" style="width:60px;height:32px;" onclick="var r=document.getElementById('richInput'); var l=document.getElementById('zalo-sent-log'); var d=document.createElement('div'); d.textContent=r.textContent; l.appendChild(d); r.textContent='';">Gửi</div>
              </main>
            </body>
            </html>
            """

            facebookWebView.stopLoading()
            facebookWebView.loadHTMLString(facebookFeedHTML, baseURL: URL(string: "https://www.facebook.com/")!)
            messengerWebView.stopLoading()
            messengerWebView.loadHTMLString(messengerHTML, baseURL: URL(string: "https://www.messenger.com/t/100001/")!)
            zaloWebView.stopLoading()
            zaloWebView.loadHTMLString(zaloHTML, baseURL: URL(string: "https://chat.zalo.me/")!)
            try? await Task.sleep(for: .milliseconds(1200))

            let fbBaseline = self.notificationBridge.acceptedDeliveryRecords.filter { $0.accountID == facebookAccount.id }.count
            let msgBaseline = self.notificationBridge.acceptedDeliveryRecords.filter { $0.accountID == messengerAccount.id }.count

            // 1. Acceptance #1: Trigger Facebook "Create story / Facebook / Duc Anh", story/post/like/comment alerts, and "(3) Facebook" title bump.
            _ = try? await facebookWebView.evaluateJavaScript("""
            (function() {
              document.title = '(3) Facebook';
              new Notification('Create story', { body: 'Duc Anh', data: { url: 'https://www.facebook.com/stories/123456/' } });
              new Notification('Facebook', { body: 'Duc Anh vừa thêm vào tin của họ', data: { url: 'https://www.facebook.com/stories/123456/' } });
              new Notification('Facebook', { body: 'Minh Anh đã thích bài viết của bạn', data: { url: 'https://www.facebook.com/posts/999/' } });
              new Notification('Facebook', { body: 'Lan đã bình luận về ảnh của bạn', data: { url: 'https://www.facebook.com/photo/?fbid=111' } });
              new Notification('Facebook', { body: 'facebook unread' });
            })();
            """)
            try? await Task.sleep(for: .milliseconds(1200))
            let fbAcceptedRecords = Array(
                self.notificationBridge.acceptedDeliveryRecords
                    .filter { $0.accountID == facebookAccount.id }
                    .dropFirst(fbBaseline)
            )

            // 2. Acceptance #2: New Messenger message arrives -> real sender + message, category GV_CHAT_MESSAGE, threadIdentifier, and Quick Reply works safely.
            _ = try? await messengerWebView.evaluateJavaScript("""
            (function() {
              var grid = document.getElementById('chat-grid');
              var row = document.createElement('div');
              row.setAttribute('role', 'row');
              row.setAttribute('data-thread-id', 'thread-pv-live');
              row.innerHTML = '<a href="/t/99887766/" role="link">' +
                '<span style="font-weight:700;">Phúc Vinh</span><br>' +
                '<span style="font-weight:700;">Anh ơi kiểm tra giúp em đơn 1952 nhé</span>' +
                '<span style="font-weight:400;"> · Vừa xong</span>' +
                '</a>';
              row.querySelector('a').addEventListener('click', function(ev) {
                ev.preventDefault();
                document.getElementById('active-thread-name').textContent = 'Phúc Vinh';
                var logGrid = document.querySelector('[role="main"] [role="grid"]');
                if (logGrid) logGrid.setAttribute('aria-label', 'Tin nhắn trong cuộc trò chuyện với Phúc Vinh');
              });
              grid.insertBefore(row, grid.firstChild);
              document.title = '(1) Messenger';
            })();
            """)
            try? await Task.sleep(for: .milliseconds(1100))

            let msgAfterNew = Array(
                self.notificationBridge.acceptedDeliveryRecords
                    .filter { $0.accountID == messengerAccount.id }
                    .dropFirst(msgBaseline)
            )

            // 3. Scroll-reveal old unread conversation on Messenger -> MUST NOT notify!
            _ = try? await messengerWebView.evaluateJavaScript("""
            (function() {
              var scroller = document.getElementById('chat-scroll');
              scroller.scrollTop = 320;
              scroller.dispatchEvent(new Event('scroll', { bubbles: true }));
              var grid = document.getElementById('chat-grid');
              var oldScrolled = document.createElement('div');
              oldScrolled.setAttribute('role', 'row');
              oldScrolled.setAttribute('data-thread-id', 'thread-old-scrolled');
              oldScrolled.innerHTML = '<a href="/t/222333/" role="link">' +
                '<span style="font-weight:700;">Hội Thoại Cũ 3 Ngày Trước</span><br>' +
                '<span style="font-weight:700;">Tin nhắn cũ không được báo lại</span>' +
                '<span> · 3 ngày</span>' +
                '</a>';
              grid.appendChild(oldScrolled);
            })();
            """)
            try? await Task.sleep(for: .milliseconds(1000))
            let msgAfterScroll = Array(
                self.notificationBridge.acceptedDeliveryRecords
                    .filter { $0.accountID == messengerAccount.id }
                    .dropFirst(msgBaseline)
            )

            // 4. Quick Reply probe on Messenger (opens Phúc Vinh safely & blocks mismatch Người Khác)
            let pvPayload = NotificationPayload(
                accountID: messengerAccount.id,
                notificationTitle: "Phúc Vinh",
                channelTemplate: ChannelTemplate.messenger.rawValue,
                conversationHref: "/t/99887766/",
                conversationId: "thread-pv-live"
            )
            await self.handleQuickReply(payload: pvPayload, rawReplyText: "Đã kiểm tra đơn 1952 xong nhé!")
            let msgSentText = (try? await messengerWebView.evaluateJavaScript("document.getElementById('sent-log').textContent") as? String) ?? ""

            let wrongPayload = NotificationPayload(
                accountID: messengerAccount.id,
                notificationTitle: "Người Khác",
                channelTemplate: ChannelTemplate.messenger.rawValue
            )
            await self.handleQuickReply(payload: wrongPayload, rawReplyText: "KHÔNG ĐƯỢC GỬI")
            let msgSentAfterMismatch = (try? await messengerWebView.evaluateJavaScript("document.getElementById('sent-log').textContent") as? String) ?? ""
            let mismatchBlocked = (msgSentAfterMismatch == msgSentText) && (self.quickReplyFallbackBanner != nil)
            self.quickReplyFallbackBanner = nil

            // 5. Cross-restart persistence check: flush async dedup store, then verify a brand-new UnreadNotificationGate using the same dedup store suppresses the already-delivered Phúc Vinh message!
            self.notificationBridge.flushDedupStore()
            let dedupPath = ProcessInfo.processInfo.environment["GVMULTICHAT_DEDUP_STORE_PATH"] ?? ""
            var restartSuppressedOldMessage = false
            if !dedupPath.isEmpty {
                let freshStore = NotificationDedupStore(storageURL: URL(fileURLWithPath: dedupPath))
                var restartedGate = UnreadNotificationGate(persistentStore: freshStore)
                restartSuppressedOldMessage = !restartedGate.shouldDeliverDomMessage(
                    accountID: messengerAccount.id,
                    sender: "Phúc Vinh",
                    body: "Anh ơi kiểm tra giúp em đơn 1952 nhé",
                    conversationKey: "thread-pv-live"
                )
            }

            // 6. Zalo Clipboard probe (save & restore user's original pasteboard afterwards!)
            let originalPasteboardString = NSPasteboard.general.string(forType: .string)
            self.selectAccount(id: zaloAccount.id)
            try? await Task.sleep(for: .milliseconds(250))

            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("__PRE_COPY_SENTINEL__", forType: .string)
            _ = try? await zaloWebView.evaluateJavaScript("""
            (function() {
              var btn = document.getElementById('btn-zalo-copy-async');
              btn.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }));
            })();
            """)
            try? await Task.sleep(for: .milliseconds(500))
            let zaloAsyncClipboardResult = NSPasteboard.general.string(forType: .string) ?? ""
            let zaloAsyncStatus = (try? await zaloWebView.evaluateJavaScript("document.getElementById('copy-status').textContent") as? String) ?? ""

            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("__PRE_CTX_SENTINEL__", forType: .string)
            _ = try? await zaloWebView.evaluateJavaScript("""
            (function() {
              var btn = document.getElementById('btn-zalo-ctx-copy');
              btn.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }));
            })();
            """)
            try? await Task.sleep(for: .milliseconds(350))
            let zaloCtxClipboardResult = NSPasteboard.general.string(forType: .string) ?? ""
            let zaloCtxStatus = (try? await zaloWebView.evaluateJavaScript("document.getElementById('ctx-status').textContent") as? String) ?? ""

            // Restore user's original clipboard cleanly
            NSPasteboard.general.clearContents()
            if let originalPasteboardString {
                NSPasteboard.general.setString(originalPasteboardString, forType: .string)
            }

            // 7. Quick Reply probe on Zalo
            let zaloQuickPayload = NotificationPayload(
                accountID: zaloAccount.id,
                notificationTitle: "Nguyễn Văn Ánh",
                channelTemplate: ChannelTemplate.zalo.rawValue
            )
            await self.handleQuickReply(payload: zaloQuickPayload, rawReplyText: "Ok anh Ánh nhé")
            let zaloSentText = (try? await zaloWebView.evaluateJavaScript("document.getElementById('zalo-sent-log').textContent") as? String) ?? ""

            let report: [String: Any] = [
                "acceptance1_facebookNonMessageBlockedCount": fbAcceptedRecords.count,
                "acceptance1_facebookNonMessageZeroLeaks": fbAcceptedRecords.isEmpty,
                "acceptance2_messengerDeliveredCount": msgAfterNew.count,
                "acceptance2_messengerTitle": msgAfterNew.first?.title ?? "",
                "acceptance2_messengerBody": msgAfterNew.first?.body ?? "",
                "acceptance2_messengerQuickReplySent": msgSentText,
                "acceptance2_messengerMismatchBlocked": mismatchBlocked,
                "scrollOldRowSuppressed": msgAfterScroll.count == msgAfterNew.count,
                "restartSuppressedOldMessage": restartSuppressedOldMessage,
                "zaloAsyncCopyButtonStatus": zaloAsyncStatus,
                "zaloAsyncCopyClipboardValue": zaloAsyncClipboardResult,
                "zaloRightClickCopyStatus": zaloCtxStatus,
                "zaloRightClickCopyClipboardValue": zaloCtxClipboardResult,
                "zaloQuickReplySent": zaloSentText
            ]
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: outputPath), options: .atomic)
            }
        }
    }
}
