import AppKit
import Foundation
import GVMultiChatCore
import Observation
import WebKit

/// Weak wrapper preventing retain cycles between `WKUserContentController` and coordinators.
final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var target: WKScriptMessageHandler?

    init(_ target: WKScriptMessageHandler) {
        self.target = target
        super.init()
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

/// Shared WebKit configuration, popup creation, error filtering, and modal panel helpers.
@MainActor
enum WebKitUIHelper {
    static let defaultPopupSize = CGSize(width: 580, height: 720)
    static let webInspectorDefaultsKey = "gvMultiChat.webInspectorEnabled"
    static var isWebInspectorEnabled: Bool = loadWebInspectorEnabled()

    static func loadWebInspectorEnabled(from defaults: UserDefaults = .standard) -> Bool {
        if let rawEnv = ProcessInfo.processInfo.environment["GVMULTICHAT_WEBVIEW_INSPECTABLE"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
           !rawEnv.isEmpty {
            return rawEnv == "1" || rawEnv == "true" || rawEnv == "yes"
        }
        if defaults.object(forKey: webInspectorDefaultsKey) != nil {
            return defaults.bool(forKey: webInspectorDefaultsKey)
        }
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    static func saveWebInspectorEnabled(_ enabled: Bool, to defaults: UserDefaults = .standard) {
        isWebInspectorEnabled = enabled
        defaults.set(enabled, forKey: webInspectorDefaultsKey)
    }

    static func applyDesktopSafariDefaults(to configuration: WKWebViewConfiguration) {
        if configuration.applicationNameForUserAgent?.isEmpty ?? true {
            configuration.applicationNameForUserAgent = DesktopUserAgent.safariApplicationName
        }
        configuration.defaultWebpagePreferences.preferredContentMode = .desktop
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.preferences.isSiteSpecificQuirksModeEnabled = true
        configuration.websiteDataStore.httpCookieStore.setCookiePolicy(.allow)
    }

    static func preferredPopupSize(from features: WKWindowFeatures) -> CGSize {
        let rawWidth = features.width.map { CGFloat($0.doubleValue) } ?? defaultPopupSize.width
        let rawHeight = features.height.map { CGFloat($0.doubleValue) } ?? defaultPopupSize.height
        return CGSize(
            width: min(max(rawWidth, 540), 760),
            height: min(max(rawHeight, 660), 860)
        )
    }

    static func handleCreateWebView(
        configuration: WKWebViewConfiguration,
        navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures,
        account: ChatAccount?,
        canOpenPopup: Bool,
        onOpenPopup: (UUID, WKWebView, CGSize) -> Void
    ) -> WKWebView? {
        guard let account else { return nil }
        let url = navigationAction.request.url ?? URL(string: "about:blank")!
        let route = NavigationPolicyRouter.route(url: url, for: account, isNewWindow: true)
        switch route {
        case .openPopup, .allowInApp:
            guard canOpenPopup else { return nil }
            applyDesktopSafariDefaults(to: configuration)
            // Use a fresh WKUserContentController so OAuth/auth popups never receive the unread/notification
            // bridge or expose `window.webkit.messageHandlers`, while keeping WebKit's passed `configuration`
            // intact so `websiteDataStore`, `window.opener`, and OAuth `postMessage` continue to work.
            configuration.userContentController = WKUserContentController()
            let popupSize = preferredPopupSize(from: windowFeatures)
            let popupWebView = WKWebView(
                frame: NSRect(origin: .zero, size: popupSize),
                configuration: configuration
            )
            popupWebView.isInspectable = isWebInspectorEnabled
            onOpenPopup(account.id, popupWebView, popupSize)
            return popupWebView
        case .openExternalBrowser:
            guard canOpenPopup else { return nil }
            NSWorkspace.shared.open(url)
            return nil
        case .block:
            return nil
        }
    }

    static func isIgnoredNavigationError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return true
        }
        // Frame load interrupted by policy change (e.g., download or external browser redirect).
        if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 {
            return true
        }
        return false
    }

    static func observeMainActor<Value>(
        _ webView: WKWebView,
        keyPath: KeyPath<WKWebView, Value>,
        handler: @escaping @MainActor (WKWebView) -> Void
    ) -> NSKeyValueObservation {
        webView.observe(keyPath, options: [.new]) { [weak webView] _, _ in
            Task { @MainActor in
                guard let webView else { return }
                handler(webView)
            }
        }
    }

    static func runOpenPanel(
        parameters: WKOpenPanelParameters,
        window: NSWindow?,
        completionHandler: @escaping @MainActor @Sendable ([URL]?) -> Void
    ) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.resolvesAliases = true

        if let window = window ?? NSApp.keyWindow {
            Task { @MainActor in
                let response = await panel.beginSheetModal(for: window)
                completionHandler(response == .OK ? panel.urls : nil)
            }
        } else {
            let response = panel.runModal()
            completionHandler(response == .OK ? panel.urls : nil)
        }
    }

    static func runAlert(
        title: String,
        message: String,
        window: NSWindow?,
        completionHandler: @escaping @MainActor @Sendable () -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        presentAlert(alert, attachedTo: window) { _ in
            completionHandler()
        }
    }

    static func runConfirm(
        title: String,
        message: String,
        window: NSWindow?,
        completionHandler: @escaping @MainActor @Sendable (Bool) -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        presentAlert(alert, attachedTo: window) { response in
            completionHandler(response == .alertFirstButtonReturn)
        }
    }

    static func runTextInput(
        title: String,
        prompt: String,
        defaultText: String?,
        window: NSWindow?,
        completionHandler: @escaping @MainActor @Sendable (String?) -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = prompt
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.stringValue = defaultText ?? ""
        alert.accessoryView = input
        presentAlert(alert, attachedTo: window) { response in
            completionHandler(response == .alertFirstButtonReturn ? input.stringValue : nil)
        }
    }

    static func presentAlert(
        _ alert: NSAlert,
        attachedTo window: NSWindow?,
        completion: @escaping @MainActor (NSApplication.ModalResponse) -> Void
    ) {
        if let window {
            Task { @MainActor in
                let response = await alert.beginSheetModal(for: window)
                completion(response)
            }
        } else {
            completion(alert.runModal())
        }
    }
}

