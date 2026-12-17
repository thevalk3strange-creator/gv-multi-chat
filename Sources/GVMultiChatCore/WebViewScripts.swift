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

      function startUnreadMonitor() {
        var titleEl = document.querySelector('title');
        if (titleEl) {
          new MutationObserver(scheduleReport).observe(titleEl, {
            childList: true,
            characterData: true,
            subtree: true
          });
        } else if (document.head) {
          new MutationObserver(scheduleReport).observe(document.head, {
            childList: true,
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
      }

      if (window === window.top) {
        if (document.readyState === 'loading') {
          document.addEventListener('DOMContentLoaded', startUnreadMonitor, { once: true });
        } else {
          startUnreadMonitor();
        }
      }

      // Bridge Web Notification API + ServiceWorkerRegistration.showNotification to native UNUserNotificationCenter
      var notifSeq = 0;
      var maxStoredNotifications = 50;
      var notificationRegistry = [];
      window.__gvNotificationRegistry = notificationRegistry;

      function registerNotification(entry) {
        if (entry.tag) {
          for (var i = notificationRegistry.length - 1; i >= 0; i--) {
            if (notificationRegistry[i].tag === entry.tag) {
              notificationRegistry.splice(i, 1);
            }
          }
        }
        notificationRegistry.push(entry);
        if (notificationRegistry.length > maxStoredNotifications) {
          notificationRegistry.splice(0, notificationRegistry.length - maxStoredNotifications);
        }
      }

      function triggerLocalNotificationClick(notificationId, tag, title) {
        var target = null;
        if (notificationId) {
          for (var i = notificationRegistry.length - 1; i >= 0; i--) {
            if (notificationRegistry[i].id === notificationId) {
              target = notificationRegistry[i];
              break;
            }
          }
        }
        if (!target && tag) {
          for (var j = notificationRegistry.length - 1; j >= 0; j--) {
            if (notificationRegistry[j].tag === tag) {
              target = notificationRegistry[j];
              break;
            }
          }
        }
        if (!target && title) {
          for (var k = notificationRegistry.length - 1; k >= 0; k--) {
            if (notificationRegistry[k].title === title) {
              target = notificationRegistry[k];
              break;
            }
          }
        }
        if (!target || !target.instance) return false;

        var inst = target.instance;
        var invoked = false;
        try {
          if (typeof inst.onclick === 'function') {
            inst.onclick(new Event('click'));
            invoked = true;
          }
        } catch (_) {}
        try {
          if (inst.dispatchEvent(new Event('click'))) {
            invoked = true;
          } else if (inst._listeners && inst._listeners.click && inst._listeners.click.length > 0) {
            invoked = true;
          }
        } catch (_) {}
        return invoked;
      }

      window.__gvTriggerNotificationClick = function (notificationId, tag, title) {
        if (triggerLocalNotificationClick(notificationId, tag, title)) {
          return true;
        }
        try {
          for (var i = 0; i < window.frames.length; i++) {
            try {
              var frame = window.frames[i];
              if (frame && typeof frame.__gvTriggerNotificationClick === 'function') {
                if (frame.__gvTriggerNotificationClick(notificationId, tag, title)) {
                  return true;
                }
              }
            } catch (_) {}
          }
        } catch (_) {}
        return false;
      };

      function emitWebNotification(title, options, instance) {
        notifSeq += 1;
        var cleanTitle = title ? String(title) : '';
        var cleanBody = options && options.body ? String(options.body) : '';
        var cleanTag = options && options.tag ? String(options.tag) : '';
        var cleanIcon = options && options.icon ? String(options.icon) : '';
        var id = 'gvmc-notif-' + notifSeq;
        if (instance) {
          instance.title = cleanTitle;
          instance.body = cleanBody;
          instance.tag = cleanTag;
          instance.icon = cleanIcon;
          instance.data = options && options.data !== undefined ? options.data : null;
          instance._gvNotificationId = id;
          registerNotification({
            id: id,
            tag: cleanTag,
            title: cleanTitle,
            instance: instance
          });
        }
        post({
          type: 'notification',
          title: cleanTitle,
          body: cleanBody,
          tag: cleanTag,
          notificationId: id
        });
      }

      var NativeNotification = function (title, options) {
        this._listeners = {};
        this.onclick = null;
        this.onclose = null;
        emitWebNotification(title, options, this);
      };
      NativeNotification.permission = 'granted';
      NativeNotification.requestPermission = function (callback) {
        if (typeof callback === 'function') {
          try { callback('granted'); } catch (_) {}
        }
        return Promise.resolve('granted');
      };
      NativeNotification.prototype.close = function () {
        if (typeof this.onclose === 'function') {
          try { this.onclose(new Event('close')); } catch (_) {}
        }
      };
      NativeNotification.prototype.addEventListener = function (type, listener) {
        if (!type || typeof listener !== 'function') return;
        if (!this._listeners[type]) this._listeners[type] = [];
        if (this._listeners[type].indexOf(listener) === -1) {
          this._listeners[type].push(listener);
        }
      };
      NativeNotification.prototype.removeEventListener = function (type, listener) {
        if (!type || !this._listeners[type]) return;
        this._listeners[type] = this._listeners[type].filter(function (fn) { return fn !== listener; });
      };
      NativeNotification.prototype.dispatchEvent = function (event) {
        if (!event || !event.type || !this._listeners[event.type]) return false;
        var list = this._listeners[event.type].slice();
        for (var i = 0; i < list.length; i++) {
          try { list[i].call(this, event); } catch (_) {}
        }
        return list.length > 0;
      };
      window.Notification = NativeNotification;

      if (typeof ServiceWorkerRegistration !== 'undefined' && ServiceWorkerRegistration.prototype) {
        try {
          ServiceWorkerRegistration.prototype.showNotification = function (title, options) {
            emitWebNotification(title, options, null);
            return Promise.resolve();
          };
        } catch (_) {}
      }

      if (navigator.permissions && typeof navigator.permissions.query === 'function') {
        try {
          var originalPermissionsQuery = navigator.permissions.query.bind(navigator.permissions);
          navigator.permissions.query = function (descriptor) {
            if (descriptor && descriptor.name === 'notifications') {
              return Promise.resolve({
                name: 'notifications',
                state: 'granted',
                status: 'granted',
                onchange: null,
                addEventListener: function () {},
                removeEventListener: function () {},
                dispatchEvent: function () { return false; }
              });
            }
            return originalPermissionsQuery(descriptor);
          };
        } catch (_) {}
      }
    })();
    """#
}
