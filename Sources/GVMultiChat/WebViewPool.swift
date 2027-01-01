import Foundation
import GVMultiChatCore
import WebKit

/// Keeps one isolated, cached `WKWebView` alive per account for instant switching without reloading.
@MainActor
final class WebViewPool {
    private struct AppliedBackgroundMediaState: Equatable {
        let paused: Bool
        let keepPageVisible: Bool
        let preventInactiveThrottling: Bool
    }

    private struct Entry {
        let webView: WKWebView
        let coordinator: WebViewCoordinator
        var loadedURLString: String
        var hasYouTubeEnhancerScript: Bool
        var hasYouTubeRuleList: Bool
        var desiredYouTubeAdBlockEnabled: Bool
        var lastAppliedBackgroundMediaState: AppliedBackgroundMediaState?
    }

    private var entries: [UUID: Entry] = [:]
    private var youtubeRuleList: WKContentRuleList?
    private var youtubeRuleListCompileTask: Task<WKContentRuleList?, Never>?
    private(set) var youtubeRuleListCompileError: String?

    var isYouTubeRuleListCompiled: Bool {
        youtubeRuleList != nil
    }

    func ensureYouTubeRuleListCompiled() async -> WKContentRuleList? {
        if let youtubeRuleList {
            return youtubeRuleList
        }
        if let existingTask = youtubeRuleListCompileTask {
            return await existingTask.value
        }

        let task = Task<WKContentRuleList?, Never> { @MainActor [weak self] in
            do {
                let compiled = try await YouTubeAdBlocker.compileContentRuleList()
                self?.youtubeRuleList = compiled
                self?.youtubeRuleListCompileError = nil
                NSLog("[GVMultiChat] Compiled WKContentRuleList '%@' successfully.", YouTubeAdBlocker.ruleListIdentifier)
                return compiled
            } catch {
                self?.youtubeRuleListCompileError = error.localizedDescription
                NSLog("[GVMultiChat] Failed to compile WKContentRuleList '%@': %@", YouTubeAdBlocker.ruleListIdentifier, error.localizedDescription)
                return nil
            }
        }
        youtubeRuleListCompileTask = task
        let result = await task.value
        if result == nil {
            youtubeRuleListCompileTask = nil
        }
        return result
    }

    var allWebViews: [WKWebView] {
        entries.values.map(\.webView)
    }

    var loadedAccountIDs: Set<UUID> {
        Set(entries.keys)
    }

    func existingWebView(for accountID: UUID) -> WKWebView? {
        entries[accountID]?.webView
    }

    func webView(
        for account: ChatAccount,
        initialURL: URL? = nil,
        accountProvider: @escaping (UUID) -> ChatAccount?,
        canOpenPopup: @escaping (UUID) -> Bool,
        onUnreadSignal: @escaping (UUID, String?, Int) -> Void,
        onWebNotification: @escaping (UUID, WebNotificationSignal) -> Void,
        onDomIncomingMessage: @escaping (UUID, IncomingDomMessageSignal) -> Void,
        onBaselineSeen: @escaping (UUID, [BaselineSeenItem]) -> Void = { _, _ in },
        onClipboardWrite: @escaping (UUID, ClipboardWritePayload) -> Void = { _, _ in },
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
            onBaselineSeen: onBaselineSeen,
            onClipboardWrite: onClipboardWrite,
            onOpenPopup: onOpenPopup,
            onStatusMessage: onStatusMessage,
            onNavigationStateChange: onNavigationStateChange,
            onPageNavigationReady: onPageNavigationReady
        )

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = SessionIdentity.websiteDataStore(for: account)
        WebKitUIHelper.applyDesktopSafariDefaults(to: configuration)
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.preferences.inactiveSchedulingPolicy =
            BackgroundMediaPolicy.shouldPreventInactiveThrottling(for: account, currentURL: initialURL)
            ? .none
            : .throttle

