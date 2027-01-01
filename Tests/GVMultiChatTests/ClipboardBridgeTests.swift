import AppKit
import Foundation
import Testing
import WebKit
@testable import GVMultiChatCore

@Suite("Zalo & WKWebView System Clipboard Bridge")
struct ClipboardBridgeTests {
    // Valid 1x1 transparent PNG
    private static let samplePNGData = Data(
        base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII="
    )!

    @Test("ClipboardWritePayload validates text, HTML, and image sizes and rejects empty or oversized payloads")
    func payloadValidation() {
        #expect(ClipboardWritePayload(text: "", html: nil, imageData: nil) == nil)
        #expect(ClipboardWritePayload(bridgeDictionary: [:]) == nil)

        let textPayload = ClipboardWritePayload(bridgeDictionary: [
            "text": "Chào bạn, đơn #1952 đã giao!",
            "source": "clipboard-writeText"
        ])
        #expect(textPayload?.text == "Chào bạn, đơn #1952 đã giao!")
        #expect(textPayload?.source == "clipboard-writeText")

        let dataURL = "data:image/png;base64,\(Self.samplePNGData.base64EncodedString())"
        let imgPayload = ClipboardWritePayload(bridgeDictionary: [
            "imageBase64": dataURL,
            "imageMime": "image/png",
            "source": "clipboard-write"
        ])
        #expect(imgPayload?.imageData == Self.samplePNGData)
        #expect(imgPayload?.imageMime == "image/png")

        // Oversized text rejected cleanly
        let huge = String(repeating: "a", count: ClipboardWritePayload.maxTextBytes + 10)
        #expect(ClipboardWritePayload(text: huge) == nil)
    }

