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

      // Background Media Auto-Pause Controller (mirrors macOS WebViewScripts)
      window.__gvMediaBackgroundPaused = Boolean(window.__gvMediaBackgroundPaused);
      var trackedAudioContexts = [];
      var suspendedByGvContexts = [];
      var trackedMediaElements = [];
      var trackedMediaSeen = typeof WeakSet === 'function' ? new WeakSet() : null;
      var resumeInteractionAttached = false;

      function trackMediaElement(el) {
        if (!el) return;
        if (trackedMediaSeen) {
          if (trackedMediaSeen.has(el)) return;
          trackedMediaSeen.add(el);
        }
        if (typeof WeakRef === 'function') {
          trackedMediaElements.push(new WeakRef(el));
          if (trackedMediaElements.length > 64) {
            trackedMediaElements = trackedMediaElements.filter(function (ref) {
              return Boolean(ref.deref());
            });
          }
        } else {
          if (trackedMediaElements.indexOf(el) === -1) {
            if (trackedMediaElements.length >= 32) trackedMediaElements.shift();
            trackedMediaElements.push(el);
          }
        }
      }

      function pauseTrackedMediaElements(stats) {
        var alive = [];
        for (var i = 0; i < trackedMediaElements.length; i++) {
          var item = trackedMediaElements[i];
          var el = (typeof WeakRef === 'function' && item instanceof WeakRef) ? item.deref() : item;
          if (!el) continue;
          alive.push(item);
          try {
            if (!el.paused) {
              el.pause();
              stats.pausedCount += 1;
            }
          } catch (_) {}
        }
        trackedMediaElements = alive;
      }

      function pruneClosedAudioContexts() {
        trackedAudioContexts = trackedAudioContexts.filter(function (ctx) {
          try { return ctx && ctx.state !== 'closed'; } catch (_) { return false; }
        });
        suspendedByGvContexts = suspendedByGvContexts.filter(function (ctx) {
          try { return ctx && ctx.state !== 'closed'; } catch (_) { return false; }
        });
      }

      function trackAudioContext(ctx) {
        if (!ctx) return;
        pruneClosedAudioContexts();
        if (trackedAudioContexts.indexOf(ctx) === -1) {
          if (trackedAudioContexts.length >= 24) {
            trackedAudioContexts.shift();
          }
          trackedAudioContexts.push(ctx);
        }
        if (window.__gvMediaBackgroundPaused && typeof ctx.suspend === 'function') {
          try {
            if (ctx.state === 'running') {
              ctx.suspend().catch(function () {});
              if (suspendedByGvContexts.indexOf(ctx) === -1) {
                suspendedByGvContexts.push(ctx);
              }
            }
          } catch (_) {}
        }
      }

      function patchAudioContextConstructor(propName) {
        try {
          var OrigCtor = window[propName];
          if (typeof OrigCtor !== 'function' || OrigCtor.__gvPatched) return;
          if (OrigCtor.prototype && typeof OrigCtor.prototype.resume === 'function' && !OrigCtor.prototype.resume.__gvPatched) {
            var origResume = OrigCtor.prototype.resume;
            var wrappedResume = function () {
              if (window.__gvMediaBackgroundPaused) {
                return Promise.resolve();
              }
              return origResume.apply(this, arguments);
            };
            wrappedResume.__gvPatched = true;
            OrigCtor.prototype.resume = wrappedResume;
          }
          if (typeof Proxy === 'function' && typeof Reflect === 'object') {
            var Proxied = new Proxy(OrigCtor, {
              construct: function (target, args, newTarget) {
                var instance = Reflect.construct(target, args, newTarget);
                trackAudioContext(instance);
                return instance;
              }
            });
            Proxied.__gvPatched = true;
            window[propName] = Proxied;
          }
        } catch (_) {}
      }

      patchAudioContextConstructor('AudioContext');
      if (typeof window.webkitAudioContext === 'function' && window.webkitAudioContext !== window.AudioContext) {
        patchAudioContextConstructor('webkitAudioContext');
      }

      function resumeSuspendedAudioContexts() {
        if (window.__gvMediaBackgroundPaused) return;
        pruneClosedAudioContexts();
        var toResume = suspendedByGvContexts.slice();
        suspendedByGvContexts = [];
        for (var i = 0; i < toResume.length; i++) {
          var ctx = toResume[i];
          try {
            if (ctx && ctx.state === 'suspended' && typeof ctx.resume === 'function') {
              ctx.resume().catch(function () {});
            }
          } catch (_) {}
        }
      }

      function attachResumeOnInteraction() {
        if (resumeInteractionAttached || suspendedByGvContexts.length === 0) return;
        resumeInteractionAttached = true;
        function handleInteraction() {
          resumeInteractionAttached = false;
          try { window.removeEventListener('pointerdown', handleInteraction, true); } catch (_) {}
          try { window.removeEventListener('keydown', handleInteraction, true); } catch (_) {}
          resumeSuspendedAudioContexts();
        }
        try { window.addEventListener('pointerdown', handleInteraction, true); } catch (_) {}
        try { window.addEventListener('keydown', handleInteraction, true); } catch (_) {}
      }

      if (typeof HTMLMediaElement !== 'undefined' && HTMLMediaElement.prototype &&
          typeof HTMLMediaElement.prototype.play === 'function' &&
          !HTMLMediaElement.prototype.play.__gvPatched) {
        try {
          var origMediaPlay = HTMLMediaElement.prototype.play;
          var origMediaPause = HTMLMediaElement.prototype.pause;
          var wrappedPlay = function () {
            if (window.__gvMediaBackgroundPaused) {
              try {
                if (typeof origMediaPause === 'function') {
                  origMediaPause.call(this);
                }
              } catch (_) {}
              var err = typeof DOMException === 'function'
                ? new DOMException('Background media playback paused by GV MultiChat', 'NotAllowedError')
                : new Error('Background media playback paused by GV MultiChat');
              return Promise.reject(err);
            }
            trackMediaElement(this);
            resumeSuspendedAudioContexts();
            return origMediaPlay.apply(this, arguments);
          };
          wrappedPlay.__gvPatched = true;
          HTMLMediaElement.prototype.play = wrappedPlay;
        } catch (_) {}
      }

      function pauseMediaElementsInRoot(root, stats) {
        if (!root || typeof root.querySelectorAll !== 'function') return;
        var mediaNodes = root.querySelectorAll('video, audio');
        for (var i = 0; i < mediaNodes.length; i++) {
          var el = mediaNodes[i];
          stats.mediaCount += 1;
          try {
            if (!el.paused) {
              el.pause();
              stats.pausedCount += 1;
            }
          } catch (_) {}
        }
        var allEls = root.querySelectorAll('*');
        for (var j = 0; j < allEls.length; j++) {
          if (allEls[j].shadowRoot) {
            pauseMediaElementsInRoot(allEls[j].shadowRoot, stats);
          }
        }
      }

      window.__gvSetBackgroundMediaPaused = function (shouldPause) {
        var paused = Boolean(shouldPause);
        window.__gvMediaBackgroundPaused = paused;
        var stats = { paused: paused, mediaCount: 0, pausedCount: 0, suspendedContextsCount: 0 };

        if (paused) {
          if (typeof document !== 'undefined') {
            pauseMediaElementsInRoot(document, stats);
          }
          pauseTrackedMediaElements(stats);
          pruneClosedAudioContexts();
          for (var c = 0; c < trackedAudioContexts.length; c++) {
            var ctx = trackedAudioContexts[c];
            try {
              if (ctx && ctx.state === 'running' && typeof ctx.suspend === 'function') {
                ctx.suspend().catch(function () {});
                if (suspendedByGvContexts.indexOf(ctx) === -1) {
                  suspendedByGvContexts.push(ctx);
                }
                stats.suspendedContextsCount += 1;
              }
            } catch (_) {}
          }
        } else {
          attachResumeOnInteraction();
        }
        return stats;
      };

      function isMediaElementActivelyPlaying(el) {
        if (!el) return false;
        try {
          return !el.paused && !el.ended && (el.readyState === undefined || el.readyState > 0);
        } catch (_) {
          return false;
        }
      }

      function hasPlayingMediaInRoot(root) {
        if (!root || typeof root.querySelectorAll !== 'function') return false;
        var mediaNodes = root.querySelectorAll('video, audio');
        for (var i = 0; i < mediaNodes.length; i++) {
          if (isMediaElementActivelyPlaying(mediaNodes[i])) {
            return true;
          }
        }
        var allEls = root.querySelectorAll('*');
        for (var j = 0; j < allEls.length; j++) {
          if (allEls[j].shadowRoot && hasPlayingMediaInRoot(allEls[j].shadowRoot)) {
            return true;
          }
        }
        return false;
      }

      if (typeof window.Audio === 'function' && !window.Audio.__gvPatched &&
          typeof Proxy === 'function' && typeof Reflect === 'object') {
        try {
          var OrigAudioCtor = window.Audio;
          var ProxiedAudio = new Proxy(OrigAudioCtor, {
            construct: function (target, args, newTarget) {
              var instance = Reflect.construct(target, args, newTarget);
              trackMediaElement(instance);
              return instance;
            }
          });
          ProxiedAudio.__gvPatched = true;
          window.Audio = ProxiedAudio;
        } catch (_) {}
      }

      function isSoundCloudLocation() {
        try {
          var host = String((window.location && window.location.hostname) || '').toLowerCase();
          return host === 'soundcloud.com' || host.slice(-15) === '.soundcloud.com';
        } catch (_) {
          return false;
        }
      }

      window.__gvKeepPageVisible = Boolean(window.__gvKeepPageVisible || isSoundCloudLocation());

      function installPageVisibilityGuard() {
        if (window.__gvPageVisibilityGuardInstalled || typeof document === 'undefined') return;
        window.__gvPageVisibilityGuardInstalled = true;

        function patchDocVisibilityProp(propName, visibleValue) {
          try {
            var proto = (typeof Document !== 'undefined' && Document.prototype) ? Document.prototype : null;
            var ownDesc = Object.getOwnPropertyDescriptor(document, propName);
            var protoDesc = proto ? Object.getOwnPropertyDescriptor(proto, propName) : null;
            var origDesc = ownDesc || protoDesc;
            if (origDesc && origDesc.configurable === false) return;
            var origGetter = origDesc && typeof origDesc.get === 'function' ? origDesc.get : null;
            var fallbackVal = origDesc && !origGetter ? origDesc.value : undefined;
            Object.defineProperty(document, propName, {
              configurable: true,
              enumerable: origDesc ? Boolean(origDesc.enumerable) : true,
              get: function () {
                if (window.__gvKeepPageVisible && !window.__gvMediaBackgroundPaused) {
                  return visibleValue;
                }
                if (origGetter) {
                  try { return origGetter.call(this); } catch (_) {}
                }
                return fallbackVal;
              }
            });
          } catch (_) {}
        }

        patchDocVisibilityProp('hidden', false);
        patchDocVisibilityProp('webkitHidden', false);
        patchDocVisibilityProp('visibilityState', 'visible');
        patchDocVisibilityProp('webkitVisibilityState', 'visible');

        var blockHiddenVisibilityEvent = function (event) {
          if (!window.__gvKeepPageVisible || window.__gvMediaBackgroundPaused) return;
          if (event && typeof event.stopImmediatePropagation === 'function') {
            event.stopImmediatePropagation();
          }
        };

        try {
          if (typeof document.addEventListener === 'function') {
            document.addEventListener('visibilitychange', blockHiddenVisibilityEvent, true);
            document.addEventListener('webkitvisibilitychange', blockHiddenVisibilityEvent, true);
          }
        } catch (_) {}
        try {
          if (typeof window.addEventListener === 'function') {
            window.addEventListener('visibilitychange', blockHiddenVisibilityEvent, true);
            window.addEventListener('webkitvisibilitychange', blockHiddenVisibilityEvent, true);
          }
        } catch (_) {}
      }

      window.__gvSetKeepPageVisible = function (enabled) {
        var keep = Boolean(enabled);
        window.__gvKeepPageVisible = keep;
        if (keep) {
          installPageVisibilityGuard();
        }
        return { keepPageVisible: keep };
      };

      if (window.__gvKeepPageVisible) {
        installPageVisibilityGuard();
      }

      function hasSoundCloudActivePlayer() {
        if (!isSoundCloudLocation() || typeof document === 'undefined' || typeof document.querySelector !== 'function') {
          return false;
        }
        try {
          return Boolean(
            document.querySelector(
              '.playControl.playing, button.playControl[title*="Pause" i], button.playControl[aria-label*="Pause" i]'
            )
          );
        } catch (_) {
          return false;
        }
      }

      window.__gvIsPlayingMedia = function () {
        if (typeof document !== 'undefined' && hasPlayingMediaInRoot(document)) {
          return true;
        }
        var alive = [];
        var trackedPlaying = false;
        for (var i = 0; i < trackedMediaElements.length; i++) {
          var item = trackedMediaElements[i];
          var el = (typeof WeakRef === 'function' && item instanceof WeakRef) ? item.deref() : item;
          if (!el) continue;
          alive.push(item);
          if (!trackedPlaying && isMediaElementActivelyPlaying(el)) {
            trackedPlaying = true;
          }
        }
        trackedMediaElements = alive;
        if (trackedPlaying) return true;
        return hasSoundCloudActivePlayer();
      };
    })();
  `;
  void webFrame.executeJavaScript(script, true).catch(() => {});
}

function isMediaOnlyHost(): boolean {
  try {
    const host = (window.location.hostname || '').toLowerCase();
    return (
      host === 'youtube.com' ||
      host.endsWith('.youtube.com') ||
      host === 'soundcloud.com' ||
      host.endsWith('.soundcloud.com')
    );
  } catch {
    return false;
  }
}

function isNonChatHeavyHost(): boolean {
  if (isMediaOnlyHost()) {
    return true;
  }
  try {
    const host = (window.location.hostname || '').toLowerCase();
    const heavySuffixes = [
      'tiktok.com',
      'instagram.com',
      'threads.net',
      'threads.com',
      'x.com',
      'twitter.com',
      'mail.google.com',
      'muse.ai'
    ];
    for (const suffix of heavySuffixes) {
      if (host === suffix || host.endsWith(`.${suffix}`)) {
        return true;
      }
    }
    if (host === 'facebook.com' || host === 'www.facebook.com' || host === 'm.facebook.com') {
      return true;
    }
    return false;
  } catch {
    return false;
  }
}

let domObserverOverride: boolean | null = null;
let bodyMutationObserver: MutationObserver | null = null;
let pollIntervalId: ReturnType<typeof setInterval> | null = null;
let scheduledReportTimer: ReturnType<typeof setTimeout> | null = null;
let monitorStarted = false;
let lastReportedTitle = '';
let lastReportedDomCount = -1;

function isDomUnreadObserverActive(): boolean {
  if (domObserverOverride === false) {
    return false;
  }
  if (isMediaOnlyHost()) {
    return false;
  }
  if (domObserverOverride === true) {
    return true;
  }
  return !isNonChatHeavyHost();
}

function reportUnreadNow(): void {
  scheduledReportTimer = null;
  const title = document.title || '';
  const domCount = isDomUnreadObserverActive() ? scanDomUnreadCount() : 0;
  if (title !== lastReportedTitle || domCount !== lastReportedDomCount) {
    lastReportedTitle = title;
    lastReportedDomCount = domCount;
    ipcRenderer.send('channel:unread', { title, domCount });
  }
}

function scheduleUnreadReport(): void {
  if (scheduledReportTimer !== null) {
    return;
  }
  scheduledReportTimer = setTimeout(reportUnreadNow, 750);
}

function stopBodyUnreadObserver(): void {
  if (bodyMutationObserver) {
    bodyMutationObserver.disconnect();
    bodyMutationObserver = null;
  }
  if (pollIntervalId !== null) {
    clearInterval(pollIntervalId);
    pollIntervalId = null;
  }
}

function syncBodyUnreadObserver(): void {
  if (!isDomUnreadObserverActive()) {
    stopBodyUnreadObserver();
    return;
  }
  if (!bodyMutationObserver && document.body) {
    bodyMutationObserver = new MutationObserver(scheduleUnreadReport);
    bodyMutationObserver.observe(document.body, {
      childList: true,
      subtree: true
    });
  }
  if (pollIntervalId === null) {
    pollIntervalId = setInterval(reportUnreadNow, 4000);
  }
}

ipcRenderer.on('channel:setDomObserver', (_event, enabled: unknown) => {
  domObserverOverride = Boolean(enabled);
  if (!monitorStarted) {
    return;
  }
  if (!isDomUnreadObserverActive()) {
    stopBodyUnreadObserver();
    if (scheduledReportTimer !== null) {
      clearTimeout(scheduledReportTimer);
      scheduledReportTimer = null;
    }
  } else {
    syncBodyUnreadObserver();
    reportUnreadNow();
  }
});

function startUnreadMonitor(): void {
  monitorStarted = true;

  const titleEl = document.querySelector('title');
  if (titleEl) {
    new MutationObserver(scheduleUnreadReport).observe(titleEl, {
      childList: true,
      characterData: true,
      subtree: true
    });
  } else if (document.head) {
    new MutationObserver(scheduleUnreadReport).observe(document.head, {
      childList: true,
      subtree: true
    });
  }

  syncBodyUnreadObserver();
  reportUnreadNow();
}

const AUTH_EXACT_HOSTS = new Set([
  'auth.meta.com',
  'accounts.meta.com',
  'login.meta.com',
  'accountscenter.meta.com',
  'auth.muse.ai',
  'accountscenter.facebook.com',
  'accountscenter.instagram.com',
  'accounts.instagram.com',
  'login.facebook.com',
  'm.facebook.com',
  'mbasic.facebook.com',
  'fbsbx.com',
  'www.fbsbx.com',
  'connect.facebook.net',
  'accounts.google.com',
  'accounts.youtube.com',
  'consent.google.com',
  'consent.youtube.com',
  'gds.google.com',
  'myaccount.google.com',
  'ogs.google.com',
  'signin.google.com',
  'appleid.apple.com',
  'idmsa.apple.com',
  'secure.soundcloud.com',
  'login.microsoftonline.com',
  'login.live.com',
  'id.zalo.me',
  'oauth.zaloapp.com',
  'passport.larksuite.com',
  'accounts.larksuite.com',
  'passport.feishu.cn',
  'id.pancake.vn',
  'auth.pancake.vn',
  'oauth.telegram.org',
  'auth.tiktok.com',
  'passport.tiktok.com',
  'login.tiktok.com',
  'accounts.tiktok.com',
  'passport.tiktokv.com',
  'passport-va.tiktokv.com',
  'accounts.shopee.vn',
  'id.shopee.vn',
  'auth.lazada.vn',
  'recaptcha.net',
  'www.recaptcha.net',
  'hcaptcha.com',
  'js.hcaptcha.com',
  'newassets.hcaptcha.com',
  'challenges.cloudflare.com',
  'arkoselabs.com',
  'client-api.arkoselabs.com',
  'funcaptcha.com'
]);

function isAuthOrLoginContext(): boolean {
  try {
    if (window.opener) {
      return true;
    }
    const href = String(window.location?.href || '').toLowerCase();
    const host = String(window.location?.hostname || '').toLowerCase();
    const path = String(window.location?.pathname || '').toLowerCase();

    if (href === 'about:blank' || href === 'about:srcdoc') {
      return window !== window.top;
    }
    if (!host) {
      return false;
    }
    if (AUTH_EXACT_HOSTS.has(host) || host.endsWith('.fbsbx.com')) {
      return true;
    }
    if (
      (host === 'www.google.com' || host === 'google.com') &&
      /^\/(accounts|signin|recaptcha|o\/oauth2)(\/|$)/.test(path)
    ) {
      return true;
    }
    if (host === 'facebook.com' || host.endsWith('.facebook.com')) {
      if (
        /^\/(login(\.php)?|aymh|oidc|oauth|checkpoint|two_step_verification|two_factor|auth_platform|privacy\/consent|fxcal|confirmemail\.php|recover)(\/|$)/.test(
          path
        ) ||
        path.includes('/dialog/oauth')
      ) {
        return true;
      }
      if (typeof document.cookie === 'string' && !/(?:^|;\s*)c_user=\d+/.test(document.cookie) && !/^\/messages(\/|$)/.test(path)) {
        return true;
      }
    }
    if (host === 'instagram.com' || host.endsWith('.instagram.com')) {
      if (
        /^\/(aymh|accounts\/(login|signupviafb|fbsignup|emailsignup|onetap|password|profile_selection|confirm_phone|confirm_email|send_two_factor_login_sms|suspended|access_tool|disambiguation)|auth_platform|oidc|oauth|fxcal|challenge|checkpoint|consent|verify|security_code|two_factor|two_step_verification)(\/|$)/.test(
          path
        )
      ) {
        return true;
      }
      if (typeof document.cookie === 'string' && !/(?:^|;\s*)ds_user_id=\d+/.test(document.cookie) && !/^\/direct(\/|$)/.test(path)) {
        return true;
      }
    }
    if (
      (host === 'meta.com' || host.endsWith('.meta.com')) &&
      host !== 'about.meta.com' &&
      host !== 'store.meta.com' &&
      /^\/(auth|aymh|login|accounts|oidc|oauth|two_factor|two_step_verification|checkpoint|challenge|consent|verify)(\/|$)/.test(
        path
      )
    ) {
      return true;
    }
    if (
      (host === 'muse.ai' || host.endsWith('.muse.ai')) &&
      /^\/(aymh|login|auth|oauth|oidc|two_factor|two_step_verification|checkpoint|challenge|verify|consent)(\/|$)/.test(
        path
      )
    ) {
      return true;
    }
    if (
      (host === 'threads.net' || host.endsWith('.threads.net') || host === 'threads.com' || host.endsWith('.threads.com')) &&
      /^\/(login|accounts\/login|oidc|oauth|fxcal|challenge|checkpoint|auth_platform)(\/|$)/.test(path)
    ) {
      return true;
    }
    if (
      (host === 'tiktok.com' || host.endsWith('.tiktok.com') || host === 'tiktokv.com' || host.endsWith('.tiktokv.com')) &&
      /^\/(passport|login|v2\/auth|auth|account\/login|account\/oauth)(\/|$)/.test(path)
    ) {
      return true;
    }
    return false;
  } catch {
    return false;
  }
}

if (!isAuthOrLoginContext()) {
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
}
