import AppKit
import GVMultiChatCore
import SwiftUI
import WebKit

/// Persistent AppKit container that keeps all loaded `WKWebView` instances attached and unhidden
/// (behind an opaque backdrop when inactive) so macOS WebKit does not suspend background channels.
final class WebViewHostNSView: NSView {
    private let backdropView = NSView()
    private weak var activeWebView: WKWebView?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupBackdrop()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupBackdrop()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let activeWebView {
            focusIfNeeded(for: activeWebView)
        }
    }

    private func setupBackdrop() {
        backdropView.wantsLayer = true
        backdropView.autoresizingMask = [.width, .height]
        backdropView.frame = bounds
        updateBackdropColor()
        addSubview(backdropView)
    }

    private func updateBackdropColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            backdropView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackdropColor()
    }

    override func layout() {
        super.layout()
        backdropView.frame = bounds
        for subview in subviews where subview !== backdropView {
            subview.frame = bounds
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard bounds.contains(point), let activeWebView else {
            return nil
        }
        let converted = convert(point, to: activeWebView)
        return activeWebView.hitTest(converted) ?? self
    }

    func display(activeWebView: WKWebView?, allWebViews: [WKWebView]) {
        // Fast-path no-op when the active WebView and attached subviews are already in exact order.
        if self.activeWebView === activeWebView,
           backdropView.superview === self,
           subviews.count == allWebViews.count + 1 {
            let orderValid: Bool
            if let activeWebView {
                orderValid = subviews.last === activeWebView
                    && subviews.count >= 2
                    && subviews[subviews.count - 2] === backdropView
                    && !activeWebView.isHidden
            } else {
                orderValid = subviews.last === backdropView
            }
            if orderValid {
                var allAttached = true
                for candidate in allWebViews {
                    if candidate.superview !== self || candidate.isHidden {
                        allAttached = false
                        break
                    }
                }
                if allAttached {
                    if let activeWebView {
                        focusIfNeeded(for: activeWebView)
                    }
                    return
                }
            }
        }

        self.activeWebView = activeWebView

        if backdropView.superview !== self {
            setupBackdrop()
        }

        let targetFrame = bounds.isEmpty ? NSRect(x: 0, y: 0, width: 920, height: 620) : bounds

        // Detach any stale WebViews that have been slept or removed from the pool.
        let allowedSet = Set(allWebViews.map(ObjectIdentifier.init))
        for subview in subviews where subview !== backdropView && !allowedSet.contains(ObjectIdentifier(subview)) {
            subview.removeFromSuperview()
        }

        // Keep background WebViews attached and non-hidden below the opaque backdrop so
        // WebKit timers, MutationObservers, and chat WebSockets stay alive in real time.
        for candidate in allWebViews where candidate !== activeWebView {
            if candidate.superview !== self {
                candidate.frame = targetFrame
                candidate.autoresizingMask = [.width, .height]
                addSubview(candidate, positioned: .below, relativeTo: backdropView)
            }
            if candidate.isHidden {
                candidate.isHidden = false
            }
        }

        guard let activeWebView else {
            // Keep backdrop on top when active tab is manually sleeping so background keep-alive WebViews stay hidden behind it.
            if subviews.last !== backdropView {
                let backdropPtr = Unmanaged.passUnretained(backdropView).toOpaque()
                var ctx = backdropPtr
                withUnsafeMutablePointer(to: &ctx) { ctxPtr in
                    sortSubviews({ viewA, viewB, rawCtx in
                        guard let rawCtx else { return .orderedSame }
                        let bRaw = rawCtx.assumingMemoryBound(to: UnsafeMutableRawPointer.self).pointee
                        let rA = Unmanaged.passUnretained(viewA).toOpaque() == bRaw ? 1 : 0
                        let rB = Unmanaged.passUnretained(viewB).toOpaque() == bRaw ? 1 : 0
                        if rA < rB { return .orderedAscending }
                        if rA > rB { return .orderedDescending }
                        return .orderedSame
                    }, context: ctxPtr)
                }
            }
            return
        }

        if activeWebView.superview !== self {
            activeWebView.frame = targetFrame
            activeWebView.autoresizingMask = [.width, .height]
            addSubview(activeWebView, positioned: .above, relativeTo: backdropView)
        }

        // Reorder in-place without detaching existing WKWebViews from the window.
        let needsReorder = subviews.last !== activeWebView
            || (subviews.count >= 2 && subviews[subviews.count - 2] !== backdropView)
        if needsReorder {
            let backdropPtr = Unmanaged.passUnretained(backdropView).toOpaque()
            let activePtr = Unmanaged.passUnretained(activeWebView).toOpaque()
            var context = (backdropPtr, activePtr)
            withUnsafeMutablePointer(to: &context) { ctxPtr in
                sortSubviews({ viewA, viewB, rawCtx in
                    guard let rawCtx else { return .orderedSame }
                    let (backdropRaw, activeRaw) = rawCtx.assumingMemoryBound(
                        to: (UnsafeMutableRawPointer, UnsafeMutableRawPointer).self
                    ).pointee
                    func rank(_ view: NSView) -> Int {
                        let ptr = Unmanaged.passUnretained(view).toOpaque()
                        if ptr == activeRaw { return 2 }
                        if ptr == backdropRaw { return 1 }
                        return 0
                    }
                    let rA = rank(viewA)
                    let rB = rank(viewB)
                    if rA < rB { return .orderedAscending }
                    if rA > rB { return .orderedDescending }
                    return .orderedSame
                }, context: ctxPtr)
            }
        }

        if activeWebView.isHidden {
            activeWebView.isHidden = false
        }

        focusIfNeeded(for: activeWebView)
    }

    private func focusIfNeeded(for activeWebView: WKWebView) {
        guard let window else { return }
        let responderView = window.firstResponder as? NSView
        let responderInBackgroundSibling = responderView.map {
            $0.isDescendant(of: self) && !$0.isDescendant(of: activeWebView)
        } ?? false
        if window.firstResponder == nil || window.firstResponder === window || responderInBackgroundSibling {
            window.makeFirstResponder(activeWebView)
        }
    }
}