/// Represents an active in-app OAuth or channel popup window sharing the parent account's session.
@MainActor
@Observable
final class PopupSession: Identifiable {
    let id: UUID
    let accountID: UUID
    let webView: WKWebView
    let delegate: PopupWebViewDelegate
    let preferredSize: CGSize
    var title: String
    var currentURL: URL?
    var lastAttemptedURL: URL?
    var didVisitAuthFlow: Bool = false
    var isLoading: Bool = false
    var estimatedProgress: Double = 0
    var canGoBack: Bool = false
    var lastError: String?

    init(
        id: UUID = UUID(),
        accountID: UUID,
        webView: WKWebView,
        delegate: PopupWebViewDelegate,
        preferredSize: CGSize = WebKitUIHelper.defaultPopupSize,
        title: String
    ) {
        self.id = id
        self.accountID = accountID
        self.webView = webView
        self.delegate = delegate
        self.preferredSize = preferredSize
        self.title = title
    }
}

/// Delegate for controlled OAuth / auth popup sheets.
@MainActor
final class PopupWebViewDelegate: NSObject, WKUIDelegate, WKNavigationDelegate {
    private let accountProvider: () -> ChatAccount?
    private let canOpenPopup: () -> Bool
    private let onOpenPopup: (UUID, WKWebView, CGSize) -> Void
    private let onClose: () -> Void
    weak var session: PopupSession?
    private var observations: [NSKeyValueObservation] = []

    init(
        accountProvider: @escaping () -> ChatAccount?,
        canOpenPopup: @escaping () -> Bool,
        onOpenPopup: @escaping (UUID, WKWebView, CGSize) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.accountProvider = accountProvider
        self.canOpenPopup = canOpenPopup
        self.onOpenPopup = onOpenPopup
        self.onClose = onClose
        super.init()
    }

