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

        // After domDedupInterval, same sender+body can notify again if newly received
        let afterCooldownAllowed = gate.shouldDeliverDomMessage(
            accountID: otherAccount,
            sender: "Phúc Vinh",
            body: "Alo bạn ơi",
            at: t0.addingTimeInterval(14.0)
        )
        #expect(afterCooldownAllowed)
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
}