    @Test("ClipboardBridgeWriter writes UTF-8 text, HTML, and PNG image cleanly to NSPasteboard")
    func pasteboardWriterRoundTrip() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("gvmc.clipboard.test.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }

        // 1. Plain Vietnamese UTF-8 text + HTML
        let richPayload = try #require(ClipboardWritePayload(
            text: "Đơn hàng #1952 — giao trước 17h nhé!",
            html: "<p>Đơn hàng <b>#1952</b> — giao trước 17h nhé!</p>",
            source: "zalo-copy"
        ))
        #expect(ClipboardBridgeWriter.write(richPayload, to: pasteboard))
        #expect(pasteboard.string(forType: .string) == "Đơn hàng #1952 — giao trước 17h nhé!")
        #expect(pasteboard.string(forType: .html) == "<p>Đơn hàng <b>#1952</b> — giao trước 17h nhé!</p>")

        // 2. HTML-only falls back to plain-text stripped representation for plain-text target apps
        let htmlOnly = try #require(ClipboardWritePayload(html: "<div>Dòng 1<br>Dòng 2</div>"))
        #expect(ClipboardBridgeWriter.write(htmlOnly, to: pasteboard))
        #expect(pasteboard.string(forType: .string) == "Dòng 1\nDòng 2")

        // 3. Image payload writes PNG & TIFF representations
        let imgPayload = try #require(ClipboardWritePayload(
            imageData: Self.samplePNGData,
            imageMime: "image/png",
            source: "zalo-image-copy"
        ))
        #expect(ClipboardBridgeWriter.write(imgPayload, to: pasteboard))
        #expect(pasteboard.data(forType: .png) == Self.samplePNGData)
        #expect(pasteboard.data(forType: .tiff) != nil)
    }

    @Test("Real WKWebView relays Zalo async 'Sao chép', right-click execCommand/copy event, and image ClipboardItem while blocking unsolicited writes")
    @MainActor
    func realWebViewZaloClipboardRelay() async throws {
        final class ClipboardCollector: NSObject, WKScriptMessageHandler {
            var payloads: [ClipboardWritePayload] = []
            func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
                guard let dict = message.body as? [String: Any],
                      dict["type"] as? String == "clipboardWrite",
                      let payload = ClipboardWritePayload(bridgeDictionary: dict) else {
                    return
                }
                payloads.append(payload)
            }
        }

        let collector = ClipboardCollector()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let controller = WKUserContentController()
        controller.add(collector, contentWorld: .defaultClient, name: WebViewScripts.bridgeHandlerName)
        controller.addUserScript(WKUserScript(
            source: WebViewScripts.bridgeScript(for: .zalo),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false,
            in: .defaultClient
        ))
        controller.addUserScript(WKUserScript(
            source: WebViewScripts.pageNotificationShimScript(for: .zalo),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false,
            in: .page
        ))
        config.userContentController = controller

        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: config)
        let zaloHTML = """
        <!doctype html>
        <html>
        <head><title>Zalo</title></head>
        <body>
          <div id="msg">Tin nhắn Zalo có dấu tiếng Việt 🚀 #1952</div>
          <button id="btn-sao-chep">Sao chép</button>
          <button id="btn-ctx-copy">Copy</button>
          <button id="btn-custom-copy">Custom Copy Event</button>
          <div id="status"></div>
          <script>
            document.getElementById('btn-sao-chep').addEventListener('click', function () {
              // Simulate Zalo's async copy handler that loses WebKit user activation
              setTimeout(function () {
                navigator.clipboard.writeText('Tin nhắn Zalo có dấu tiếng Việt 🚀 #1952')
                  .then(function () { document.getElementById('status').textContent = 'writeText_ok'; })
                  .catch(function (e) { document.getElementById('status').textContent = 'writeText_err:' + e; });
              }, 80);
            });
            document.getElementById('btn-ctx-copy').addEventListener('click', function () {
              var msg = document.getElementById('msg');
              var range = document.createRange();
              range.selectNodeContents(msg);
              var sel = window.getSelection();
              sel.removeAllRanges();
              sel.addRange(range);
              var ok = document.execCommand('copy');
              document.getElementById('status').textContent = ok ? 'exec_ok' : 'exec_fail';
            });
            document.getElementById('btn-custom-copy').addEventListener('click', function () {
              var handler = function (e) {
                e.clipboardData.setData('text/plain', 'Nội dung custom copy handler');
                e.clipboardData.setData('text/html', '<b>Nội dung custom copy handler</b>');
                e.preventDefault();
                document.removeEventListener('copy', handler);
              };
              document.addEventListener('copy', handler);
              document.execCommand('copy');
            });
          </script>
        </body>
        </html>
        """
        webView.loadHTMLString(zaloHTML, baseURL: URL(string: "https://chat.zalo.me/")!)
        try await Task.sleep(for: .milliseconds(450))

        // 0. Unsolicited background script WITHOUT user gesture MUST NOT relay to pasteboard
        _ = try? await webView.evaluateJavaScript("navigator.clipboard.writeText('hijack').catch(function(){});", in: nil, contentWorld: .page)
        try await Task.sleep(for: .milliseconds(150))
        #expect(collector.payloads.isEmpty)

        // 1. Click Zalo "Sao chép" async button -> relays cleanly to native clipboard bridge!
        _ = try await webView.evaluateJavaScript(
            "document.getElementById('btn-sao-chep').dispatchEvent(new MouseEvent('click', { bubbles: true }));",
            in: nil,
            contentWorld: .page
        )
        try await Task.sleep(for: .milliseconds(300))
        let asyncStatus = (try? await webView.evaluateJavaScript("document.getElementById('status').textContent", in: nil, contentWorld: .page) as? String) ?? ""
        #expect(asyncStatus == "writeText_ok")
        #expect(collector.payloads.last?.text == "Tin nhắn Zalo có dấu tiếng Việt 🚀 #1952")

        // Write relayed payload to an isolated NSPasteboard and verify exact readback
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("gvmc.zalo.e2e.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let relayed1 = try #require(collector.payloads.last)
        #expect(ClipboardBridgeWriter.write(relayed1, to: pasteboard))
        #expect(pasteboard.string(forType: .string) == "Tin nhắn Zalo có dấu tiếng Việt 🚀 #1952")

        // 2. Right-click / execCommand('copy') on selected Zalo message -> relays cleanly!
        let countBeforeCtx = collector.payloads.count
        _ = try await webView.evaluateJavaScript(
            "document.getElementById('btn-ctx-copy').dispatchEvent(new MouseEvent('click', { bubbles: true }));",
            in: nil,
            contentWorld: .page
        )
        try await Task.sleep(for: .milliseconds(200))
        #expect(collector.payloads.count > countBeforeCtx)
        #expect(collector.payloads.last?.text == "Tin nhắn Zalo có dấu tiếng Việt 🚀 #1952")

        // 3. Custom copy event using e.clipboardData.setData('text/plain' & 'text/html') -> relays both!
        let countBeforeCustom = collector.payloads.count
        _ = try await webView.evaluateJavaScript(
            "document.getElementById('btn-custom-copy').dispatchEvent(new MouseEvent('click', { bubbles: true }));",
            in: nil,
            contentWorld: .page
        )
        try await Task.sleep(for: .milliseconds(200))
        #expect(collector.payloads.count > countBeforeCustom)
        #expect(collector.payloads.last?.text == "Nội dung custom copy handler")
        #expect(collector.payloads.last?.html == "<b>Nội dung custom copy handler</b>")

        // 4. Verify DOM relay attribute was scrubbed immediately (never left lingering in DOM)
        let leftoverAttr = try await webView.evaluateJavaScript(
            "document.documentElement.getAttribute('data-gvmc-clipboard-relay')",
            in: nil,
            contentWorld: .page
        )
        #expect(leftoverAttr == nil || leftoverAttr is NSNull)
    }
}
