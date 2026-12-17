import AppKit
import Foundation
import GVMultiChatCore
import Observation
import SwiftUI
import WebKit

struct StatusBanner: Identifiable, Equatable {
    let id = UUID()
    let message: String
    let isError: Bool
}

@MainActor
@Observable
final class AppViewModel {
    private let accountStore: AccountStore
    let webViewPool: WebViewPool
    private(set) var notificationBridge: NotificationBridge!

    var accounts: [ChatAccount] = []
    var selectedAccountID: UUID?
    var unreadCounts: [UUID: Int] = [:]
    var navigationStates: [UUID: WebNavigationState] = [:]
    var activePopup: PopupSession?
    var statusBanner: StatusBanner?

    var columnVisibility: NavigationSplitViewVisibility = .all
    var isAddingAccount: Bool = false
    var editingAccount: ChatAccount?
    var accountPendingDeletion: ChatAccount?

    private var bannerDismissTask: Task<Void, Never>?
    private var pendingPopupTask: Task<Void, Never>?

    init(accountStore: AccountStore = AccountStore()) {
        self.accountStore = accountStore
        self.webViewPool = WebViewPool()
        self.notificationBridge = NotificationBridge { [weak self] accountID in
            self?.selectAccount(id: accountID)
        }
        loadAccounts()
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
        webViewPool.webView(
            for: account,
            accountProvider: { [weak self] id in
                self?.account(withID: id)
            },
            onUnreadSignal: { [weak self] id, title, domCount in
                self?.handleUnreadSignal(accountID: id, title: title, domCount: domCount)
            },
            onWebNotification: { [weak self] id, title, body in
                self?.handleWebNotification(accountID: id, title: title, body: body)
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
        withAnimation(.easeInOut(duration: 0.18)) {
            columnVisibility = (columnVisibility == .detailOnly) ? .all : .detailOnly
        }
    }

    func reloadSelectedAccount(bypassCache: Bool = false) {
        guard let selectedAccountID else { return }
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

    func showStatus(_ message: String, isError: Bool) {
        bannerDismissTask?.cancel()
        statusBanner = StatusBanner(message: message, isError: isError)
        bannerDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.statusBanner = nil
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
                    isAppWindowActive: isAppWindowActive
                )
            }
        }
    }

    private func handleWebNotification(accountID: UUID, title: String, body: String) {
        guard let account = account(withID: accountID) else { return }
        notificationBridge.postWebNotificationIfEligible(
            for: account,
            title: title,
            body: body,
            isAppWindowActive: isAppWindowActive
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
}