    func observe(webView: WKWebView) {
        observations.removeAll()
        observations.append(WebKitUIHelper.observeMainActor(webView, keyPath: \.title) { [weak self] view in
            guard let self, let session = self.session else { return }
            if let title = view.title, !title.isEmpty {
                session.title = title
            }
        })
        observations.append(WebKitUIHelper.observeMainActor(webView, keyPath: \.url) { [weak self] view in
            guard let self, let session = self.session else { return }
            session.currentURL = view.url
            if let url = view.url, NavigationPolicyRouter.isAuthURL(url) {
                session.didVisitAuthFlow = true
            }
        })
        observations.append(WebKitUIHelper.observeMainActor(webView, keyPath: \.isLoading) { [weak self] view in
            self?.session?.isLoading = view.isLoading
        })
        observations.append(WebKitUIHelper.observeMainActor(webView, keyPath: \.estimatedProgress) { [weak self] view in
            self?.session?.estimatedProgress = view.estimatedProgress
        })
        observations.append(WebKitUIHelper.observeMainActor(webView, keyPath: \.canGoBack) { [weak self] view in
            self?.session?.canGoBack = view.canGoBack
        })
    }

    func teardown() {
        for observation in observations {
            observation.invalidate()
        }
        observations.removeAll()
        session = nil
    }

    func webViewDidClose(_ webView: WKWebView) {
        onClose()
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url,
              let account = accountProvider() else {
            decisionHandler(.cancel)
            return
        }
        let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        let route = NavigationPolicyRouter.routeInPopup(
            url: url,
            for: account,
            isMainFrame: isMainFrame
        )
        switch route {
        case .allowInApp, .openPopup:
            if isMainFrame, url.absoluteString.lowercased() != "about:blank" {
                session?.lastAttemptedURL = url
                if NavigationPolicyRouter.isAuthURL(url) {
                    session?.didVisitAuthFlow = true
                }
            }
            decisionHandler(.allow)
        case .openExternalBrowser:
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            closeIfInitialBlankPopup(webView, isMainFrame: isMainFrame)
        case .block:
            decisionHandler(.cancel)
            closeIfInitialBlankPopup(webView, isMainFrame: isMainFrame)
        }
    }

    private func closeIfInitialBlankPopup(_ webView: WKWebView, isMainFrame: Bool) {
        guard isMainFrame else { return }
        let current = webView.url?.absoluteString.lowercased()
        if current == nil || current == "about:blank" {
            onClose()
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void
    ) {
        decisionHandler(navigationResponse.canShowMIMEType ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        session?.lastError = nil
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        session?.lastError = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard !WebKitUIHelper.isIgnoredNavigationError(error) else { return }
        session?.lastError = error.localizedDescription
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard !WebKitUIHelper.isIgnoredNavigationError(error) else { return }
        session?.lastError = error.localizedDescription
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        WebKitUIHelper.handleCreateWebView(
            configuration: configuration,
            navigationAction: navigationAction,
            windowFeatures: windowFeatures,
            account: accountProvider(),
            canOpenPopup: canOpenPopup(),
            onOpenPopup: onOpenPopup
        )
    }

    func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable ([URL]?) -> Void
    ) {
        WebKitUIHelper.runOpenPanel(
            parameters: parameters,
            window: webView.window,
            completionHandler: completionHandler
        )
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable () -> Void
    ) {
        WebKitUIHelper.runAlert(
            title: accountProvider()?.name ?? "Sign In",
            message: message,
            window: webView.window,
            completionHandler: completionHandler
        )
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable (Bool) -> Void
    ) {
        WebKitUIHelper.runConfirm(
            title: accountProvider()?.name ?? "Sign In",
            message: message,
            window: webView.window,
            completionHandler: completionHandler
        )
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable (String?) -> Void
    ) {
        WebKitUIHelper.runTextInput(
            title: accountProvider()?.name ?? "Sign In",
            prompt: prompt,
            defaultText: defaultText,
            window: webView.window,
            completionHandler: completionHandler
        )
    }
}

struct WebNavigationState: Equatable {
    var title: String = ""
    var currentURL: URL?
    var isLoading: Bool = false
    var estimatedProgress: Double = 0
    var canGoBack: Bool = false
    var canGoForward: Bool = false
    var lastError: String?
}

/// Coordinates WebKit navigation, OAuth popups, uploads, downloads, media permissions, and unread bridging.
@MainActor
final class WebViewCoordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, WKDownloadDelegate {
    let accountID: UUID

