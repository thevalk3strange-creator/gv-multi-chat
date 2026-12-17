import AppKit
import GVMultiChatCore
import SwiftUI
import WebKit

/// Persistent AppKit container that keeps loaded `WKWebView` instances alive across tab switches.
final class WebViewHostNSView: NSView {
    func display(webView: WKWebView) {
        if webView.superview !== self {
            webView.frame = bounds
            webView.autoresizingMask = [.width, .height]
            addSubview(webView)
        }
        for subview in subviews {
            subview.isHidden = (subview !== webView)
        }
        if let window {
            let responderView = window.firstResponder as? NSView
            let responderInHiddenSibling = responderView.map {
                $0.isDescendant(of: self) && !$0.isDescendant(of: webView)
            } ?? false
            if window.firstResponder == nil || window.firstResponder === window || responderInHiddenSibling {
                window.makeFirstResponder(webView)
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
        host.display(webView: webView)
        return host
    }

    func updateNSView(_ nsView: WebViewHostNSView, context: Context) {
        let webView = viewModel.webViewForAccount(account)
        nsView.display(webView: webView)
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