        let userContentController = WKUserContentController()
        // Run the DOM unread observer, conversation navigation helpers, and native message handler inside
        // WebKit's isolated `.defaultClient` content world so webpages NEVER see `window.webkit.messageHandlers`
        // or `window.__gv*` globals (matching native desktop Safari and preventing Meta/Instagram anti-bot blocks).
        let clientBridgeScript = WKUserScript(
            source: WebViewScripts.bridgeScript(for: account),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: account.template.isMediaChannel,
            in: .defaultClient
        )
        let pageNotificationShim = WKUserScript(
            source: WebViewScripts.pageNotificationShimScript(for: account.template),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false,
            in: .page
        )
        userContentController.addUserScript(clientBridgeScript)
        userContentController.addUserScript(pageNotificationShim)

        var hasYouTubeEnhancerScript = false
        var hasYouTubeRuleList = false
        if account.template.supportsYouTubeAdBlock {
            let ytScript = WKUserScript(
                source: YouTubeAdBlocker.enhancementScript(
                    adBlockEnabled: account.adBlockEnabled,
                    template: account.template
                ),
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            )
            userContentController.addUserScript(ytScript)
            hasYouTubeEnhancerScript = true
        }

        let shouldAttachRuleList = YouTubeAdBlocker.shouldApplyAdBlock(for: account)
        if shouldAttachRuleList, let compiledRuleList = youtubeRuleList {
            userContentController.add(compiledRuleList)
            hasYouTubeRuleList = true
        }
        userContentController.add(
            WeakScriptMessageHandler(coordinator),
            contentWorld: .defaultClient,
            name: WebViewScripts.bridgeHandlerName
        )
        configuration.userContentController = userContentController

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isInspectable = WebKitUIHelper.isWebInspectorEnabled
        webView.allowsBackForwardNavigationGestures = true
        webView.navigationDelegate = coordinator
        webView.uiDelegate = coordinator
        coordinator.attachObservers(to: webView)

        entries[account.id] = Entry(
            webView: webView,
            coordinator: coordinator,
            loadedURLString: account.urlString,
            hasYouTubeEnhancerScript: hasYouTubeEnhancerScript,
            hasYouTubeRuleList: hasYouTubeRuleList,
            desiredYouTubeAdBlockEnabled: shouldAttachRuleList,
            lastAppliedBackgroundMediaState: nil
        )

        if let url = initialURL ?? account.url {
            if shouldAttachRuleList && !hasYouTubeRuleList {
                // Compile WKContentRuleList before the initial YouTube / YouTube Music load
                // so the very first navigation is already ad-filtered.
                let accountID = account.id
                let preferredURL = initialURL
                Task { @MainActor [weak self, weak webView] in
                    guard let self, let webView else { return }
                    let compiled = await self.ensureYouTubeRuleListCompiled()
                    guard var entry = self.entries[accountID], entry.webView === webView else { return }
                    let currentAccount = accountProvider(accountID) ?? account
                    if let compiled,
                       entry.desiredYouTubeAdBlockEnabled,
                       YouTubeAdBlocker.shouldApplyAdBlock(for: currentAccount),
                       !entry.hasYouTubeRuleList {
                        webView.configuration.userContentController.add(compiled)
                        entry.hasYouTubeRuleList = true
                        self.entries[accountID] = entry
                    }
                    if webView.url == nil && !webView.isLoading, let targetURL = preferredURL ?? currentAccount.url {
                        webView.load(URLRequest(url: targetURL))
                    }
                }
            } else {
                webView.load(URLRequest(url: url))
            }
        }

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

    func applyWebInspectorEnabled(_ enabled: Bool) {
        for entry in entries.values {
            entry.webView.isInspectable = enabled
        }
    }

    func invalidateCachedBackgroundMediaState(for accountID: UUID) {
        entries[accountID]?.lastAppliedBackgroundMediaState = nil
    }