    private let accountProvider: () -> ChatAccount?
    private let canOpenPopup: () -> Bool
    private let onUnreadSignal: (UUID, String?, Int) -> Void
    private let onWebNotification: (UUID, WebNotificationSignal) -> Void
    private let onDomIncomingMessage: (UUID, IncomingDomMessageSignal) -> Void
    private let onBaselineSeen: (UUID, [BaselineSeenItem]) -> Void
    private let onClipboardWrite: (UUID, ClipboardWritePayload) -> Void
    private let onOpenPopup: (UUID, WKWebView, CGSize) -> Void
    private let onStatusMessage: (String, Bool) -> Void
    private let onNavigationStateChange: (UUID, WebNavigationState) -> Void
    private let onPageNavigationReady: (UUID) -> Void

    private weak var observedWebView: WKWebView?
    private var observations: [NSKeyValueObservation] = []
    private var downloadDestinations: [ObjectIdentifier: URL] = [:]
    private var mediaCaptureDecisions: [String: WKPermissionDecision] = [:]
    private var lastDomCount: Int = 0
    private var navState = WebNavigationState()

    init(
        accountID: UUID,
        accountProvider: @escaping () -> ChatAccount?,
        canOpenPopup: @escaping () -> Bool,
        onUnreadSignal: @escaping (UUID, String?, Int) -> Void,
        onWebNotification: @escaping (UUID, WebNotificationSignal) -> Void,
        onDomIncomingMessage: @escaping (UUID, IncomingDomMessageSignal) -> Void,
        onBaselineSeen: @escaping (UUID, [BaselineSeenItem]) -> Void = { _, _ in },
        onClipboardWrite: @escaping (UUID, ClipboardWritePayload) -> Void = { _, _ in },
        onOpenPopup: @escaping (UUID, WKWebView, CGSize) -> Void,
        onStatusMessage: @escaping (String, Bool) -> Void,
        onNavigationStateChange: @escaping (UUID, WebNavigationState) -> Void,
        onPageNavigationReady: @escaping (UUID) -> Void = { _ in }
    ) {
        self.accountID = accountID
        self.accountProvider = accountProvider
        self.canOpenPopup = canOpenPopup
        self.onUnreadSignal = onUnreadSignal
        self.onWebNotification = onWebNotification
        self.onDomIncomingMessage = onDomIncomingMessage
        self.onBaselineSeen = onBaselineSeen
        self.onClipboardWrite = onClipboardWrite
        self.onOpenPopup = onOpenPopup
        self.onStatusMessage = onStatusMessage
        self.onNavigationStateChange = onNavigationStateChange
        self.onPageNavigationReady = onPageNavigationReady
        super.init()
    }

    func attachObservers(to webView: WKWebView) {
        observations.removeAll()
        observedWebView = webView

        observations.append(WebKitUIHelper.observeMainActor(webView, keyPath: \.title) { [weak self] view in
            guard let self else { return }
            let title = view.title
            self.navState.title = title ?? ""
            self.onNavigationStateChange(self.accountID, self.navState)
            self.onUnreadSignal(self.accountID, title, self.lastDomCount)
        })

        observations.append(WebKitUIHelper.observeMainActor(webView, keyPath: \.url) { [weak self] view in
            guard let self else { return }
            self.navState.currentURL = view.url
            self.onNavigationStateChange(self.accountID, self.navState)
        })

        observations.append(WebKitUIHelper.observeMainActor(webView, keyPath: \.isLoading) { [weak self] view in
            guard let self else { return }
            self.navState.isLoading = view.isLoading
            self.onNavigationStateChange(self.accountID, self.navState)
        })

        observations.append(WebKitUIHelper.observeMainActor(webView, keyPath: \.estimatedProgress) { [weak self] view in
            guard let self else { return }
            self.navState.estimatedProgress = view.estimatedProgress
            self.onNavigationStateChange(self.accountID, self.navState)
        })

        observations.append(WebKitUIHelper.observeMainActor(webView, keyPath: \.canGoBack) { [weak self] view in
            guard let self else { return }
            self.navState.canGoBack = view.canGoBack
            self.onNavigationStateChange(self.accountID, self.navState)
        })

        observations.append(WebKitUIHelper.observeMainActor(webView, keyPath: \.canGoForward) { [weak self] view in
            guard let self else { return }
            self.navState.canGoForward = view.canGoForward
            self.onNavigationStateChange(self.accountID, self.navState)
        })
    }

