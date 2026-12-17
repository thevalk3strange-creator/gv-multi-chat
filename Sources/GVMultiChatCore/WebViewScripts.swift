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
        if (typeof el.getBoundingClientRect === 'function') {
          var rect = el.getBoundingClientRect();
          if (rect.width < 2 || rect.height < 2) return false;
        }
        if (typeof window.getComputedStyle === 'function') {
          var style = window.getComputedStyle(el);
          if (style.display === 'none' ||
              style.visibility === 'hidden' ||
              style.opacity === '0' ||
              style.clip === 'rect(0px, 0px, 0px, 0px)' ||
              style.clipPath === 'inset(50%)') {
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
        zalooa: ['.conversation-item', '.chat-item', '.conv-item', '[class*="conv-item"]', '[class*="thread-item"]', '[class*="conversation"]'],
        messenger: ['[role="grid"] [role="row"]', '[aria-label*="Chats" i] [role="row"]', '[aria-label*="Tin nhắn" i] [role="row"]', '[aria-label*="Đoạn chat" i] [role="row"]', '[role="navigation"] [role="row"]', 'a[href*="/t/"]', 'a[href*="/messages/t/"]'],
        facebook: ['[role="grid"] [role="row"]', '[aria-label*="Chats" i] [role="row"]', '[aria-label*="Tin nhắn" i] [role="row"]', '[role="navigation"] [role="row"]', 'a[href*="/t/"]', 'a[href*="/messages/t/"]'],
        lark: ['.feed-card', '[class*="feed-card" i]', '[class*="feedCard" i]', '.lark-chat-list-item', '[class*="feed-item" i]', '[class*="chatListItem" i]', '[data-testid*="feed-card" i]', '[data-feed-id]', '[data-chat-id]', '[role="listitem"]'],
        pancake: ['.conversation-list-item', '.conversation-item', '[class*="conversation-list"] [class*="item"]', '[class*="conversation-item" i]', '[class*="thread-item" i]', '[class*="chat-item" i]', '[role="listitem"]'],
        telegram: ['a.chatlist-chat', '.chatlist-chat', 'a.ListItem-button', '.ListItem.Chat', '.Chat', '[role="listitem"]'],
        whatsapp: ['[data-testid="cell-frame-container"]', '#pane-side [role="listitem"]', '#pane-side [role="row"]'],
        instagram: ['a[href*="/direct/t/"]', '[role="list"] [role="listitem"]', '[role="list"] [role="button"]', '[aria-label*="Chats" i] [role="button"]', '[role="listitem"]'],
        threads: ['a[href*="/direct/t/"]', '[role="list"] [role="listitem"]', '[role="list"] [role="button"]', '[role="listitem"]'],
        tiktok: ['[data-e2e="chat-list-item"]', '[class*="ConversationItem" i]', '[class*="conversation-item" i]', '[class*="chat-item" i]', '[role="listitem"]'],
        tiktokshop: ['[class*="conversation-item" i]', '[class*="chat-item" i]', '[class*="thread-item" i]', '[role="listitem"]'],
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

      function resolveTemplate(explicitTemplate) {
        return String(explicitTemplate || window.__gvMultiChatTemplate || '').toLowerCase();
      }

      function hasTrackedAncestorOrDescendant(row, existingRows, seen) {
        if (!row) return false;
        if (seen && seen.has(row)) return true;
        if (typeof row.contains === 'function') {
          for (var i = 0; i < existingRows.length; i++) {
            var existing = existingRows[i];
            if (existing === row) return true;
            if (typeof existing.contains === 'function' && existing.contains(row)) return true;
            if (row.contains(existing)) return true;
          }
        }
        return false;
      }

      function collectCandidateRows(explicitTemplate) {
        if (typeof document.querySelectorAll !== 'function') return [];
        var template = resolveTemplate(explicitTemplate);
        var selectors = siteRowSelectors[template] || [];
        var rows = [];
        var seen = typeof Set !== 'undefined' ? new Set() : null;

        function pushFrom(selectorList) {
          for (var i = 0; i < selectorList.length && rows.length < 30; i++) {
            var nodes = document.querySelectorAll(selectorList[i]);
            for (var j = 0; j < nodes.length && rows.length < 30; j++) {
              var row = nodes[j];
              if (hasTrackedAncestorOrDescendant(row, rows, seen)) continue;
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
              if (seen) seen.add(row);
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

      function getClassString(el) {
        if (!el) return '';
        if (typeof el.className === 'string') return el.className;
        if (el.getAttribute) return el.getAttribute('class') || '';
        return '';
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
        return /\b(active|selected|current)\b/i.test(getClassString(row));
      }

      function isTimestampOrNoise(line) {
        if (!line) return true;
        var s = line.trim();
        if (!s || (s.length <= 1 && !/[a-zA-Z0-9À-ỹ]/.test(s))) return true;
        if (/^[0-9][0-9,]*\+?$/.test(s)) return true;
        if (/^(\d{1,2}:\d{2}(\s?[AP]M)?|\d{1,2}\/\d{1,2}(\/\d{2,4})?|\d+\s?(s|m|h|d|w|y|p|giây|giờ|phút|ngày|tuần|tháng)|just now|vừa xong|hôm qua|hôm nay|yesterday|today|online|active|active now|active \d+\s?[mhd] ago|đang hoạt động|đang truy cập|vừa truy cập|unread|unread messages?|chưa đọc|tin nhắn chưa đọc|mark as read|đánh dấu là đã đọc|pinned|đã ghim|muted|đã tắt thông báo|typing\.{0,3}|đang nhập\.{0,3})$/i.test(s)) {
          return true;
        }
        return false;
      }

      function cleanTrailingTimestamp(text) {
        if (!text) return '';
        return String(text)
          .replace(/(?:\s+[·•|\-]\s+|\s+)(?:\d{1,2}:\d{2}(?:\s?[AP]M)?|\d+[smhdwy]|\d+\s+(?:giây|phút|giờ|ngày|tuần)|just now|vừa xong|hôm qua|yesterday|active now|đang hoạt động)$/i, '')
          .trim();
      }

      function extractBadgeFromLabel(label) {
        if (!label) return '';
        var m = String(label).match(/(\d+\+?)\s*(unread|chưa đọc)/i);
        return m ? m[1] : '';
      }

      var mutePhraseRegex = /(?:^|[^a-z])(muted|is[-_ ]?muted|conv[-_ ]?mute|chat[-_ ]?mute|mute[-_ ]?icon|ic_mute|z-icon-mute|bell[-_ ]?slash|bell[-_ ]?off|notifications[-_ ]?off|notifications[-_ ]?muted|do[-_ ]?not[-_ ]?disturb|silent)(?:[^a-z]|$)|tắt thông báo|đã tắt thông báo|tắt âm|không làm phiền/i;
      var muteTokenRegex = /(?:^|[^a-z])(mute|muted|bell[-_ ]?slash|bell[-_ ]?off|silent|notifications[-_ ]?off|notifications[-_ ]?muted|do[-_ ]?not[-_ ]?disturb)(?:[^a-z]|$)|tắt thông báo|đã tắt thông báo|tắt âm|không làm phiền|conv-mute|ic_mute|z-icon-mute|chat-mute/i;
      var unmuteExclusionRegex = /\bunmute\b|bật thông báo|mở thông báo/i;
      var grayBadgeClassRegex = /(?:--grey|--gray|\bmute(?:d)?\b|\bgray\b|\bgrey\b|\binactive\b|\bdisabled\b|badge[-_]muted|unread[-_]muted)/i;

      function isGrayMutedColor(colorStr) {
        if (!colorStr || typeof colorStr !== 'string') return false;
        var m = colorStr.match(/^rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)(?:\s*,\s*([0-9.]+))?\s*\)$/i);
        if (!m) return false;
        var alpha = m[4] !== undefined ? parseFloat(m[4]) : 1;
        if (alpha <= 0.2) return false;
        var r = parseInt(m[1], 10);
        var g = parseInt(m[2], 10);
        var b = parseInt(m[3], 10);
        var maxC = Math.max(r, g, b);
        var minC = Math.min(r, g, b);
        return (maxC - minC) <= 22 && maxC >= 85 && maxC <= 225;
      }

      function isRowMuted(row) {
        if (!row) return false;
        if (row.getAttribute('data-muted') === 'true' ||
            row.getAttribute('data-is-muted') === 'true' ||
            row.getAttribute('aria-muted') === 'true') {
          return true;
        }
        var rowCls = getClassString(row);
        var rowLabel = row.getAttribute('aria-label') || '';
        var rowTitle = row.getAttribute('title') || '';
        if (mutePhraseRegex.test(rowCls)) return true;
        if (!unmuteExclusionRegex.test(rowLabel) && mutePhraseRegex.test(rowLabel)) return true;
        if (!unmuteExclusionRegex.test(rowTitle) && mutePhraseRegex.test(rowTitle)) return true;

        if (row.querySelectorAll) {
          var muteNodes = row.querySelectorAll(
            '.fa-bell-slash, .fa-bell-slash-o, .z-icon-mute, .ic_mute, .mute-icon, .conv-mute, .chat-mute, .bell-slash, .bell-off, ' +
            '[class*="mute" i], [class*="bell-slash" i], [class*="bell_slash" i], [class*="bell-off" i], [class*="bell_off" i], ' +
            '[data-id*="mute" i], [data-testid*="mute" i], [data-icon*="mute" i], [data-icon*="bell-slash" i], [data-icon*="bell-off" i], ' +
            '[aria-label*="mute" i], [aria-label*="tắt thông báo" i], [aria-label*="tắt âm" i], [aria-label*="notifications off" i], [aria-label*="silent" i], ' +
            '[title*="mute" i], [title*="tắt thông báo" i], [title*="tắt âm" i], [title*="notifications off" i], [title*="silent" i], ' +
            'svg title'
          );
          for (var i = 0; i < muteNodes.length && i < 12; i++) {
            var mEl = muteNodes[i];
            var checkTarget = (mEl.tagName && String(mEl.tagName).toLowerCase() === 'title' && mEl.parentElement) ? mEl.parentElement : mEl;
            if (!isVisualNodeVisible(checkTarget)) continue;
            var meta = [
              getClassString(mEl),
              mEl.getAttribute ? mEl.getAttribute('data-id') : '',
              mEl.getAttribute ? mEl.getAttribute('data-testid') : '',
              mEl.getAttribute ? mEl.getAttribute('data-icon') : '',
              mEl.getAttribute ? mEl.getAttribute('aria-label') : '',
              mEl.getAttribute ? mEl.getAttribute('title') : '',
              (mEl.tagName && String(mEl.tagName).toLowerCase() === 'title') ? mEl.textContent : ''
            ].filter(Boolean).join(' ');
            if (unmuteExclusionRegex.test(meta)) continue;
            if (muteTokenRegex.test(meta)) return true;
          }

          var badgeNodes = row.querySelectorAll(
            '[data-unread-count], [data-unread], .unread-count, .badge-unread, .conv-unread, .unread-dot, [class*="unread" i], [class*="badge" i]'
          );
          for (var j = 0; j < badgeNodes.length && j < 8; j++) {
            var bEl = badgeNodes[j];
            if (!isVisualNodeVisible(bEl)) continue;
            var bCls = getClassString(bEl);
            if (grayBadgeClassRegex.test(bCls)) return true;
            if (typeof window.getComputedStyle === 'function') {
              var bCount = extractNumericBadge(bEl.getAttribute('data-unread-count') || bEl.getAttribute('data-unread') || bEl.textContent);
              var isExplicitBadge = bCount > 0 || /\b(conv-unread|unread-count|badge-unread|unread-dot|dialog-subtitle-badge)\b/i.test(bCls);
              if (isExplicitBadge) {
                var bg = window.getComputedStyle(bEl).backgroundColor;
                if (isGrayMutedColor(bg)) return true;
              }
            }
          }
        }
        return false;
      }

      function detectRowUnread(row) {
        var badgeText = '';
        var explicitUnread = false;

        var rowAttrUnread = row.getAttribute('data-unread') === 'true' || row.getAttribute('aria-unread') === 'true';
        var rowUnreadCount = extractNumericBadge(row.getAttribute('data-unread-count'));
        var rowClass = getClassString(row);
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
            '[data-unread-count], [data-unread], .unread-count, .badge-unread, .conv-unread, .unread-dot, .dialog-subtitle-badge, .ant-badge-count, [class*="unread" i], [class*="badge" i], [aria-label*="unread" i], [aria-label*="chưa đọc" i], [aria-label*="Mark as read" i], [aria-label*="Đánh dấu là đã đọc" i]'
          );
          for (var i = 0; i < indicators.length && i < 12; i++) {
            var ind = indicators[i];
            if (!isVisualNodeVisible(ind)) continue;
            var indCount = extractNumericBadge(
              ind.getAttribute('data-unread-count') || ind.getAttribute('data-unread') || ind.textContent
            );
            var indLabel = ind.getAttribute('aria-label') || '';
            var indClass = getClassString(ind);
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
        // via font-weight >= 600 on sender & snippet without a numeric badge).
        if (!isRowSelected(row) && typeof window.getComputedStyle === 'function' && row.querySelectorAll) {
          var textEls = row.querySelectorAll('span, div, p, strong, b');
          var boldLines = 0;
          var checked = 0;
          var seenBoldTexts = Object.create(null);
          for (var k = 0; k < textEls.length && checked < 14; k++) {
            var node = textEls[k];
            if (node.closest && node.closest('[class*="badge" i], [class*="time" i], time, button')) continue;
            var hasNestedContainer = node.querySelector && node.querySelector('span, div, p');
            if (hasNestedContainer) {
              var hasDirectText = false;
              if (node.childNodes && node.childNodes.length) {
                for (var c = 0; c < node.childNodes.length; c++) {
                  if (node.childNodes[c].nodeType === 3 && (node.childNodes[c].nodeValue || '').trim().length > 0) {
                    hasDirectText = true;
                    break;
                  }
                }
              }
              if (!hasDirectText) continue;
            }
            var txt = (node.textContent || '').replace(/\s+/g, ' ').trim();
            if (isTimestampOrNoise(txt) || txt.length > 160 || seenBoldTexts[txt]) continue;
            if (!isElementVisible(node)) continue;
            checked += 1;
            var fw = window.getComputedStyle(node).fontWeight;
            var numFw = parseInt(fw, 10);
            if (fw === 'bold' || (Number.isFinite(numFw) && numFw >= 600)) {
              seenBoldTexts[txt] = true;
              boldLines += 1;
            }
            if (checked >= 2 && boldLines >= 2) {
              return { isUnread: true, badgeText: '' };
            }
          }
        }

        return { isUnread: false, badgeText: '' };
      }

      function isNoiseElement(el) {
        if (!el || el.nodeType !== 1) return false;
        var tag = el.tagName ? String(el.tagName).toLowerCase() : '';
        if (tag === 'time' || tag === 'button' || tag === 'svg' || tag === 'img') return true;
        if (el.getAttribute && el.getAttribute('aria-hidden') === 'true') return true;
        if (el.getAttribute && el.getAttribute('role') === 'button') return true;
        var cls = getClassString(el);
        if (/(?:^|[^a-z])(badge|unread|conv-item-title__more|message-time|timestamp|time|mute|bell-slash|bell-off)(?:[^a-z]|$)/i.test(cls)) {
          return true;
        }
        return !isElementVisible(el);
      }

      function extractCleanElementText(el) {
        if (!el) return '';
        if (!el.childNodes || el.childNodes.length === 0) {
          return (el.innerText || el.textContent || '').replace(/\s+/g, ' ').trim();
        }
        var parts = [];
        function walk(node) {
          if (!node) return;
          if (node.nodeType === 3) {
            if (node.nodeValue) parts.push(node.nodeValue);
            return;
          }
          if (node.nodeType !== 1) return;
          if (node !== el && isNoiseElement(node)) return;
          if (node.childNodes && node.childNodes.length) {
            for (var i = 0; i < node.childNodes.length; i++) {
              walk(node.childNodes[i]);
            }
          } else if (node.textContent) {
            parts.push(node.textContent);
          }
        }
        walk(el);
        var joined = parts.join('').replace(/\s+/g, ' ').trim();
        if (!joined) {
          joined = (el.innerText || el.textContent || '').replace(/\s+/g, ' ').trim();
        }
        return cleanTrailingTimestamp(joined);
      }

      function extractCleanDomLines(row) {
        if (!row || !row.childNodes || row.childNodes.length === 0) {
          var rawText = row ? (row.innerText || row.textContent || '') : '';
          var rawLines = rawText.split(/\r?\n/);
          var fallback = [];
          for (var i = 0; i < rawLines.length; i++) {
            var line = cleanTrailingTimestamp(rawLines[i].replace(/\s+/g, ' ').trim());
            if (isTimestampOrNoise(line)) continue;
            if (fallback.indexOf(line) === -1) fallback.push(line);
          }
          return fallback;
        }

        var lines = [];
        var currentLine = '';
        var lastInlineTop = null;
        function flushLine() {
          var cleaned = cleanTrailingTimestamp(currentLine.replace(/\s+/g, ' ').trim());
          currentLine = '';
          lastInlineTop = null;
          if (!cleaned || isTimestampOrNoise(cleaned)) return;
          if (lines.indexOf(cleaned) === -1) {
            lines.push(cleaned);
          }
        }
        function isBlockTag(node) {
          if (!node || node.nodeType !== 1) return false;
          var tag = node.tagName ? String(node.tagName).toLowerCase() : '';
          if (tag === 'div' || tag === 'p' || tag === 'li' || tag === 'h1' || tag === 'h2' || tag === 'h3' || tag === 'h4' || tag === 'br') {
            return true;
          }
          if (typeof window.getComputedStyle === 'function') {
            var style = window.getComputedStyle(node);
            var display = style && style.display;
            if (display === 'block' || display === 'flex' || display === 'grid' || display === 'list-item' || display === 'table-row') {
              return true;
            }
            if (node.parentElement) {
              var parentStyle = window.getComputedStyle(node.parentElement);
              if (parentStyle && parentStyle.flexDirection && String(parentStyle.flexDirection).indexOf('column') === 0) {
                return true;
              }
            }
          }
          return false;
        }
        function walk(node) {
          if (!node) return;
          if (node.nodeType === 3) {
            currentLine += node.nodeValue || '';
            return;
          }
          if (node.nodeType !== 1) return;
          var tag = node.tagName ? String(node.tagName).toLowerCase() : '';
          if (tag === 'br' || tag === 'hr') {
            flushLine();
            return;
          }
          if (node !== row && isNoiseElement(node)) return;
          var block = node !== row && isBlockTag(node);
          if (block) {
            flushLine();
          } else if (node !== row && typeof node.getBoundingClientRect === 'function') {
            var r = node.getBoundingClientRect();
            if (r && typeof r.top === 'number' && r.width >= 2 && r.height >= 2) {
              if (currentLine.trim().length > 0 && lastInlineTop !== null && Math.abs(r.top - lastInlineTop) >= 8) {
                flushLine();
              }
              lastInlineTop = r.top;
            }
          }
          if (node.childNodes && node.childNodes.length) {
            for (var i = 0; i < node.childNodes.length; i++) {
              walk(node.childNodes[i]);
            }
          } else if (node.textContent) {
            currentLine += node.textContent;
          }
          if (block) flushLine();
        }
        walk(row);
        flushLine();
        return lines;
      }

      function extractRowNavigationMeta(row) {
        var href = '';
        if (row && row.getAttribute) {
          href = row.getAttribute('href') || '';
        }
        if (!href && row && row.querySelector) {
          var anchor = row.querySelector('a[href]');
          if (anchor && anchor.getAttribute) {
            href = anchor.getAttribute('href') || '';
          }
        }
        var convId = '';
        var idAttrs = [
          'data-thread-id',
          'data-chat-id',
          'data-peer-id',
          'data-feed-id',
          'data-conversation-id',
          'data-list-item-id',
          'data-id',
          'id'
        ];
        if (row && row.getAttribute) {
          for (var i = 0; i < idAttrs.length; i++) {
            var val = row.getAttribute(idAttrs[i]);
            if (val) {
              convId = String(val).trim();
              break;
            }
          }
        }
        if (!convId && row && row.querySelector) {
          var childWithId = row.querySelector('[data-thread-id], [data-chat-id], [data-peer-id], [data-feed-id], [data-conversation-id]');
          if (childWithId && childWithId.getAttribute) {
            for (var j = 0; j < 5; j++) {
              var cVal = childWithId.getAttribute(idAttrs[j]);
              if (cVal) {
                convId = String(cVal).trim();
                break;
              }
            }
          }
        }
        return {
          conversationHref: String(href || '').trim().slice(0, 500),
          conversationId: String(convId || '').trim().slice(0, 160)
        };
      }

      function isOutgoingText(row, snippet) {
        if (row && row.getAttribute && row.getAttribute('data-outgoing') === 'true') return true;
        if (!snippet) return false;
        return /^(you|bạn|tôi)\s*:\s*/i.test(snippet) ||
          /^(you|bạn|tôi)\s+(sent|replied|reacted|unsent|removed|shared|forwarded|đã gửi|đã trả lời|đã bày tỏ|đã thu hồi|đã chia sẻ|đã chuyển tiếp)\b/i.test(snippet);
      }

      function extractSenderAndSnippet(row) {
        var sender = '';
        var snippet = '';

        var senderSelectors = [
          '.conv-item-title__name', '.conv-item-title .truncate', '.conv-name', '.dialog-title',
          '.peer-title', '.fullName', '[data-testid="conversation-title"]', '[data-testid*="chat-title" i]',
          '[class*="sender-name" i]', '[class*="user-name" i]', '[class*="peer-title" i]',
          '[class*="conv-title" i]', '[class*="chat-title" i]', '[class*="thread-title" i]',
          '[class*="customer-name" i]', '[class*="feed-card-title" i]', 'strong', 'h3', 'h4'
        ];
        if (row.querySelector) {
          for (var i = 0; i < senderSelectors.length; i++) {
            var sEl = row.querySelector(senderSelectors[i]);
            if (sEl && isElementVisible(sEl)) {
              var st = extractCleanElementText(sEl);
              if (st && st.length <= 120 && !isTimestampOrNoise(st)) {
                sender = st;
                break;
              }
            }
          }
          var snippetSelectors = [
            '.conv-item-body__main', '.conv-message', '.last-message', '.user-last-message', '.dialog-subtitle',
            '[data-testid*="last-msg" i]', '[class*="last-msg" i]', '[class*="last-message" i]',
            '[class*="preview" i]', '[class*="snippet" i]', '[class*="digest" i]', '[class*="feed-card-digest" i]'
          ];
          for (var j = 0; j < snippetSelectors.length; j++) {
            var mEl = row.querySelector(snippetSelectors[j]);
            if (mEl && isElementVisible(mEl)) {
              var mt = extractCleanElementText(mEl);
              if (mt && !isTimestampOrNoise(mt)) {
                snippet = mt;
                break;
              }
            }
          }
        }

        if (!sender || !snippet) {
          var cleanLines = extractCleanDomLines(row);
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

        if (!sender || /^(new chat|search|tìm kiếm|tin nhắn mới)$/i.test(sender)) {
          return null;
        }

        var meta = extractRowNavigationMeta(row);
        var rowKey = meta.conversationId || meta.conversationHref || sender.toLowerCase();

        return {
          rowKey: String(rowKey).slice(0, 160),
          sender: sender,
          snippet: snippet,
          conversationHref: meta.conversationHref,
          conversationId: meta.conversationId,
          isOutgoing: isOutgoingText(row, snippet)
        };
      }

      var baselineReady = false;
      var firstListSeenAt = 0;
      var lastSuppressedAt = 0;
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

          var muted = isRowMuted(row);
          var signature = info.sender + '\n' + info.snippet + '\n' + status.badgeText + '\n' + (muted ? '1' : '0');
          var previousSignature = seenUnread[info.rowKey];
          if (muted || info.isOutgoing) {
            if (previousSignature !== signature) {
              rememberUnread(info.rowKey, signature);
              if (baselineReady) {
                lastSuppressedAt = now;
              }
            }
            continue;
          }

          if (previousSignature !== signature) {
            pendingNew.push({
              rowKey: info.rowKey,
              sender: info.sender,
              snippet: info.snippet,
              badgeText: status.badgeText,
              conversationHref: info.conversationHref,
              conversationId: info.conversationId,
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
            rowKey: item.rowKey,
            conversationHref: item.conversationHref,
            conversationId: item.conversationId
          });
        }
      }

      function normalizeMatchText(text) {
        if (!text) return '';
        var s = String(text);
        if (typeof s.normalize === 'function') s = s.normalize('NFC');
        return s
          .replace(/^\s*[\(\[]\s*[0-9][0-9,]*\+?\s*[\)\]]\s*/, '')
          .toLowerCase()
          .replace(/\s+/g, ' ')
          .trim();
      }

      function stripDiacritics(text) {
        if (!text) return '';
        var s = String(text);
        if (typeof s.normalize === 'function') {
          s = s.normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/đ/g, 'd').replace(/Đ/g, 'D');
        }
        return s;
      }

      window.__gvScrapeLatestUnread = function (explicitTemplate) {
        var rows = collectCandidateRows(explicitTemplate);
        var now = Date.now();
        var sawUnreadSuppressedRow = false;
        for (var i = 0; i < rows.length; i++) {
          var row = rows[i];
          var status = detectRowUnread(row);
          if (!status.isUnread) continue;
          var info = extractSenderAndSnippet(row);
          if (!info) continue;
          if (isRowMuted(row) || info.isOutgoing) {
            sawUnreadSuppressedRow = true;
            continue;
          }
          return {
            kind: 'incoming',
            sender: info.sender,
            body: info.snippet,
            badgeText: status.badgeText,
            rowKey: info.rowKey,
            conversationHref: info.conversationHref,
            conversationId: info.conversationId
          };
        }
        if ((lastSuppressedAt > 0 && (now - lastSuppressedAt) < 5000) || sawUnreadSuppressedRow) {
          return { kind: 'suppressed_muted' };
        }
        return { kind: 'none' };
      };

      window.__gvFindConversationForNotification = function (explicitTemplate, title, tag) {
        var rows = collectCandidateRows(explicitTemplate);
        var normTitle = normalizeMatchText(title);
        var cleanTag = String(tag || '').trim();
        for (var i = 0; i < rows.length; i++) {
          var row = rows[i];
          var info = extractSenderAndSnippet(row);
          if (!info) continue;
          var matchedByTag = cleanTag && (
            info.rowKey === cleanTag ||
            info.conversationId === cleanTag ||
            info.conversationHref === cleanTag
          );
          var matchedByTitle = normTitle && normalizeMatchText(info.sender) === normTitle;
          if (matchedByTag || matchedByTitle) {
            return {
              sender: info.sender,
              body: info.snippet,
              rowKey: info.rowKey,
              conversationHref: info.conversationHref,
              conversationId: info.conversationId,
              isMuted: isRowMuted(row),
              isOutgoing: info.isOutgoing
            };
          }
        }
        return null;
      };

      function dispatchRealisticClick(target) {
        if (!target) return false;
        if (typeof target.scrollIntoView === 'function') {
          try { target.scrollIntoView({ block: 'nearest' }); } catch (_) {}
        }
        var evOpts = { bubbles: true, cancelable: true, view: window };
        if (typeof PointerEvent === 'function') {
          try { target.dispatchEvent(new PointerEvent('pointerdown', evOpts)); } catch (_) {}
        }
        if (typeof MouseEvent === 'function') {
          try { target.dispatchEvent(new MouseEvent('mousedown', evOpts)); } catch (_) {}
        }
        if (typeof PointerEvent === 'function') {
          try { target.dispatchEvent(new PointerEvent('pointerup', evOpts)); } catch (_) {}
        }
        if (typeof MouseEvent === 'function') {
          try { target.dispatchEvent(new MouseEvent('mouseup', evOpts)); } catch (_) {}
        }
        if (typeof target.click === 'function') {
          target.click();
          return true;
        }
        if (typeof MouseEvent === 'function' && typeof target.dispatchEvent === 'function') {
          target.dispatchEvent(new MouseEvent('click', evOpts));
          return true;
        }
        return false;
      }

      function findClickableTargetInRow(row) {
        if (!row) return null;
        var tag = row.tagName ? String(row.tagName).toLowerCase() : '';
        var role = row.getAttribute ? row.getAttribute('role') : '';
        if (tag === 'a' || tag === 'button' || role === 'link' || role === 'button') {
          return row;
        }
        if (row.querySelector) {
          var anchor = row.querySelector('a[href], [role="link"]');
          if (anchor && isElementVisible(anchor)) return anchor;
        }
        return row;
      }

      function extractThreadToken(href) {
        if (!href) return '';
        var cleaned = String(href).trim();
        var m = cleaned.match(/\/(?:t|messages\/t|direct\/t|thread|chat)\/([^/?#]+)/i);
        if (m && m[1]) return m[1];
        return '';
      }

      function hrefMatchesRow(targetHref, rowHref) {
        if (!targetHref || !rowHref) return false;
        if (targetHref === rowHref) return true;
        var normTarget = String(targetHref).replace(/\/+$/, '');
        var normRow = String(rowHref).replace(/\/+$/, '');
        if (normTarget === normRow) return true;
        try {
          var resolvedTarget = new URL(targetHref, window.location.href);
          var resolvedRow = new URL(rowHref, window.location.href);
          if (resolvedTarget.pathname.replace(/\/+$/, '') === resolvedRow.pathname.replace(/\/+$/, '') &&
              resolvedTarget.hash === resolvedRow.hash) {
            return true;
          }
        } catch (_) {}
        var targetToken = extractThreadToken(targetHref);
        var rowToken = extractThreadToken(rowHref);
        return Boolean(targetToken && rowToken && targetToken === rowToken);
      }

      function rowMatchesId(row, meta, targetId) {
        if (!targetId) return false;
        if (meta.conversationId && meta.conversationId === targetId) return true;
        var idAttrs = [
          'data-thread-id', 'data-chat-id', 'data-peer-id', 'data-feed-id',
          'data-conversation-id', 'data-list-item-id', 'data-id', 'id'
        ];
        if (row && row.getAttribute) {
          for (var i = 0; i < idAttrs.length; i++) {
            if (row.getAttribute(idAttrs[i]) === targetId) return true;
          }
        }
        return false;
      }

      window.__gvOpenConversation = function (opts) {
        if (!opts) return { ok: false, strategy: 'invalidOpts', switched: false };
        var beforeURL = String(window.location ? window.location.href : '');
        var candidates = Array.isArray(opts.senderCandidates) ? opts.senderCandidates : [];
        var fallbackNorm = normalizeMatchText(opts.title || '');
        if (fallbackNorm && candidates.indexOf(fallbackNorm) === -1) {
          candidates.push(fallbackNorm);
        }

        // Strategy 1: Stored Web Notification onclick
        if (opts.allowNotificationClick && triggerLocalNotificationClick(opts.notificationId, opts.notificationTag, opts.title)) {
          var afterURL = String(window.location ? window.location.href : '');
          var urlSwitched = afterURL !== beforeURL;
          return {
            ok: true,
            strategy: 'webNotificationClick',
            switched: urlSwitched,
            needsConfirm: !urlSwitched
          };
        }

        var rows = collectCandidateRows(opts.template);
        var targetHref = String(opts.conversationHref || '').trim();
        var targetId = String(opts.conversationId || '').trim();
        var targetTag = String(opts.notificationTag || '').trim();

        // Strategy 2: Direct DOM row click by conversationHref or conversationId/rowKey
        if (targetHref || targetId || targetTag) {
          for (var i = 0; i < rows.length; i++) {
            var row = rows[i];
            var meta = extractRowNavigationMeta(row);
            var matched = (targetHref && hrefMatchesRow(targetHref, meta.conversationHref)) ||
                          (targetId && rowMatchesId(row, meta, targetId)) ||
                          (targetTag && !targetId && rowMatchesId(row, meta, targetTag));
            if (matched) {
              var targetEl = findClickableTargetInRow(row);
              if (dispatchRealisticClick(targetEl)) {
                return { ok: true, strategy: 'domRowByIdOrHref', switched: true };
              }
            }
          }
        }

        function hasTokenSubsequence(haystackNorm, needleNorm) {
          if (!haystackNorm || !needleNorm || needleNorm.length < 3) return false;
          var hTokens = haystackNorm.split(/[^a-z0-9\u00C0-\u024F\u1E00-\u1EFF]+/i).filter(Boolean);
          var nTokens = needleNorm.split(/[^a-z0-9\u00C0-\u024F\u1E00-\u1EFF]+/i).filter(Boolean);
          if (nTokens.length === 0 || nTokens.length > hTokens.length) return false;
          for (var start = 0; start <= hTokens.length - nTokens.length; start++) {
            var allMatch = true;
            for (var k = 0; k < nTokens.length; k++) {
              if (hTokens[start + k] !== nTokens[k]) {
                allMatch = false;
                break;
              }
            }
            if (allMatch) return true;
          }
          return false;
        }

        // Strategy 3: Exact / normalized / diacritic-tolerant sender name match in conversation list
        if (candidates.length > 0) {
          var exactMatchRow = null;
          var diacriticMatchRow = null;
          var tokenMatchRow = null;

          for (var r = 0; r < rows.length; r++) {
            var cRow = rows[r];
            var info = extractSenderAndSnippet(cRow);
            if (!info || !info.sender) continue;
            var rowSenderNorm = normalizeMatchText(info.sender);
            var rowSenderAscii = stripDiacritics(rowSenderNorm);

            for (var c = 0; c < candidates.length; c++) {
              var cand = String(candidates[c] || '');
              if (!cand) continue;
              if (rowSenderNorm === cand) {
                exactMatchRow = cRow;
                break;
              }
              if (!diacriticMatchRow && rowSenderAscii === stripDiacritics(cand)) {
                diacriticMatchRow = cRow;
              }
              if (!tokenMatchRow && hasTokenSubsequence(rowSenderNorm, cand)) {
                tokenMatchRow = cRow;
              }
            }
            if (exactMatchRow) break;
          }

          var chosenRow = exactMatchRow || diacriticMatchRow || tokenMatchRow;
          if (chosenRow) {
            var senderTarget = findClickableTargetInRow(chosenRow);
            if (dispatchRealisticClick(senderTarget)) {
              return { ok: true, strategy: 'domRowBySender', switched: true };
            }
          }
        }

        // Strategy 4: Verified same-origin URL fallback when row is virtualized out of DOM
        var safeURL = String(opts.validatedThreadURL || '').trim();
        if (safeURL && typeof window.location === 'object') {
          if (safeURL.charAt(0) === '#') {
            window.location.hash = safeURL;
            return { ok: true, strategy: 'hashNavigation', switched: true };
          }
          try {
            var parsed = new URL(safeURL, window.location.href);
            if ((parsed.protocol === 'http:' || parsed.protocol === 'https:') &&
                parsed.origin === window.location.origin) {
              if (typeof window.location.assign === 'function') {
                window.location.assign(parsed.href);
              } else {
                window.location.href = parsed.href;
              }
              return { ok: true, strategy: 'sameOriginURLFallback', switched: true };
            }
          } catch (_) {}
        }

        return { ok: false, strategy: 'notFound', switched: false };
      };

      var lastTitle = '';
      var lastDomCount = -1;
      var scheduled = false;

      function reportUnread() {
        scheduled = false;
        scanUnreadConversations();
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

      function extractWebNotifNavMeta(options, cleanTitle, cleanTag) {
        var href = '';
        var convId = '';
        var data = options && options.data;
        if (data && typeof data === 'object') {
          href = data.url || data.href || data.link || data.conversationHref || data.threadUrl || '';
          convId = data.threadId || data.conversationId || data.chatId || data.peerId || data.feedId || data.id || '';
        }
        if (!href && cleanTag && /^(\/|#)/.test(cleanTag)) {
          href = cleanTag;
        }
        if ((!href && !convId) && typeof window.__gvFindConversationForNotification === 'function') {
          try {
            var matched = window.__gvFindConversationForNotification('', cleanTitle, cleanTag);
            if (matched) {
              if (!href && matched.conversationHref) href = matched.conversationHref;
              if (!convId && matched.conversationId) convId = matched.conversationId;
            }
          } catch (_) {}
        }
        return {
          conversationHref: href ? String(href).trim().slice(0, 500) : '',
          conversationId: convId ? String(convId).trim().slice(0, 160) : ''
        };
      }

      function emitWebNotification(title, options, instance) {
        notifSeq += 1;
        var cleanTitle = title ? String(title) : '';
        var cleanBody = options && options.body ? String(options.body) : '';
        var cleanTag = options && options.tag ? String(options.tag) : '';
        var cleanIcon = options && options.icon ? String(options.icon) : '';
        var id = 'gvmc-notif-' + notifSeq;
        var navMeta = extractWebNotifNavMeta(options, cleanTitle, cleanTag);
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
          notificationId: id,
          conversationHref: navMeta.conversationHref,
          conversationId: navMeta.conversationId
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
