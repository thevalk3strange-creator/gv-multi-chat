import Foundation
import GVMultiChatCore
import WebKit

/// Keeps one isolated, cached `WKWebView` alive per account for instant switching without reloading.
@MainActor
final class WebViewPool {
    private struct Entry {
        let webView: WKWebView
        let coordinator: WebViewCoordinator
        var loadedURLString: String
    }

    private var entries: [UUID: Entry] = [:]

    var allWebViews: [WKWebView] {
        entries.values.map(\.webView)
    }

    func existingWebView(for accountID: UUID) -> WKWebView? {
        entries[accountID]?.webView
    }

    func webView(
        for account: ChatAccount,
        accountProvider: @escaping (UUID) -> ChatAccount?,
        canOpenPopup: @escaping (UUID) -> Bool,
        onUnreadSignal: @escaping (UUID, String?, Int) -> Void,
        onWebNotification: @escaping (UUID, WebNotificationSignal) -> Void,
        onDomIncomingMessage: @escaping (UUID, IncomingDomMessageSignal) -> Void,
        onOpenPopup: @escaping (UUID, WKWebView, CGSize) -> Void,
        onStatusMessage: @escaping (String, Bool) -> Void,
        onNavigationStateChange: @escaping (UUID, WebNavigationState) -> Void,
        onPageNavigationReady: @escaping (UUID) -> Void = { _ in }
    ) -> WKWebView {
        if let existing = entries[account.id] {
            return existing.webView
        }

        let coordinator = WebViewCoordinator(
            accountID: account.id,
            accountProvider: { accountProvider(account.id) },
            canOpenPopup: { canOpenPopup(account.id) },
            onUnreadSignal: onUnreadSignal,
            onWebNotification: onWebNotification,
            onDomIncomingMessage: onDomIncomingMessage,
            onOpenPopup: onOpenPopup,
            onStatusMessage: onStatusMessage,
            onNavigationStateChange: onNavigationStateChange,
            onPageNavigationReady: onPageNavigationReady
        )

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = SessionIdentity.websiteDataStore(for: account)
        configuration.applicationNameForUserAgent = DesktopUserAgent.safariApplicationName
        configuration.defaultWebpagePreferences.preferredContentMode = .desktop
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.mediaTypesRequiringUserActionForPlayback = []

        let userContentController = WKUserContentController()
        let userScript = WKUserScript(
            source: WebViewScripts.bridgeScript(for: account.template),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        userContentController.addUserScript(userScript)
        userContentController.add(
            WeakScriptMessageHandler(coordinator),
            name: WebViewScripts.bridgeHandlerName
        )
        configuration.userContentController = userContentController

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.allowsBackForwardNavigationGestures = true
        webView.navigationDelegate = coordinator
        webView.uiDelegate = coordinator
        coordinator.attachObservers(to: webView)

        if let url = account.url {
            webView.load(URLRequest(url: url))
        }

        entries[account.id] = Entry(
            webView: webView,
            coordinator: coordinator,
            loadedURLString: account.urlString
        )
        return webView
    }

    func reload(accountID: UUID, bypassCache: Bool = false) {
        guard let webView = entries[accountID]?.webView else { return }
        if bypassCache {
            webView.reloadFromOrigin()
        } else {
            webView.reload()
        }
    }

    func applyBackgroundMediaState(for accountID: UUID, paused: Bool) {
        guard let webView = entries[accountID]?.webView else { return }
        let script = BackgroundMediaPolicy.setPausedScript(paused: paused)
        webView.evaluateJavaScript(script) { _, _ in }
        if paused {
            webView.pauseAllMediaPlayback()
        }
    }

    func updateAccountURLIfNeeded(for account: ChatAccount) {
        guard var entry = entries[account.id],
              entry.loadedURLString != account.urlString,
              let newURL = account.url else {
            return
        }
        entry.loadedURLString = account.urlString
        entries[account.id] = entry
        entry.webView.load(URLRequest(url: newURL))
    }

    func removeWebView(for accountID: UUID, clearSessionData: Bool) {
        if let entry = entries.removeValue(forKey: accountID) {
            entry.webView.stopLoading()
            entry.webView.navigationDelegate = nil
            entry.webView.uiDelegate = nil
            entry.webView.configuration.userContentController.removeScriptMessageHandler(
                forName: WebViewScripts.bridgeHandlerName
            )
            entry.coordinator.teardown()
            entry.webView.removeFromSuperview()
        }

        if clearSessionData {
            Task {
                try? await SessionIdentity.removeWebsiteDataStore(for: accountID)
            }
        }
    }

    func teardownAll() {
        for accountID in Array(entries.keys) {
            removeWebView(for: accountID, clearSessionData: false)
        }
    }
}
