import Foundation

/// Desktop Safari/macOS User-Agent string compatible with Zalo, Messenger, Lark, and Pancake.
public enum DesktopUserAgent {
    public static let safariMacOS =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.3 Safari/605.1.15"
}

/// Lightweight injected user script bridging unread badge signals and Web Notifications to native Swift.
public enum WebViewScripts {
    public static let bridgeHandlerName = "gvMultiChatBridge"

    public static let unreadAndNotificationBridgeJS = #"""
    (function () {
      if (window.__gvMultiChatInjected) return;
      window.__gvMultiChatInjected = true;

      function post(payload) {
        try {
          if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.gvMultiChatBridge) {
            window.webkit.messageHandlers.gvMultiChatBridge.postMessage(payload);
          }
        } catch (_) {}
      }

      function extractNumericBadge(text) {
        if (!text) return 0;
        var trimmed = String(text).trim();
        if (!/^[0-9][0-9,]*\+?$/.test(trimmed)) return 0;
        var n = parseInt(trimmed.replace(/[,+]/g, ''), 10);
        return Number.isFinite(n) && n > 0 ? n : 0;
      }

      function scanDomUnreadCount() {
        var maxCount = 0;
        var selectors = [
          '[data-unread-count]',
          '[data-unread]',
          '.unread-count',
          '.badge-unread',
          '[aria-label*="unread" i]'
        ];
        for (var i = 0; i < selectors.length; i++) {
          var nodes = document.querySelectorAll(selectors[i]);
          for (var j = 0; j < nodes.length && j < 40; j++) {
            var el = nodes[j];
            var attr = el.getAttribute('data-unread-count') || el.getAttribute('data-unread');
            var c = extractNumericBadge(attr || el.textContent);
            if (c > maxCount) maxCount = c;
          }
        }
        return maxCount;
      }

      var lastTitle = '';
      var lastDomCount = -1;
      var scheduled = false;

      function reportUnread() {
        scheduled = false;
        var title = document.title || '';
        var domCount = scanDomUnreadCount();
        if (title !== lastTitle || domCount !== lastDomCount) {
          lastTitle = title;
          lastDomCount = domCount;
          post({ type: 'unread', title: title, domCount: domCount });
        }
      }

      function scheduleReport() {
        if (scheduled) return;
        scheduled = true;
        setTimeout(reportUnread, 250);
      }

      var titleEl = document.querySelector('title');
      if (titleEl) {
        new MutationObserver(scheduleReport).observe(titleEl, {
          childList: true,
          characterData: true,
          subtree: true
        });
      }

      if (document.body) {
        new MutationObserver(scheduleReport).observe(document.body, {
          childList: true,
          subtree: true
        });
      }

      setInterval(reportUnread, 4000);
      reportUnread();

      // Bridge Web Notification API to native UNUserNotificationCenter
      var NativeNotification = function (title, options) {
        this.title = title ? String(title) : '';
        this.body = options && options.body ? String(options.body) : '';
        this.onclick = null;
        this.onclose = null;
        post({
          type: 'notification',
          title: this.title,
          body: this.body
        });
      };
      NativeNotification.permission = 'granted';
      NativeNotification.requestPermission = function (callback) {
        if (typeof callback === 'function') {
          try { callback('granted'); } catch (_) {}
        }
        return Promise.resolve('granted');
      };
      NativeNotification.prototype.close = function () {};
      NativeNotification.prototype.addEventListener = function () {};
      NativeNotification.prototype.removeEventListener = function () {};
      NativeNotification.prototype.dispatchEvent = function () { return false; };
      window.Notification = NativeNotification;
    })();
    """#
}