    func teardown() {
        for observation in observations {
            observation.invalidate()
        }
        observations.removeAll()
        downloadDestinations.removeAll()
        mediaCaptureDecisions.removeAll()
        observedWebView = nil
        lastDomCount = 0
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard message.name == WebViewScripts.bridgeHandlerName,
              message.webView === observedWebView,
              let dict = message.body as? [String: Any],
              let type = dict["type"] as? String else {
            return
        }

        switch type {
        case "unread":
            guard message.frameInfo.isMainFrame else { return }
            let title = dict["title"] as? String
            let rawDomCount = (dict["domCount"] as? NSNumber)?.intValue ?? 0
            let clampedDomCount = min(max(0, rawDomCount), UnreadTitleParser.maxUnreadCount)
            lastDomCount = clampedDomCount
            onUnreadSignal(accountID, title, clampedDomCount)
        case "notification":
            let title = dict["title"] as? String ?? ""
            let body = dict["body"] as? String ?? ""
            let tag = dict["tag"] as? String ?? ""
            let notificationId = dict["notificationId"] as? String ?? ""
            let conversationHref = dict["conversationHref"] as? String
            let conversationId = dict["conversationId"] as? String
            onWebNotification(
                accountID,
                WebNotificationSignal(
                    title: title,
                    body: body,
                    tag: tag,
                    notificationId: notificationId,
                    conversationHref: conversationHref,
                    conversationId: conversationId
                )
            )
        case "incomingMessage":
            guard message.frameInfo.isMainFrame else { return }
            let sender = (dict["sender"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sender.isEmpty else { return }
            let body = (dict["body"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let badgeText = (dict["badgeText"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let rowKey = (dict["rowKey"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let conversationHref = dict["conversationHref"] as? String
            let conversationId = dict["conversationId"] as? String
            onDomIncomingMessage(
                accountID,
                IncomingDomMessageSignal(
                    sender: sender,
                    body: body,
                    badgeText: badgeText,
                    rowKey: rowKey,
                    conversationHref: conversationHref,
                    conversationId: conversationId
                )
            )
        case "baselineSeen":
            guard message.frameInfo.isMainFrame,
                  let rawItems = dict["items"] as? [[String: Any]],
                  !rawItems.isEmpty else {
                return
            }
            let parsed: [BaselineSeenItem] = rawItems.prefix(40).compactMap { item in
                let sender = (item["sender"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !sender.isEmpty else { return nil }
                let body = (item["body"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let convKey = item["conversationKey"] as? String
                return BaselineSeenItem(sender: sender, body: body, conversationKey: convKey)
            }
            if !parsed.isEmpty {
                onBaselineSeen(accountID, parsed)
            }
        case "clipboardWrite":
            // Security boundary: reject clipboard writes from untrusted third-party subframes.
            if !message.frameInfo.isMainFrame {
                guard let account = accountProvider(),
                      NavigationPolicyRouter.isTrustedChannelOrigin(
                          host: message.frameInfo.securityOrigin.host,
                          for: account
                      ) else {
                    return
                }
            }
            if let payload = ClipboardWritePayload(bridgeDictionary: dict) {
                onClipboardWrite(accountID, payload)
            }
        default:
            break
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download)
            return
        }

        guard let url = navigationAction.request.url,
              let account = accountProvider() else {
            decisionHandler(.cancel)
            return
        }

        let isNewWindow = navigationAction.targetFrame == nil
        let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? false
        let route = NavigationPolicyRouter.route(
            url: url,
            for: account,
            isNewWindow: isNewWindow,
            isMainFrame: isMainFrame
        )
        switch route {
        case .allowInApp, .openPopup:
            decisionHandler(.allow)
        case .openExternalBrowser:
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
        case .block:
            decisionHandler(.cancel)
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void
    ) {
        if !navigationResponse.canShowMIMEType {
            decisionHandler(navigationResponse.isForMainFrame ? .download : .cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(
        _ webView: WKWebView,
        navigationAction: WKNavigationAction,
        didBecome download: WKDownload
    ) {
        download.delegate = self
    }

    func webView(
        _ webView: WKWebView,
        navigationResponse: WKNavigationResponse,
        didBecome download: WKDownload
    ) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        lastDomCount = 0
        if navState.lastError != nil {
            navState.lastError = nil
            onNavigationStateChange(accountID, navState)
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if navState.lastError != nil {
            navState.lastError = nil
            onNavigationStateChange(accountID, navState)
        }
        onPageNavigationReady(accountID)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        onPageNavigationReady(accountID)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        reportNavigationErrorIfRelevant(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        reportNavigationErrorIfRelevant(error)
    }

    private func reportNavigationErrorIfRelevant(_ error: Error) {
        guard !WebKitUIHelper.isIgnoredNavigationError(error) else { return }
        navState.lastError = error.localizedDescription
        onNavigationStateChange(accountID, navState)
        onStatusMessage("Failed to load page: \(error.localizedDescription)", true)
    }

    // MARK: - WKDownloadDelegate

    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String,
        completionHandler: @escaping @MainActor (URL?) -> Void
    ) {
        let downloadsDir = DownloadPathResolver.defaultDownloadsDirectory()
        do {
            try FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
            let dest = DownloadPathResolver.uniqueDestinationURL(
                in: downloadsDir,
                suggestedFilename: suggestedFilename,
                reservedURLs: Set(downloadDestinations.values)
            )
            downloadDestinations[ObjectIdentifier(download)] = dest
            onStatusMessage("Downloading \(dest.lastPathComponent)...", false)
            completionHandler(dest)
        } catch {
            onStatusMessage("Could not prepare Downloads folder: \(error.localizedDescription)", true)
            completionHandler(nil)
        }
    }

    func downloadDidFinish(_ download: WKDownload) {
        let key = ObjectIdentifier(download)
        let dest = downloadDestinations.removeValue(forKey: key)
        if let dest {
            onStatusMessage("Saved to Downloads: \(dest.lastPathComponent)", false)
        } else {
            onStatusMessage("Download finished", false)
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloadDestinations.removeValue(forKey: ObjectIdentifier(download))
        onStatusMessage("Download failed: \(error.localizedDescription)", true)
    }

    // MARK: - WKUIDelegate

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        WebKitUIHelper.handleCreateWebView(
            configuration: configuration,
            navigationAction: navigationAction,
            windowFeatures: windowFeatures,
            account: accountProvider(),
            canOpenPopup: canOpenPopup(),
            onOpenPopup: onOpenPopup
        )
    }

    func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable ([URL]?) -> Void
    ) {
        WebKitUIHelper.runOpenPanel(
            parameters: parameters,
            window: webView.window,
            completionHandler: completionHandler
        )
    }

    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        guard frame.isMainFrame,
              let account = accountProvider(),
              NavigationPolicyRouter.isTrustedChannelOrigin(host: origin.host, for: account) else {
            decisionHandler(.deny)
            return
        }

        let cacheKey = "\(origin.protocol)://\(origin.host):\(origin.port)#\(type.rawValue)"
        if let cached = mediaCaptureDecisions[cacheKey] {
            decisionHandler(cached)
            return
        }

        let alert = NSAlert()
        alert.messageText = "Allow Camera & Microphone Access?"
        alert.informativeText = "\"\(account.name)\" (\(origin.host)) is requesting access to your camera or microphone for a call."
        alert.addButton(withTitle: "Allow")
        alert.addButton(withTitle: "Deny")
        WebKitUIHelper.presentAlert(alert, attachedTo: webView.window) { [weak self] response in
            let decision: WKPermissionDecision = (response == .alertFirstButtonReturn) ? .grant : .deny
            self?.mediaCaptureDecisions[cacheKey] = decision
            decisionHandler(decision)
        }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable () -> Void
    ) {
        WebKitUIHelper.runAlert(
            title: accountProvider()?.name ?? "GV MultiChat",
            message: message,
            window: webView.window,
            completionHandler: completionHandler
        )
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable (Bool) -> Void
    ) {
        WebKitUIHelper.runConfirm(
            title: accountProvider()?.name ?? "GV MultiChat",
            message: message,
            window: webView.window,
            completionHandler: completionHandler
        )
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable (String?) -> Void
    ) {
        WebKitUIHelper.runTextInput(
            title: accountProvider()?.name ?? "GV MultiChat",
            prompt: prompt,
            defaultText: defaultText,
            window: webView.window,
            completionHandler: completionHandler
        )
    }
}
