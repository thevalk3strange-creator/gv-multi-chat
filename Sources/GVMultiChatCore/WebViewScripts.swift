import Foundation

/// Desktop Safari/macOS User-Agent string compatible with Zalo, Messenger, Lark, Pancake, and Meta/Social platforms.
public enum DesktopUserAgent {
    private static let fallbackSafariVersion = "18.6"

    /// Dynamically reads the installed Safari short version (e.g., `18.6` on macOS 15.7.2),
    /// falling back to `18.6` when Safari is unavailable.
    public static let installedSafariVersion: String = {
        let plistURL = URL(fileURLWithPath: "/Applications/Safari.app/Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let rawVersion = plist["CFBundleShortVersionString"] as? String else {
            return fallbackSafariVersion
        }
        let trimmed = rawVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }) else {
            return fallbackSafariVersion
        }
        return trimmed
    }()

    public static let safariApplicationName: String =
        "Version/\(installedSafariVersion) Safari/605.1.15"

    public static let safariMacOS: String =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) \(safariApplicationName)"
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
        if (trimmed.length === 0 || trimmed.length > 8) return 0;
        if (!/^[0-9][0-9,]*\+?$/.test(trimmed)) return 0;
        var n = parseInt(trimmed.replace(/[,+]/g, ''), 10);
        return Number.isFinite(n) && n > 0 ? Math.min(n, 99999) : 0;
      }

      function isElementVisible(el) {
        if (!el || el.closest('[aria-hidden="true"]')) return false;
        if (el.getClientRects().length === 0) return false;
        var style = window.getComputedStyle(el);
        return style.display !== 'none' && style.visibility !== 'hidden' && style.opacity !== '0';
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
            if (c <= maxCount) continue;
            if (!isElementVisible(el)) continue;
            maxCount = c;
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
        setTimeout(reportUnread, 750);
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
