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

    public static func bridgeScript(
        for template: ChannelTemplate,
        enableDomUnreadObserver: Bool? = nil
    ) -> String {
        let templateLiteral = QuickReplyScriptBuilder.jsStringLiteral(template.rawValue)
        let domObserverLiteral = (enableDomUnreadObserver ?? template.needsDomUnreadObserver) ? "true" : "false"
        return "window.__gvMultiChatTemplate = \(templateLiteral);\nwindow.__gvDomUnreadObserverEnabled = \(domObserverLiteral);\n" + unreadAndNotificationBridgeJS
    }

    public static func bridgeScript(for account: ChatAccount) -> String {
        bridgeScript(
            for: account.template,
            enableDomUnreadObserver: IdleSleepPolicy.shouldRunDomUnreadObserver(for: account)
        )
    }

    /// Lightweight `.page`-world shim that intercepts `window.Notification`,
    /// `ServiceWorkerRegistration.prototype.showNotification`, and `navigator.permissions.query`
    /// ONLY on non-auth, authenticated chat pages and relays payloads to the `.defaultClient` bridge
    /// via DOM events so `window.webkit.messageHandlers` is never exposed to any webpage.
    public static func pageNotificationShimScript(for template: ChannelTemplate) -> String {
        let templateLiteral = QuickReplyScriptBuilder.jsStringLiteral(template.rawValue)
        return "/* gvmc-page-shim:\(templateLiteral) */\n" + pageNotificationShimJS
    }

    /// Shared JS guard that detects popups, OAuth/OIDC/2FA/challenge/checkpoint flows, captcha frames,
    /// and unauthenticated Instagram/Facebook login pages so injected shims never perturb Meta/Google
    /// anti-bot/2FA signals.
    internal static let authContextGuardJS = #"""
      function isAuthOrLoginContext() {
        try {
          if (window.opener) return true;
          var loc = window.location;
          if (!loc) return false;
          var href = String(loc.href || '').toLowerCase();
          var protocol = String(loc.protocol || '').toLowerCase();
          var host = String(loc.hostname || '').toLowerCase();
          var path = String(loc.pathname || '').toLowerCase();

          if (href === 'about:blank' || href === 'about:srcdoc') {
            return window !== window.top;
          }
          if (protocol && protocol !== 'http:' && protocol !== 'https:') {
            return false;
          }
          if (!host) return false;

          var authExactHosts = {
            'auth.meta.com': true,
            'accounts.meta.com': true,
            'login.meta.com': true,
            'accountscenter.meta.com': true,
            'auth.muse.ai': true,
            'accountscenter.facebook.com': true,
            'accountscenter.instagram.com': true,
            'accounts.instagram.com': true,
            'login.facebook.com': true,
            'm.facebook.com': true,
            'mbasic.facebook.com': true,
            'fbsbx.com': true,
            'www.fbsbx.com': true,
            'connect.facebook.net': true,
            'accounts.google.com': true,
            'accounts.youtube.com': true,
            'consent.google.com': true,
            'consent.youtube.com': true,
            'gds.google.com': true,
            'myaccount.google.com': true,
            'ogs.google.com': true,
            'signin.google.com': true,
            'appleid.apple.com': true,
            'idmsa.apple.com': true,
            'secure.soundcloud.com': true,
            'login.microsoftonline.com': true,
            'login.live.com': true,
            'id.zalo.me': true,
            'oauth.zaloapp.com': true,
            'passport.larksuite.com': true,
            'accounts.larksuite.com': true,
            'passport.feishu.cn': true,
            'id.pancake.vn': true,
            'auth.pancake.vn': true,
            'oauth.telegram.org': true,
            'auth.tiktok.com': true,
            'passport.tiktok.com': true,
            'login.tiktok.com': true,
            'accounts.tiktok.com': true,
            'passport.tiktokv.com': true,
            'passport-va.tiktokv.com': true,
            'accounts.shopee.vn': true,
            'id.shopee.vn': true,
            'auth.lazada.vn': true,
            'recaptcha.net': true,
            'www.recaptcha.net': true,
            'hcaptcha.com': true,
            'js.hcaptcha.com': true,
            'newassets.hcaptcha.com': true,
            'challenges.cloudflare.com': true,
            'arkoselabs.com': true,
            'client-api.arkoselabs.com': true,
            'funcaptcha.com': true
          };
          if (authExactHosts[host] || host.slice(-10) === '.fbsbx.com') {
            return true;
          }

          if ((host === 'www.google.com' || host === 'google.com') &&
              /^\/(accounts|signin|recaptcha|o\/oauth2)(\/|$)/.test(path)) {
            return true;
          }

          if (host === 'facebook.com' || host.slice(-13) === '.facebook.com') {
            if (/^\/(login(\.php)?|aymh|oidc|oauth|checkpoint|two_step_verification|two_factor|auth_platform|privacy\/consent|fxcal|confirmemail\.php|recover)(\/|$)/.test(path) ||
                path.indexOf('/dialog/oauth') !== -1) {
              return true;
            }
            if (typeof document !== 'undefined' && typeof document.cookie === 'string' &&
                !/(?:^|;\s*)c_user=\d+/.test(document.cookie) &&
                !/^\/messages(\/|$)/.test(path)) {
              return true;
            }
          }

          if (host === 'instagram.com' || host.slice(-14) === '.instagram.com') {
            if (/^\/(aymh|accounts\/(login|signupviafb|fbsignup|emailsignup|onetap|password|profile_selection|confirm_phone|confirm_email|send_two_factor_login_sms|suspended|access_tool|disambiguation)|auth_platform|oidc|oauth|fxcal|challenge|checkpoint|consent|verify|security_code|two_factor|two_step_verification)(\/|$)/.test(path)) {
              return true;
            }
            if (typeof document !== 'undefined' && typeof document.cookie === 'string' &&
                !/(?:^|;\s*)ds_user_id=\d+/.test(document.cookie) &&
                !/^\/direct(\/|$)/.test(path)) {
              return true;
            }
          }

          if ((host === 'meta.com' || host.slice(-9) === '.meta.com') &&
              host !== 'about.meta.com' && host !== 'store.meta.com' &&
              /^\/(auth|aymh|login|accounts|oidc|oauth|two_factor|two_step_verification|checkpoint|challenge|consent|verify)(\/|$)/.test(path)) {
            return true;
          }

          if ((host === 'muse.ai' || host.slice(-8) === '.muse.ai') &&
              /^\/(aymh|login|auth|oauth|oidc|two_factor|two_step_verification|checkpoint|challenge|verify|consent)(\/|$)/.test(path)) {
            return true;
          }

          if ((host === 'threads.net' || host.slice(-12) === '.threads.net' ||
               host === 'threads.com' || host.slice(-12) === '.threads.com') &&
              /^\/(login|accounts\/login|oidc|oauth|fxcal|challenge|checkpoint|auth_platform)(\/|$)/.test(path)) {
            return true;
          }

          if ((host === 'tiktok.com' || host.slice(-11) === '.tiktok.com' ||
               host === 'tiktokv.com' || host.slice(-12) === '.tiktokv.com') &&
              /^\/(passport|login|v2\/auth|auth|account\/login|account\/oauth)(\/|$)/.test(path)) {
            return true;
          }

          return false;
        } catch (_) {
          return false;
        }
      }
    """#

    /// Shared Background Media Auto-Pause controller (runs in `.page` on non-auth pages so
    /// page scripts' `HTMLMediaElement.prototype.play` and `AudioContext` are intercepted, and also
    /// included in `unreadAndNotificationBridgeJS` for isolated JSContext tests).
    private static let backgroundMediaControllerJS = #"""
      // Background Media Auto-Pause Controller (pauses audio/video in inactive tabs without
      // suspending WebViews, timers, or chat DOM observers).
      if (!window.__gvBackgroundMediaInstalled) {
        window.__gvBackgroundMediaInstalled = true;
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

        function forEachShadowRoot(root, visitor) {
          if (!root) return;
          if (typeof document !== 'undefined' && typeof document.createTreeWalker === 'function' && typeof NodeFilter !== 'undefined') {
            try {
              var walker = document.createTreeWalker(root, NodeFilter.SHOW_ELEMENT);
              var cur = walker.nextNode();
              while (cur) {
                if (cur.shadowRoot) {
                  if (visitor(cur.shadowRoot) === true) return true;
                }
                cur = walker.nextNode();
              }
              return false;
            } catch (_) {}
          }
          if (typeof root.querySelectorAll === 'function') {
            var allEls = root.querySelectorAll('*');
            for (var j = 0; j < allEls.length; j++) {
              if (allEls[j].shadowRoot) {
                if (visitor(allEls[j].shadowRoot) === true) return true;
              }
            }
          }
          return false;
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
          forEachShadowRoot(root, function (sr) {
            pauseMediaElementsInRoot(sr, stats);
            return false;
          });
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

          try {
            for (var f = 0; f < window.frames.length; f++) {
              try {
                var child = window.frames[f];
                if (child && typeof child.__gvSetBackgroundMediaPaused === 'function') {
                  var childStats = child.__gvSetBackgroundMediaPaused(paused);
                  if (childStats && paused) {
                    stats.mediaCount += childStats.mediaCount || 0;
                    stats.pausedCount += childStats.pausedCount || 0;
                    stats.suspendedContextsCount += childStats.suspendedContextsCount || 0;
                  }
                }
              } catch (_) {}
            }
          } catch (_) {}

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
          return forEachShadowRoot(root, function (sr) {
            return hasPlayingMediaInRoot(sr);
          });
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
          try {
            for (var f = 0; f < window.frames.length; f++) {
              try {
                var child = window.frames[f];
                if (child && typeof child.__gvSetKeepPageVisible === 'function') {
                  child.__gvSetKeepPageVisible(keep);
                }
              } catch (_) {}
            }
          } catch (_) {}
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
          // Fast-path O(1): check tracked active media elements first (zero DOM traversal while playing).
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
          if (hasSoundCloudActivePlayer()) return true;

          if (typeof document !== 'undefined' && hasPlayingMediaInRoot(document)) {
            return true;
          }

          try {
            for (var f = 0; f < window.frames.length; f++) {
              try {
                var child = window.frames[f];
                if (child && typeof child.__gvIsPlayingMedia === 'function' && child.__gvIsPlayingMedia()) {
                  return true;
                }
              } catch (_) {}
            }
          } catch (_) {}
          return false;
        };
      }
    """#

    public static let pageNotificationShimJS: String = "(function () {\n" + authContextGuardJS + "\n" + #"""
      if (window.__gvMultiChatPageShimInstalled || isAuthOrLoginContext()) return;
      window.__gvMultiChatPageShimInstalled = true;

      var notifSeq = 0;
      var maxStoredNotifications = 50;
      var notificationRegistry = [];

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

      window.addEventListener('__gvmc_trigger_notif_click__', function () {
        try {
          var root = document.documentElement;
          if (!root) return;
          var raw = root.getAttribute('data-gvmc-click-req');
          if (!raw) return;
          var req = JSON.parse(raw);
          var ok = triggerLocalNotificationClick(req.notificationId || '', req.tag || '', req.title || '');
          root.setAttribute('data-gvmc-click-res', ok ? '1' : '0');
        } catch (_) {}
      });

      function extractRawNavMeta(options, cleanTag) {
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
        return {
          conversationHref: href ? String(href).trim().slice(0, 500) : '',
          conversationId: convId ? String(convId).trim().slice(0, 160) : ''
        };
      }

      function relayNotificationToClient(payload) {
        try {
          var root = document.documentElement;
          if (root) {
            root.setAttribute('data-gvmc-notif-relay', JSON.stringify(payload));
            window.dispatchEvent(new Event('__gvmc_web_notification__'));
          }
        } catch (_) {}
      }

      function emitWebNotification(title, options, instance) {
        notifSeq += 1;
        var cleanTitle = title ? String(title) : '';
        var cleanBody = options && options.body ? String(options.body) : '';
        var cleanTag = options && options.tag ? String(options.tag) : '';
        var cleanIcon = options && options.icon ? String(options.icon) : '';
        var id = 'gvmc-notif-' + notifSeq;
        var navMeta = extractRawNavMeta(options, cleanTag);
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
        relayNotificationToClient({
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
            if (descriptor && (descriptor.name === 'notifications' || descriptor.name === 'clipboard-write')) {
              return Promise.resolve({
                name: descriptor.name,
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

      // Native macOS System Clipboard Bridge (ensures Zalo "Sao chép" button, custom right-click
      // "Copy" menus, async navigator.clipboard.writeText/write, and execCommand('copy') reliably
      // write text/HTML/image to NSPasteboard.general without exposing webkit.messageHandlers).
      if (!window.__gvMultiChatClipboardBridged) {
        window.__gvMultiChatClipboardBridged = true;
        var lastClipboardGestureAt = 0;
        var activeCopyCapture = null;
        var MAX_CLIP_TEXT = 2000000;
        var MAX_CLIP_HTML = 4000000;
        var MAX_CLIP_IMG_BYTES = 15000000;

        function markClipboardGesture() {
          lastClipboardGestureAt = Date.now();
        }

        try {
          var gestureEvents = ['pointerdown', 'mousedown', 'mouseup', 'click', 'contextmenu', 'keydown'];
          for (var g = 0; g < gestureEvents.length; g++) {
            window.addEventListener(gestureEvents[g], markClipboardGesture, true);
          }
        } catch (_) {}

        function hasRecentClipboardGesture() {
          return lastClipboardGestureAt > 0 && (Date.now() - lastClipboardGestureAt) <= 6000;
        }

        function relayClipboardToClient(payload) {
          if (!payload) return false;
          var hasText = typeof payload.text === 'string' && payload.text.length > 0;
          var hasHtml = typeof payload.html === 'string' && payload.html.length > 0;
          var hasImg = typeof payload.imageBase64 === 'string' && payload.imageBase64.length > 0;
          if (!hasText && !hasHtml && !hasImg) return false;
          try {
            var root = document.documentElement;
            if (!root || typeof root.setAttribute !== 'function') return false;
            var body = {
              type: 'clipboardWrite',
              source: payload.source || 'bridge'
            };
            if (hasText) body.text = payload.text.slice(0, MAX_CLIP_TEXT);
            if (hasHtml) body.html = payload.html.slice(0, MAX_CLIP_HTML);
            if (hasImg) {
              body.imageBase64 = payload.imageBase64;
              if (payload.imageMime) body.imageMime = String(payload.imageMime);
            }
            root.setAttribute('data-gvmc-clipboard-relay', JSON.stringify(body));
            window.dispatchEvent(new Event('__gvmc_clipboard_write__'));
            return true;
          } catch (_) {
            return false;
          }
        }

        function getActiveSelectedText() {
          try {
            var active = document.activeElement;
            if (active && (active.tagName === 'TEXTAREA' || active.tagName === 'INPUT')) {
              var start = typeof active.selectionStart === 'number' ? active.selectionStart : 0;
              var end = typeof active.selectionEnd === 'number' ? active.selectionEnd : 0;
              if (end > start && typeof active.value === 'string') {
                return active.value.slice(start, end);
              }
            }
            if (typeof window.getSelection === 'function') {
              var sel = window.getSelection();
              if (sel) {
                var str = String(sel.toString() || '');
                if (str.length > 0) return str;
              }
            }
          } catch (_) {}
          return '';
        }

        if (typeof DataTransfer !== 'undefined' && DataTransfer.prototype &&
            typeof DataTransfer.prototype.setData === 'function' &&
            !DataTransfer.prototype.setData.__gvClipboardPatched) {
          try {
            var origSetData = DataTransfer.prototype.setData;
            var wrappedSetData = function (format, data) {
              if (activeCopyCapture && typeof format === 'string' && typeof data === 'string') {
                var lowerFmt = format.toLowerCase();
                if (lowerFmt === 'text/plain' || lowerFmt === 'text') {
                  activeCopyCapture.text = data;
                } else if (lowerFmt === 'text/html') {
                  activeCopyCapture.html = data;
                }
              }
              return origSetData.apply(this, arguments);
            };
            wrappedSetData.__gvClipboardPatched = true;
            DataTransfer.prototype.setData = wrappedSetData;
          } catch (_) {}
        }

        var copyEventFired = false;

        function hookClipboardDataObject(cd, targetCapture) {
          if (!cd || typeof cd.setData !== 'function' || cd.__gvSetDataHooked) return;
          try {
            var origCdSetData = cd.setData.bind(cd);
            Object.defineProperty(cd, 'setData', {
              configurable: true,
              writable: true,
              value: function (format, data) {
                var capture = targetCapture || activeCopyCapture;
                if (capture && typeof format === 'string' && typeof data === 'string') {
                  var lowerFmt = format.toLowerCase();
                  if (lowerFmt === 'text/plain' || lowerFmt === 'text') {
                    capture.text = data;
                  } else if (lowerFmt === 'text/html') {
                    capture.html = data;
                  }
                }
                return origCdSetData(format, data);
              }
            });
            cd.__gvSetDataHooked = true;
          } catch (_) {}
        }

        function handleCopyCapture(event) {
          copyEventFired = true;
          if (!activeCopyCapture) {
            var capture = { text: '', html: '', relayed: false, managedByExec: false };
            activeCopyCapture = capture;
            // Schedule cleanup & conditional relay from capture phase so page listeners calling
            // event.stopPropagation() can never leak activeCopyCapture or lose custom setData writes.
            Promise.resolve().then(function () {
              try {
                if (activeCopyCapture === capture) {
                  activeCopyCapture = null;
                }
                if (capture.relayed || capture.managedByExec) return;
                // Only override native WebKit copy when the page wrote custom clipboardData
                // (e.g. Zalo's custom copy handler); preserve WebKit's native rich HTML/RTF/image Cmd+C.
                var hasCustomData = Boolean(capture.text || capture.html);
                var defaultPrevented = Boolean(event && event.defaultPrevented);
                if (!hasCustomData && !defaultPrevented) return;
                if (!hasRecentClipboardGesture() && !(event && event.isTrusted)) return;
                var text = capture.text || (defaultPrevented ? getActiveSelectedText() : '');
                var html = capture.html || '';
                if (text || html) {
                  var ok = relayClipboardToClient({
                    text: text,
                    html: html,
                    source: hasCustomData ? 'copy-event-custom' : 'copy-event-prevented'
                  });
                  if (ok) capture.relayed = true;
                }
              } catch (_) {}
            });
          }
          if (event && event.clipboardData) {
            hookClipboardDataObject(event.clipboardData, activeCopyCapture);
          }
        }
        try {
          window.addEventListener('copy', handleCopyCapture, true);
        } catch (_) {}

        function dispatchSyntheticCopyFallback(localCapture) {
          try {
            var target = (document.activeElement && document.activeElement !== document.body)
              ? document.activeElement
              : (document.body || document);
            var ev = new Event('copy', { bubbles: true, cancelable: true });
            var store = Object.create(null);
            Object.defineProperty(ev, 'clipboardData', {
              configurable: true,
              value: {
                clearData: function () {
                  store = Object.create(null);
                  localCapture.text = '';
                  localCapture.html = '';
                },
                setData: function (fmt, val) {
                  if (typeof fmt === 'string' && typeof val === 'string') {
                    var lf = fmt.toLowerCase();
                    store[lf] = val;
                    if (lf === 'text/plain' || lf === 'text') localCapture.text = val;
                    else if (lf === 'text/html') localCapture.html = val;
                  }
                },
                getData: function (fmt) {
                  return store[String(fmt || '').toLowerCase()] || '';
                }
              }
            });
            target.dispatchEvent(ev);
          } catch (_) {}
        }

        if (typeof document.execCommand === 'function' && !document.execCommand.__gvClipboardPatched) {
          try {
            var origExecCommand = document.execCommand.bind(document);
            var wrappedExecCommand = function (commandId, showUI, value) {
              var cmd = commandId ? String(commandId).toLowerCase() : '';
              if (cmd !== 'copy') {
                return origExecCommand(commandId, showUI, value);
              }
              var prevCapture = activeCopyCapture;
              var localCapture = { text: '', html: '', relayed: false, managedByExec: true };
              activeCopyCapture = localCapture;
              copyEventFired = false;
              var preSelectedText = getActiveSelectedText();
              var nativeOk = false;
              try {
                nativeOk = Boolean(origExecCommand(commandId, showUI, value));
              } catch (_) {
                nativeOk = false;
              }
              // When WebKit drops execCommand('copy') due to async user-gesture expiration, it does
              // not even fire the DOM 'copy' event that libraries like copy-to-clipboard/Zalo rely on.
              if (!copyEventFired && hasRecentClipboardGesture()) {
                dispatchSyntheticCopyFallback(localCapture);
              }
              activeCopyCapture = prevCapture;
              if (localCapture.relayed) {
                return true;
              }
              var finalText = localCapture.text || preSelectedText || getActiveSelectedText();
              var finalHtml = localCapture.html || '';
              if ((finalText || finalHtml) && (hasRecentClipboardGesture() || nativeOk)) {
                var relayed = relayClipboardToClient({
                  text: finalText,
                  html: finalHtml,
                  source: 'execCommand-copy'
                });
                return nativeOk || relayed;
              }
              return nativeOk;
            };
            wrappedExecCommand.__gvClipboardPatched = true;
            document.execCommand = wrappedExecCommand;
          } catch (_) {}
        }

        function readBlobAsText(blob) {
          if (!blob) return Promise.resolve('');
          if (typeof blob === 'string') return Promise.resolve(blob);
          if (typeof blob.text === 'function') {
            return blob.text().catch(function () { return ''; });
          }
          return new Promise(function (resolve) {
            try {
              var reader = new FileReader();
              reader.onload = function () { resolve(typeof reader.result === 'string' ? reader.result : ''); };
              reader.onerror = function () { resolve(''); };
              reader.readAsText(blob);
            } catch (_) {
              resolve('');
            }
          });
        }

        function readBlobAsDataURL(blob) {
          if (!blob || (typeof blob.size === 'number' && blob.size > MAX_CLIP_IMG_BYTES)) {
            return Promise.resolve('');
          }
          return new Promise(function (resolve) {
            try {
              var reader = new FileReader();
              reader.onload = function () { resolve(typeof reader.result === 'string' ? reader.result : ''); };
              reader.onerror = function () { resolve(''); };
              reader.readAsDataURL(blob);
            } catch (_) {
              resolve('');
            }
          });
        }

        function extractClipboardItemsPayload(items) {
          if (!items || typeof items.length !== 'number' || items.length === 0) {
            return Promise.resolve(null);
          }
          var payload = { text: '', html: '', imageBase64: '', imageMime: '', source: 'clipboard-write' };
          var tasks = [];
          for (var i = 0; i < items.length && i < 4; i++) {
            var item = items[i];
            if (!item || !Array.isArray(item.types) || typeof item.getType !== 'function') continue;
            for (var t = 0; t < item.types.length; t++) {
              (function (clipItem, mimeType) {
                var lower = String(mimeType || '').toLowerCase();
                if (lower === 'text/plain') {
                  tasks.push(
                    Promise.resolve(clipItem.getType(mimeType))
                      .then(readBlobAsText)
                      .then(function (txt) { if (txt && !payload.text) payload.text = txt; })
                      .catch(function () {})
                  );
                } else if (lower === 'text/html') {
                  tasks.push(
                    Promise.resolve(clipItem.getType(mimeType))
                      .then(readBlobAsText)
                      .then(function (h) { if (h && !payload.html) payload.html = h; })
                      .catch(function () {})
                  );
                } else if (lower === 'image/png' || lower === 'image/jpeg' || lower === 'image/webp') {
                  tasks.push(
                    Promise.resolve(clipItem.getType(mimeType))
                      .then(readBlobAsDataURL)
                      .then(function (dataUrl) {
                        if (dataUrl && !payload.imageBase64) {
                          payload.imageBase64 = dataUrl;
                          payload.imageMime = lower;
                        }
                      })
                      .catch(function () {})
                  );
                }
              })(item, item.types[t]);
            }
          }
          return Promise.all(tasks).then(function () { return payload; });
        }

        function installAsyncClipboardWrappers() {
          try {
            var clip = navigator && navigator.clipboard;
            var proto = (typeof Clipboard !== 'undefined' && Clipboard.prototype)
              ? Clipboard.prototype
              : (clip && Object.getPrototypeOf ? Object.getPrototypeOf(clip) : null);

            var origWriteText = (clip && typeof clip.writeText === 'function')
              ? clip.writeText
              : (proto && typeof proto.writeText === 'function' ? proto.writeText : null);
            var origWrite = (clip && typeof clip.write === 'function')
              ? clip.write
              : (proto && typeof proto.write === 'function' ? proto.write : null);

            var wrappedWriteText = function (rawText) {
              var textStr = rawText !== undefined && rawText !== null ? String(rawText) : '';
              var allowedGesture = hasRecentClipboardGesture();
              var relayed = allowedGesture && textStr.length > 0
                ? relayClipboardToClient({ text: textStr, source: 'clipboard-writeText' })
                : false;
              if (origWriteText) {
                try {
                  return Promise.resolve(origWriteText.call(this, textStr)).catch(function (err) {
                    if (relayed) return undefined;
                    throw err;
                  });
                } catch (syncErr) {
                  if (relayed) return Promise.resolve();
                  return Promise.reject(syncErr);
                }
              }
              return relayed ? Promise.resolve() : Promise.reject(new Error('Clipboard write unavailable'));
            };
            wrappedWriteText.__gvClipboardPatched = true;

            var wrappedWrite = function (items) {
              var selfClip = this;
              var allowedGesture = hasRecentClipboardGesture();
              function relayFromItems() {
                if (!allowedGesture) return Promise.resolve(false);
                return extractClipboardItemsPayload(items).then(function (payload) {
                  return payload ? relayClipboardToClient(payload) : false;
                }).catch(function () { return false; });
              }

              if (origWrite) {
                var nativePromise;
                try {
                  nativePromise = Promise.resolve(origWrite.call(selfClip, items));
                } catch (syncErr) {
                  nativePromise = Promise.reject(syncErr);
                }
                return nativePromise.catch(function (err) {
                  // Only fall back to native NSPasteboard relay if WebKit rejected clipboard.write
                  // (preserves WebKit's native rich MIME types whenever it succeeds).
                  return relayFromItems().then(function (relayed) {
                    if (relayed) return undefined;
                    throw err;
                  });
                });
              }
              return relayFromItems().then(function (relayed) {
                if (relayed) return undefined;
                throw new Error('Clipboard write unavailable');
              });
            };
            wrappedWrite.__gvClipboardPatched = true;

            if (proto && (!proto.writeText || !proto.writeText.__gvClipboardPatched)) {
              try {
                Object.defineProperty(proto, 'writeText', {
                  configurable: true,
                  writable: true,
                  value: wrappedWriteText
                });
              } catch (_) {}
            }
            if (proto && (!proto.write || !proto.write.__gvClipboardPatched)) {
              try {
                Object.defineProperty(proto, 'write', {
                  configurable: true,
                  writable: true,
                  value: wrappedWrite
                });
              } catch (_) {}
            }
            if (clip) {
              if (!clip.writeText || !clip.writeText.__gvClipboardPatched) {
                try {
                  Object.defineProperty(clip, 'writeText', {
                    configurable: true,
                    writable: true,
                    value: wrappedWriteText
                  });
                } catch (_) {}
              }
              if (!clip.write || !clip.write.__gvClipboardPatched) {
                try {
                  Object.defineProperty(clip, 'write', {
                    configurable: true,
                    writable: true,
                    value: wrappedWrite
                  });
                } catch (_) {}
              }
            }
          } catch (_) {}
        }

        installAsyncClipboardWrappers();
      }
    """# + "\n" + backgroundMediaControllerJS + "\n})();"

    public static let unreadAndNotificationBridgeJS: String = "(function () {\n" + authContextGuardJS + "\n" + #"""
      if (window.__gvMultiChatInjected || isAuthOrLoginContext()) return;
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

      function scanDomUnreadCount(minUnreadRowCount) {
        var maxCount = minUnreadRowCount || 0;
        if (typeof document.querySelectorAll !== 'function') return maxCount;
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

      function isFacebookNonMessagePage() {
        try {
          var host = String((window.location && window.location.hostname) || '').toLowerCase();
          var path = String((window.location && window.location.pathname) || '').toLowerCase();
          if (host === 'facebook.com' || host.slice(-13) === '.facebook.com' ||
              host === 'fb.com' || host.slice(-7) === '.fb.com') {
            if (/^\/(?:messages|e2ee\/t|t)(?:\/|$)/.test(path)) {
              return false;
            }
            return true;
          }
        } catch (_) {}
        return false;
      }

      function collectCandidateRows(explicitTemplate) {
        if (typeof document.querySelectorAll !== 'function') return [];
        var template = resolveTemplate(explicitTemplate);
        // Never scrape News Feed, Stories ("Create story"), Reels, or Groups on facebook.com outside /messages.
        if ((template === 'facebook' || isFacebookNonMessagePage()) && isFacebookNonMessagePage()) {
          return [];
        }
        var selectors = siteRowSelectors[template] || [];
        var rows = [];
        var seen = typeof Set !== 'undefined' ? new Set() : null;
        var hasDedicatedMessengerSidebar = (template === 'messenger' || template === 'facebook') && Boolean(
          document.querySelector('[role="navigation"] [role="grid"], [aria-label*="Chats" i], [aria-label*="Đoạn chat" i], [aria-label*="Tin nhắn" i]')
        );

        function pushFrom(selectorList) {
          for (var i = 0; i < selectorList.length && rows.length < 30; i++) {
            var nodes = document.querySelectorAll(selectorList[i]);
            for (var j = 0; j < nodes.length && rows.length < 30; j++) {
              var row = nodes[j];
              if (hasTrackedAncestorOrDescendant(row, rows, seen)) continue;
              if (row.closest && (
                row.closest('[role="log"]') ||
                row.closest('[aria-label*="Messages in conversation" i]') ||
                row.closest('[aria-label*="Tin nhắn trong cuộc trò chuyện" i]') ||
                row.closest('[aria-label*="Stories" i]') ||
                row.closest('[aria-label*="Tin của" i]') ||
                row.closest('[class*="message-list" i]') ||
                row.closest('[data-testid*="message-container" i]') ||
                (hasDedicatedMessengerSidebar && row.closest('[role="main"]') && !row.closest('[role="navigation"]'))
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
        if (rows.length === 0 && template !== 'facebook') {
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

      var transientStatusRegex = /^(?:(?:.+?\s+(?:is|are)\s+)?typing|.+?\s+is\s+typing|(?:.+?\s+)?(?:is\s+)?(?:recording\s+(?:audio|voice|a\s+voice\s+message)|sending\s+(?:a\s+)?(?:photo|file|sticker))|(?:.+?\s+)?(?:đang\s+nhập(?:\s+tin(?:\s+nhắn)?)?|đang\s+soạn(?:\s+tin(?:\s+nhắn)?)?|đang\s+ghi\s+âm|đang\s+thu\s+âm)|active\s+now|active\s+\d+\s*[mhd]\s+ago|online|đang\s+hoạt\s+động|đang\s+truy\s+cập|vừa\s+truy\s+cập)(?:\.{1,3}|…)?$/i;

      function isTransientStatusText(text) {
        if (!text) return false;
        var s = String(text).replace(/\s+/g, ' ').trim();
        if (!s) return false;
        return transientStatusRegex.test(s);
      }

      function isTimestampOrNoise(line) {
        if (!line) return true;
        var s = String(line).replace(/\s+/g, ' ').trim();
        s = s.replace(/^[·•|—–\-]+|[·•|—–\-]+$/g, '').trim();
        if (!s || (s.length <= 1 && !/[a-zA-Z0-9À-ỹ]/.test(s))) return true;
        if (/^[0-9][0-9,]*\+?$/.test(s)) return true;
        if (/^\(\s*[0-9][0-9,]*\+?\s*\)$/.test(s)) return true;
        if (/^(\d{1,2}:\d{2}(\s?(?:[AP]M|SA|CH))?|\d{1,2}\/\d{1,2}(\/\d{2,4})?|\d+\s?(?:s|sec|secs|second|seconds|m|min|mins|minute|minutes|h|hr|hrs|hour|hours|d|day|days|w|wk|wks|week|weeks|mo|mos|month|months|y|yr|yrs|year|years)(?:\s+ago)?|\d+\s?(?:giây|phút|p|tiếng|giờ|ngày|tuần|tháng|năm)(?:\s+trước)?|just now|a few seconds(?:\s+ago)?|a minute ago|an hour ago|vừa xong|vừa mới|mới đây|vài giây(?:\s+trước)?|hôm qua|hôm nay|yesterday|today|unread|unread messages?|chưa đọc|tin nhắn chưa đọc|mark as read|đánh dấu là đã đọc|pinned|đã ghim|muted|đã tắt thông báo|mon|tue|wed|thu|fri|sat|sun|t[2-7]|cn|thứ\s*[2-7]|chủ\s*nhật)$/i.test(s)) {
          return true;
        }
        return false;
      }

      var trailingTimeTokenPattern = '(?:\\d{1,2}:\\d{2}(?:\\s?(?:[AP]M|SA|CH))?|\\d{1,2}\\/\\d{1,2}(?:\\/\\d{2,4})?|\\d+\\s?(?:s|sec|secs|second|seconds|m|min|mins|minute|minutes|h|hr|hrs|hour|hours|d|day|days|w|wk|wks|week|weeks|mo|mos|month|months|y|yr|yrs|year|years)(?:\\s+ago)?|\\d+\\s?(?:giây|phút|p|tiếng|giờ|ngày|tuần|tháng|năm)(?:\\s+trước)?|just now|a few seconds(?:\\s+ago)?|a minute ago|an hour ago|vừa xong|vừa mới|mới đây|vài giây(?:\\s+trước)?|hôm qua|hôm nay|yesterday|today|active now|active\\s+\\d+\\s?[mhd]\\s+ago|đang hoạt động|đang truy cập|vừa truy cập)';
      var trailingBulletTimeRegex = new RegExp('(?:\\s*[·•|—–]\\s*|\\s+-\\s+|\\s+)' + trailingTimeTokenPattern + '\\s*$', 'i');
      var trailingBulletBadgeOrDayRegex = /(?:\s*[·•|—–]\s*|\s+-\s+)(?:[0-9][0-9,]*\+?|mon|tue|wed|thu|fri|sat|sun|t[2-7]|cn|thứ\s*[2-7]|chủ\s*nhật)\s*$/i;
      var leadingTimeRegex = new RegExp('^\\s*' + trailingTimeTokenPattern + '\\s*[·•|—–]\\s*', 'i');

      function cleanTrailingTimestamp(text) {
        if (!text) return '';
        var s = String(text).replace(/\s+/g, ' ').trim();
        for (var pass = 0; pass < 4; pass++) {
          var prev = s;
          s = s.replace(/^\s*[\(\[]\s*[0-9][0-9,]*\+?\s*[\)\]]\s*/, '');
          s = s.replace(trailingBulletTimeRegex, '');
          s = s.replace(trailingBulletBadgeOrDayRegex, '');
          s = s.replace(leadingTimeRegex, '');
          s = s.replace(/(?:\s*[·•|—–]\s*)+$/, '').replace(/^(?:\s*[·•|—–]\s*)+/, '').trim();
          if (s === prev) break;
        }
        return s;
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
          for (var i = 0; i < indicators.length && i < 16; i++) {
            var ind = indicators[i];
            var indLabel = ind.getAttribute ? (ind.getAttribute('aria-label') || '') : '';
            var indClass = getClassString(ind);
            var isSrOrHoverUnread = /(\bunread\b|chưa đọc|mark as read|đánh dấu là đã đọc)/i.test(indLabel);
            if (!isSrOrHoverUnread && !isVisualNodeVisible(ind)) continue;
            if (isSrOrHoverUnread && typeof window.getComputedStyle === 'function') {
              var indStyle = window.getComputedStyle(ind);
              if (indStyle && (indStyle.display === 'none' || indStyle.visibility === 'hidden')) continue;
            }
            var indCount = extractNumericBadge(
              ind.getAttribute('data-unread-count') || ind.getAttribute('data-unread') || ind.textContent
            );
            if (indCount > 0) {
              explicitUnread = true;
              badgeText = String(indCount);
              break;
            }
            if (/\bunread\b/i.test(indClass) ||
                isSrOrHoverUnread ||
                ind.getAttribute('data-unread') === 'true') {
              explicitUnread = true;
              if (!badgeText) badgeText = extractBadgeFromLabel(indLabel);
            }
          }
        }

        if (explicitUnread) {
          return { isUnread: true, badgeText: badgeText };
        }

        // Check Messenger's blue unread indicator dot (small circular 4-16px dot with blue bg)
        if (!isRowSelected(row) && typeof window.getComputedStyle === 'function' && row.querySelectorAll) {
          var tplNow = resolveTemplate();
          if (tplNow === 'messenger' || tplNow === 'facebook') {
            var dotCandidates = row.querySelectorAll('span, div');
            for (var d = 0; d < dotCandidates.length && d < 32; d++) {
              var dotEl = dotCandidates[d];
              if (dotEl.textContent && dotEl.textContent.trim().length > 0) continue;
              if (typeof dotEl.getBoundingClientRect !== 'function') continue;
              var dr = dotEl.getBoundingClientRect();
              if (!dr || dr.width < 4 || dr.width > 16 || dr.height < 4 || dr.height > 16) continue;
              if (Math.abs(dr.width - dr.height) > 3) continue;
              var dStyle = window.getComputedStyle(dotEl);
              if (!dStyle || dStyle.display === 'none' || dStyle.visibility === 'hidden' || dStyle.opacity === '0') continue;
              var bgColor = dStyle.backgroundColor || '';
              var bm = bgColor.match(/^rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)/i);
              if (bm) {
                var br = parseInt(bm[1], 10), bg = parseInt(bm[2], 10), bb = parseInt(bm[3], 10);
                // Messenger blue dot (e.g. #0084ff, #0866ff, #1877f2, #0099ff)
                if (bb >= 200 && br <= 80 && bg >= 80 && bg <= 175) {
                  return { isUnread: true, badgeText: '' };
                }
              }
            }
          }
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

      function extractInlineEmojiAlt(imgEl) {
        if (!imgEl || !imgEl.getAttribute) return '';
        var alt = String(imgEl.getAttribute('alt') || '').trim();
        if (!alt || alt.length > 16) return '';
        if (/(profile|avatar|picture|ảnh đại diện|hình đại diện)/i.test(alt)) return '';
        if (typeof imgEl.getBoundingClientRect === 'function') {
          var r = imgEl.getBoundingClientRect();
          if (r && (r.width > 36 || r.height > 36)) return '';
        }
        return alt;
      }

      function isNoiseElement(el) {
        if (!el || el.nodeType !== 1) return false;
        var tag = el.tagName ? String(el.tagName).toLowerCase() : '';
        if (tag === 'img') {
          return !extractInlineEmojiAlt(el);
        }
        if (tag === 'time' || tag === 'button' || tag === 'svg') return true;
        if (el.getAttribute && el.getAttribute('aria-hidden') === 'true') return true;
        if (el.getAttribute && el.getAttribute('role') === 'button') return true;
        var cls = getClassString(el);
        if (/(?:^|[^a-z])(badge|unread|conv-item-title__more|message-time|timestamp|time|mute|bell-slash|bell-off)(?:[^a-z]|$)/i.test(cls)) {
          return true;
        }
        return !isElementVisible(el);
      }

      function isLeafNoiseTextElement(el) {
        if (!el || el.nodeType !== 1) return false;
        var tag = el.tagName ? String(el.tagName).toLowerCase() : '';
        if (tag === 'img') {
          return !extractInlineEmojiAlt(el);
        }
        if (el.childNodes && el.childNodes.length) {
          for (var i = 0; i < el.childNodes.length; i++) {
            var ch = el.childNodes[i];
            if (ch.nodeType === 1 && !isNoiseElement(ch)) {
              return false;
            }
          }
        }
        var txt = (el.textContent || '').replace(/\s+/g, ' ').trim();
        return txt.length > 0 && isTimestampOrNoise(txt);
      }

      function extractCleanElementText(el) {
        if (!el) return '';
        if (!el.childNodes || el.childNodes.length === 0) {
          return cleanTrailingTimestamp((el.innerText || el.textContent || '').replace(/\s+/g, ' ').trim());
        }
        var parts = [];
        function walk(node) {
          if (!node) return;
          if (node.nodeType === 3) {
            if (node.nodeValue) parts.push(node.nodeValue);
            return;
          }
          if (node.nodeType !== 1) return;
          var tag = node.tagName ? String(node.tagName).toLowerCase() : '';
          if (tag === 'img') {
            var emojiAlt = extractInlineEmojiAlt(node);
            if (emojiAlt) parts.push(emojiAlt);
            return;
          }
          if (node !== el && (isNoiseElement(node) || isLeafNoiseTextElement(node))) return;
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
          if (tag === 'img') {
            var emojiAlt = extractInlineEmojiAlt(node);
            if (emojiAlt) currentLine += emojiAlt;
            return;
          }
          if (tag === 'br' || tag === 'hr') {
            flushLine();
            return;
          }
          if (node !== row && (isNoiseElement(node) || isLeafNoiseTextElement(node))) return;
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
              if (st && st.length <= 120 && !isTimestampOrNoise(st) && !isTransientStatusText(st)) {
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
          if (!sender) {
            for (var sIdx = 0; sIdx < cleanLines.length; sIdx++) {
              if (!isTransientStatusText(cleanLines[sIdx])) {
                sender = cleanLines[sIdx];
                break;
              }
            }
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

        sender = cleanTrailingTimestamp(sender).slice(0, 120).trim();
        snippet = cleanTrailingTimestamp(snippet).slice(0, 240).trim();

        if (!sender || isTimestampOrNoise(sender) ||
            /^(new chat|search|tìm kiếm|tin nhắn mới|create story|tạo tin|your story|tin của bạn|stories|reels|thước phim|watch|marketplace|groups|nhóm|events|sự kiện|memories|kỷ niệm|notifications|thông báo|sponsored|được tài trợ|suggested for you|gợi ý cho bạn|people you may know|những người bạn có thể biết|facebook|facebook unread|messenger unread)$/i.test(sender)) {
          return null;
        }

        var meta = extractRowNavigationMeta(row);
        var rowKey = meta.conversationId || meta.conversationHref || normalizeMatchText(sender);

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
      var lastUserScrollAt = 0;
      var maxTrackedConversations = 300;
      var maxSnippetsPerConversation = 25;
      var notifiedSnippetsByConv = Object.create(null);
      var trackedConvKeys = [];
      var seenRowKeys = Object.create(null);

      try {
        if (typeof document !== 'undefined' && typeof document.addEventListener === 'function') {
          var markUserScroll = function () { lastUserScrollAt = Date.now(); };
          document.addEventListener('scroll', markUserScroll, true);
          document.addEventListener('wheel', markUserScroll, { capture: true, passive: true });
          document.addEventListener('keydown', function (ev) {
            var k = ev && ev.key;
            if (k === 'ArrowUp' || k === 'ArrowDown' || k === 'PageUp' || k === 'PageDown' || k === 'Home' || k === 'End') {
              lastUserScrollAt = Date.now();
            }
          }, true);
        }
      } catch (_) {}

      function isRowInScrolledContainer(row) {
        try {
          var cur = row && row.parentElement;
          var depth = 0;
          while (cur && depth < 10) {
            if (typeof cur.scrollTop === 'number' && cur.scrollTop > 20) {
              return true;
            }
            cur = cur.parentElement;
            depth += 1;
          }
        } catch (_) {}
        return false;
      }

      var pureOldTimestampRegex = /^(?:(?:[5-9]|[1-9]\d+)\s*(?:m|min|mins|minute|minutes|p|phút)(?:\s+(?:ago|trước))?|\d+\s*(?:h|hr|hrs|hour|hours|tiếng|giờ|d|day|days|ngày|w|wk|wks|week|weeks|tuần|mo|mos|month|months|tháng|y|yr|yrs|year|years|năm)(?:\s+(?:ago|trước))?|yesterday|hôm\s+qua|\d{1,2}\/\d{1,2}(?:\/\d{2,4})?)$/i;

      function rowHasOldTimestamp(row) {
        if (!row || typeof row.querySelectorAll !== 'function') return false;
        // Inspect ONLY dedicated timestamp/leaf nodes (never message body text, so messages like
        // "Giao hàng lúc 5h" or "Hẹn 10 phút nữa" are never mistaken for old conversation timestamps).
        var nodes = row.querySelectorAll('time, [class*="time" i], [class*="date" i], span');
        for (var i = 0; i < nodes.length && i < 20; i++) {
          var n = nodes[i];
          if (n.querySelector && n.querySelector('span, div, p')) continue;
          var txt = String(n.textContent || '').replace(/^[·•|—–\-\s]+|[·•|—–\-\s]+$/g, '').trim();
          if (!txt || txt.length > 24) continue;
          if (pureOldTimestampRegex.test(txt)) {
            return true;
          }
        }
        return false;
      }

      function emitBaselineSeen(items) {
        if (!items || items.length === 0) return;
        var batch = [];
        for (var i = 0; i < items.length && batch.length < 40; i++) {
          var it = items[i];
          if (!it || !it.sender) continue;
          batch.push({
            sender: it.sender,
            body: it.snippet || '',
            conversationKey: it.conversationId || it.conversationHref || it.rowKey || ''
          });
        }
        if (batch.length > 0) {
          post({ type: 'baselineSeen', items: batch });
        }
      }

      function normalizeSnippetForDedup(sender, snippet) {
        var cleaned = cleanTrailingTimestamp(snippet || '');
        var norm = normalizeMatchText(cleaned);
        var normSender = normalizeMatchText(sender || '');
        if (normSender && norm.indexOf(normSender) === 0) {
          var rest = norm.slice(normSender.length);
          if (/^\s*:\s*/.test(rest)) {
            var stripped = rest.replace(/^\s*:\s*/, '').trim();
            if (stripped) norm = stripped;
          }
        }
        return norm || '__unread_empty__';
      }

      function touchConvKey(rowKey) {
        var existingIndex = trackedConvKeys.indexOf(rowKey);
        if (existingIndex !== -1) {
          trackedConvKeys.splice(existingIndex, 1);
        }
        trackedConvKeys.push(rowKey);
        if (trackedConvKeys.length > maxTrackedConversations) {
          var oldest = trackedConvKeys.shift();
          if (oldest) delete notifiedSnippetsByConv[oldest];
        }
      }

      function hasNotifiedSnippet(rowKey, normSnippet) {
        var list = notifiedSnippetsByConv[rowKey];
        if (!list || !list.length) return false;
        if (normSnippet === '__unread_empty__') return true;
        return list.indexOf(normSnippet) !== -1;
      }

      function rememberNotifiedSnippet(rowKey, normSnippet) {
        touchConvKey(rowKey);
        var list = notifiedSnippetsByConv[rowKey];
        if (!list) {
          list = [];
          notifiedSnippetsByConv[rowKey] = list;
        }
        var idx = list.indexOf(normSnippet);
        if (idx !== -1) {
          list.splice(idx, 1);
        }
        list.push(normSnippet);
        if (list.length > maxSnippetsPerConversation) {
          list.shift();
        }
      }

      function scanUnreadConversations() {
        if (window !== window.top) return 0;
        var rows = collectCandidateRows();
        if (rows.length === 0) return 0;

        var now = Date.now();
        var pendingNew = [];
        var baselineBatch = [];
        var activeUnreadRowCount = 0;
        var recentlyScrolled = lastUserScrollAt > 0 && (now - lastUserScrollAt) < 2000;

        for (var i = 0; i < rows.length; i++) {
          var row = rows[i];
          var selected = isRowSelected(row);
          var status = detectRowUnread(row);
          var info = (status.isUnread || selected) ? extractSenderAndSnippet(row) : null;

          // Record currently open/selected rows as seen so switching away or scrolling back never re-notifies them.
          if (selected && info && !isTransientStatusText(info.snippet)) {
            var selectedNorm = normalizeSnippetForDedup(info.sender, info.snippet);
            if (!hasNotifiedSnippet(info.rowKey, selectedNorm)) {
              rememberNotifiedSnippet(info.rowKey, selectedNorm);
              baselineBatch.push(info);
            }
            seenRowKeys[info.rowKey] = true;
          }

          if (!status.isUnread) {
            // Preserve per-conversation snippet history across transient read/re-render flickers.
            continue;
          }

          if (!info) continue;

          var muted = isRowMuted(row);
          if (muted || info.isOutgoing) {
            seenRowKeys[info.rowKey] = true;
            if (!isTransientStatusText(info.snippet)) {
              var suppressedNorm = normalizeSnippetForDedup(info.sender, info.snippet);
              if (!hasNotifiedSnippet(info.rowKey, suppressedNorm)) {
                rememberNotifiedSnippet(info.rowKey, suppressedNorm);
                if (baselineReady) {
                  lastSuppressedAt = now;
                }
              }
            }
            continue;
          }

          activeUnreadRowCount += 1;

          if (isTransientStatusText(info.snippet)) {
            seenRowKeys[info.rowKey] = true;
            // Ignore typing / active-now flicker without touching notified snippet history.
            continue;
          }

          var normSnippet = normalizeSnippetForDedup(info.sender, info.snippet);
          var wasSeenBefore = Boolean(seenRowKeys[info.rowKey]);
          seenRowKeys[info.rowKey] = true;

          if (!hasNotifiedSnippet(info.rowKey, normSnippet)) {
            // Suppress previously-unseen old conversations revealed while scrolling the chat list
            // or mounted below the top of the list (index 0 stays eligible for new messages even if
            // the sidebar was left scrolled down without active scrolling).
            var scrolledReveal = baselineReady && !wasSeenBefore && (
              recentlyScrolled ||
              (i >= 1 && isRowInScrolledContainer(row)) ||
              (i >= 2 && rowHasOldTimestamp(row))
            );
            if (scrolledReveal) {
              rememberNotifiedSnippet(info.rowKey, normSnippet);
              baselineBatch.push(info);
              continue;
            }
            pendingNew.push({
              rowKey: info.rowKey,
              sender: info.sender,
              snippet: info.snippet,
              normSnippet: normSnippet,
              badgeText: status.badgeText,
              conversationHref: info.conversationHref,
              conversationId: info.conversationId
            });
          }
        }

        if (!baselineReady) {
          baselineReady = true;
          firstListSeenAt = now;
          for (var b = 0; b < pendingNew.length; b++) {
            rememberNotifiedSnippet(pendingNew[b].rowKey, pendingNew[b].normSnippet);
            baselineBatch.push(pendingNew[b]);
          }
          emitBaselineSeen(baselineBatch);
          return activeUnreadRowCount;
        }

        // Guard against multi-batch initial SPA hydration flooding many pre-existing unread rows.
        if (now - firstListSeenAt < 2500 && pendingNew.length >= 3) {
          for (var h = 0; h < pendingNew.length; h++) {
            rememberNotifiedSnippet(pendingNew[h].rowKey, pendingNew[h].normSnippet);
            baselineBatch.push(pendingNew[h]);
          }
          emitBaselineSeen(baselineBatch);
          return activeUnreadRowCount;
        }

        emitBaselineSeen(baselineBatch);

        for (var p = 0; p < pendingNew.length; p++) {
          var item = pendingNew[p];
          rememberNotifiedSnippet(item.rowKey, item.normSnippet);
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
        return activeUnreadRowCount;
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
        if (window !== window.top) return { kind: 'none' };
        var rows = collectCandidateRows(explicitTemplate);
        var now = Date.now();
        var sawUnreadSuppressedRow = false;
        var sawTransientUnreadRow = false;
        var firstAlreadyNotified = null;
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
          if (isTransientStatusText(info.snippet)) {
            sawTransientUnreadRow = true;
            continue;
          }
          var normSnippet = normalizeSnippetForDedup(info.sender, info.snippet);
          if (hasNotifiedSnippet(info.rowKey, normSnippet)) {
            if (!firstAlreadyNotified) {
              firstAlreadyNotified = {
                kind: 'already_notified',
                sender: info.sender,
                body: info.snippet,
                badgeText: status.badgeText,
                rowKey: info.rowKey,
                conversationHref: info.conversationHref,
                conversationId: info.conversationId
              };
            }
            continue;
          }
          rememberNotifiedSnippet(info.rowKey, normSnippet);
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
        if (firstAlreadyNotified) {
          return firstAlreadyNotified;
        }
        if (sawTransientUnreadRow) {
          return { kind: 'already_notified' };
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
        var m = cleaned.match(/\/(?:messages\/)?(?:e2ee\/)?(?:t|direct\/t|thread|chat)\/([^/?#]+)/i);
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

        // Strategy 1: Stored Web Notification onclick (local or relayed to .page notification shim)
        if (opts.allowNotificationClick && triggerAnyNotificationClick(opts.notificationId, opts.notificationTag, opts.title)) {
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
      var scheduledTimerId = null;
      var bodyObserver = null;
      var pollIntervalId = null;
      var monitorStarted = false;

      var nonChatHeavyTemplates = {
        youtube: true,
        youtubemusic: true,
        soundcloud: true,
        tiktok: true,
        facebook: true,
        instagram: true,
        threads: true,
        x: true,
        gmail: true,
        muse: true,
        custom: true
      };

      function isMediaOnlyChannel() {
        var tpl = resolveTemplate();
        if (tpl === 'youtube' || tpl === 'youtubemusic' || tpl === 'soundcloud') return true;
        try {
          var host = (window.location && window.location.hostname ? String(window.location.hostname) : '').toLowerCase();
          if (host === 'music.youtube.com' || host === 'youtube.com' || host.slice(-12) === '.youtube.com' ||
              host === 'soundcloud.com' || host.slice(-15) === '.soundcloud.com') {
            return true;
          }
        } catch (_) {}
        return false;
      }

      function isDomUnreadObserverEnabled() {
        if (window.__gvDomUnreadObserverEnabled === false) return false;
        if (isMediaOnlyChannel()) return false;
        if (window.__gvDomUnreadObserverEnabled === true) return true;
        var tpl = resolveTemplate();
        if (tpl && nonChatHeavyTemplates[tpl]) return false;
        return true;
      }

      function stopBodyDomObserver() {
        if (bodyObserver) {
          try { bodyObserver.disconnect(); } catch (_) {}
          bodyObserver = null;
        }
        if (pollIntervalId !== null) {
          try { clearInterval(pollIntervalId); } catch (_) {}
          pollIntervalId = null;
        }
      }

      function startBodyDomObserver() {
        if (!isDomUnreadObserverEnabled()) {
          stopBodyDomObserver();
          return;
        }
        if (!bodyObserver && typeof MutationObserver === 'function') {
          var bodyTarget = document.body || document.documentElement;
          if (bodyTarget) {
            bodyObserver = new MutationObserver(scheduleReport);
            bodyObserver.observe(bodyTarget, {
              childList: true,
              characterData: true,
              subtree: true,
              attributes: true,
              attributeFilter: ['class', 'aria-label', 'data-unread', 'data-unread-count']
            });
          }
        }
        if (pollIntervalId === null) {
          pollIntervalId = setInterval(reportUnread, 2500);
        }
      }

      window.__gvSetDomObserverEnabled = function (enabled) {
        window.__gvDomUnreadObserverEnabled = Boolean(enabled);
        if (window !== window.top) return false;
        if (!isDomUnreadObserverEnabled()) {
          stopBodyDomObserver();
          if (scheduledTimerId !== null) {
            try { clearTimeout(scheduledTimerId); } catch (_) {}
            scheduledTimerId = null;
            scheduled = false;
          }
          return false;
        }
        if (monitorStarted) {
          startBodyDomObserver();
          reportUnread();
        }
        return true;
      };

      function reportUnread() {
        scheduled = false;
        scheduledTimerId = null;
        if (window !== window.top) return;
        if (!isDomUnreadObserverEnabled()) {
          var lightTitle = document.title || '';
          if (lightTitle !== lastTitle) {
            lastTitle = lightTitle;
            lastDomCount = 0;
            post({ type: 'unread', title: lightTitle, domCount: 0 });
          }
          return;
        }
        var activeUnreadRowCount = scanUnreadConversations();
        var title = document.title || '';
        var domCount = scanDomUnreadCount(activeUnreadRowCount);
        if (title !== lastTitle || domCount !== lastDomCount) {
          lastTitle = title;
          lastDomCount = domCount;
          post({ type: 'unread', title: title, domCount: domCount });
        }
      }

      function scheduleReport() {
        if (scheduled) return;
        scheduled = true;
        scheduledTimerId = setTimeout(reportUnread, 350);
      }

      function startUnreadMonitor() {
        monitorStarted = true;
        if (isMediaOnlyChannel()) {
          // Media channels (YouTube, YouTube Music, SoundCloud) have no chat unread badges and
          // WebViewCoordinator already observes WKWebView.title via native KVO — skip DOM/head observers.
          return;
        }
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
        }

        startBodyDomObserver();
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

      function triggerAnyNotificationClick(notificationId, tag, title) {
        if (triggerLocalNotificationClick(notificationId, tag, title)) {
          return true;
        }
        try {
          var root = document.documentElement;
          if (root && typeof root.setAttribute === 'function' && typeof window.dispatchEvent === 'function' && typeof Event === 'function') {
            root.removeAttribute('data-gvmc-click-res');
            root.setAttribute('data-gvmc-click-req', JSON.stringify({
              notificationId: notificationId || '',
              tag: tag || '',
              title: title || ''
            }));
            window.dispatchEvent(new Event('__gvmc_trigger_notif_click__'));
            var res = root.getAttribute('data-gvmc-click-res');
            root.removeAttribute('data-gvmc-click-req');
            root.removeAttribute('data-gvmc-click-res');
            if (res === '1') return true;
          }
        } catch (_) {}
        return false;
      }

      var clientLastGestureAt = 0;
      if (typeof window.addEventListener === 'function') {
        try {
          var markClientGesture = function () { clientLastGestureAt = Date.now(); };
          var cEvents = ['pointerdown', 'mousedown', 'mouseup', 'click', 'contextmenu', 'keydown', 'copy'];
          for (var ce = 0; ce < cEvents.length; ce++) {
            window.addEventListener(cEvents[ce], markClientGesture, true);
          }
        } catch (_) {}

        window.addEventListener('__gvmc_clipboard_write__', function () {
          var root = document.documentElement;
          if (!root || typeof root.getAttribute !== 'function') return;
          var raw = '';
          try {
            raw = root.getAttribute('data-gvmc-clipboard-relay') || '';
          } finally {
            try { root.removeAttribute('data-gvmc-clipboard-relay'); } catch (_) {}
          }
          if (!raw) return;
          // Independent gesture check inside isolated .defaultClient world blocks spoofed DOM events
          // dispatched by unsolicited background page scripts.
          if (clientLastGestureAt === 0 || (Date.now() - clientLastGestureAt) > 6000) return;
          try {
            var payload = JSON.parse(raw);
            if (!payload || payload.type !== 'clipboardWrite') return;
            post(payload);
          } catch (_) {}
        });

        window.addEventListener('__gvmc_web_notification__', function () {
          try {
            var root = document.documentElement;
            if (!root || typeof root.getAttribute !== 'function') return;
            var raw = root.getAttribute('data-gvmc-notif-relay');
            if (!raw) return;
            root.removeAttribute('data-gvmc-notif-relay');
            var payload = JSON.parse(raw);
            if (!payload || payload.type !== 'notification') return;
            var href = payload.conversationHref || '';
            var convId = payload.conversationId || '';
            if ((!href && !convId) && typeof window.__gvFindConversationForNotification === 'function') {
              var matched = window.__gvFindConversationForNotification('', payload.title || '', payload.tag || '');
              if (matched) {
                if (!href && matched.conversationHref) href = matched.conversationHref;
                if (!convId && matched.conversationId) convId = matched.conversationId;
              }
            }
            post({
              type: 'notification',
              title: payload.title || '',
              body: payload.body || '',
              tag: payload.tag || '',
              notificationId: payload.notificationId || '',
              conversationHref: href,
              conversationId: convId
            });
          } catch (_) {}
        });
      }

      window.__gvTriggerNotificationClick = function (notificationId, tag, title) {
        if (triggerAnyNotificationClick(notificationId, tag, title)) {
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
            if (descriptor && (descriptor.name === 'notifications' || descriptor.name === 'clipboard-write')) {
              return Promise.resolve({
                name: descriptor.name,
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
    """# + "\n" + backgroundMediaControllerJS + "\n})();"
}
