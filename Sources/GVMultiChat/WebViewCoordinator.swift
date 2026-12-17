import AppKit
import Foundation
import GVMultiChatCore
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

/// Represents an active in-app OAuth or channel popup window sharing the parent account's session.
struct PopupSession: Identifiable {
    let id: UUID
    let accountID: UUID
    let webView: WKWebView
    let delegate: PopupWebViewDelegate
    var title: String

    init(
        id: UUID = UUID(),
        accountID: UUID,
        webView: WKWebView,
        delegate: PopupWebViewDelegate,
        title: String
    ) {
        self.id = id
        self.accountID = accountID
        self.webView = webView
        self.delegate = delegate
        self.title = title
    }
}

/// Delegate for controlled OAuth / auth popup sheets.
@MainActor
final class PopupWebViewDelegate: NSObject, WKUIDelegate, WKNavigationDelegate {
    private let accountProvider: () -> ChatAccount?
    private let onTitleChange: (String) -> Void
    private let onClose: () -> Void
    private var titleObservation: NSKeyValueObservation?

    init(
        accountProvider: @escaping () -> ChatAccount?,
        onTitleChange: @escaping (String) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.accountProvider = accountProvider
        self.onTitleChange = onTitleChange
        self.onClose = onClose
        super.init()
    }

    func observe(webView: WKWebView) {
        titleObservation = webView.observe(\.title, options: [.new]) { [weak self, weak webView] _, _ in
            Task { @MainActor in
                guard let self, let webView else { return }
                self.onTitleChange(webView.title ?? "")
            }
        }
    }

