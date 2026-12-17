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

/// Lightweight injected user script bridging unread badge signals, realtime DOM incoming messages,
/// and Web Notifications to native Swift.
public enum WebViewScripts {
    public static let bridgeHandlerName = "gvMultiChatBridge"

    public static func bridgeScript(for template: ChannelTemplate) -> String {
        let templateLiteral = QuickReplyScriptBuilder.jsStringLiteral(template.rawValue)
        return "window.__gvMultiChatTemplate = \(templateLiteral);\n" + unreadAndNotificationBridgeJS
    }

    public static let unreadAndNotificationBridgeJS = #"""
    (function () {
      if (window.__gvMultiChatInjected || window.opener) return;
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
        if (!el || (el.closest && el.closest('[aria-hidden="true"]'))) return false;
        if (el.getClientRects && el.getClientRects().length === 0) return false;
        if (typeof window.getComputedStyle === 'function') {
          var style = window.getComputedStyle(el);
          if (style.display === 'none' || style.visibility === 'hidden' || style.opacity === '0') {
            return false;
          }
        }
        return true;
      }

      function isVisualNodeVisible(el) {
        if (!el) return false;
        if (el.getClientRects && el.getClientRects().length === 0) return false;
        if (typeof window.getComputedStyle === 'function') {
          var style = window.getComputedStyle(el);
          if (style.display === 'none' || style.visibility === 'hidden' || style.opacity === '0') {
            return false;
          }
        }
        return true;
      }

      function scanDomUnreadCount() {
        if (typeof document.querySelectorAll !== 'function') return 0;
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

      // Realtime DOM conversation-list observer (catches incoming messages even when
      // window.Notification is skipped or total unread badge is saturated at 99+).
      var siteRowSelectors = {
        zalo: ['[data-id*="div_TabMsg_ThrdChItem"]', '.conv-item', '[id^="conversation-"]', '[class*="conv-item"]'],
        zalooa: ['.conversation-item', '.chat-item', '[class*="conv-item"]', '[class*="thread-item"]'],
        messenger: ['[role="navigation"] [role="row"]', '[aria-label*="Chats" i] [role="row"]', '[aria-label*="Tin nhắn" i] [role="row"]', '[role="grid"] [role="row"]', 'a[href*="/t/"]'],
        facebook: ['[role="navigation"] [role="row"]', '[aria-label*="Chats" i] [role="row"]', '[role="grid"] [role="row"]', 'a[href*="/t/"]'],
        lark: ['.lark-chat-list-item', '[class*="feed-item"]', '[class*="chatListItem"]', '[data-testid*="feed-card"]', '[role="listitem"]'],
        pancake: ['.conversation-item', '[class*="conversation-list"] [class*="item"]', '[class*="thread-item"]', '[role="listitem"]'],
        telegram: ['.chatlist-chat', 'a.ListItem-button', '.Chat', '[role="listitem"]'],
        whatsapp: ['[data-testid="cell-frame-container"]', '#pane-side [role="listitem"]'],
        instagram: ['a[href*="/direct/t/"]', '[role="listitem"]'],
        threads: ['a[href*="/direct/t/"]', '[role="listitem"]'],
        discord: ['[data-list-item-id^="channels___"]', '[role="listitem"]'],
        slack: ['[data-qa="channel_sidebar_name_button"]', '[role="treeitem"]'],
        teams: ['[data-tid="chat-list-item"]', '[role="treeitem"]', '[role="listitem"]']
      };

      var genericRowSelectors = [
        '[role="grid"] [role="row"]',
        '[role="list"] [role="listitem"]',
        '[role="listbox"] [role="option"]',
        '.conv-item',
        '.conversation-item'
      ];

      function collectCandidateRows() {
        if (typeof document.querySelectorAll !== 'function') return [];
        var template = String(window.__gvMultiChatTemplate || '').toLowerCase();
        var selectors = siteRowSelectors[template] || [];
        var rows = [];
        var seen = typeof Set !== 'undefined' ? new Set() : null;

        function pushFrom(selectorList) {
          for (var i = 0; i < selectorList.length && rows.length < 25; i++) {
            var nodes = document.querySelectorAll(selectorList[i]);
            for (var j = 0; j < nodes.length && rows.length < 25; j++) {
              var row = nodes[j];
              if (seen) {
                if (seen.has(row)) continue;
                seen.add(row);
              }
              if (row.closest && (
                row.closest('[role="log"]') ||
                row.closest('[aria-label*="Messages in conversation" i]') ||
                row.closest('[class*="message-list" i]') ||
                row.closest('[data-testid*="message-container" i]')
              )) {
                continue;
              }
              if (row.querySelector && row.querySelector('[contenteditable="true"], textarea')) {
                continue;
              }
              if (!isElementVisible(row)) continue;
              rows.push(row);
            }
          }
        }

        if (selectors.length > 0) {
          pushFrom(selectors);
        }
        if (rows.length === 0) {
          pushFrom(genericRowSelectors);
        }
        return rows;
      }

      function isRowSelected(row) {
        if (!row) return false;
        if (row.getAttribute('aria-selected') === 'true' ||
            row.getAttribute('aria-current') === 'page' ||
            row.getAttribute('aria-current') === 'true') {
          return true;
        }
        if (row.querySelector && row.querySelector('[aria-selected="true"], [aria-current="page"]')) {
          return true;
        }
        var cls = typeof row.className === 'string' ? row.className : '';
        return /\b(active|selected|current)\b/i.test(cls);
      }

      function isTimestampOrNoise(line) {
        if (!line) return true;
        var s = line.trim();
        if (!s || s.length <= 1 && !/[a-zA-Z0-9À-ỹ]/.test(s)) return true;
        if (/^[0-9][0-9,]*\+?$/.test(s)) return true;
        if (/^(\d{1,2}:\d{2}(\s?[AP]M)?|\d+\s?(s|m|h|d|w|p|giờ|phút|ngày|tuần)|just now|vừa xong|hôm qua|yesterday|online|active now|đang hoạt động)$/i.test(s)) {
          return true;
        }
        return false;
      }

      function extractBadgeFromLabel(label) {
        if (!label) return '';
        var m = String(label).match(/(\d+\+?)\s*(unread|chưa đọc)/i);
        return m ? m[1] : '';
      }

      function detectRowUnread(row) {
        var badgeText = '';
        var explicitUnread = false;

        var rowAttrUnread = row.getAttribute('data-unread') === 'true' || row.getAttribute('aria-unread') === 'true';
        var rowUnreadCount = extractNumericBadge(row.getAttribute('data-unread-count'));
        var rowClass = typeof row.className === 'string' ? row.className : '';
        var rowLabel = row.getAttribute('aria-label') || '';

        if (rowAttrUnread || rowUnreadCount > 0 || /\bunread\b/i.test(rowClass)) {
          explicitUnread = true;
          if (rowUnreadCount > 0) badgeText = String(rowUnreadCount);
        }
        if (/(\bunread\b|chưa đọc)/i.test(rowLabel)) {
          explicitUnread = true;
          if (!badgeText) badgeText = extractBadgeFromLabel(rowLabel);
        }

        if (row.querySelectorAll) {
          var indicators = row.querySelectorAll(
            '[data-unread-count], [data-unread], .unread-count, .badge-unread, .conv-unread, .unread-dot, [class*="unread" i], [aria-label*="unread" i], [aria-label*="chưa đọc" i], [aria-label*="Mark as read" i], [aria-label*="Đánh dấu là đã đọc" i]'
          );
          for (var i = 0; i < indicators.length && i < 8; i++) {
            var ind = indicators[i];
            if (!isVisualNodeVisible(ind)) continue;
            var indCount = extractNumericBadge(
              ind.getAttribute('data-unread-count') || ind.getAttribute('data-unread') || ind.textContent
            );
            var indLabel = ind.getAttribute('aria-label') || '';
            var indClass = typeof ind.className === 'string' ? ind.className : '';
            if (indCount > 0) {
              explicitUnread = true;
              badgeText = String(indCount);
              break;
            }
            if (/\bunread\b/i.test(indClass) ||
                /(\bunread\b|chưa đọc|mark as read|đánh dấu là đã đọc)/i.test(indLabel) ||
                ind.getAttribute('data-unread') === 'true') {
              explicitUnread = true;
              if (!badgeText) badgeText = extractBadgeFromLabel(indLabel);
            }
          }
        }

        if (explicitUnread) {
          return { isUnread: true, badgeText: badgeText };
        }

        // Bold-snippet heuristic (Messenger/Instagram/Lark/Pancake often mark unread threads
        // via font-weight >= 600 on the snippet/preview without a numeric badge).
        if (!isRowSelected(row) && typeof window.getComputedStyle === 'function' && row.querySelectorAll) {
          var textEls = row.querySelectorAll('span, div, p');
          var boldLines = 0;
          var checked = 0;
          for (var k = 0; k < textEls.length && checked < 8; k++) {
            var node = textEls[k];
            if (node.querySelector && node.querySelector('span, div, p')) continue;
            var txt = (node.textContent || '').trim();
            if (isTimestampOrNoise(txt) || txt.length > 160) continue;
            if (!isElementVisible(node)) continue;
            checked += 1;
            var fw = window.getComputedStyle(node).fontWeight;
            var numFw = parseInt(fw, 10);
            if (fw === 'bold' || (Number.isFinite(numFw) && numFw >= 600)) {
              boldLines += 1;
            }
            if (checked >= 2 && boldLines >= 2) {
              return { isUnread: true, badgeText: '' };
            }
          }
        }

        return { isUnread: false, badgeText: '' };
      }

      function extractSenderAndSnippet(row) {
        var sender = '';
        var snippet = '';

        var senderSelectors = [
          '.conv-item-title__name', '.conv-name', '.dialog-title',
          '[data-testid="conversation-title"]', '[class*="sender-name" i]',
          '[class*="user-name" i]', 'strong', 'h3', 'h4'
        ];
        if (row.querySelector) {
          for (var i = 0; i < senderSelectors.length; i++) {
            var sEl = row.querySelector(senderSelectors[i]);
            if (sEl && isElementVisible(sEl)) {
              var st = (sEl.innerText || sEl.textContent || '').replace(/\s+/g, ' ').trim();
              if (st && st.length <= 100 && !isTimestampOrNoise(st)) {
                sender = st;
                break;
              }
            }
          }
          var snippetSelectors = [
            '.conv-item-body__main', '.conv-message', '.last-message',
            '[class*="last-msg" i]', '[class*="preview" i]', '[class*="snippet" i]'
          ];
          for (var j = 0; j < snippetSelectors.length; j++) {
            var mEl = row.querySelector(snippetSelectors[j]);
            if (mEl && isElementVisible(mEl)) {
              var mt = (mEl.innerText || mEl.textContent || '').replace(/\s+/g, ' ').trim();
              if (mt && !isTimestampOrNoise(mt)) {
                snippet = mt;
                break;
              }
            }
          }
        }

        if (!sender || !snippet) {
          var rawText = row.innerText || row.textContent || '';
          var rawLines = rawText.split(/\r?\n/);
          var cleanLines = [];
          for (var k = 0; k < rawLines.length; k++) {
            var line = rawLines[k].replace(/\s+/g, ' ').trim();
            if (isTimestampOrNoise(line)) continue;
            if (cleanLines.indexOf(line) === -1) {
              cleanLines.push(line);
            }
          }
          if (!sender && cleanLines.length > 0) {
            sender = cleanLines[0];
          }
          if (!snippet) {
            for (var n = 0; n < cleanLines.length; n++) {
              if (cleanLines[n] !== sender) {
                snippet = cleanLines[n];
                break;
              }
            }
          }
        }

        sender = sender.slice(0, 120).trim();
        snippet = snippet.slice(0, 240).trim();

        // Ignore rows where the latest preview is an outgoing message from the user themselves.
        if (/^(you|bạn)\s*:\s*/i.test(snippet)) {
          return null;
        }
        if (!sender || /^(new chat|search|tìm kiếm|tin nhắn mới)$/i.test(sender)) {
          return null;
        }

        var rowKey = row.getAttribute('data-thread-id') ||
          row.getAttribute('data-id') ||
          row.getAttribute('id') ||
          row.getAttribute('href') ||
          sender.toLowerCase();

        return {
          rowKey: String(rowKey).slice(0, 160),
          sender: sender,
          snippet: snippet
        };
      }

      var baselineReady = false;
      var firstListSeenAt = 0;
      var seenUnread = Object.create(null);
      var seenUnreadKeys = [];

      function rememberUnread(rowKey, signature) {
        var existingIndex = seenUnreadKeys.indexOf(rowKey);
        if (existingIndex !== -1) {
          seenUnreadKeys.splice(existingIndex, 1);
        }
        seenUnreadKeys.push(rowKey);
        if (seenUnreadKeys.length > 200) {
          var oldest = seenUnreadKeys.shift();
          if (oldest) delete seenUnread[oldest];
        }
        seenUnread[rowKey] = signature;
      }

      function scanUnreadConversations() {
        var rows = collectCandidateRows();
        if (rows.length === 0) return;

        var now = Date.now();
        var pendingNew = [];

        for (var i = 0; i < rows.length; i++) {
          var row = rows[i];
          var status = detectRowUnread(row);
          var info = extractSenderAndSnippet(row);
          if (!info) continue;

          if (!status.isUnread) {
            // Only clear memorized signature once the row is genuinely observed in a read state.
            delete seenUnread[info.rowKey];
            continue;
          }

          var signature = info.sender + '\n' + info.snippet + '\n' + status.badgeText;
          var previousSignature = seenUnread[info.rowKey];
          if (previousSignature !== signature) {
            pendingNew.push({
              rowKey: info.rowKey,
              sender: info.sender,
              snippet: info.snippet,
              badgeText: status.badgeText,
              signature: signature
            });
          }
        }

        if (!baselineReady) {
          baselineReady = true;
          firstListSeenAt = now;
          for (var b = 0; b < pendingNew.length; b++) {
            rememberUnread(pendingNew[b].rowKey, pendingNew[b].signature);
          }
          return;
        }

        // Guard against multi-batch initial SPA hydration flooding many pre-existing unread rows.
        if (now - firstListSeenAt < 1800 && pendingNew.length >= 3) {
          for (var h = 0; h < pendingNew.length; h++) {
            rememberUnread(pendingNew[h].rowKey, pendingNew[h].signature);
          }
          return;
        }

        for (var p = 0; p < pendingNew.length; p++) {
          var item = pendingNew[p];
          rememberUnread(item.rowKey, item.signature);
          post({
            type: 'incomingMessage',
            sender: item.sender,
            body: item.snippet,
            badgeText: item.badgeText,
            rowKey: item.rowKey
          });
        }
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
        scanUnreadConversations();
      }

      function scheduleReport() {
        if (scheduled) return;
        scheduled = true;
        setTimeout(reportUnread, 350);
      }

      function startUnreadMonitor() {
        if (typeof MutationObserver === 'function' && typeof document.querySelector === 'function') {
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

          var bodyTarget = document.body || document.documentElement;
          if (bodyTarget) {
            new MutationObserver(scheduleReport).observe(bodyTarget, {
              childList: true,
              characterData: true,
              subtree: true,
              attributes: true,
              attributeFilter: ['class', 'aria-label', 'data-unread', 'data-unread-count']
            });
          }
        }

        setInterval(reportUnread, 2500);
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
