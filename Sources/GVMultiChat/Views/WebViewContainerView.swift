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

    func display(activeWebView: WKWebView, allWebViews: [WKWebView]) {
        self.activeWebView = activeWebView

        if backdropView.superview !== self {
            setupBackdrop()
        }

        let targetFrame = bounds.isEmpty ? NSRect(x: 0, y: 0, width: 920, height: 620) : bounds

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

        if let window {
            let responderView = window.firstResponder as? NSView
            let responderInBackgroundSibling = responderView.map {
                $0.isDescendant(of: self) && !$0.isDescendant(of: activeWebView)
            } ?? false
            if window.firstResponder == nil || window.firstResponder === window || responderInBackgroundSibling {
                window.makeFirstResponder(activeWebView)
            }
        }
    }
}

struct WebViewContainerView: NSViewRepresentable {
    let account: ChatAccount
    let viewModel: AppViewModel

    func makeNSView(context: Context) -> WebViewHostNSView {
        let host = WebViewHostNSView(frame: .zero)
        let webView = viewModel.webViewForAccount(account)
        host.display(activeWebView: webView, allWebViews: viewModel.allLoadedWebViews())
        return host
    }

    func updateNSView(_ nsView: WebViewHostNSView, context: Context) {
        let _ = viewModel.preloadedWebViewCount
        let webView = viewModel.webViewForAccount(account)
        nsView.display(activeWebView: webView, allWebViews: viewModel.allLoadedWebViews())
    }
}

struct PopupWebViewRepresentable: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> WKWebView {
        webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

struct PopupWebSheet: View {
    let session: PopupSession
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "lock.shield")
                    .foregroundStyle(.secondary)
                Text(session.title)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Button("Done") {
                    onClose()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)

            Divider()

            PopupWebViewRepresentable(webView: session.webView)
                .frame(minWidth: 500, minHeight: 620)
        }
    }
}