    func teardown() {
        titleObservation?.invalidate()
        titleObservation = nil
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
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard let url = navigationAction.request.url,
              let account = accountProvider() else {
            return nil
        }
        let route = NavigationPolicyRouter.route(url: url, for: account, isNewWindow: true)
        switch route {
        case .openPopup, .allowInApp:
            if url.absoluteString.lowercased() != "about:blank" {
                // Keep nested OAuth / auth flows inside the controlled popup sheet and isolated data store.
                webView.load(navigationAction.request)
            }
        case .openExternalBrowser:
            if let scheme = url.scheme?.lowercased(),
               ["http", "https", "mailto", "tel", "sms", "facetime", "facetime-audio"].contains(scheme) {
                NSWorkspace.shared.open(url)
            }
        case .block:
            break
        }
        return nil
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
    private let onUnreadSignal: (UUID, String?, Int) -> Void
    private let onWebNotification: (UUID, WebNotificationSignal) -> Void
    private let onDomIncomingMessage: (UUID, IncomingDomMessageSignal) -> Void
    private let onOpenPopup: (UUID, WKWebView) -> Void
    private let onStatusMessage: (String, Bool) -> Void
    private let onNavigationStateChange: (UUID, WebNavigationState) -> Void

    private weak var observedWebView: WKWebView?
    private var observations: [NSKeyValueObservation] = []
    private var downloadDestinations: [ObjectIdentifier: URL] = [:]
    private var mediaCaptureDecisions: [String: WKPermissionDecision] = [:]
    private var lastDomCount: Int = 0
    private var navState = WebNavigationState()

    init(
        accountID: UUID,
        accountProvider: @escaping () -> ChatAccount?,
        onUnreadSignal: @escaping (UUID, String?, Int) -> Void,
        onWebNotification: @escaping (UUID, WebNotificationSignal) -> Void,
        onDomIncomingMessage: @escaping (UUID, IncomingDomMessageSignal) -> Void,
        onOpenPopup: @escaping (UUID, WKWebView) -> Void,
        onStatusMessage: @escaping (String, Bool) -> Void,
        onNavigationStateChange: @escaping (UUID, WebNavigationState) -> Void
    ) {
        self.accountID = accountID
        self.accountProvider = accountProvider
        self.onUnreadSignal = onUnreadSignal
        self.onWebNotification = onWebNotification
        self.onDomIncomingMessage = onDomIncomingMessage
        self.onOpenPopup = onOpenPopup
        self.onStatusMessage = onStatusMessage
        self.onNavigationStateChange = onNavigationStateChange
        super.init()
    }

    func attachObservers(to webView: WKWebView) {
        observations.removeAll()
        observedWebView = webView

        observations.append(observeMainActor(webView, keyPath: \.title) { [weak self] view in
            guard let self else { return }
            let title = view.title
            self.navState.title = title ?? ""
            self.onNavigationStateChange(self.accountID, self.navState)
            self.onUnreadSignal(self.accountID, title, self.lastDomCount)
        })

        observations.append(observeMainActor(webView, keyPath: \.url) { [weak self] view in
            guard let self else { return }
            self.navState.currentURL = view.url
            self.onNavigationStateChange(self.accountID, self.navState)
        })

        observations.append(observeMainActor(webView, keyPath: \.isLoading) { [weak self] view in
            guard let self else { return }
            self.navState.isLoading = view.isLoading
            self.onNavigationStateChange(self.accountID, self.navState)
        })

        observations.append(observeMainActor(webView, keyPath: \.estimatedProgress) { [weak self] view in
            guard let self else { return }
            self.navState.estimatedProgress = view.estimatedProgress
            self.onNavigationStateChange(self.accountID, self.navState)
        })

        observations.append(observeMainActor(webView, keyPath: \.canGoBack) { [weak self] view in
            guard let self else { return }
            self.navState.canGoBack = view.canGoBack
            self.onNavigationStateChange(self.accountID, self.navState)
        })

        observations.append(observeMainActor(webView, keyPath: \.canGoForward) { [weak self] view in
            guard let self else { return }
            self.navState.canGoForward = view.canGoForward
            self.onNavigationStateChange(self.accountID, self.navState)
        })
    }

    private func observeMainActor<Value>(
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
        case .allowInApp:
            decisionHandler(.allow)
        case .openPopup:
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
            decisionHandler(.download)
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
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        reportNavigationErrorIfRelevant(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        reportNavigationErrorIfRelevant(error)
    }

    private func reportNavigationErrorIfRelevant(_ error: Error) {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        if nsError.domain == "WebKitErrorDomain" && nsError.code == 102 {
            // Frame load interrupted by policy change (e.g., download or external browser redirect).
            return
        }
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
        guard let url = navigationAction.request.url ?? URL(string: "about:blank"),
              let account = accountProvider() else {
            return nil
        }

        let route = NavigationPolicyRouter.route(url: url, for: account, isNewWindow: true)
        switch route {
        case .openPopup, .allowInApp:
            let popupWebView = WKWebView(frame: NSRect(x: 0, y: 0, width: 520, height: 680), configuration: configuration)
            onOpenPopup(account.id, popupWebView)
            return popupWebView
        case .openExternalBrowser:
            NSWorkspace.shared.open(url)
            return nil
        case .block:
            return nil
        }
    }

    func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor ([URL]?) -> Void
    ) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.resolvesAliases = true

        if let window = webView.window ?? NSApp.keyWindow {
            Task { @MainActor in
                let response = await panel.beginSheetModal(for: window)
                completionHandler(response == .OK ? panel.urls : nil)
            }
        } else {
            let response = panel.runModal()
            completionHandler(response == .OK ? panel.urls : nil)
        }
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
        presentAlert(alert, attachedTo: webView.window) { [weak self] response in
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
        let alert = NSAlert()
        alert.messageText = accountProvider()?.name ?? "GV MultiChat"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        presentAlert(alert, attachedTo: webView.window) { _ in
            completionHandler()
        }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable (Bool) -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = accountProvider()?.name ?? "GV MultiChat"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        presentAlert(alert, attachedTo: webView.window) { response in
            completionHandler(response == .alertFirstButtonReturn)
        }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable (String?) -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = accountProvider()?.name ?? "GV MultiChat"
        alert.informativeText = prompt
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.stringValue = defaultText ?? ""
        alert.accessoryView = input
        presentAlert(alert, attachedTo: webView.window) { response in
            completionHandler(response == .alertFirstButtonReturn ? input.stringValue : nil)
        }
    }

    private func presentAlert(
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
