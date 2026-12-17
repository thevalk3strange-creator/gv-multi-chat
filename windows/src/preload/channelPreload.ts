import { ipcRenderer, webFrame } from 'electron';

const MAX_UNREAD = 99999;
const CHANNEL_BRIDGE_EVENT = '__gvmc_web_notification__';

function extractNumericBadge(text: string | null | undefined): number {
  if (!text) {
    return 0;
  }
  const trimmed = String(text).trim();
  if (trimmed.length === 0 || trimmed.length > 8) {
    return 0;
  }
  if (!/^[0-9][0-9,]*\+?$/.test(trimmed)) {
    return 0;
  }
  const parsed = Number.parseInt(trimmed.replace(/[,+]/g, ''), 10);
  return Number.isFinite(parsed) && parsed > 0 ? Math.min(parsed, MAX_UNREAD) : 0;
}

function isElementVisible(el: Element | null): boolean {
  if (!el || el.closest('[aria-hidden="true"]')) {
    return false;
  }
  if (el.getClientRects().length === 0) {
    return false;
  }
  const style = window.getComputedStyle(el);
  return style.display !== 'none' && style.visibility !== 'hidden' && style.opacity !== '0';
}

function scanDomUnreadCount(): number {
  let maxCount = 0;
  const selectors = [
    '[data-unread-count]',
    '[data-unread]',
    '.unread-count',
    '.badge-unread',
    '[aria-label*="unread" i]'
  ];

  for (const selector of selectors) {
    const nodes = document.querySelectorAll(selector);
    const limit = Math.min(nodes.length, 40);
    for (let i = 0; i < limit; i += 1) {
      const el = nodes[i];
      const attr = el.getAttribute('data-unread-count') || el.getAttribute('data-unread');
      const count = extractNumericBadge(attr || el.textContent);
      if (count <= maxCount) {
        continue;
      }
      if (!isElementVisible(el)) {
        continue;
      }
      maxCount = count;
    }
  }
  return maxCount;
}

function installMainWorldNotificationBridge(): void {
  const script = `
    (function () {
      if (window.__gvMultiChatNotificationBridged) return;
      window.__gvMultiChatNotificationBridged = true;

      var NativeNotification = function (title, options) {
        this.title = title ? String(title) : '';
        this.body = options && options.body ? String(options.body) : '';
        this.onclick = null;
        this.onclose = null;
        try {
          window.dispatchEvent(new CustomEvent(${JSON.stringify(CHANNEL_BRIDGE_EVENT)}, {
            detail: { title: this.title, body: this.body }
          }));
        } catch (_) {}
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
  `;
  void webFrame.executeJavaScript(script, true).catch(() => {});
}

function startUnreadMonitor(): void {
  let lastTitle = '';
  let lastDomCount = -1;
  let scheduled = false;

  const reportUnread = () => {
    scheduled = false;
    const title = document.title || '';
    const domCount = scanDomUnreadCount();
    if (title !== lastTitle || domCount !== lastDomCount) {
      lastTitle = title;
      lastDomCount = domCount;
      ipcRenderer.send('channel:unread', { title, domCount });
    }
  };

  const scheduleReport = () => {
    if (scheduled) {
      return;
    }
    scheduled = true;
    setTimeout(reportUnread, 750);
  };

  const titleEl = document.querySelector('title');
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

window.addEventListener(CHANNEL_BRIDGE_EVENT, (event: Event) => {
  const detail = (event as CustomEvent<{ title?: unknown; body?: unknown }>).detail;
  if (!detail || typeof detail !== 'object') {
    return;
  }
  const title = typeof detail.title === 'string' ? detail.title.slice(0, 500) : '';
  const body = typeof detail.body === 'string' ? detail.body.slice(0, 2000) : '';
  ipcRenderer.send('channel:notification', { title, body });
});

installMainWorldNotificationBridge();

if (document.readyState === 'loading') {
  window.addEventListener('DOMContentLoaded', startUnreadMonitor, { once: true });
} else {
  startUnreadMonitor();
}