    func applyBackgroundMediaState(
        for accountID: UUID,
        paused: Bool,
        keepPageVisible: Bool = false,
        preventInactiveThrottling: Bool = false,
        force: Bool = false
    ) {
        guard var entry = entries[accountID] else { return }
        let nextState = AppliedBackgroundMediaState(
            paused: paused,
            keepPageVisible: keepPageVisible,
            preventInactiveThrottling: preventInactiveThrottling
        )
        if !force, entry.lastAppliedBackgroundMediaState == nextState {
            return
        }
        entry.lastAppliedBackgroundMediaState = nextState
        entries[accountID] = entry
        let webView = entry.webView
        webView.configuration.preferences.inactiveSchedulingPolicy = preventInactiveThrottling ? .none : .throttle
        if paused {
            webView.pauseAllMediaPlayback()
        }
        // Never evaluate main-world JS on auth/login/2FA/checkpoint pages so Meta/Instagram/Google
        // anti-bot checks never see injected `__gv*` globals.
        if let currentURL = webView.url, NavigationPolicyRouter.isAuthURL(currentURL) {
            return
        }
        let visibilityScript = BackgroundMediaPolicy.setKeepPageVisibleScript(keepVisible: keepPageVisible)
        webView.evaluateJavaScript(visibilityScript) { _, _ in }
        let script = BackgroundMediaPolicy.setPausedScript(paused: paused)
        webView.evaluateJavaScript(script) { _, _ in }
    }

