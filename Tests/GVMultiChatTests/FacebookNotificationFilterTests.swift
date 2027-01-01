import Foundation
import JavaScriptCore
import Testing
import WebKit
@testable import GVMultiChatCore

@Suite("Facebook/Messenger Filter, Accuracy & Persistent Cross-Restart Dedup")
struct FacebookNotificationFilterTests {
    @Test("Acceptance #1: Blocks 'Create story / Facebook / Duc Anh' and all Facebook non-message notifications by default")
    func blocksFacebookNonMessageNotifications() {
        // Exact user-reported evidence from macOS Notification Center
        #expect(!FacebookNotificationFilter.shouldAllowNotification(
            template: .facebook,
            accountName: "Facebook",
            currentURL: URL(string: "https://www.facebook.com/"),
            title: "Create story",
            body: "Duc Anh",
            source: .domIncomingMessage
        ))
        #expect(!FacebookNotificationFilter.shouldAllowNotification(
            template: .facebook,
            accountName: "Facebook",
            currentURL: URL(string: "https://www.facebook.com/"),
            title: "Create story",
            body: "Duc Anh",
            source: .webNotification
        ))
        #expect(!FacebookNotificationFilter.shouldAllowNotification(
            template: .messenger,
            accountName: "Messenger",
            currentURL: URL(string: "https://www.messenger.com/"),
            title: "Create story",
            body: "Duc Anh",
            source: .webNotification
        ))

        let blockedSamples: [(title: String, body: String, href: String?)] = [
            ("Facebook", "Duc Anh vừa thêm vào tin của họ", "https://www.facebook.com/stories/123/"),
            ("Facebook", "Duc Anh added to their story", "https://www.facebook.com/stories/123/"),
            ("Tạo tin", "Duc Anh", "/stories/create/"),
            ("Facebook", "Minh Anh đã thích bài viết của bạn", "https://www.facebook.com/posts/999/"),
            ("Facebook", "Lan commented on your post", "https://www.facebook.com/posts/999/"),
            ("Facebook", "Huy đã bình luận về ảnh của bạn", "https://www.facebook.com/photo/?fbid=1"),
            ("Facebook", "Nam đã đăng một bài viết mới trong nhóm Sale", "https://www.facebook.com/groups/123/"),
            ("Facebook", "Hôm nay là sinh nhật của Khánh", "https://www.facebook.com/events/birthdays/"),
            ("Facebook", "Bạn có một kỷ niệm để nhìn lại", "https://www.facebook.com/memories/"),
            ("Facebook", "Nguyễn B đã gửi lời mời kết bạn", "https://www.facebook.com/friends/requests/"),
            ("Facebook", "Gợi ý cho bạn: Video mới", "https://www.facebook.com/reel/555/"),
            ("Facebook", "Trang XYZ đang phát trực tiếp", "https://www.facebook.com/live/555/"),
            ("Facebook", "facebook unread", nil),
            ("Facebook", "New message (1 unread)", nil),
            ("Facebook", "You have 3 unread messages", nil),
            ("Messenger", "New message (2 unread)", nil),
            ("Messenger", "facebook unread", nil),
            ("Facebook", "Unknown feed update without messenger context", "https://www.facebook.com/")
        ]

        for sample in blockedSamples {
            #expect(
                !FacebookNotificationFilter.shouldAllowNotification(
                    template: .facebook,
                    accountName: "Facebook",
                    currentURL: URL(string: "https://www.facebook.com/"),
                    title: sample.title,
                    body: sample.body,
                    conversationHref: sample.href,
                    source: .webNotification
                ),
                "Expected Facebook non-message/generic notification to be blocked: \(sample.title) | \(sample.body)"
            )
        }

        // Generic unread-count fallback is strictly disabled for Facebook & Messenger (enabled for Zalo/Lark)
        #expect(!FacebookNotificationFilter.allowsUnreadSummaryFallback(for: .facebook))
        #expect(!FacebookNotificationFilter.allowsUnreadSummaryFallback(for: .messenger))
        #expect(FacebookNotificationFilter.allowsUnreadSummaryFallback(for: .zalo))
        #expect(FacebookNotificationFilter.allowsUnreadSummaryFallback(for: .lark))

        // Preference defaults to OFF (false)
        let suiteName = "gvmc.test.fbfilter.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        #expect(FacebookNotificationFilter.loadAllowNonMessageNotifications(from: defaults) == false)
    }

    @Test("Acceptance #2: Extracts real sender + newest message content for Messenger (text, wrapped, media, reaction, multiline)")
    func extractsRealMessengerSenderAndBody() {
        // 1. Generic "Messenger" title with "Sender: Body"
        let wrapped1 = FacebookNotificationFilter.extractMessengerSenderAndBody(
            rawTitle: "Messenger",
            rawBody: "Phúc Vinh: Anh ơi kiểm tra giúp em đơn 1952 nhé",
            accountName: "Messenger",
            templateDisplayName: "Messenger"
        )
        #expect(wrapped1.sender == "Phúc Vinh")
        #expect(wrapped1.body == "Anh ơi kiểm tra giúp em đơn 1952 nhé")
        #expect(wrapped1.didUnwrapSender)

        // 2. Generic "Facebook" title with "Sender: Body" -> allowed if Messenger message
        let wrapped2 = FacebookNotificationFilter.extractMessengerSenderAndBody(
            rawTitle: "(1) Facebook",
            rawBody: "Lê Thị Hoa: Shop ơi gửi hàng chưa ạ?",
            accountName: "Facebook",
            templateDisplayName: "Facebook"
        )
        #expect(wrapped2.sender == "Lê Thị Hoa")
        #expect(wrapped2.body == "Shop ơi gửi hàng chưa ạ?")

        // 3. Action-wrapped title for media/sticker/voice with generic/empty body
        let photoMsg = FacebookNotificationFilter.extractMessengerSenderAndBody(
            rawTitle: "Phúc Vinh đã gửi một ảnh",
            rawBody: "New message",
            accountName: "Messenger",
            templateDisplayName: "Messenger"
        )
        #expect(photoMsg.sender == "Phúc Vinh")
        #expect(photoMsg.body == "Đã gửi một ảnh")

        // 4. Reaction on a Messenger message (ALLOWED — distinct from liking a Facebook post!)
        let reactionMsg = FacebookNotificationFilter.extractMessengerSenderAndBody(
            rawTitle: "Messenger",
            rawBody: "Phúc Vinh đã bày tỏ cảm xúc ❤️ về tin nhắn của bạn",
            accountName: "Messenger",
            templateDisplayName: "Messenger"
        )
        #expect(reactionMsg.sender == "Phúc Vinh")
        #expect(reactionMsg.body.contains("❤️"))
        #expect(FacebookNotificationFilter.shouldAllowNotification(
            template: .messenger,
            accountName: "Messenger",
            currentURL: URL(string: "https://www.messenger.com/t/998877/"),
            title: "Messenger",
            body: "Phúc Vinh đã bày tỏ cảm xúc ❤️ về tin nhắn của bạn",
            source: .webNotification
        ))

        // 5. Multiline message normalized cleanly
        let multiLine = FacebookNotificationFilter.extractMessengerSenderAndBody(
            rawTitle: "Phúc Vinh",
            rawBody: "Dòng 1: kiểm tra đơn\nDòng 2: giao trước 5h nhé",
            accountName: "Messenger",
            templateDisplayName: "Messenger"
        )
        #expect(multiLine.sender == "Phúc Vinh")
        #expect(multiLine.body == "Dòng 1: kiểm tra đơn Dòng 2: giao trước 5h nhé")

        // 6. Real Messenger message mentioning "marketplace" or "sinh nhật" MUST NOT be falsely blocked!
        #expect(FacebookNotificationFilter.shouldAllowNotification(
            template: .messenger,
            accountName: "Messenger",
            currentURL: URL(string: "https://www.messenger.com/t/998877/"),
            title: "Phúc Vinh",
            body: "Em đặt hoa sinh nhật từ marketplace giao hôm nay nhé",
            source: .webNotification
        ))

        // 7. Messenger group named "Events" or "Gaming" MUST NOT be corrupted or blocked
        #expect(FacebookNotificationFilter.shouldAllowNotification(
            template: .messenger,
            accountName: "Messenger",
            currentURL: URL(string: "https://www.messenger.com/t/334455/"),
            title: "Events",
            body: "Meeting: 3pm today",
            source: .webNotification
        ))

        // 8. Real Messenger message on facebook.com/messages IS allowed
        #expect(FacebookNotificationFilter.shouldAllowNotification(
            template: .facebook,
            accountName: "Facebook",
            currentURL: URL(string: "https://www.facebook.com/messages/t/998877/"),
            title: "Phúc Vinh",
            body: "Anh ơi kiểm tra giúp em đơn 1952 nhé",
            conversationHref: "/messages/t/998877/",
            source: .domIncomingMessage
        ))

        // 7. Thread identifier is deterministic per conversation
        let accountID = UUID()
        let tid1 = NotificationContentFormatter.threadIdentifier(
            accountID: accountID,
            conversationKey: "/t/998877/",
            senderTitle: "Phúc Vinh"
        )
        let tid2 = NotificationContentFormatter.threadIdentifier(
            accountID: accountID,
            conversationKey: "/t/998877/",
            senderTitle: "Phúc Vinh"
        )
        let tidOther = NotificationContentFormatter.threadIdentifier(
            accountID: accountID,
            conversationKey: "/t/112233/",
            senderTitle: "Khách Khác"
        )
        #expect(tid1 == tid2)
        #expect(tid1 != tidOther)
    }

    @Test("NotificationDedupStore persists hashed keys across restarts, enforces TTL/cap, never stores plaintext, and never touches accounts.json")
    func persistentDedupStoreAcrossRestarts() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("gvmc-dedup-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let accountsURL = tempDir.appendingPathComponent("accounts.json")
        let sentinelAccounts = Data(#"[{"sentinel":"untouched"}]"#.utf8)
        try sentinelAccounts.write(to: accountsURL)

        let cacheURL = tempDir.appendingPathComponent("notification-dedup-cache.json")
        let accountID = UUID()
        let t0 = Date(timeIntervalSince1970: 10_000)

        // Session 1: deliver a real message + record baseline seen old message
        do {
            let store1 = NotificationDedupStore(storageURL: cacheURL, ttlSeconds: 3600, maxEntries: 100, now: t0)
            var gate1 = UnreadNotificationGate(persistentStore: store1)

            let firstAllowed = gate1.shouldDeliverDomMessage(
                accountID: accountID,
                sender: "Phúc Vinh",
                body: "Tin nhắn bí mật đơn 1952",
                conversationKey: "/t/998877/",
                at: t0
            )
            #expect(firstAllowed == true)

            gate1.recordBaselineSeen(
                accountID: accountID,
                items: [
                    BaselineSeenItem(
                        sender: "Hội Thoại Cũ",
                        body: "Tin nhắn đã thấy trước khi tắt app",
                        conversationKey: "/t/111000/"
                    )
                ],
                at: t0
            )
            store1.flush()
        }

        // Verify disk file contains NO plaintext sender or message text (privacy)
        let rawDiskContent = try String(contentsOf: cacheURL, encoding: .utf8)
        #expect(!rawDiskContent.contains("Phúc Vinh"))
        #expect(!rawDiskContent.contains("Tin nhắn bí mật"))
        #expect(!rawDiskContent.contains("Hội Thoại Cũ"))

        // Verify accounts.json is byte-for-byte untouched
        #expect(try Data(contentsOf: accountsURL) == sentinelAccounts)

        // Session 2 (simulated app restart): fresh store + fresh gate MUST suppress BOTH messages!
        do {
            let store2 = NotificationDedupStore(storageURL: cacheURL, ttlSeconds: 3600, maxEntries: 100, now: t0.addingTimeInterval(120))
            var gate2 = UnreadNotificationGate(persistentStore: store2)

            let replayDelivered = gate2.shouldDeliverDomMessage(
                accountID: accountID,
                sender: "Phúc Vinh",
                body: "Tin nhắn bí mật đơn 1952 · 2 phút",
                conversationKey: "/t/998877/",
                at: t0.addingTimeInterval(120)
            )
            #expect(replayDelivered == false)

            let replayBaselined = gate2.shouldDeliverDomMessage(
                accountID: accountID,
                sender: "Hội Thoại Cũ",
                body: "Tin nhắn đã thấy trước khi tắt app",
                conversationKey: "/t/111000/",
                at: t0.addingTimeInterval(125)
            )
            #expect(replayBaselined == false)

            // Genuinely new message after restart DOES deliver once
            let brandNewAllowed = gate2.shouldDeliverDomMessage(
                accountID: accountID,
                sender: "Phúc Vinh",
                body: "Tin mới sau khi mở lại app",
                conversationKey: "/t/998877/",
                at: t0.addingTimeInterval(130)
            )
            #expect(brandNewAllowed == true)
            store2.flush()

            // Watermark test: after an intervening distinct message, a later repeat (e.g. second photo or "Ok")
            // MUST still notify after restart instead of being permanently blacked out for 14 days!
            let store2b = NotificationDedupStore(storageURL: cacheURL, ttlSeconds: 3600, maxEntries: 100, now: t0.addingTimeInterval(200))
            var gate2b = UnreadNotificationGate(persistentStore: store2b)
            let repeatAfterNewAllowed = gate2b.shouldDeliverDomMessage(
                accountID: accountID,
                sender: "Phúc Vinh",
                body: "Tin nhắn bí mật đơn 1952",
                conversationKey: "/t/998877/",
                at: t0.addingTimeInterval(200)
            )
            #expect(repeatAfterNewAllowed == true)
        }

        // Session 3 (after TTL expiry): expired entry is pruned automatically
        do {
            let expiredStore = NotificationDedupStore(
                storageURL: cacheURL,
                ttlSeconds: 3600,
                maxEntries: 100,
                now: t0.addingTimeInterval(4000)
            )
            #expect(expiredStore.count == 0)
        }
    }

    @Test("Real WKWebView: Facebook feed Stories ('Create story' / 'Duc Anh') never scraped; Messenger inline emoji & scroll suppression work cleanly")
    @MainActor
    func realWebViewFacebookFeedBlockAndMessengerScrollGuard() async throws {
        // 1. Facebook feed page with Stories tray -> __gvScrapeLatestUnread MUST return 'none'
        let fbConfig = WKWebViewConfiguration()
        fbConfig.websiteDataStore = .nonPersistent()
        let fbController = WKUserContentController()
        fbController.addUserScript(WKUserScript(
            source: WebViewScripts.bridgeScript(for: .facebook, enableDomUnreadObserver: false),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: .defaultClient
        ))
        fbConfig.userContentController = fbController
        let fbWebView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700), configuration: fbConfig)
        if let authCookie = HTTPCookie(properties: [
            .domain: ".facebook.com",
            .path: "/",
            .name: "c_user",
            .value: "123456789",
            .secure: "TRUE"
        ]) {
            await fbConfig.websiteDataStore.httpCookieStore.setCookie(authCookie)
        }
        let fbFeedHTML = """
        <!doctype html>
        <html>
        <head><title>(2) Facebook</title></head>
        <body>
          <div role="grid" aria-label="Stories">
            <div role="row">
              <a href="/stories/create/"><span style="font-weight:700;">Create story</span></a>
              <a href="/stories/999/"><span style="font-weight:700;">Duc Anh</span></a>
            </div>
          </div>
        </body>
        </html>
        """
        fbWebView.loadHTMLString(fbFeedHTML, baseURL: URL(string: "https://www.facebook.com/")!)
        try await Task.sleep(for: .milliseconds(450))

        let fbScrape = try await fbWebView.evaluateJavaScript(
            QuickReplyScriptBuilder.scrapeLatestUnreadJS(for: .facebook),
            in: nil,
            contentWorld: .defaultClient
        ) as? [String: Any]
        #expect(fbScrape?["kind"] as? String == "none")

        // 2. Messenger page: Vietnamese message log excluded, inline emoji preserved, scrolling old chat suppressed
        final class Collector: NSObject, WKScriptMessageHandler {
            var incoming: [[String: Any]] = []
            var baselines: [[String: Any]] = []
            func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
                guard let dict = message.body as? [String: Any],
                      let type = dict["type"] as? String else { return }
                if type == "incomingMessage" {
                    incoming.append(dict)
                } else if type == "baselineSeen" {
                    baselines.append(dict)
                }
            }
        }
        let collector = Collector()
        let msgConfig = WKWebViewConfiguration()
        msgConfig.websiteDataStore = .nonPersistent()
        let msgController = WKUserContentController()
        msgController.add(collector, contentWorld: .defaultClient, name: WebViewScripts.bridgeHandlerName)
        msgController.addUserScript(WKUserScript(
            source: WebViewScripts.bridgeScript(for: .messenger, enableDomUnreadObserver: true),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: .defaultClient
        ))
        msgConfig.userContentController = msgController

        let msgWebView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700), configuration: msgConfig)
        let msgHTML = """
        <!doctype html>
        <html>
        <head><title>Messenger</title></head>
        <body style="margin:0;display:flex;height:700px;">
          <nav role="navigation" style="width:300px;height:700px;">
            <div id="scroller" style="height:400px;overflow:auto;">
              <div id="chat-grid" role="grid" aria-label="Đoạn chat" style="height:1000px;">
                <div role="row" data-thread-id="t-base">
                  <a href="/t/100/" role="link">
                    <span style="font-weight:400;">Cũ Đã Đọc</span><br>
                    <span style="font-weight:400;">Ok nhé</span>
                  </a>
                </div>
              </div>
            </div>
          </nav>
          <div role="main" style="flex:1;">
            <div role="grid" aria-label="Tin nhắn trong cuộc trò chuyện với Cũ Đã Đọc">
              <div role="row"><span style="font-weight:700;">Bubble Trong Log</span><br><span style="font-weight:700;">Không được quét nhầm</span></div>
            </div>
          </div>
        </body>
        </html>
        """
        msgWebView.loadHTMLString(msgHTML, baseURL: URL(string: "https://www.messenger.com/t/100/")!)
        try await Task.sleep(for: .milliseconds(550))
        #expect(collector.incoming.isEmpty)

        // Scroll down and mount an old unread conversation -> MUST NOT emit incomingMessage!
        _ = try await msgWebView.evaluateJavaScript("""
        (function() {
          var s = document.getElementById('scroller');
          s.scrollTop = 260;
          s.dispatchEvent(new Event('scroll', { bubbles: true }));
          var g = document.getElementById('chat-grid');
          var oldRow = document.createElement('div');
          oldRow.setAttribute('role', 'row');
          oldRow.setAttribute('data-thread-id', 't-old-scroll');
          oldRow.innerHTML = '<a href="/t/777/" role="link">' +
            '<span style="font-weight:700;">Khách Cũ Scroll</span><br>' +
            '<span style="font-weight:700;">Tin cũ 2 ngày trước</span><span> · 2 ngày</span>' +
            '</a>';
          g.appendChild(oldRow);
        })();
        """)
        try await Task.sleep(for: .milliseconds(600))
        #expect(collector.incoming.isEmpty)
        #expect(!collector.baselines.isEmpty)

        // Reset scroll to top & wait past scroll window, then insert a brand-new message with inline emoji <img>
        _ = try await msgWebView.evaluateJavaScript("""
        (function() {
          document.getElementById('scroller').scrollTop = 0;
        })();
        """)
        try await Task.sleep(for: .milliseconds(2100))
        _ = try await msgWebView.evaluateJavaScript("""
        (function() {
          var g = document.getElementById('chat-grid');
          var fresh = document.createElement('div');
          fresh.setAttribute('role', 'row');
          fresh.setAttribute('data-thread-id', 't-fresh-emoji');
          fresh.innerHTML = '<a href="/t/888/" role="link">' +
            '<span style="font-weight:700;">Phúc Vinh</span><br>' +
            '<span style="font-weight:700;">Ok anh ơi <img alt="👍" width="16" height="16" src="data:image/gif;base64,R0lGODlhAQABAAAAACw="></span>' +
            '</a><span style="opacity:0;" aria-label="Đánh dấu là đã đọc"></span>';
          g.insertBefore(fresh, g.firstChild);
        })();
        """)
        try await Task.sleep(for: .milliseconds(600))
        #expect(collector.incoming.count == 1)
        #expect(collector.incoming.first?["sender"] as? String == "Phúc Vinh")
        #expect(collector.incoming.first?["body"] as? String == "Ok anh ơi 👍")
    }
}