struct WebViewContainerView: NSViewRepresentable {
    let account: ChatAccount
    let viewModel: AppViewModel

    func makeNSView(context: Context) -> WebViewHostNSView {
        let host = WebViewHostNSView(frame: .zero)
        let activeWebView = viewModel.isSelectedAccountManuallySlept
            ? nil
            : viewModel.webViewForAccount(account)
        host.display(activeWebView: activeWebView, allWebViews: viewModel.allLoadedWebViews())
        return host
    }

    func updateNSView(_ nsView: WebViewHostNSView, context: Context) {
        let _ = viewModel.preloadedWebViewCount
        let _ = viewModel.loadedAccountIDs
        let activeWebView = viewModel.isSelectedAccountManuallySlept
            ? nil
            : viewModel.webViewForAccount(account)
        nsView.display(activeWebView: activeWebView, allWebViews: viewModel.allLoadedWebViews())
    }
}

/// Lightweight native placeholder displayed when the currently selected tab was manually slept.
struct SleepingTabPlaceholderView: View {
    let account: ChatAccount
    let lastURL: URL?
    let onWake: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            ZStack(alignment: .bottomTrailing) {
                ChannelLogoView(
                    template: account.template,
                    url: lastURL ?? account.url,
                    colorHex: account.colorHex,
                    size: 56
                )
                .opacity(0.75)

                Image(systemName: "moon.zzz.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(6)
                    .background(Circle().fill(Color.accentColor))
                    .offset(x: 6, y: 6)
            }

            VStack(spacing: 4) {
                Text("\(account.name) is Sleeping")
                    .font(.title3.weight(.semibold))

                Text("This tab was put to sleep to free WebKit RAM. Your login session and cookies are preserved.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)

                if let host = (lastURL ?? account.url)?.host, !host.isEmpty {
                    Text(host)
                        .font(.caption.monospaced())
                        .foregroundStyle(.tertiary)
                        .padding(.top, 2)
                }
            }

            Button {
                onWake()
            } label: {
                Label("Wake Tab", systemImage: "bolt.fill")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }
}

struct PopupWebViewRepresentable: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> WebViewHostNSView {
        let host = WebViewHostNSView(frame: .zero)
        host.display(activeWebView: webView, allWebViews: [webView])
        return host
    }

    func updateNSView(_ nsView: WebViewHostNSView, context: Context) {
        nsView.display(activeWebView: webView, allWebViews: [webView])
    }
}

struct PopupWebSheet: View {
    let session: PopupSession
    let onClose: () -> Void

    private var safeExternalURL: URL? {
        [session.currentURL, session.lastAttemptedURL]
            .compactMap { $0 }
            .first(where: isSafeWebURL)
    }

    private func isSafeWebURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    session.webView.goBack()
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.borderless)
                .disabled(!session.canGoBack)
                .help("Back")

                Button {
                    retryLoad()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Reload")

                Image(systemName: "lock.shield")
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 1) {
                    Text(session.title)
                        .font(.headline)
                        .lineLimit(1)
                    if let host = safeExternalURL?.host, !host.isEmpty {
                        Text(host)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                if let externalURL = safeExternalURL {
                    Button {
                        NSWorkspace.shared.open(externalURL)
                    } label: {
                        Image(systemName: "safari")
                    }
                    .buttonStyle(.borderless)
                    .help("Open in Default Browser")
                }

                Button("Done") {
                    onClose()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.bar)

            if session.isLoading {
                ProgressView(value: max(0.05, session.estimatedProgress))
                    .progressViewStyle(.linear)
                    .frame(height: 2)
            } else {
                Divider()
            }

            ZStack {
                PopupWebViewRepresentable(webView: session.webView)

                if let errorMessage = session.lastError, !session.isLoading {
                    ContentUnavailableView {
                        Label("Unable to Load Sign-In Page", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(errorMessage)
                    } actions: {
                        Button("Retry") {
                            retryLoad()
                        }
                        .buttonStyle(.borderedProminent)

                        if let externalURL = safeExternalURL {
                            Button("Open in Browser") {
                                NSWorkspace.shared.open(externalURL)
                            }
                        }
                    }
                    .background(.background)
                }
            }
            .frame(
                minWidth: 520,
                idealWidth: session.preferredSize.width,
                minHeight: 620,
                idealHeight: session.preferredSize.height
            )
        }
    }

    private func retryLoad() {
        if let current = session.webView.url, isSafeWebURL(current) {
            session.webView.reload()
        } else if let targetURL = session.lastAttemptedURL {
            session.webView.load(URLRequest(url: targetURL))
        }
    }
}