    func applyYouTubeAdBlockState(for account: ChatAccount) {
        guard var entry = entries[account.id] else { return }
        let webView = entry.webView
        let controller = webView.configuration.userContentController
        let enabled = YouTubeAdBlocker.shouldApplyAdBlock(for: account)
        entry.desiredYouTubeAdBlockEnabled = enabled

        // Rebuild user scripts so future page reloads start with the exact current template
        // and adBlockEnabled preference (never reverting to stale creation-time state).
        controller.removeAllUserScripts()
        controller.addUserScript(
            WKUserScript(
                source: WebViewScripts.bridgeScript(for: account),
                injectionTime: .atDocumentStart,
                forMainFrameOnly: account.template.isMediaChannel,
                in: .defaultClient
            )
        )
        controller.addUserScript(
            WKUserScript(
                source: WebViewScripts.pageNotificationShimScript(for: account.template),
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false,
                in: .page
            )
        )

        if account.template.supportsYouTubeAdBlock {
            let source = YouTubeAdBlocker.enhancementScript(
                adBlockEnabled: account.adBlockEnabled,
                template: account.template
            )
            controller.addUserScript(
                WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true)
            )
            let needsInitialRuntimeInstall = !entry.hasYouTubeEnhancerScript
            entry.hasYouTubeEnhancerScript = true
            entries[account.id] = entry

            if needsInitialRuntimeInstall {
                webView.evaluateJavaScript(source) { _, _ in }
            }

            if enabled {
                if let compiled = youtubeRuleList {
                    if !entry.hasYouTubeRuleList {
                        controller.add(compiled)
                        entry.hasYouTubeRuleList = true
                        entries[account.id] = entry
                    }
                } else {
                    let accountID = account.id
                    Task { @MainActor [weak self, weak webView] in
                        guard let self, let webView else { return }
                        guard let compiled = await self.ensureYouTubeRuleListCompiled() else { return }
                        guard var latest = self.entries[accountID],
                              latest.webView === webView,
                              latest.desiredYouTubeAdBlockEnabled else {
                            return
                        }
                        if !latest.hasYouTubeRuleList {
                            webView.configuration.userContentController.add(compiled)
                            latest.hasYouTubeRuleList = true
                            self.entries[accountID] = latest
                        }
                    }
                }
            } else if entry.hasYouTubeRuleList {
                controller.removeAllContentRuleLists()
                entry.hasYouTubeRuleList = false
                entries[account.id] = entry
            }

            webView.evaluateJavaScript(YouTubeAdBlocker.setAdBlockEnabledScript(enabled: enabled)) { _, _ in }
        } else {
            if entry.hasYouTubeRuleList {
                controller.removeAllContentRuleLists()
                entry.hasYouTubeRuleList = false
            }
            let wasInstalled = entry.hasYouTubeEnhancerScript
            entry.hasYouTubeEnhancerScript = false
            entries[account.id] = entry
            if wasInstalled {
                webView.evaluateJavaScript(YouTubeAdBlocker.setAdBlockEnabledScript(enabled: false)) { _, _ in }
            }
        }
    }

    func applyDomObserverState(for accountID: UUID, enabled: Bool) {
        guard let webView = entries[accountID]?.webView else { return }
        let script = IdleSleepPolicy.setDomObserverEnabledScript(enabled: enabled)
        webView.evaluateJavaScript(script, in: nil, in: .defaultClient) { _ in }
    }

    func isPlayingAudio(for accountID: UUID) async -> Bool {
        guard let webView = entries[accountID]?.webView else { return false }

        // Check native WebKit playback state first so active background music (YouTube Music / SoundCloud)
        // avoids periodic JS main-thread evaluation during 30s idle-sleep sweeps.
        if await requestNativePlaybackIsPlaying(in: webView, timeoutSeconds: 1.0) {
            return true
        }
        guard entries[accountID]?.webView === webView else { return false }

        return await evaluateBoolScript(IdleSleepPolicy.isPlayingMediaScript, in: webView, timeoutSeconds: 1.5)
    }

    private func evaluateBoolScript(
        _ script: String,
        in webView: WKWebView,
        timeoutSeconds: TimeInterval
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            var resumed = false
            let finish: @MainActor (Bool) -> Void = { value in
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: value)
            }

            let timeoutTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                finish(false)
            }

            webView.evaluateJavaScript(script) { raw, _ in
                Task { @MainActor in
                    timeoutTask.cancel()
                    let isTrue = (raw as? Bool) ?? (raw as? NSNumber)?.boolValue ?? false
                    finish(isTrue)
                }
            }
        }
    }

    private func requestNativePlaybackIsPlaying(
        in webView: WKWebView,
        timeoutSeconds: TimeInterval
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            var resumed = false
            let finish: @MainActor (Bool) -> Void = { value in
                guard !resumed else { return }
                resumed = true
                continuation.resume(returning: value)
            }

            let timeoutTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                finish(false)
            }

            webView.requestMediaPlaybackState { state in
                Task { @MainActor in
                    timeoutTask.cancel()
                    finish(state == .playing)
                }
            }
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

    /// Cleanly tears down a loaded `WKWebView` to release its WebContent process RAM while
    /// preserving the account's persistent `WKWebsiteDataStore` (cookies/login session).
    /// Returns the last validated HTTP(S) URL so waking the tab resumes where the user left off.
    @discardableResult
    func sleepWebView(for accountID: UUID) -> URL? {
        guard let entry = entries.removeValue(forKey: accountID) else {
            return nil
        }
        let lastURL = IdleSleepPolicy.validatedRestoreURL(from: entry.webView.url)
        teardownEntry(entry)
        return lastURL
    }

    func removeWebView(for accountID: UUID, clearSessionData: Bool) {
        if let entry = entries.removeValue(forKey: accountID) {
            teardownEntry(entry)
        }

        if clearSessionData {
            Task {
                try? await SessionIdentity.removeWebsiteDataStore(for: accountID)
            }
        }
    }

    private func teardownEntry(_ entry: Entry) {
        entry.webView.pauseAllMediaPlayback()
        entry.webView.closeAllMediaPresentations(completionHandler: nil)
        entry.webView.stopLoading()
        entry.webView.navigationDelegate = nil
        entry.webView.uiDelegate = nil
        let controller = entry.webView.configuration.userContentController
        controller.removeAllContentRuleLists()
        controller.removeScriptMessageHandler(
            forName: WebViewScripts.bridgeHandlerName,
            contentWorld: .defaultClient
        )
        controller.removeAllScriptMessageHandlers()
        controller.removeAllUserScripts()
        entry.coordinator.teardown()
        entry.webView.removeFromSuperview()
    }

    func teardownAll() {
        for accountID in Array(entries.keys) {
            removeWebView(for: accountID, clearSessionData: false)
        }
    }
}
