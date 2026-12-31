import Foundation
import JavaScriptCore
import Testing
import UserNotifications
import WebKit
@testable import GVMultiChatCore

@Suite("Notification Quick Reply & Delivery")
struct NotificationQuickReplyTests {
    @Test("Registers GV_CHAT_MESSAGE category with Reply text input and Mute Account actions")
    func categoryRegistration() throws {
        let categories = NotificationCategoryConfig.makeCategories()
        #expect(categories.count == 1)

        let category = try #require(categories.first)
        #expect(category.identifier == "GV_CHAT_MESSAGE")

        let replyAction = try #require(
            category.actions.first(where: { $0.identifier == NotificationCategoryConfig.replyActionIdentifier })
                as? UNTextInputNotificationAction
        )
        #expect(replyAction.title == "Reply")
        #expect(replyAction.textInputButtonTitle == "Send")
        #expect(replyAction.textInputPlaceholder == "Type a reply...")

        let muteAction = category.actions.first(where: {
            $0.identifier == NotificationCategoryConfig.muteActionIdentifier
        })
        #expect(muteAction != nil)
        #expect(muteAction?.title == "Mute Account")
    }

    @Test("Encodes and decodes Quick Reply userInfo payload cleanly")
    func payloadRoundTrip() throws {
        let accountID = UUID()
        let payload = NotificationPayload(
            accountID: accountID,
            notificationTitle: "Nguyễn Văn Ánh",
            notificationTag: "conv-881",
            channelTemplate: ChannelTemplate.zalo.rawValue,
            notificationId: "gvmc-notif-7",
            isUnreadSummary: false,
            conversationHref: "/t/99887766/",
            conversationId: "thread-99887766"
        )

        let content = UNMutableNotificationContent()
        payload.apply(to: content)

        #expect(content.categoryIdentifier == NotificationCategoryConfig.categoryIdentifier)
        let decoded = try #require(NotificationPayload(userInfo: content.userInfo))
        #expect(decoded == payload)
        #expect(decoded.conversationHref == "/t/99887766/")
        #expect(decoded.conversationId == "thread-99887766")
        #expect(decoded.senderName == "Nguyễn Văn Ánh")

        // Codable JSON round-trip preserves conversationHref and conversationId
        let jsonData = try JSONEncoder().encode(payload)
        let codableDecoded = try JSONDecoder().decode(NotificationPayload.self, from: jsonData)
        #expect(codableDecoded == payload)

        // Blank optional navigation metadata normalizes to nil
        let blankNavPayload = NotificationPayload(
            accountID: accountID,
            notificationTitle: "Phúc Vinh",
            channelTemplate: ChannelTemplate.messenger.rawValue,
            conversationHref: "   ",
            conversationId: ""
        )
        #expect(blankNavPayload.conversationHref == nil)
        #expect(blankNavPayload.conversationId == nil)

        #expect(NotificationPayload(userInfo: ["notificationTitle": "No account"]) == nil)
        #expect(NotificationPayload(userInfo: ["accountID": "not-a-uuid"]) == nil)
    }

    @Test("NotificationContentFormatter places sender in title, channel in subtitle, and real message in body")
    func notificationContentFormatting() {
        let formatted = NotificationContentFormatter.format(
            accountName: "Messenger",
            senderTitle: "Phúc Vinh",
            messageBody: "Anh ơi kiểm tra giúp em đơn 1952 nhé",
            isUnreadSummary: false
        )
        #expect(formatted.title == "Phúc Vinh")
        #expect(formatted.subtitle == "Messenger")
        #expect(formatted.body == "Anh ơi kiểm tra giúp em đơn 1952 nhé")

        let sameAccountAndSender = NotificationContentFormatter.format(
            accountName: "Lark",
            senderTitle: "Lark",
            messageBody: "Hệ thống báo cáo",
            isUnreadSummary: false
        )
        #expect(sameAccountAndSender.title == "Lark")
        #expect(sameAccountAndSender.subtitle == "")
        #expect(sameAccountAndSender.body == "Hệ thống báo cáo")

        let summary = NotificationContentFormatter.format(
            accountName: "Zalo",
            senderTitle: "",
            messageBody: "2 new messages (5 unread)",
            isUnreadSummary: true
        )
        #expect(summary.title == "Zalo")
        #expect(summary.subtitle == "")
        #expect(summary.body == "2 new messages (5 unread)")

        #expect(NotificationContentFormatter.isGenericBody(""))
        #expect(NotificationContentFormatter.isGenericBody("New message"))
        #expect(NotificationContentFormatter.isGenericBody("Tin nhắn mới"))
        #expect(NotificationContentFormatter.isGenericBody("2 new messages"))
        #expect(!NotificationContentFormatter.isGenericBody("Anh ơi kiểm tra giúp em đơn 1952 nhé"))

        let cleanedFormatted = NotificationContentFormatter.format(
            accountName: "Messenger",
            senderTitle: "Phúc Vinh · 1 phút",
            messageBody: "Kiểm tra giúp em đơn 1952 · Vừa xong",
            isUnreadSummary: false
        )
        #expect(cleanedFormatted.title == "Phúc Vinh")
        #expect(cleanedFormatted.body == "Kiểm tra giúp em đơn 1952")

        let preservedSentence = NotificationContentFormatter.format(
            accountName: "Zalo",
            senderTitle: "Phúc Vinh",
            messageBody: "Giao hàng hôm nay lúc 15:30",
            isUnreadSummary: false
        )
        #expect(preservedSentence.body == "Giao hàng hôm nay lúc 15:30")

        let accountID = UUID()
        let webReqID = NotificationContentFormatter.deterministicRequestIdentifier(
            accountID: accountID,
            conversationKey: nil,
            senderTitle: "Messenger",
            messageBody: "Phúc Vinh: Kiểm tra giúp em đơn 1952 · 1m"
        )
        let domReqID = NotificationContentFormatter.deterministicRequestIdentifier(
            accountID: accountID,
            conversationKey: nil,
            senderTitle: "Phúc Vinh",
            messageBody: "Kiểm tra giúp em đơn 1952 · 2 phút"
        )
        let distinctReqID = NotificationContentFormatter.deterministicRequestIdentifier(
            accountID: accountID,
            conversationKey: nil,
            senderTitle: "Phúc Vinh",
            messageBody: "Cảm ơn anh nhé"
        )
        #expect(webReqID == domReqID)
        #expect(webReqID != distinctReqID)
    }

    @Test("ConversationNavigationValidator allows same-origin thread URLs and rejects javascript or cross-origin URLs")
    func sameOriginURLValidation() {
        let messengerOrigin = URL(string: "https://www.messenger.com/t/111/")!
        let accountOrigin = URL(string: "https://www.messenger.com")!

        // Valid relative path, hash, and same-origin URL
        #expect(
            ConversationNavigationValidator.validatedSameOriginThreadURL(
                "/t/99887766/",
                currentPageURL: messengerOrigin,
                accountURL: accountOrigin
            ) == "https://www.messenger.com/t/99887766/"
        )
        #expect(
            ConversationNavigationValidator.validatedSameOriginThreadURL(
                "#123456",
                currentPageURL: URL(string: "https://web.telegram.org/k/"),
                accountURL: URL(string: "https://web.telegram.org")
            ) == "#123456"
        )
        #expect(
            ConversationNavigationValidator.validatedSameOriginThreadURL(
                "https://www.messenger.com/t/99887766/?ref=notif",
                currentPageURL: messengerOrigin,
                accountURL: accountOrigin
            ) == "https://www.messenger.com/t/99887766/?ref=notif"
        )

        // Dangerous schemes & cross-origin URLs rejected
        #expect(
            ConversationNavigationValidator.validatedSameOriginThreadURL(
                "javascript:alert(1)",
                currentPageURL: messengerOrigin,
                accountURL: accountOrigin
            ) == nil
        )
        #expect(
            ConversationNavigationValidator.validatedSameOriginThreadURL(
                "data:text/html,<script>alert(1)</script>",
                currentPageURL: messengerOrigin,
                accountURL: accountOrigin
            ) == nil
        )
        #expect(
            ConversationNavigationValidator.validatedSameOriginThreadURL(
                "https://evil.example.com/t/99887766/",
                currentPageURL: messengerOrigin,
                accountURL: accountOrigin
            ) == nil
        )
        #expect(
            ConversationNavigationValidator.validatedSameOriginThreadURL(
                "//evil.example.com/t/99887766/",
                currentPageURL: messengerOrigin,
                accountURL: accountOrigin
            ) == nil
        )
    }

    @Test("Delivery policy notifies background tabs even when app is active and respects mute")
    func deliveryPolicyRules() {
        // Muted accounts never deliver
        #expect(!NotificationDeliveryPolicy.shouldDeliver(isAccountMuted: true, isAppActive: false, isSelectedAccount: false))
        #expect(!NotificationDeliveryPolicy.shouldDeliver(isAccountMuted: true, isAppActive: true, isSelectedAccount: false))

        // Background app always delivers for unmuted accounts (even selected)
        #expect(NotificationDeliveryPolicy.shouldDeliver(isAccountMuted: false, isAppActive: false, isSelectedAccount: true))
        #expect(NotificationDeliveryPolicy.shouldDeliver(isAccountMuted: false, isAppActive: false, isSelectedAccount: false))

        // Active app delivers for non-selected tabs, suppresses only active visible tab
        #expect(NotificationDeliveryPolicy.shouldDeliver(isAccountMuted: false, isAppActive: true, isSelectedAccount: false))
        #expect(!NotificationDeliveryPolicy.shouldDeliver(isAccountMuted: false, isAppActive: true, isSelectedAccount: true))
    }

    @Test("UnreadNotificationGate suppresses startup flood and coordinates web vs unread fallback")
    func unreadGateBehavior() {
        let accountID = UUID()
        var gate = UnreadNotificationGate(settleInterval: 5.0, webDedupInterval: 1.5, unreadDedupInterval: 2.0)
        let t0 = Date(timeIntervalSince1970: 1_000)
        gate.markMonitorStarted(for: accountID, at: t0)

        // Initial hydration unread count within settle window is suppressed
        let initialSuppressed = gate.shouldDeliverUnreadDelta(accountID: accountID, previousCount: 0, newCount: 28, at: t0.addingTimeInterval(2))
        #expect(!initialSuppressed)

        // Web notification during settle window still delivers immediately
        let webAllowed = gate.shouldDeliverWebNotification(accountID: accountID, title: "Alice", body: "Hi", at: t0.addingTimeInterval(2.5))
        #expect(webAllowed)
        // Identical duplicate within 1.5s is suppressed, different sender is allowed
        let duplicateSuppressed = gate.shouldDeliverWebNotification(accountID: accountID, title: "Alice", body: "Hi", at: t0.addingTimeInterval(3.0))
        let distinctAllowed = gate.shouldDeliverWebNotification(accountID: accountID, title: "Bob", body: "Hello", at: t0.addingTimeInterval(3.0))
        #expect(!duplicateSuppressed)
        #expect(distinctAllowed)

        // Unread delta right after a web notification is suppressed to avoid duplicate alerts
        let deltaAfterWebSuppressed = gate.shouldDeliverUnreadDelta(accountID: accountID, previousCount: 28, newCount: 29, at: t0.addingTimeInterval(3.5))
        #expect(!deltaAfterWebSuppressed)

        // After settle window and dedup window, unread delta fallback fires
        let deltaAfterSettleAllowed = gate.shouldDeliverUnreadDelta(accountID: accountID, previousCount: 29, newCount: 30, at: t0.addingTimeInterval(6.0))
        #expect(deltaAfterSettleAllowed)

        // Even if unread delta fired 0.2s earlier, a richer web notification still delivers
        let webAfterDeltaAllowed = gate.shouldDeliverWebNotification(accountID: accountID, title: "Khánh", body: "Check", at: t0.addingTimeInterval(6.2))
        #expect(webAfterDeltaAllowed)
    }

    @Test("JS string escaping preserves Vietnamese diacritics, quotes, newlines, emoji, and blocks XSS")
    func jsStringEscapingSafety() throws {
        let payloads = [
            "Chào anh Nguyễn Văn Ánh, đơn #123 đã sẵn sàng!",
            "Line 1\nLine 2\r\nTab\t'single' \"double\" `backtick` \\slash\\",
            "Emoji test 😊🚀🔥",
            "</script><img src=x onerror=alert(1)>${process.env.SECRET}",
            "Line sep \u{2028} and para sep \u{2029}"
        ]

        let context = try #require(JSContext())
        for sample in payloads {
            let literal = QuickReplyScriptBuilder.jsStringLiteral(sample)
            #expect(!literal.contains("</script>"))
            #expect(!literal.contains("\u{2028}"))
            #expect(!literal.contains("\u{2029}"))

            let evaluated = context.evaluateScript("(\(literal))")
            #expect(context.exception == nil)
            #expect(evaluated?.toString() == sample)
        }
    }

    @Test("ConversationMatcher verifies exact/wrapped sender matches and rejects uncertain or mismatched chats")
    func conversationMatchingSafety() {
        let accountID = UUID()

        // 1. Exact Vietnamese sender match
        let zaloPayload = NotificationPayload(
            accountID: accountID,
            notificationTitle: "Nguyễn Văn Ánh",
            channelTemplate: ChannelTemplate.zalo.rawValue
        )
        let matchedSnapshot = ActiveConversationSnapshot(
            headerCandidates: ["Nguyễn Văn Ánh"],
            hasVisibleComposer: true
        )
        #expect(
            ConversationMatcher.evaluate(
                payload: zaloPayload,
                snapshot: matchedSnapshot,
                accountName: "Zalo Sales",
                templateDisplayName: "Zalo"
            ).isMatched
        )

        // 2. Notification wrapper ("New message from ...") + active status suffix in header
        let wrappedPayload = NotificationPayload(
            accountID: accountID,
            notificationTitle: "Tin nhắn mới từ Trần Bảo",
            channelTemplate: ChannelTemplate.messenger.rawValue
        )
        let wrappedSnapshot = ActiveConversationSnapshot(
            headerCandidates: ["Trần Bảo · Active now"],
            hasVisibleComposer: true
        )
        #expect(
            ConversationMatcher.evaluate(
                payload: wrappedPayload,
                snapshot: wrappedSnapshot,
                accountName: "Messenger",
                templateDisplayName: "Messenger"
            ).isMatched
        )

        // 3. Discord/Slack multi-part notification title
        let slackPayload = NotificationPayload(
            accountID: accountID,
            notificationTitle: "Alice (#sales-ops, GV Corp)",
            channelTemplate: ChannelTemplate.slack.rawValue
        )
        let slackSnapshot = ActiveConversationSnapshot(
            headerCandidates: ["#sales-ops"],
            hasVisibleComposer: true
        )
        #expect(
            ConversationMatcher.evaluate(
                payload: slackPayload,
                snapshot: slackSnapshot,
                accountName: "Slack",
                templateDisplayName: "Slack"
            ).isMatched
        )

        // 4. Mismatch: open chat is a different customer
        let wrongCustomerSnapshot = ActiveConversationSnapshot(
            headerCandidates: ["Lê Thị Hoa"],
            hasVisibleComposer: true
        )
        let mismatchResult = ConversationMatcher.evaluate(
            payload: zaloPayload,
            snapshot: wrongCustomerSnapshot,
            accountName: "Zalo Sales",
            templateDisplayName: "Zalo"
        )
        if case .mismatch = mismatchResult {
            // expected
        } else {
            Issue.record("Expected .mismatch when active chat differs, got \(mismatchResult)")
        }

        // 5. Word-boundary guard: short name "An" must NOT match "Andy"
        let shortPayload = NotificationPayload(
            accountID: accountID,
            notificationTitle: "An",
            channelTemplate: ChannelTemplate.zalo.rawValue
        )
        let andySnapshot = ActiveConversationSnapshot(
            headerCandidates: ["Andy Nguyen"],
            hasVisibleComposer: true
        )
        #expect(
            !ConversationMatcher.evaluate(
                payload: shortPayload,
                snapshot: andySnapshot,
                accountName: "Zalo",
                templateDisplayName: "Zalo"
            ).isMatched
        )

        // 6. Unread summary without sender -> uncertain
        let summaryPayload = NotificationPayload(
            accountID: accountID,
            notificationTitle: "",
            channelTemplate: ChannelTemplate.zalo.rawValue,
            isUnreadSummary: true
        )
        #expect(
            ConversationMatcher.evaluate(
                payload: summaryPayload,
                snapshot: matchedSnapshot,
                accountName: "Zalo",
                templateDisplayName: "Zalo"
            ) == .uncertain(reason: .unreadSummaryWithoutSender)
        )

        // 7. Generic app title -> uncertain
        let genericPayload = NotificationPayload(
            accountID: accountID,
            notificationTitle: "Zalo",
            channelTemplate: ChannelTemplate.zalo.rawValue
        )
        #expect(
            ConversationMatcher.evaluate(
                payload: genericPayload,
                snapshot: matchedSnapshot,
                accountName: "Zalo Sales",
                templateDisplayName: "Zalo"
            ) == .uncertain(reason: .genericSenderTitle)
        )

        // 8. List/home view or missing composer -> uncertain
        let listSnapshot = ActiveConversationSnapshot(
            headerCandidates: ["Nguyễn Văn Ánh"],
            hasVisibleComposer: false,
            isListOrHomeOnly: true
        )
        #expect(
            ConversationMatcher.evaluate(
                payload: zaloPayload,
                snapshot: listSnapshot,
                accountName: "Zalo Sales",
                templateDisplayName: "Zalo"
            ) == .uncertain(reason: .listOrHomeView)
        )
    }

    @Test("WebViewScripts patches Notification, ServiceWorkerRegistration.showNotification, and permissions.query")
    func webNotificationShimStructure() throws {
        let script = WebViewScripts.unreadAndNotificationBridgeJS
        #expect(script.contains("ServiceWorkerRegistration.prototype.showNotification"))
        #expect(script.contains("navigator.permissions.query"))
        #expect(script.contains("window.__gvTriggerNotificationClick"))
        #expect(script.contains("DOMContentLoaded"))

        // Execute shim inside a minimal JavaScriptCore window environment
        let context = try #require(JSContext())
        let bootstrap = """
        var postedMessages = [];
        var window = this;
        window.top = window;
        var document = {
          readyState: 'loading',
          addEventListener: function() {},
          querySelector: function() { return null; }
        };
        var navigator = {
          permissions: {
            query: function() { return Promise.resolve({ state: 'prompt' }); }
          }
        };
        function ServiceWorkerRegistration() {}
        ServiceWorkerRegistration.prototype.showNotification = function() {};
        function Event(type) { this.type = type; }
        window.webkit = {
          messageHandlers: {
            gvMultiChatBridge: {
              postMessage: function(msg) { postedMessages.push(msg); }
            }
          }
        };
        """
        context.evaluateScript(bootstrap)
        #expect(context.exception == nil)

        context.evaluateScript(script)
        #expect(context.exception == nil)

        let permission = context.evaluateScript("Notification.permission")?.toString()
        #expect(permission == "granted")

        context.evaluateScript("""
        var clicked = false;
        var n = new Notification('Nguyễn Văn Ánh', { body: 'Xin chào', tag: 'thread-42' });
        n.onclick = function() { clicked = true; };
        """)
        #expect(context.exception == nil)

        let postedCount = context.evaluateScript("postedMessages.length")?.toInt32()
        let postedTitle = context.evaluateScript("postedMessages[0].title")?.toString()
        let postedTag = context.evaluateScript("postedMessages[0].tag")?.toString()
        #expect(postedCount == 1)
        #expect(postedTitle == "Nguyễn Văn Ánh")
        #expect(postedTag == "thread-42")

        let clickResult = context.evaluateScript("window.__gvTriggerNotificationClick('', 'thread-42', '')")?.toBool()
        let clickedFlag = context.evaluateScript("clicked")?.toBool()
        #expect(clickResult == true)
        #expect(clickedFlag == true)
    }

    @Test("Messenger inspectActiveConversationJS reads modern headerless/E2EE/group DOM, ignores message log headings, and submits safely via WKWebView")
    @MainActor
    func messengerModernDomQuickReplyAndSafetyGuards() async throws {
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1100, height: 720))

        // 1. Modern Messenger group chat ("highkey taxpert") with NO <header> and NO h1/h2/[role="heading"] in top bar,
        //    plus distracting <h3> headings inside message log and a Vietnamese Like button ("Gửi lượt thích").
        let groupHTML = """
        <!doctype html>
        <html>
        <head><title>Messenger</title></head>
        <body style="margin:0;display:flex;height:720px;font-family:-apple-system,sans-serif;">
          <nav role="navigation" style="width:280px;height:720px;">
            <h1>Chats</h1>
            <a href="/e2ee/t/555111/" role="link" aria-current="page" style="display:block;padding:8px;">
              <span dir="auto">highkey taxpert</span>
            </a>
            <a href="/t/999222/" role="link" style="display:block;padding:8px;">
              <span dir="auto">Người Khác</span>
            </a>
          </nav>
          <div role="main" style="flex:1;display:flex;flex-direction:column;height:720px;">
            <div id="top-bar" style="height:64px;display:flex;align-items:center;justify-content:space-between;padding:0 16px;">
              <div role="button" style="display:flex;flex-direction:column;">
                <span dir="auto">highkey taxpert</span>
                <span dir="auto">Active 2m ago</span>
              </div>
              <div style="display:flex;gap:8px;">
                <div role="button" aria-label="Start a voice call" style="width:32px;height:32px;">Call</div>
                <div role="button" aria-label="Conversation information" style="width:32px;height:32px;">Info</div>
              </div>
            </div>
            <div role="grid" aria-label="Messages in conversation titled highkey taxpert" style="flex:1;overflow:auto;">
              <h3>Yesterday 14:20</h3>
              <div role="heading">Old Sender Inside Log</div>
              <div>Chiều nay đi nhé</div>
            </div>
            <div id="composer-bar" style="height:56px;display:flex;align-items:center;gap:8px;padding:0 12px;">
              <div id="sent-log"></div>
              <div id="like-log"></div>
              <div id="msg-composer" role="textbox" contenteditable="true" aria-label="Tin nhắn" style="flex:1;min-height:32px;border:1px solid #ccc;"></div>
              <div role="button" aria-label="Gửi lượt thích" style="width:32px;height:32px;" onclick="document.getElementById('like-log').textContent='LIKED';">👍</div>
              <div role="button" aria-label="Nhấn Enter để gửi" style="width:60px;height:32px;" onclick="var c=document.getElementById('msg-composer'); var l=document.getElementById('sent-log'); var d=document.createElement('div'); d.textContent=c.textContent; l.appendChild(d); c.textContent='';">Gửi</div>
            </div>
          </div>
        </body>
        </html>
        """

        webView.loadHTMLString(groupHTML, baseURL: URL(string: "https://www.messenger.com/e2ee/t/555111/")!)
        try await Task.sleep(for: .milliseconds(450))

        let inspectJS = QuickReplyScriptBuilder.inspectActiveConversationJS(for: .messenger)
        let raw = try #require(try await webView.evaluateJavaScript(inspectJS) as? [String: Any])
        let snapshot = try #require(ActiveConversationSnapshot(dictionary: raw))

        #expect(snapshot.hasVisibleComposer == true)
        #expect(snapshot.isListOrHomeOnly == false)
        #expect(snapshot.headerCandidates.contains("highkey taxpert"))
        #expect(!snapshot.headerCandidates.contains("Old Sender Inside Log"))
        #expect(!snapshot.headerCandidates.contains("Yesterday 14:20"))

        let accountID = UUID()
        let matchingPayload = NotificationPayload(
            accountID: accountID,
            notificationTitle: "highkey taxpert",
            channelTemplate: ChannelTemplate.messenger.rawValue
        )
        let matchResult = ConversationMatcher.evaluate(
            payload: matchingPayload,
            snapshot: snapshot,
            accountName: "Messenger",
            templateDisplayName: "Messenger"
        )
        #expect(matchResult.isMatched == true)

        // Mismatched notification MUST be blocked (never sent to highkey taxpert)
        let mismatchPayload = NotificationPayload(
            accountID: accountID,
            notificationTitle: "Người Khác",
            channelTemplate: ChannelTemplate.messenger.rawValue
        )
        let mismatchResult = ConversationMatcher.evaluate(
            payload: mismatchPayload,
            snapshot: snapshot,
            accountName: "Messenger",
            templateDisplayName: "Messenger"
        )
        if case .mismatch = mismatchResult {
            // expected
        } else {
            Issue.record("Expected .mismatch for Người Khác while highkey taxpert is open, got \(mismatchResult)")
        }

        // Submit reply via insertAndSubmitReplyAsyncScript -> sends "hnao lên đó" and NEVER clicks "Gửi lượt thích"
        let execRaw = try await webView.callAsyncJavaScript(
            QuickReplyScriptBuilder.insertAndSubmitReplyAsyncScript,
            arguments: ["replyText": "hnao lên đó", "template": ChannelTemplate.messenger.rawValue],
            in: nil,
            contentWorld: .page
        )
        let execDict = try #require(execRaw as? [String: Any])
        let execResult = try #require(QuickReplyExecutionResult(dictionary: execDict))
        #expect(execResult.ok == true)
        #expect(execResult.method == "send_button")

        let sentText = (try? await webView.evaluateJavaScript("document.getElementById('sent-log').textContent") as? String) ?? ""
        let likeText = (try? await webView.evaluateJavaScript("document.getElementById('like-log').textContent") as? String) ?? ""
        #expect(sentText == "hnao lên đó")
        #expect(likeText == "")

        // 2. Truly unreadable header (only generic UI labels) -> MUST still return .uncertain(.missingConversationHeader)
        let unreadableHTML = """
        <!doctype html>
        <html>
        <head><title>Messenger</title></head>
        <body style="margin:0;height:600px;">
          <div role="main" style="width:800px;height:600px;">
            <div style="height:60px;"><span>Chat info</span><span>End-to-end encrypted</span></div>
            <div role="textbox" contenteditable="true" aria-label="Message" style="width:400px;height:40px;"></div>
          </div>
        </body>
        </html>
        """
        webView.loadHTMLString(unreadableHTML, baseURL: URL(string: "https://www.messenger.com/")!)
        try await Task.sleep(for: .milliseconds(400))

        let unreadableRaw = try #require(try await webView.evaluateJavaScript(inspectJS) as? [String: Any])
        let unreadableSnapshot = try #require(ActiveConversationSnapshot(dictionary: unreadableRaw))
        #expect(unreadableSnapshot.hasVisibleComposer == true)
        let uncertainResult = ConversationMatcher.evaluate(
            payload: matchingPayload,
            snapshot: unreadableSnapshot,
            accountName: "Messenger",
            templateDisplayName: "Messenger"
        )
        #expect(uncertainResult == .uncertain(reason: .missingConversationHeader))
    }

    @Test("Muse notifications enforce mute silence, exactly-once deduplication, and skip main-world injection on AYMH/auth pages")
    @MainActor
    func museNotificationMuteDedupAndAuthIsolation() async throws {
        let muse = ChatAccount(name: "Muse", template: .muse)
        let mutedMuse = ChatAccount(name: "Muse Muted", template: .muse, isMuted: true)

        // 1. Muted Muse NEVER delivers notifications (background or foreground)
        #expect(!NotificationDeliveryPolicy.shouldDeliver(
            isAccountMuted: mutedMuse.isMuted,
            isAppActive: false,
            isSelectedAccount: false,
            hasSpecificSender: true
        ))
        #expect(!NotificationDeliveryPolicy.shouldDeliver(
            isAccountMuted: mutedMuse.isMuted,
            isAppActive: true,
            isSelectedAccount: false,
            hasSpecificSender: true
        ))

        // 2. Unmuted background Muse delivers a new message exactly ONCE (duplicate suppressed)
        #expect(NotificationDeliveryPolicy.shouldDeliver(
            isAccountMuted: muse.isMuted,
            isAppActive: true,
            isSelectedAccount: false,
            hasSpecificSender: true
        ))
        var gate = UnreadNotificationGate()
        let first = gate.shouldDeliverWebNotification(
            accountID: muse.id,
            title: "Muse",
            body: "Your travel itinerary is ready.",
            conversationKey: "muse-task-1"
        )
        let duplicate = gate.shouldDeliverWebNotification(
            accountID: muse.id,
            title: "Muse",
            body: "Your travel itinerary is ready.",
            conversationKey: "muse-task-1"
        )
        #expect(first == true)
        #expect(duplicate == false)

        // 3. Real WKWebView verifies AYMH/auth pages never receive __gv* page shim while /chat does
        let authConfig = WKWebViewConfiguration()
        authConfig.websiteDataStore = .nonPersistent()
        let authController = WKUserContentController()
        authController.addUserScript(WKUserScript(
            source: WebViewScripts.pageNotificationShimScript(for: .muse),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false,
            in: .page
        ))
        authConfig.userContentController = authController
        let authWebView = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: authConfig)
        authWebView.loadHTMLString(
            "<!doctype html><html><head><title>Auth</title></head><body>Auth</body></html>",
            baseURL: URL(string: "https://auth.muse.ai/aymh/?origin=https%3A%2F%2Fmuse.ai")!
        )
        try await Task.sleep(for: .milliseconds(350))
        let hasShimOnAuth = (try? await authWebView.evaluateJavaScript(
            "Boolean(window.__gvMultiChatPageShimInstalled)",
            in: nil,
            contentWorld: .page
        ) as? Bool) ?? true
        #expect(hasShimOnAuth == false)

        authWebView.loadHTMLString(
            "<!doctype html><html><head><title>Muse Chat</title></head><body>Chat</body></html>",
            baseURL: URL(string: "https://muse.ai/chat")!
        )
        try await Task.sleep(for: .milliseconds(350))
        let hasShimOnChat = (try? await authWebView.evaluateJavaScript(
            "Boolean(window.__gvMultiChatPageShimInstalled)",
            in: nil,
            contentWorld: .page
        ) as? Bool) ?? false
        #expect(hasShimOnChat == true)
    }
}
