import Foundation
import JavaScriptCore
import Testing
@testable import GVMultiChatCore

@Suite("Realtime DOM & Delivery Policy")
struct RealtimeDomNotificationTests {
    @Test("Window activity requires active app, visible, non-minimized, and unoccluded window")
    func windowActivityDetection() {
        #expect(
            NotificationDeliveryPolicy.isWindowActive(
                isAppActive: true,
                isWindowVisible: true,
                isWindowMiniaturized: false,
                isWindowOccluded: false
            )
        )
        #expect(
            !NotificationDeliveryPolicy.isWindowActive(
                isAppActive: false,
                isWindowVisible: true,
                isWindowMiniaturized: false,
                isWindowOccluded: false
            )
        )
        #expect(
            !NotificationDeliveryPolicy.isWindowActive(
                isAppActive: true,
                isWindowVisible: true,
                isWindowMiniaturized: true,
                isWindowOccluded: false
            )
        )
        #expect(
            !NotificationDeliveryPolicy.isWindowActive(
                isAppActive: true,
                isWindowVisible: true,
                isWindowMiniaturized: false,
                isWindowOccluded: true
            )
        )
        #expect(
            !NotificationDeliveryPolicy.isWindowActive(
                isAppActive: true,
                isWindowVisible: false,
                isWindowMiniaturized: false,
                isWindowOccluded: false
            )
        )
    }

    @Test("Delivery policy notifies when another conversation receives a message in the active tab")
    func sameTabDifferentConversationNotifies() {
        #expect(
            NotificationDeliveryPolicy.shouldDeliver(
                isAccountMuted: false,
                isAppActive: true,
                isSelectedAccount: true,
                hasSpecificSender: true,
                activeConversationMatchesSender: false
            )
        )
        #expect(
            !NotificationDeliveryPolicy.shouldDeliver(
                isAccountMuted: false,
                isAppActive: true,
                isSelectedAccount: true,
                hasSpecificSender: true,
                activeConversationMatchesSender: true
            )
        )
        #expect(
            !NotificationDeliveryPolicy.shouldDeliver(
                isAccountMuted: true,
                isAppActive: true,
                isSelectedAccount: true,
                hasSpecificSender: true,
                activeConversationMatchesSender: false
            )
        )
        #expect(
            !NotificationDeliveryPolicy.shouldDeliver(
                isAccountMuted: false,
                isAppActive: true,
                isSelectedAccount: true,
                hasSpecificSender: false,
                activeConversationMatchesSender: false
            )
        )
        #expect(
            NotificationDeliveryPolicy.shouldDeliver(
                isAccountMuted: false,
                isAppActive: false,
                isSelectedAccount: true,
                hasSpecificSender: true,
                activeConversationMatchesSender: true
            )
        )
    }

    @Test("UnreadNotificationGate coordinates realtime DOM signals, snippets, and Web Notifications")
    func gateDomAndWebDedup() {
        let accountID = UUID()
        var gate = UnreadNotificationGate(
            settleInterval: 5.0,
            webDedupInterval: 1.5,
            unreadDedupInterval: 2.0,
            domDedupInterval: 3.0
        )
        let t0 = Date(timeIntervalSince1970: 2_000)
        gate.markMonitorStarted(for: accountID, at: t0)

        // Realtime DOM message delivers immediately even during startup settle window
        let firstDomAllowed = gate.shouldDeliverDomMessage(
            accountID: accountID,
            sender: "Phúc Vinh",
            body: "Đơn hàng tới đâu rồi bạn?",
            at: t0.addingTimeInterval(0.5)
        )
        #expect(firstDomAllowed)

        // Empty sender is rejected
        let emptySenderRejected = gate.shouldDeliverDomMessage(
            accountID: accountID,
            sender: "   ",
            body: "Hello",
            at: t0.addingTimeInterval(0.6)
        )
        #expect(!emptySenderRejected)

        // Identical DOM payload within domDedupInterval is suppressed
        let duplicateDomSuppressed = gate.shouldDeliverDomMessage(
            accountID: accountID,
            sender: "Phúc Vinh",
            body: "Đơn hàng tới đâu rồi bạn?",
            at: t0.addingTimeInterval(1.5)
        )
        #expect(!duplicateDomSuppressed)

        // Different snippet from the same sender delivers immediately
        let newSnippetAllowed = gate.shouldDeliverDomMessage(
            accountID: accountID,
            sender: "Phúc Vinh",
            body: "Gửi giúp mình mã vận đơn nhé",
            at: t0.addingTimeInterval(1.6)
        )
        #expect(newSnippetAllowed)

        // Generic unread delta right after a DOM notification (even after settleInterval) is suppressed
        let postSettleDomAllowed = gate.shouldDeliverDomMessage(
            accountID: accountID,
            sender: "Phúc Vinh",
            body: "Tin nhắn sau settle window",
            at: t0.addingTimeInterval(5.2)
        )
        #expect(postSettleDomAllowed)
        let deltaRightAfterDomSuppressed = gate.shouldDeliverUnreadDelta(
            accountID: accountID,
            previousCount: 99,
            newCount: 100,
            at: t0.addingTimeInterval(5.8)
        )
        #expect(!deltaRightAfterDomSuppressed)
        // Once unreadDedupInterval elapses, unread delta fallback works again
        let deltaAfterIntervalAllowed = gate.shouldDeliverUnreadDelta(
            accountID: accountID,
            previousCount: 100,
            newCount: 101,
            at: t0.addingTimeInterval(7.5)
        )
        #expect(deltaAfterIntervalAllowed)

        // Cross-source deduplication: Web Notification then DOM message with wrapped prefix
        let otherAccount = UUID()
        let webFirstAllowed = gate.shouldDeliverWebNotification(
            accountID: otherAccount,
            title: "Tin nhắn mới từ Phúc Vinh",
            body: "Alo bạn ơi",
            at: t0.addingTimeInterval(10.0)
        )
        #expect(webFirstAllowed)
        let duplicateDomAfterWebSuppressed = gate.shouldDeliverDomMessage(
            accountID: otherAccount,
            sender: "Phúc Vinh",
            body: "Alo bạn ơi",
            at: t0.addingTimeInterval(10.5)
        )
        #expect(!duplicateDomAfterWebSuppressed)

        // Even long after domDedupInterval (e.g. +14s and +180s), the same sender+body stays suppressed
        let afterCooldownSuppressed = gate.shouldDeliverDomMessage(
            accountID: otherAccount,
            sender: "Phúc Vinh",
            body: "Alo bạn ơi",
            at: t0.addingTimeInterval(14.0)
        )
        #expect(!afterCooldownSuppressed)
        let afterMinutesSuppressed = gate.shouldDeliverDomMessage(
            accountID: otherAccount,
            sender: "Phúc Vinh",
            body: "Alo bạn ơi",
            at: t0.addingTimeInterval(180.0)
        )
        #expect(!afterMinutesSuppressed)
    }

    @Test("UnreadNotificationGate enforces session-persistent snippet ring buffer, timestamp stripping, typing suppression, cross-source dedup, and burst cap")
    func gateAntiSpamExhaustiveRegression() {
        let accountID = UUID()
        let secondAccountID = UUID()
        var gate = UnreadNotificationGate(
            settleInterval: 5.0,
            webDedupInterval: 1.5,
            unreadDedupInterval: 2.0,
            domDedupInterval: 3.0,
            maxSnippetsPerConversation: 25,
            conversationBurstLimit: 4,
            conversationBurstWindow: 15.0
        )
        let t0 = Date(timeIntervalSince1970: 5_000)
        gate.markMonitorStarted(for: accountID, at: t0)

        // 1. Single message with relative timestamp notifies exactly once across >2 minutes of timestamp mutations
        let firstDelivered = gate.shouldDeliverDomMessage(
            accountID: accountID,
            sender: "Phúc Vinh",
            body: "Kiểm tra giúp em đơn 1952 · Vừa xong",
            conversationKey: "thread-pv-1",
            at: t0.addingTimeInterval(1.0)
        )
        #expect(firstDelivered)
        for (offset, suffix) in [(30.0, " · Just now"), (65.0, " · 1 phút"), (125.0, " · 2 phút"), (190.0, " · 3m"), (240.0, " · 15:31")] {
            let allowed = gate.shouldDeliverDomMessage(
                accountID: accountID,
                sender: "Phúc Vinh",
                body: "Kiểm tra giúp em đơn 1952" + suffix,
                conversationKey: "thread-pv-1",
                at: t0.addingTimeInterval(offset)
            )
            #expect(!allowed)
        }

        // 2. Typing/presence flicker never notifies and never erases earlier snippet memory
        for status in ["Đang nhập...", "Typing...", "Phúc Vinh is typing...", "Đang soạn tin...", "Active now", "Đang ghi âm..."] {
            let allowed = gate.shouldDeliverDomMessage(
                accountID: accountID,
                sender: "Phúc Vinh",
                body: status,
                conversationKey: "thread-pv-1",
                at: t0.addingTimeInterval(250.0)
            )
            #expect(!allowed)
        }
        let revertedAllowed = gate.shouldDeliverDomMessage(
            accountID: accountID,
            sender: "Phúc Vinh",
            body: "Kiểm tra giúp em đơn 1952",
            conversationKey: "thread-pv-1",
            at: t0.addingTimeInterval(252.0)
        )
        #expect(!revertedAllowed)

        // 3. Cross-source duplicate: Web Notification ("Messenger", "Phúc Vinh: Kiểm tra giúp em đơn 1952") is suppressed
        let crossWebSuppressed = gate.shouldDeliverWebNotification(
            accountID: accountID,
            title: "Messenger",
            body: "Phúc Vinh: Kiểm tra giúp em đơn 1952",
            at: t0.addingTimeInterval(260.0)
        )
        #expect(!crossWebSuppressed)
        // Reverse order: Web Notification first without convKey, then DOM message with convKey
        let reverseWebAllowed = gate.shouldDeliverWebNotification(
            accountID: accountID,
            title: "Messenger",
            body: "Lê Thị Hoa: Shop ơi gửi hàng chưa",
            at: t0.addingTimeInterval(265.0)
        )
        #expect(reverseWebAllowed)
        let reverseDomSuppressed = gate.shouldDeliverDomMessage(
            accountID: accountID,
            sender: "Lê Thị Hoa",
            body: "Shop ơi gửi hàng chưa · 1m",
            conversationKey: "thread-hoa-9",
            at: t0.addingTimeInterval(270.0)
        )
        #expect(!reverseDomSuppressed)

        // 4. Reload reset (clearHistory: false) preserves notified snippet history while re-arming settle window
        gate.reset(for: accountID, clearHistory: false, at: t0.addingTimeInterval(280.0))
        let afterReloadDomSuppressed = gate.shouldDeliverDomMessage(
            accountID: accountID,
            sender: "Phúc Vinh",
            body: "Kiểm tra giúp em đơn 1952",
            conversationKey: "thread-pv-1",
            at: t0.addingTimeInterval(285.0)
        )
        #expect(!afterReloadDomSuppressed)
        let afterReloadDeltaSuppressed = gate.shouldDeliverUnreadDelta(
            accountID: accountID,
            previousCount: 0,
            newCount: 3,
            at: t0.addingTimeInterval(282.0)
        )
        #expect(!afterReloadDeltaSuppressed)

        // 5. Genuinely distinct 2nd message from the same sender DOES notify once
        let secondMsgAllowed = gate.shouldDeliverDomMessage(
            accountID: accountID,
            sender: "Phúc Vinh",
            body: "Gửi em xin báo giá",
            conversationKey: "thread-pv-1",
            at: t0.addingTimeInterval(300.0)
        )
        #expect(secondMsgAllowed)
        let secondMsgRepeatSuppressed = gate.shouldDeliverDomMessage(
            accountID: accountID,
            sender: "Phúc Vinh",
            body: "Gửi em xin báo giá",
            conversationKey: "thread-pv-1",
            at: t0.addingTimeInterval(360.0)
        )
        #expect(!secondMsgRepeatSuppressed)

        // 6. Same message on a different account notifies independently
        let secondAccountAllowed = gate.shouldDeliverDomMessage(
            accountID: secondAccountID,
            sender: "Phúc Vinh",
            body: "Kiểm tra giúp em đơn 1952",
            conversationKey: "thread-pv-1",
            at: t0.addingTimeInterval(361.0)
        )
        #expect(secondAccountAllowed)

        // 7. Hard safety backstop caps burst of distinct messages per conversation within burstWindow
        let burstStart = t0.addingTimeInterval(500.0)
        for idx in 1...4 {
            let allowed = gate.shouldDeliverDomMessage(
                accountID: accountID,
                sender: "Burst User",
                body: "Msg \(idx)",
                conversationKey: "conv-burst",
                at: burstStart.addingTimeInterval(TimeInterval(idx - 1))
            )
            #expect(allowed)
        }
        let burstBlocked = gate.shouldDeliverDomMessage(
            accountID: accountID,
            sender: "Burst User",
            body: "Msg 5",
            conversationKey: "conv-burst",
            at: burstStart.addingTimeInterval(4)
        )
        #expect(!burstBlocked)
        // Once burst window passes, distinct messages deliver again
        let afterBurstWindowAllowed = gate.shouldDeliverDomMessage(
            accountID: accountID,
            sender: "Burst User",
            body: "Msg 6",
            conversationKey: "conv-burst",
            at: burstStart.addingTimeInterval(16)
        )
        #expect(afterBurstWindowAllowed)

        // 8. Title-oscillation protection in unread-delta fallback (0 -> 1 -> 0 -> 1)
        let summaryAccount = UUID()
        let tSummary = t0.addingTimeInterval(600.0)
        gate.markMonitorStarted(for: summaryAccount, at: tSummary)
        let firstSummaryAllowed = gate.shouldDeliverUnreadDelta(
            accountID: summaryAccount,
            previousCount: 0,
            newCount: 1,
            at: tSummary.addingTimeInterval(6.0)
        )
        #expect(firstSummaryAllowed)
        let oscillationSuppressed = gate.shouldDeliverUnreadDelta(
            accountID: summaryAccount,
            previousCount: 0,
            newCount: 1,
            at: tSummary.addingTimeInterval(20.0)
        )
        #expect(!oscillationSuppressed)
    }

    @Test("Realtime DOM observer seeds baseline unread rows, catches new Phúc Vinh messages even at 99+, and skips outgoing previews")
    func jsDomObserverDetectsNewMessagesInRealTime() throws {
        let context = try #require(JSContext())
        let bootstrap = """
        var postedMessages = [];
        var intervalCallbacks = [];
        var timeoutCallbacks = [];
        var mockTimeMs = 10000;
        Date.now = function() { return mockTimeMs; };
        var window = this;
        window.top = window;
        window.getComputedStyle = function(el) {
          return el._style || { display: 'block', visibility: 'visible', opacity: '1', fontWeight: '400' };
        };
        function setInterval(fn) { intervalCallbacks.push(fn); return intervalCallbacks.length; }
        function setTimeout(fn) { timeoutCallbacks.push(fn); return timeoutCallbacks.length; }

        function makeRow(opts) {
          return {
            _id: opts.id,
            _selected: Boolean(opts.selected),
            _unread: Boolean(opts.unread),
            _badge: opts.badge || '',
            _sender: opts.sender,
            _snippet: opts.snippet,
            _weight: opts.weight || '400',
            className: opts.unread ? 'conv-item unread' : 'conv-item',
            get innerText() { return this._sender + '\\n' + this._snippet; },
            get textContent() { return this._sender + '\\n' + this._snippet; },
            getClientRects: function() { return [{ width: 240, height: 60 }]; },
            closest: function() { return null; },
            getAttribute: function(name) {
              if (name === 'data-id') return this._id;
              if (name === 'data-unread') return this._unread ? 'true' : null;
              if (name === 'data-unread-count') return this._badge || null;
              if (name === 'aria-selected') return this._selected ? 'true' : null;
              if (name === 'aria-label') return this._unread ? ((this._badge || '1') + ' unread message') : '';
              return null;
            },
            querySelector: function(sel) {
              var self = this;
              if (sel.indexOf('conv-item-title__name') !== -1) {
                return {
                  innerText: self._sender,
                  textContent: self._sender,
                  getClientRects: function() { return [{ width: 120, height: 18 }]; },
                  closest: function() { return null; }
                };
              }
              if (sel.indexOf('conv-item-body__main') !== -1) {
                return {
                  innerText: self._snippet,
                  textContent: self._snippet,
                  getClientRects: function() { return [{ width: 180, height: 16 }]; },
                  closest: function() { return null; }
                };
              }
              return null;
            },
            querySelectorAll: function() { return []; }
          };
        }

        var mockRows = [
          makeRow({ id: 'conv-old', unread: true, badge: '99+', sender: 'Lê Thị Hoa', snippet: 'Tin nhắn cũ từ hôm qua' }),
          makeRow({ id: 'conv-open', unread: false, selected: true, sender: 'Nguyễn Văn Ánh', snippet: 'Đang chat ở đây' })
        ];

        var document = {
          title: '(99+) Zalo',
          readyState: 'complete',
          head: {},
          body: {},
          documentElement: {},
          addEventListener: function() {},
          querySelector: function() { return null; },
          querySelectorAll: function(sel) {
            if (sel.indexOf('.conv-item') !== -1) return mockRows;
            return [];
          }
        };
        var navigator = { permissions: { query: function() { return Promise.resolve({ state: 'granted' }); } } };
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

        let script = WebViewScripts.bridgeScript(for: .zalo)
        #expect(script.contains("window.__gvMultiChatTemplate = \"zalo\""))
        context.evaluateScript(script)
        #expect(context.exception == nil)

        // Initial scan only emits unread count; pre-existing unread row is seeded silently without firing incomingMessage
        let initialIncomingCount = context.evaluateScript(
            "postedMessages.filter(function(m){ return m.type === 'incomingMessage'; }).length"
        )?.toInt32()
        #expect(initialIncomingCount == 0)

        // New incoming message from Phúc Vinh arrives while title stays saturated at (99+) Zalo
        context.evaluateScript("""
        mockTimeMs += 2500;
        mockRows.unshift(makeRow({
          id: 'conv-phuc-vinh',
          unread: true,
          badge: '1',
          sender: 'Phúc Vinh',
          snippet: 'Chào bạn, kiểm tra giúp mình đơn này nhé'
        }));
        intervalCallbacks[0]();
        """)
        #expect(context.exception == nil)

        let afterFirstMsg = context.evaluateScript(
            "postedMessages.filter(function(m){ return m.type === 'incomingMessage'; })"
        )?.toArray() as? [[String: Any]]
        #expect(afterFirstMsg?.count == 1)
        #expect(afterFirstMsg?.first?["sender"] as? String == "Phúc Vinh")
        #expect(afterFirstMsg?.first?["body"] as? String == "Chào bạn, kiểm tra giúp mình đơn này nhé")

        // Unchanged poll produces no duplicates
        context.evaluateScript("mockTimeMs += 2500; intervalCallbacks[0]();")
        let afterUnchangedCount = context.evaluateScript(
            "postedMessages.filter(function(m){ return m.type === 'incomingMessage'; }).length"
        )?.toInt32()
        #expect(afterUnchangedCount == 1)

        // Follow-up snippet from Phúc Vinh triggers a second realtime notification
        context.evaluateScript("""
        mockTimeMs += 2500;
        mockRows[0]._snippet = 'Mình vừa chuyển khoản xong';
        mockRows[0]._badge = '2';
        intervalCallbacks[0]();
        """)
        let afterSecondMsg = context.evaluateScript(
            "postedMessages.filter(function(m){ return m.type === 'incomingMessage'; })"
        )?.toArray() as? [[String: Any]]
        #expect(afterSecondMsg?.count == 2)
        #expect(afterSecondMsg?.last?["body"] as? String == "Mình vừa chuyển khoản xong")

        // Outgoing preview ("Bạn: ...") is ignored
        context.evaluateScript("""
        mockTimeMs += 2500;
        mockRows.unshift(makeRow({
          id: 'conv-self',
          unread: true,
          badge: '1',
          sender: 'Khách hàng C',
          snippet: 'Bạn: Ok ạ'
        }));
        intervalCallbacks[0]();
        """)
        let afterOutgoingCount = context.evaluateScript(
            "postedMessages.filter(function(m){ return m.type === 'incomingMessage'; }).length"
        )?.toInt32()
        #expect(afterOutgoingCount == 2)

        // Reading Phúc Vinh and later receiving a new unread message fires again
        context.evaluateScript("""
        mockTimeMs += 2500;
        mockRows[1]._unread = false;
        mockRows[1].className = 'conv-item';
        intervalCallbacks[0]();
        mockTimeMs += 2500;
        mockRows[1]._unread = true;
        mockRows[1].className = 'conv-item unread';
        mockRows[1]._snippet = 'Alo shop ơi';
        intervalCallbacks[0]();
        """)
        let afterReUnread = context.evaluateScript(
            "postedMessages.filter(function(m){ return m.type === 'incomingMessage'; })"
        )?.toArray() as? [[String: Any]]
        #expect(afterReUnread?.count == 3)
        #expect(afterReUnread?.last?["sender"] as? String == "Phúc Vinh")
        #expect(afterReUnread?.last?["body"] as? String == "Alo shop ơi")
    }

    @Test("Extracts real sender, Vietnamese UTF-8 snippet, emojis, and thread href/id across Messenger, Zalo, Lark, Pancake, and Telegram")
    func multiPlatformDomExtraction() throws {
        let context = try #require(JSContext())
        context.evaluateScript(Self.miniDomBootstrapJS)
        #expect(context.exception == nil)

        // 1. Seed a baseline read/old row so baselineReady is established before new incoming messages arrive
        context.evaluateScript("""
        window.__gvMultiChatTemplate = 'messenger';
        var oldRow = el('div', { role: 'row', 'data-thread-id': 'thread-old' }, [
          el('a', { href: '/t/000001/', role: 'link' }, [
            el('span', {}, ['Old Thread']),
            el('span', {}, ['Earlier message'])
          ])
        ]);
        oldRow._matchSelector = '[role="grid"] [role="row"]';
        mockRootChildren = [oldRow];
        """)
        context.evaluateScript(WebViewScripts.unreadAndNotificationBridgeJS)
        #expect(context.exception == nil)

        // Messenger: bold nested spans, sr-only 1x1 noise, trailing "· 34m", and a[href*="/t/"]
        context.evaluateScript("""
        mockTimeMs += 2500;
        var messengerRow = el('div', { role: 'row', 'data-thread-id': 'thread-pv-1' }, [
          el('a', { href: '/t/1000123456789/', role: 'link' }, [
            el('div', {}, [
              el('span', { style: { fontWeight: '600' } }, [el('span', {}, ['Phúc Vinh'])]),
              el('div', {}, [
                el('span', { style: { fontWeight: '600' } }, ['Ngất xỉu đùng đùng với con sâu đóm màu xanh dương 🐛']),
                el('span', {}, [' · ']),
                el('span', {}, ['34m'])
              ])
            ]),
            el('span', { rect: { width: 1, height: 1 }, style: { clip: 'rect(0px, 0px, 0px, 0px)' } }, ['Unread message']),
            el('div', { 'aria-label': 'Mark as read', role: 'button' }, [])
          ])
        ]);
        messengerRow._matchSelector = '[role="grid"] [role="row"]';
        mockRootChildren.unshift(messengerRow);
        intervalCallbacks[0]();
        """)
        #expect(context.exception == nil)

        let messengerMsgs = context.evaluateScript(
            "postedMessages.filter(function(m){ return m.type === 'incomingMessage'; })"
        )?.toArray() as? [[String: Any]]
        #expect(messengerMsgs?.count == 1)
        #expect(messengerMsgs?.first?["sender"] as? String == "Phúc Vinh")
        #expect(messengerMsgs?.first?["body"] as? String == "Ngất xỉu đùng đùng với con sâu đóm màu xanh dương 🐛")
        #expect(messengerMsgs?.first?["conversationHref"] as? String == "/t/1000123456789/")
        #expect(messengerMsgs?.first?["conversationId"] as? String == "thread-pv-1")

        // 2. Zalo: group sender prefix "Phúc: ..." + "đơn 1952" preserved, timestamps stripped
        context.evaluateScript("""
        mockTimeMs += 2500;
        window.__gvMultiChatTemplate = 'zalo';
        var zaloRow = el('div', { class: 'conv-item unread', 'data-id': 'div_TabMsg_ThrdChItem_881' }, [
          el('div', { class: 'conv-item-title' }, [
            el('div', { class: 'conv-item-title__name' }, ['Chăm sóc khách hàng - Gấm Vóc']),
            el('div', { class: 'conv-item-title__more' }, ['1m'])
          ]),
          el('div', { class: 'conv-item-body' }, [
            el('div', { class: 'conv-item-body__main' }, ['Phúc: Anh ơi kiểm tra giúp em đơn 1952 nhé']),
            el('span', { class: 'conv-unread' }, ['2'])
          ])
        ]);
        zaloRow._matchSelector = '.conv-item';
        mockRootChildren.push(zaloRow);
        intervalCallbacks[0]();
        """)
        #expect(context.exception == nil)

        // 3. Lark + Pancake + Telegram Web K (badge inside .dialog-subtitle excluded from body)
        context.evaluateScript("""
        mockTimeMs += 2500;
        window.__gvMultiChatTemplate = 'lark';
        var larkRow = el('div', { class: 'feed-card', 'data-feed-id': 'feed-ops-9' }, [
          el('div', { class: 'feed-card-title' }, ['Lark Ops Group']),
          el('div', { class: 'feed-card-digest' }, ['Khánh: Đã cập nhật báo cáo tuần']),
          el('span', { class: 'ud__badge-count' }, ['3'])
        ]);
        larkRow._matchSelector = '.feed-card';
        mockRootChildren = [larkRow];
        intervalCallbacks[0]();

        mockTimeMs += 2500;
        window.__gvMultiChatTemplate = 'pancake';
        var pancakeRow = el('div', { class: 'conversation-list-item unread', 'data-id': 'pk-77' }, [
          el('div', { class: 'customer-name' }, ['Nguyễn Thị Lan']),
          el('div', { class: 'last-message' }, ['Shop ơi mẫu này còn size M không? · Yesterday']),
          el('span', { class: 'ant-badge-count' }, ['1'])
        ]);
        pancakeRow._matchSelector = '.conversation-list-item';
        mockRootChildren = [pancakeRow];
        intervalCallbacks[0]();

        mockTimeMs += 2500;
        window.__gvMultiChatTemplate = 'telegram';
        var tgRow = el('a', { class: 'row chatlist-chat', href: '#123456789', 'data-peer-id': '123456789' }, [
          el('div', { class: 'dialog-title' }, [
            el('span', { class: 'peer-title' }, ['Minh Tuấn']),
            el('span', { class: 'message-time' }, ['14:25'])
          ]),
          el('div', { class: 'dialog-subtitle' }, [
            el('span', { class: 'user-last-message' }, ['Gửi anh file hợp đồng nhé']),
            el('span', { class: 'dialog-subtitle-badge unread' }, ['1'])
          ])
        ]);
        tgRow._matchSelector = '.chatlist-chat';
        mockRootChildren = [tgRow];
        intervalCallbacks[0]();
        """)
        #expect(context.exception == nil)

        let allMsgs = context.evaluateScript(
            "postedMessages.filter(function(m){ return m.type === 'incomingMessage'; })"
        )?.toArray() as? [[String: Any]]
        #expect(allMsgs?.count == 5)
        #expect(allMsgs?[1]["sender"] as? String == "Chăm sóc khách hàng - Gấm Vóc")
        #expect(allMsgs?[1]["body"] as? String == "Phúc: Anh ơi kiểm tra giúp em đơn 1952 nhé")
        #expect(allMsgs?[2]["sender"] as? String == "Lark Ops Group")
        #expect(allMsgs?[2]["body"] as? String == "Khánh: Đã cập nhật báo cáo tuần")
        #expect(allMsgs?[2]["conversationId"] as? String == "feed-ops-9")
        #expect(allMsgs?[3]["sender"] as? String == "Nguyễn Thị Lan")
        #expect(allMsgs?[3]["body"] as? String == "Shop ơi mẫu này còn size M không?")
        #expect(allMsgs?[4]["sender"] as? String == "Minh Tuấn")
        #expect(allMsgs?[4]["body"] as? String == "Gửi anh file hợp đồng nhé")
        #expect(allMsgs?[4]["conversationHref"] as? String == "#123456789")
        #expect(allMsgs?[4]["conversationId"] as? String == "123456789")
    }

    @Test("Strictly suppresses muted Zalo/Messenger chats and outgoing self-sent previews (including unread-delta scrape)")
    func suppressesMutedChatsAndOutgoingMessages() throws {
        let context = try #require(JSContext())
        context.evaluateScript(Self.miniDomBootstrapJS)
        context.evaluateScript("""
        window.__gvMultiChatTemplate = 'zalo';
        var initialReadRow = el('div', { class: 'conv-item', 'data-id': 'zalo-initial-read' }, [
          el('div', { class: 'conv-item-title__name' }, ['Old Read Chat']),
          el('div', { class: 'conv-item-body__main' }, ['Earlier message'])
        ]);
        initialReadRow._matchSelector = '.conv-item';
        mockRootChildren = [initialReadRow];
        """)
        context.evaluateScript(WebViewScripts.unreadAndNotificationBridgeJS)
        #expect(context.exception == nil)

        // Muted Zalo group (bell-slash + gray badge + tắt thông báo), muted Messenger row, and outgoing rows
        context.evaluateScript("""
        mockTimeMs += 2500;
        var mutedZaloIcon = el('div', { class: 'conv-item unread', 'data-id': 'zalo-mute-1' }, [
          el('div', { class: 'conv-item-title__name' }, ['Nhóm Nội Bộ Đã Mute']),
          el('i', { class: 'fa fa-bell-slash', title: 'Tắt thông báo' }, []),
          el('div', { class: 'conv-item-body__main' }, ['Ai đó nhắn trong nhóm mute']),
          el('span', { class: 'conv-unread --grey', style: { backgroundColor: 'rgb(154, 165, 177)' } }, ['4'])
        ]);
        mutedZaloIcon._matchSelector = '.conv-item';

        var mutedZaloGrayOnly = el('div', { class: 'conv-item unread', 'data-id': 'zalo-mute-2' }, [
          el('div', { class: 'conv-item-title__name' }, ['Nhóm Khuyến Mãi']),
          el('div', { class: 'conv-item-body__main' }, ['Spam sale']),
          el('span', { class: 'conv-unread', style: { backgroundColor: 'rgb(160, 168, 176)' } }, ['9'])
        ]);
        mutedZaloGrayOnly._matchSelector = '.conv-item';

        var selfZalo1 = el('div', { class: 'conv-item unread', 'data-id': 'zalo-self-1' }, [
          el('div', { class: 'conv-item-title__name' }, ['Khách Hàng A']),
          el('div', { class: 'conv-item-body__main' }, ['Bạn: Em đã gửi đơn cho anh rồi ạ']),
          el('span', { class: 'conv-unread' }, ['1'])
        ]);
        selfZalo1._matchSelector = '.conv-item';

        var selfZalo2 = el('div', { class: 'conv-item unread', 'data-id': 'zalo-self-2' }, [
          el('div', { class: 'conv-item-title__name' }, ['Khách Hàng B']),
          el('div', { class: 'conv-item-body__main' }, ['Tôi: Đã xác nhận']),
          el('span', { class: 'conv-unread' }, ['1'])
        ]);
        selfZalo2._matchSelector = '.conv-item';

        mockRootChildren = [mutedZaloIcon, mutedZaloGrayOnly, selfZalo1, selfZalo2];
        intervalCallbacks[0]();
        """)
        #expect(context.exception == nil)

        let zaloIncomingCount = context.evaluateScript(
            "postedMessages.filter(function(m){ return m.type === 'incomingMessage'; }).length"
        )?.toInt32()
        #expect(zaloIncomingCount == 0)

        let scrapeMuted = context.evaluateScript("window.__gvScrapeLatestUnread('zalo')")?.toDictionary()
        #expect(scrapeMuted?["kind"] as? String == "suppressed_muted")

        // Muted Messenger chat
        context.evaluateScript("""
        mockTimeMs += 2500;
        window.__gvMultiChatTemplate = 'messenger';
        var mutedMessenger = el('div', { role: 'row', 'data-thread-id': 'msg-mute-1' }, [
          el('a', { href: '/t/444555/', role: 'link', style: { display: 'flex', flexDirection: 'column' } }, [
            el('span', { style: { fontWeight: '700' } }, ['Nhóm Messenger Mute']),
            el('span', { style: { fontWeight: '700' } }, ['Tin nhắn bị mute'])
          ]),
          el('div', { 'aria-label': 'Muted', title: 'Notifications off' }, [])
        ]);
        mutedMessenger._matchSelector = '[role="grid"] [role="row"]';

        var outgoingMessenger = el('div', { role: 'row', 'data-thread-id': 'msg-self-1' }, [
          el('a', { href: '/t/666777/', role: 'link', style: { display: 'flex', flexDirection: 'column' } }, [
            el('span', { style: { fontWeight: '700' } }, ['Khách Messenger']),
            el('span', { style: { fontWeight: '700' } }, ['You: Got it, thanks!'])
          ])
        ]);
        outgoingMessenger._matchSelector = '[role="grid"] [role="row"]';

        mockRootChildren = [mutedMessenger, outgoingMessenger];
        intervalCallbacks[0]();
        """)
        #expect(context.exception == nil)

        let totalIncomingAfterMessengerMute = context.evaluateScript(
            "postedMessages.filter(function(m){ return m.type === 'incomingMessage'; }).length"
        )?.toInt32()
        #expect(totalIncomingAfterMessengerMute == 0)

        // Unmuted customer with bold nested spans separated by <br> receives a real message
        context.evaluateScript("""
        mockTimeMs += 2500;
        var realCustomer = el('div', { role: 'row', 'data-thread-id': 'msg-real-1' }, [
          el('a', { href: '/t/99887766/', role: 'link' }, [
            el('span', { style: { fontWeight: '700' } }, ['Phúc Vinh']),
            el('br', { rect: { width: 0, height: 0 } }, []),
            el('span', { style: { fontWeight: '700' } }, ['Anh ơi kiểm tra giúp em đơn 1952 nhé'])
          ])
        ]);
        realCustomer._matchSelector = '[role="grid"] [role="row"]';
        mockRootChildren.unshift(realCustomer);
        intervalCallbacks[0]();
        """)
        #expect(context.exception == nil)

        let finalMsgs = context.evaluateScript(
            "postedMessages.filter(function(m){ return m.type === 'incomingMessage'; })"
        )?.toArray() as? [[String: Any]]
        #expect(finalMsgs?.count == 1)
        #expect(finalMsgs?.first?["sender"] as? String == "Phúc Vinh")
        #expect(finalMsgs?.first?["body"] as? String == "Anh ơi kiểm tra giúp em đơn 1952 nhé")
    }

    @Test("openConversationJS opens the exact thread via conversationHref, conversationId, or normalized sender name")
    func openConversationStrategies() throws {
        let context = try #require(JSContext())
        context.evaluateScript(Self.miniDomBootstrapJS)
        context.evaluateScript("window.__gvMultiChatTemplate = 'messenger';")
        context.evaluateScript(WebViewScripts.unreadAndNotificationBridgeJS)
        #expect(context.exception == nil)

        context.evaluateScript("""
        var clickedThread = '';
        var rowA = el('div', { role: 'row', 'data-thread-id': 'thread-cskh' }, [
          el('a', { href: '/t/11223344/', role: 'link', style: { display: 'flex', flexDirection: 'column' }, onClick: function() { clickedThread = 'CSKH'; } }, [
            el('span', {}, ['Chăm sóc khách hàng - Gấm Vóc']),
            el('span', {}, ['Tin cũ'])
          ])
        ]);
        rowA._matchSelector = '[role="grid"] [role="row"]';

        var rowB = el('div', { role: 'row', 'data-thread-id': 'thread-pv' }, [
          el('a', { href: '/t/99887766/', role: 'link', style: { display: 'flex', flexDirection: 'column' }, onClick: function() { clickedThread = 'Phúc Vinh'; } }, [
            el('span', {}, ['Phúc Vinh']),
            el('span', {}, ['Anh ơi kiểm tra giúp em đơn 1952 nhé'])
          ])
        ]);
        rowB._matchSelector = '[role="grid"] [role="row"]';

        var rowC = el('div', { role: 'row', 'data-thread-id': 'thread-landon' }, [
          el('a', { href: '/t/33445566/', role: 'link', style: { display: 'flex', flexDirection: 'column' }, onClick: function() { clickedThread = 'Landon'; } }, [
            el('span', {}, ['Landon']),
            el('span', {}, ['Hello'])
          ])
        ]);
        rowC._matchSelector = '[role="grid"] [role="row"]';

        mockRootChildren = [rowA, rowB, rowC];
        """)

        // 1. Open by conversationHref
        let hrefPayload = NotificationPayload(
            accountID: UUID(),
            notificationTitle: "Phúc Vinh",
            channelTemplate: ChannelTemplate.messenger.rawValue,
            conversationHref: "/t/99887766/"
        )
        let hrefJS = QuickReplyScriptBuilder.openConversationJS(
            for: .messenger,
            payload: hrefPayload,
            validatedThreadURL: "https://www.messenger.com/t/99887766/",
            allowNotificationClick: false
        )
        let hrefResult = context.evaluateScript(hrefJS)?.toDictionary()
        #expect(context.exception == nil)
        #expect(hrefResult?["ok"] as? Bool == true)
        #expect(hrefResult?["strategy"] as? String == "domRowByIdOrHref")
        #expect(context.evaluateScript("clickedThread")?.toString() == "Phúc Vinh")

        // 2. Open by conversationId when href is absent (Zalo/Lark style)
        context.evaluateScript("clickedThread = '';")
        let idPayload = NotificationPayload(
            accountID: UUID(),
            notificationTitle: "Chăm sóc khách hàng - Gấm Vóc",
            channelTemplate: ChannelTemplate.messenger.rawValue,
            conversationId: "thread-cskh"
        )
        let idJS = QuickReplyScriptBuilder.openConversationJS(
            for: .messenger,
            payload: idPayload,
            validatedThreadURL: nil,
            allowNotificationClick: false
        )
        let idResult = context.evaluateScript(idJS)?.toDictionary()
        #expect(idResult?["ok"] as? Bool == true)
        #expect(idResult?["strategy"] as? String == "domRowByIdOrHref")
        #expect(context.evaluateScript("clickedThread")?.toString() == "CSKH")

        // 3. Open by wrapped sender name match when neither href nor id matches
        context.evaluateScript("clickedThread = '';")
        let senderPayload = NotificationPayload(
            accountID: UUID(),
            notificationTitle: "Tin nhắn mới từ Phúc Vinh",
            channelTemplate: ChannelTemplate.messenger.rawValue
        )
        let senderJS = QuickReplyScriptBuilder.openConversationJS(
            for: .messenger,
            payload: senderPayload,
            validatedThreadURL: nil,
            allowNotificationClick: false
        )
        let senderResult = context.evaluateScript(senderJS)?.toDictionary()
        #expect(senderResult?["ok"] as? Bool == true)
        #expect(senderResult?["strategy"] as? String == "domRowBySender")
        #expect(context.evaluateScript("clickedThread")?.toString() == "Phúc Vinh")

        // 4. Word-boundary guard: "Lan" must not match "Landon"
        context.evaluateScript("clickedThread = '';")
        let nonMatchingPayload = NotificationPayload(
            accountID: UUID(),
            notificationTitle: "Lan",
            channelTemplate: ChannelTemplate.messenger.rawValue
        )
        let nonMatchingJS = QuickReplyScriptBuilder.openConversationJS(
            for: .messenger,
            payload: nonMatchingPayload,
            validatedThreadURL: nil,
            allowNotificationClick: false
        )
        let nonMatchingResult = context.evaluateScript(nonMatchingJS)?.toDictionary()
        #expect(nonMatchingResult?["ok"] as? Bool == false)
        #expect(nonMatchingResult?["strategy"] as? String == "notFound")
        #expect(context.evaluateScript("clickedThread")?.toString() == "")
    }

    @Test("JS DOM observer notifies exactly once across timestamp churn, typing flicker, transient read toggle, DOM remount, and title oscillation")
    func jsAntiSpamRegressionSuite() throws {
        let context = try #require(JSContext())
        context.evaluateScript(Self.miniDomBootstrapJS)
        context.evaluateScript("""
        window.__gvMultiChatTemplate = 'messenger';
        var baselineRow = el('div', { role: 'row', 'data-thread-id': 'thread-base' }, [
          el('a', { href: '/t/00001/', role: 'link' }, [
            el('span', {}, ['Old Thread']),
            el('span', {}, ['Read earlier'])
          ])
        ]);
        baselineRow._matchSelector = '[role="grid"] [role="row"]';
        mockRootChildren = [baselineRow];
        """)
        context.evaluateScript(WebViewScripts.unreadAndNotificationBridgeJS)
        #expect(context.exception == nil)

        // 1. One incoming message arrives with inline leaf timestamp span (no space between body and time)
        context.evaluateScript("""
        mockTimeMs += 2500;
        var timeSpan = el('span', {}, ['Vừa xong']);
        var bodySpan = el('span', { style: { fontWeight: '700' } }, ['Alo anh']);
        var senderSpan = el('span', { style: { fontWeight: '700' } }, ['Phúc Vinh']);
        var row = el('div', { role: 'row', 'data-thread-id': 'thread-pv-spam' }, [
          el('a', { href: '/t/99887766/', role: 'link' }, [
            senderSpan,
            el('div', {}, [bodySpan, timeSpan])
          ])
        ]);
        row._matchSelector = '[role="grid"] [role="row"]';
        mockRootChildren.unshift(row);
        intervalCallbacks[0]();
        """)
        #expect(context.exception == nil)

        var incoming = context.evaluateScript("postedMessages.filter(function(m){ return m.type === 'incomingMessage'; })")?.toArray() as? [[String: Any]]
        #expect(incoming?.count == 1)
        #expect(incoming?.first?["sender"] as? String == "Phúc Vinh")
        #expect(incoming?.first?["body"] as? String == "Alo anh")

        // 2. Simulate >2 minutes of timestamp ticks (Vừa xong -> 1 phút -> 2 phút -> 5m -> 15:31)
        for nextTime in ["1 phút", "2 phút", "5m", "15:31"] {
            context.evaluateScript("""
            mockTimeMs += 35000;
            timeSpan.childNodes[0].nodeValue = '\(nextTime)';
            intervalCallbacks[0]();
            """)
            #expect(context.exception == nil)
        }
        incoming = context.evaluateScript("postedMessages.filter(function(m){ return m.type === 'incomingMessage'; })")?.toArray() as? [[String: Any]]
        #expect(incoming?.count == 1)

        // 3. Simulate typing indicator flicker -> revert back to "Alo anh" (including title rotation)
        context.evaluateScript("""
        mockTimeMs += 2500;
        bodySpan.childNodes[0].nodeValue = 'Đang nhập...';
        document.title = 'Phúc Vinh sent you a message';
        intervalCallbacks[0]();
        """)
        let typingScrape = context.evaluateScript("window.__gvScrapeLatestUnread('messenger')")?.toDictionary()
        #expect(typingScrape?["kind"] as? String == "already_notified")
        let lastUnreadAfterTitleRotate = context.evaluateScript(
            "postedMessages.filter(function(m){ return m.type === 'unread'; }).slice(-1)[0]"
        )?.toDictionary()
        #expect((lastUnreadAfterTitleRotate?["domCount"] as? NSNumber)?.intValue == 1)

        context.evaluateScript("""
        mockTimeMs += 2500;
        bodySpan.childNodes[0].nodeValue = 'Typing...';
        intervalCallbacks[0]();
        mockTimeMs += 2500;
        bodySpan.childNodes[0].nodeValue = 'Alo anh';
        timeSpan.childNodes[0].nodeValue = '3 phút';
        document.title = '(1) Messenger';
        intervalCallbacks[0]();
        """)
        #expect(context.exception == nil)
        incoming = context.evaluateScript("postedMessages.filter(function(m){ return m.type === 'incomingMessage'; })")?.toArray() as? [[String: Any]]
        #expect(incoming?.count == 1)

        // 4. Simulate transient !isUnread flicker + virtualized DOM unmount & remount with same snippet
        context.evaluateScript("""
        mockTimeMs += 2500;
        senderSpan._style.fontWeight = '400';
        bodySpan._style.fontWeight = '400';
        intervalCallbacks[0]();
        mockTimeMs += 2500;
        mockRootChildren = [baselineRow];
        intervalCallbacks[0]();
        mockTimeMs += 2500;
        var remountedRow = el('div', { role: 'row', 'data-thread-id': 'thread-pv-spam' }, [
          el('a', { href: '/t/99887766/', role: 'link' }, [
            el('span', { style: { fontWeight: '700' } }, ['Phúc Vinh']),
            el('div', {}, [
              el('span', { style: { fontWeight: '700' } }, ['Alo anh']),
              el('span', {}, [' · 4 phút'])
            ])
          ])
        ]);
        remountedRow._matchSelector = '[role="grid"] [role="row"]';
        mockRootChildren.unshift(remountedRow);
        intervalCallbacks[0]();
        """)
        #expect(context.exception == nil)
        incoming = context.evaluateScript("postedMessages.filter(function(m){ return m.type === 'incomingMessage'; })")?.toArray() as? [[String: Any]]
        #expect(incoming?.count == 1)

        // 5. __gvScrapeLatestUnread reports already_notified (never re-emits as 'incoming' on title oscillation)
        let scrapeResult = context.evaluateScript("window.__gvScrapeLatestUnread('messenger')")?.toDictionary()
        #expect(scrapeResult?["kind"] as? String == "already_notified")

        // 6. Genuinely different 2nd message from Phúc Vinh notifies once (count == 2)
        context.evaluateScript("""
        mockTimeMs += 2500;
        var remounted2 = el('div', { role: 'row', 'data-thread-id': 'thread-pv-spam' }, [
          el('a', { href: '/t/99887766/', role: 'link' }, [
            el('span', { style: { fontWeight: '700' } }, ['Phúc Vinh']),
            el('div', {}, [
              el('span', { style: { fontWeight: '700' } }, ['Gửi em xin báo giá']),
              el('span', {}, [' · Vừa xong'])
            ])
          ])
        ]);
        remounted2._matchSelector = '[role="grid"] [role="row"]';
        mockRootChildren[0] = remounted2;
        intervalCallbacks[0]();
        """)
        #expect(context.exception == nil)
        incoming = context.evaluateScript("postedMessages.filter(function(m){ return m.type === 'incomingMessage'; })")?.toArray() as? [[String: Any]]
        #expect(incoming?.count == 2)
        #expect(incoming?.last?["body"] as? String == "Gửi em xin báo giá")
    }

    @Test("JS DOM unread observer stays dormant inside sub-iframes")
    func subIframeDoesNotScanOrEmitDomMessages() throws {
        let context = try #require(JSContext())
        context.evaluateScript(Self.miniDomBootstrapJS)
        context.evaluateScript("""
        window.top = {}; // Simulate sub-iframe where window !== window.top
        window.__gvMultiChatTemplate = 'zalo';
        var row = el('div', { class: 'conv-item unread', 'data-id': 'conv-iframe-1' }, [
          el('div', { class: 'conv-item-title__name' }, ['Phúc Vinh']),
          el('div', { class: 'conv-item-body__main' }, ['Tin nhắn từ iframe']),
          el('span', { class: 'conv-unread' }, ['1'])
        ]);
        row._matchSelector = '.conv-item';
        mockRootChildren = [row];
        """)
        context.evaluateScript(WebViewScripts.unreadAndNotificationBridgeJS)
        #expect(context.exception == nil)

        let postedCount = context.evaluateScript("postedMessages.length")?.toInt32()
        #expect(postedCount == 0)
        let scrapeKind = context.evaluateScript("window.__gvScrapeLatestUnread('zalo').kind")?.toString()
        #expect(scrapeKind == "none")
    }

    @Test("Bridge JS stays completely dormant on Instagram/Facebook login, OIDC, Meta Auth, and captcha contexts, and activates once authenticated")
    func bridgeSkipsAuthAndLoginContexts() throws {
        struct AuthCase {
            let url: String
            let host: String
            let path: String
            let cookie: String
            let isPopup: Bool
            let shouldSkip: Bool
        }

        let cases: [AuthCase] = [
            // Logged-out Instagram root `/` (no ds_user_id) must keep native Notification & permissions.query intact
            AuthCase(url: "https://www.instagram.com/", host: "www.instagram.com", path: "/", cookie: "csrftoken=abc; mid=xyz", isPopup: false, shouldSkip: true),
            // Explicit Instagram login / 2FA / SMS / checkpoint / OIDC callback paths
            AuthCase(url: "https://www.instagram.com/accounts/login/", host: "www.instagram.com", path: "/accounts/login/", cookie: "csrftoken=abc", isPopup: false, shouldSkip: true),
            AuthCase(url: "https://www.instagram.com/accounts/login/two_factor", host: "www.instagram.com", path: "/accounts/login/two_factor", cookie: "ds_user_id=999", isPopup: false, shouldSkip: true),
            AuthCase(url: "https://www.instagram.com/accounts/login/two_step_verification", host: "www.instagram.com", path: "/accounts/login/two_step_verification", cookie: "ds_user_id=999", isPopup: false, shouldSkip: true),
            AuthCase(url: "https://www.instagram.com/accounts/send_two_factor_login_sms/", host: "www.instagram.com", path: "/accounts/send_two_factor_login_sms/", cookie: "ds_user_id=999", isPopup: false, shouldSkip: true),
            AuthCase(url: "https://www.instagram.com/auth_platform/codeentry/", host: "www.instagram.com", path: "/auth_platform/codeentry/", cookie: "ds_user_id=999", isPopup: false, shouldSkip: true),
            AuthCase(url: "https://www.instagram.com/accounts/suspended/", host: "www.instagram.com", path: "/accounts/suspended/", cookie: "ds_user_id=999", isPopup: false, shouldSkip: true),
            AuthCase(url: "https://www.instagram.com/verify/", host: "www.instagram.com", path: "/verify/", cookie: "ds_user_id=999", isPopup: false, shouldSkip: true),
            AuthCase(url: "https://www.instagram.com/security_code/", host: "www.instagram.com", path: "/security_code/", cookie: "ds_user_id=999", isPopup: false, shouldSkip: true),
            AuthCase(url: "https://www.meta.com/login/", host: "www.meta.com", path: "/login/", cookie: "", isPopup: false, shouldSkip: true),
            AuthCase(url: "https://www.instagram.com/accounts/signupviafb/?code=123", host: "www.instagram.com", path: "/accounts/signupviafb/", cookie: "ds_user_id=999", isPopup: false, shouldSkip: true),
            AuthCase(url: "https://www.instagram.com/fxcal/disclosure/", host: "www.instagram.com", path: "/fxcal/disclosure/", cookie: "ds_user_id=999", isPopup: false, shouldSkip: true),
            AuthCase(url: "https://www.instagram.com/challenge/123/", host: "www.instagram.com", path: "/challenge/123/", cookie: "ds_user_id=999", isPopup: false, shouldSkip: true),
            AuthCase(url: "https://www.instagram.com/checkpoint/123/", host: "www.instagram.com", path: "/checkpoint/123/", cookie: "ds_user_id=999", isPopup: false, shouldSkip: true),
            // Facebook OIDC & login pages during "Log in with Facebook"
            AuthCase(url: "https://www.facebook.com/oidc/?app_id=124024574287414", host: "www.facebook.com", path: "/oidc/", cookie: "c_user=12345", isPopup: false, shouldSkip: true),
            AuthCase(url: "https://www.facebook.com/login.php?next=https%3A%2F%2Fwww.facebook.com%2Foidc%2F", host: "www.facebook.com", path: "/login.php", cookie: "datr=abc", isPopup: false, shouldSkip: true),
            AuthCase(url: "https://www.facebook.com/", host: "www.facebook.com", path: "/", cookie: "datr=abc", isPopup: false, shouldSkip: true),
            AuthCase(url: "https://www.facebook.com/two_step_verification/authentication/", host: "www.facebook.com", path: "/two_step_verification/authentication/", cookie: "c_user=12345", isPopup: false, shouldSkip: true),
            // Meta Accounts Center & captcha origins
            AuthCase(url: "https://auth.meta.com/login/", host: "auth.meta.com", path: "/login/", cookie: "", isPopup: false, shouldSkip: true),
            AuthCase(url: "https://accountscenter.meta.com/", host: "accountscenter.meta.com", path: "/", cookie: "", isPopup: false, shouldSkip: true),
            AuthCase(url: "https://www.fbsbx.com/captcha/", host: "www.fbsbx.com", path: "/captcha/", cookie: "", isPopup: false, shouldSkip: true),
            AuthCase(url: "https://www.google.com/recaptcha/enterprise/anchor", host: "www.google.com", path: "/recaptcha/enterprise/anchor", cookie: "", isPopup: false, shouldSkip: true),
            // Popup window
            AuthCase(url: "https://www.instagram.com/direct/inbox/", host: "www.instagram.com", path: "/direct/inbox/", cookie: "ds_user_id=999", isPopup: true, shouldSkip: true),
            // Authenticated Instagram & Direct Inbox -> bridge MUST activate
            AuthCase(url: "https://www.instagram.com/", host: "www.instagram.com", path: "/", cookie: "csrftoken=abc; ds_user_id=123456789", isPopup: false, shouldSkip: false),
            AuthCase(url: "https://www.instagram.com/direct/inbox/", host: "www.instagram.com", path: "/direct/inbox/", cookie: "csrftoken=abc", isPopup: false, shouldSkip: false),
            // Authenticated Facebook -> bridge MUST activate
            AuthCase(url: "https://www.facebook.com/", host: "www.facebook.com", path: "/", cookie: "datr=abc; c_user=987654321", isPopup: false, shouldSkip: false)
        ]

        for testCase in cases {
            let context = try #require(JSContext())
            let bootstrap = """
            var window = this;
            window.top = window;
            window.opener = \(testCase.isPopup ? "{}" : "null");
            window.location = {
              href: \(QuickReplyScriptBuilder.jsStringLiteral(testCase.url)),
              protocol: 'https:',
              hostname: \(QuickReplyScriptBuilder.jsStringLiteral(testCase.host)),
              pathname: \(QuickReplyScriptBuilder.jsStringLiteral(testCase.path))
            };
            function OriginalNotification() {}
            OriginalNotification.permission = 'default';
            window.Notification = OriginalNotification;
            var originalPermQuery = function() { return Promise.resolve({ state: 'prompt' }); };
            var navigator = { permissions: { query: originalPermQuery } };
            var document = {
              title: 'Instagram',
              readyState: 'loading',
              cookie: \(QuickReplyScriptBuilder.jsStringLiteral(testCase.cookie)),
              addEventListener: function() {},
              querySelector: function() { return null; },
              querySelectorAll: function() { return []; }
            };
            function setInterval() { return 1; }
            function setTimeout() { return 1; }
            window.webkit = { messageHandlers: { gvMultiChatBridge: { postMessage: function() {} } } };
            """
            context.evaluateScript(bootstrap)
            #expect(context.exception == nil)

            context.evaluateScript(WebViewScripts.bridgeScript(for: .instagram))
            #expect(context.exception == nil)

            let injected = context.evaluateScript("Boolean(window.__gvMultiChatInjected)")?.toBool()
            let notifUntouched = context.evaluateScript("window.Notification === OriginalNotification")?.toBool()
            let permUntouched = context.evaluateScript("navigator.permissions.query === originalPermQuery")?.toBool()
            let notifPermission = context.evaluateScript("window.Notification.permission")?.toString()

            if testCase.shouldSkip {
                #expect(injected == false, "Expected bridge to skip on \(testCase.url)")
                #expect(notifUntouched == true, "Expected native Notification untouched on \(testCase.url)")
                #expect(permUntouched == true, "Expected native permissions.query untouched on \(testCase.url)")
                #expect(notifPermission == "default", "Expected Notification.permission == 'default' on \(testCase.url)")
            } else {
                #expect(injected == true, "Expected bridge to activate on \(testCase.url)")
                #expect(notifUntouched == false, "Expected Notification shim active on \(testCase.url)")
                #expect(notifPermission == "granted", "Expected Notification.permission == 'granted' on \(testCase.url)")
            }

            // Also verify the isolated `.page` notification shim obeys the exact same auth gating
            // and never touches window.webkit.messageHandlers.
            let pageContext = try #require(JSContext())
            let pageBootstrap = """
            var window = this;
            window.top = window;
            window.opener = \(testCase.isPopup ? "{}" : "null");
            window.location = {
              href: \(QuickReplyScriptBuilder.jsStringLiteral(testCase.url)),
              protocol: 'https:',
              hostname: \(QuickReplyScriptBuilder.jsStringLiteral(testCase.host)),
              pathname: \(QuickReplyScriptBuilder.jsStringLiteral(testCase.path))
            };
            function OriginalNotification() {}
            OriginalNotification.permission = 'default';
            window.Notification = OriginalNotification;
            var originalPermQuery = function() { return Promise.resolve({ state: 'prompt' }); };
            var navigator = { permissions: { query: originalPermQuery } };
            var attrs = {};
            var document = {
              cookie: \(QuickReplyScriptBuilder.jsStringLiteral(testCase.cookie)),
              documentElement: {
                setAttribute: function(k, v) { attrs[k] = v; },
                getAttribute: function(k) { return attrs[k] || null; },
                removeAttribute: function(k) { delete attrs[k]; }
              }
            };
            var relayedEvents = 0;
            window.addEventListener = function() {};
            window.dispatchEvent = function(ev) { if (ev && ev.type === '__gvmc_web_notification__') relayedEvents += 1; return true; };
            function Event(type) { this.type = type; }
            """
            pageContext.evaluateScript(pageBootstrap)
            #expect(pageContext.exception == nil)
            pageContext.evaluateScript(WebViewScripts.pageNotificationShimScript(for: .instagram))
            #expect(pageContext.exception == nil)

            let pageInstalled = pageContext.evaluateScript("Boolean(window.__gvMultiChatPageShimInstalled)")?.toBool()
            let pageNotifUntouched = pageContext.evaluateScript("window.Notification === OriginalNotification")?.toBool()
            let pagePermUntouched = pageContext.evaluateScript("navigator.permissions.query === originalPermQuery")?.toBool()
            if testCase.shouldSkip {
                #expect(pageInstalled == false, "Expected page shim to skip on \(testCase.url)")
                #expect(pageNotifUntouched == true, "Expected native Notification untouched in .page on \(testCase.url)")
                #expect(pagePermUntouched == true, "Expected native permissions.query untouched in .page on \(testCase.url)")
            } else {
                #expect(pageInstalled == true, "Expected page shim to activate on \(testCase.url)")
                #expect(pageNotifUntouched == false, "Expected page Notification shim active on \(testCase.url)")
                pageContext.evaluateScript("new Notification('Phúc Vinh', { body: 'Alo' });")
                #expect(pageContext.evaluateScript("relayedEvents")?.toInt32() == 1)
            }
        }
    }

    private static let miniDomBootstrapJS = #"""
    var postedMessages = [];
    var intervalCallbacks = [];
    var timeoutCallbacks = [];
    var mockTimeMs = 10000;
    Date.now = function() { return mockTimeMs; };
    var window = this;
    window.top = window;
    window.location = { href: 'https://www.messenger.com/t/11223344/', origin: 'https://www.messenger.com', hash: '' };
    window.getComputedStyle = function(node) {
      return (node && node._style) || { display: 'block', visibility: 'visible', opacity: '1', fontWeight: '400' };
    };
    function setInterval(fn) { intervalCallbacks.push(fn); return intervalCallbacks.length; }
    function setTimeout(fn) { timeoutCallbacks.push(fn); return timeoutCallbacks.length; }

    function matchSingle(node, sel) {
      if (!node || node.nodeType !== 1) return false;
      var parts = sel.split(',');
      for (var i = 0; i < parts.length; i++) {
        var s = parts[i].trim();
        if (!s) continue;
        if (node._matchSelector && node._matchSelector === s) return true;
        if (s === 'a[href]' && node.tagName === 'a' && node.getAttribute('href')) return true;
        if (s === '[role="link"]' && node.getAttribute('role') === 'link') return true;
        if (/^[a-zA-Z0-9]+$/.test(s) && node.tagName && node.tagName.toLowerCase() === s.toLowerCase()) return true;
        if (s.charAt(0) === '.' && s.indexOf(' ') === -1) {
          var cls = ' ' + (node.className || '') + ' ';
          if (cls.indexOf(' ' + s.slice(1) + ' ') !== -1) return true;
        }
        var mAttr = s.match(/^\[([a-zA-Z0-9_-]+)(?:\*?=|~=|=)"([^"]+)"(?:\s+i)?\]$/);
        if (mAttr) {
          var attrVal = node.getAttribute(mAttr[1]) || '';
          if (s.indexOf('*=') !== -1) {
            if (attrVal.toLowerCase().indexOf(mAttr[2].toLowerCase()) !== -1) return true;
          } else {
            if (attrVal === mAttr[2]) return true;
          }
        }
      }
      return false;
    }

    function collectMatching(roots, sel) {
      var out = [];
      function walk(node) {
        if (!node || node.nodeType !== 1) return;
        if (matchSingle(node, sel)) out.push(node);
        for (var i = 0; i < node.childNodes.length; i++) {
          walk(node.childNodes[i]);
        }
      }
      for (var r = 0; r < roots.length; r++) walk(roots[r]);
      return out;
    }

    function el(tag, attrs, children) {
      attrs = attrs || {};
      children = children || [];
      var defaultStyle = { display: (tag === 'span' || tag === 'i' || tag === 'a') ? 'inline' : 'block', visibility: 'visible', opacity: '1', fontWeight: '400' };
      var mergedStyle = Object.assign({}, defaultStyle, attrs.style || {});
      var node = {
        nodeType: 1,
        tagName: tag,
        _attrs: {},
        _style: mergedStyle,
        _rect: attrs.rect || { width: 220, height: 48 },
        _onClick: attrs.onClick || null,
        childNodes: [],
        parentElement: null,
        className: attrs.class || '',
        get innerText() { return this.textContent; },
        get textContent() {
          return this.childNodes.map(function(c) { return c.nodeType === 3 ? c.nodeValue : c.textContent; }).join('');
        },
        getAttribute: function(name) {
          if (name === 'class') return this.className;
          return Object.prototype.hasOwnProperty.call(this._attrs, name) ? this._attrs[name] : null;
        },
        getClientRects: function() { return [this._rect]; },
        getBoundingClientRect: function() { return this._rect; },
        closest: function() { return null; },
        contains: function(other) {
          if (other === this) return true;
          for (var i = 0; i < this.childNodes.length; i++) {
            var c = this.childNodes[i];
            if (c === other || (c.contains && c.contains(other))) return true;
          }
          return false;
        },
        querySelector: function(sel) {
          var hits = collectMatching(this.childNodes, sel);
          return hits.length ? hits[0] : null;
        },
        querySelectorAll: function(sel) {
          return collectMatching(this.childNodes, sel);
        },
        dispatchEvent: function() { return true; },
        click: function() {
          if (typeof this._onClick === 'function') this._onClick();
        }
      };
      for (var key in attrs) {
        if (key !== 'style' && key !== 'rect' && key !== 'onClick' && key !== 'class') {
          node._attrs[key] = attrs[key];
        }
      }
      for (var i = 0; i < children.length; i++) {
        var ch = children[i];
        if (typeof ch === 'string') {
          node.childNodes.push({ nodeType: 3, nodeValue: ch, parentElement: node });
        } else {
          ch.parentElement = node;
          node.childNodes.push(ch);
        }
      }
      return node;
    }

    var mockRootChildren = [];
    var document = {
      title: 'Messenger',
      readyState: 'complete',
      head: {},
      body: {},
      documentElement: {},
      addEventListener: function() {},
      querySelector: function() { return null; },
      querySelectorAll: function(sel) {
        return collectMatching(mockRootChildren, sel);
      }
    };
    var navigator = { permissions: { query: function() { return Promise.resolve({ state: 'granted' }); } } };
    function ServiceWorkerRegistration() {}
    ServiceWorkerRegistration.prototype.showNotification = function() {};
    function Event(type) { this.type = type; }
    function MouseEvent(type) { this.type = type; }
    window.webkit = {
      messageHandlers: {
        gvMultiChatBridge: {
          postMessage: function(msg) { postedMessages.push(msg); }
        }
      }
    };
    """#
}
