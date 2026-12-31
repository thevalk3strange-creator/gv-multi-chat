import Foundation
import WebKit

/// Clean, YouTube-scoped ad blocking, automatic ad skipping, and YouTube Music background keep-alive.
/// Strictly scoped to `youtube.com` / `music.youtube.com` / `youtu.be` so non-YouTube channels
/// and Google OAuth flows are never affected.
public enum YouTubeAdBlocker {
    public static let ruleListIdentifier = "com.gv.multichat.youtube-adblock.v1"

    /// Cosmetic CSS selectors hiding banner, feed, companion, mealbar promo, and overlay ad slots
    /// across both YouTube (`youtube.com`) and YouTube Music (`music.youtube.com`).
    public static let cosmeticAdSelectors: [String] = [
        "ytd-ad-slot-renderer",
        "ytd-in-feed-ad-layout-renderer",
        "ytd-banner-promo-renderer",
        "ytd-statement-banner-renderer",
        "ytd-primetime-promo-renderer",
        "ytd-mealbar-promo-renderer",
        "ytd-display-ad-renderer",
        "ytd-promoted-sparkles-web-renderer",
        "ytd-promoted-sparkles-text-search-renderer",
        "ytd-promoted-video-renderer",
        "ytd-compact-promoted-video-renderer",
        "ytd-action-companion-ad-renderer",
        "ytd-companion-slot-renderer",
        "ytd-player-legacy-desktop-watch-ads-renderer",
        "ytd-engagement-panel-section-list-renderer[target-id=\"engagement-panel-ads\"]",
        "#masthead-ad",
        "#player-ads",
        ".ytp-ad-overlay-container",
        ".ytp-ad-text-overlay",
        ".ytp-ad-image-overlay",
        ".ytp-ad-module .ytp-ad-overlay-slot",
        "ytmusic-mealbar-promo-renderer",
        "ytmusic-statement-banner-renderer",
        "ytmusic-promoted-sparkles-web-renderer",
        "ytmusic-in-feed-ad-layout-renderer",
        "ytmusic-ad-slot-renderer"
    ]

    /// Skip button selectors prioritized in order when a skippable YouTube / YouTube Music ad appears.
    public static let skipButtonSelectors: [String] = [
        ".ytp-skip-ad-button",
        ".ytp-ad-skip-button",
        ".ytp-ad-skip-button-modern",
        "button.ytp-ad-skip-button-modern",
        ".ytp-ad-skip-button-slot button",
        ".ytp-skip-ad-button__text"
    ]

    private static let blockedThirdPartyHostSuffixes: [String] = [
        "doubleclick.net",
        "googlesyndication.com",
        "googleadservices.com",
        "googletagservices.com",
        "2mdn.net"
    ]

    private static let blockedYouTubePathPrefixes: [String] = [
        "/api/stats/ads",
        "/api/stats/atr",
        "/pagead/",
        "/ptracking",
        "/get_midroll_info",
        "/pcs/activeview",
        "/ad_data_204"
    ]

    private static let blockedGooglePathPrefixes: [String] = [
        "/pagead/",
        "/pcs/activeview"
    ]

    /// Determines whether YouTube ad-blocking should be active for a given account.
    public static func shouldApplyAdBlock(for account: ChatAccount) -> Bool {
        account.template.supportsYouTubeAdBlock && account.adBlockEnabled
    }

    /// Returns true if the hostname belongs to YouTube, YouTube Music, or youtu.be.
    public static func isYouTubeHost(_ host: String?) -> Bool {
        guard let host = host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !host.isEmpty else {
            return false
        }
        return host == "youtube.com"
            || host.hasSuffix(".youtube.com")
            || host == "youtu.be"
            || host.hasSuffix(".youtu.be")
    }

    /// Pure URL-level classifier mirroring the WebKit content rule list and Windows `onBeforeRequest` filter.
    /// Returns `true` ONLY for ad/tracking endpoints requested while browsing YouTube / YouTube Music.
    /// Never blocks `googlevideo.com`, `youtubei/v1/*`, `ytimg.com`, or Google OAuth endpoints.
    public static func shouldBlockNetworkRequest(url: URL, documentHost: String?) -> Bool {
        guard isYouTubeHost(documentHost),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            return false
        }

        // Explicitly never block video/audio media streams or Google auth/static hosts.
        if hostMatches(host, suffix: "googlevideo.com")
            || host == "accounts.google.com"
            || host == "accounts.youtube.com"
            || host == "consent.google.com"
            || host == "consent.youtube.com"
            || hostMatches(host, suffix: "ytimg.com")
            || hostMatches(host, suffix: "ggpht.com")
            || hostMatches(host, suffix: "gstatic.com") {
            return false
        }

        for suffix in blockedThirdPartyHostSuffixes where hostMatches(host, suffix: suffix) {
            return true
        }

        if host.hasPrefix("adservice.google.") || host.contains(".adservice.google.") {
            return true
        }

        let path = url.path.lowercased()
        if hostMatches(host, suffix: "youtube.com") {
            for prefix in blockedYouTubePathPrefixes where pathMatchesPrefix(path, prefix: prefix) {
                return true
            }
        }

        if hostMatches(host, suffix: "google.com") {
            for prefix in blockedGooglePathPrefixes where pathMatchesPrefix(path, prefix: prefix) {
                return true
            }
        }

        return false
    }

    /// Official WebKit `WKContentRuleList` JSON blocking YouTube ad/tracking endpoints and hiding ad slots.
    /// All triggers are scoped to `*youtube.com` and `*youtu.be` via `if-domain`.
    public static let contentRuleListJSON: String = {
        let domains = ["*youtube.com", "*youtu.be"]
        let networkPatterns: [String] = [
            "^https?://([a-z0-9-]+\\.)*doubleclick\\.net/",
            "^https?://([a-z0-9-]+\\.)*googlesyndication\\.com/",
            "^https?://([a-z0-9-]+\\.)*googleadservices\\.com/",
            "^https?://([a-z0-9-]+\\.)*googletagservices\\.com/",
            "^https?://([a-z0-9-]+\\.)*2mdn\\.net/",
            "^https?://([a-z0-9-]+\\.)*adservice\\.google\\.[a-z.]+/",
            "^https?://([a-z0-9-]+\\.)*youtube\\.com/api/stats/ads([/?#].*)?$",
            "^https?://([a-z0-9-]+\\.)*youtube\\.com/api/stats/atr([/?#].*)?$",
            "^https?://([a-z0-9-]+\\.)*youtube\\.com/pagead/",
            "^https?://([a-z0-9-]+\\.)*youtube\\.com/ptracking([/?#].*)?$",
            "^https?://([a-z0-9-]+\\.)*youtube\\.com/get_midroll_info([/?#].*)?$",
            "^https?://([a-z0-9-]+\\.)*youtube\\.com/pcs/activeview([/?#].*)?$",
            "^https?://([a-z0-9-]+\\.)*youtube\\.com/ad_data_204([/?#].*)?$",
            "^https?://([a-z0-9-]+\\.)*google\\.com/pagead/",
            "^https?://([a-z0-9-]+\\.)*google\\.com/pcs/activeview([/?#].*)?$"
        ]

        var rules: [[String: Any]] = networkPatterns.map { pattern in
            [
                "trigger": [
                    "url-filter": pattern,
                    "if-domain": domains
                ],
                "action": [
                    "type": "block"
                ]
            ]
        }

        rules.append([
            "trigger": [
                "url-filter": ".*",
                "if-domain": domains
            ],
            "action": [
                "type": "css-display-none",
                "selector": cosmeticAdSelectors.joined(separator: ", ")
            ]
        ])

        guard let data = try? JSONSerialization.data(withJSONObject: rules, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return json
    }()

    /// Compiles `contentRuleListJSON` into `WKContentRuleListStore` on the main actor.
    @MainActor
    public static func compileContentRuleList(
        in store: WKContentRuleListStore = .default()
    ) async throws -> WKContentRuleList {
        try await withCheckedThrowingContinuation { continuation in
            store.compileContentRuleList(
                forIdentifier: ruleListIdentifier,
                encodedContentRuleList: contentRuleListJSON
            ) { ruleList, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let ruleList {
                    continuation.resume(returning: ruleList)
                } else {
                    continuation.resume(
                        throwing: NSError(
                            domain: "GVMultiChat.YouTubeAdBlocker",
                            code: -1,
                            userInfo: [NSLocalizedDescriptionKey: "WKContentRuleListStore returned nil without an error."]
                        )
                    )
                }
            }
        }
    }

    /// Runtime toggle script for switching YouTube Ad-Block ON/OFF without reloading the tab.
    public static func setAdBlockEnabledScript(enabled: Bool) -> String {
        let boolLiteral = enabled ? "true" : "false"
        return """
        (function () {
          if (typeof window.__gvSetYouTubeAdBlockEnabled === 'function') {
            window.__gvYouTubeAdBlockEnabled = \(boolLiteral);
            return window.__gvSetYouTubeAdBlockEnabled(\(boolLiteral));
          }
          if (\(boolLiteral) || window.__gvYouTubeEnhancerInstalled || '__gvYouTubeAdBlockEnabled' in window) {
            window.__gvYouTubeAdBlockEnabled = \(boolLiteral);
          }
          return { enabled: \(boolLiteral), initialized: false };
        })();
        """
    }

    /// Lightweight injected JS helper for YouTube & YouTube Music accounts:
    /// 1. Cosmetic hiding of banner/feed/promoted/overlay/mealbar ad slots.
    /// 2. Immediate Skip Ad clicking + clean bounded ad-showing fast-forward with pre-ad mute restoration.
    /// 3. Background playback keep-alive (prevents "Still listening?" / "Video paused. Continue watching?"
    ///    interruption when background playback is allowed, while strictly respecting Auto-Pause).
    public static func enhancementScript(adBlockEnabled: Bool, template: ChannelTemplate) -> String {
        let enabledLiteral = adBlockEnabled ? "true" : "false"
        let templateLiteral = QuickReplyScriptBuilder.jsStringLiteral(template.rawValue)
        let cosmeticCSS = cosmeticAdSelectors.joined(separator: ",\n") + " { display: none !important; }"
        let cosmeticCSSLiteral = QuickReplyScriptBuilder.jsStringLiteral(cosmeticCSS)

        return #"""
        (function () {
          if (window !== window.top || window.opener) return;
          if (window.__gvYouTubeEnhancerInstalled) {
            if (typeof window.__gvSetYouTubeAdBlockEnabled === 'function') {
              window.__gvSetYouTubeAdBlockEnabled(__ADBLOCK_ENABLED__);
            }
            return;
          }
          window.__gvYouTubeEnhancerInstalled = true;
          window.__gvYouTubeAdBlockEnabled = __ADBLOCK_ENABLED__;
          window.__gvYouTubeTemplate = __TEMPLATE_LITERAL__;

          var STYLE_ID = '__gv-yt-adblock-style';
          var COSMETIC_CSS = __COSMETIC_CSS__;
          var SKIP_SELECTORS = [
            '.ytp-skip-ad-button',
            '.ytp-ad-skip-button',
            '.ytp-ad-skip-button-modern',
            'button.ytp-ad-skip-button-modern',
            '.ytp-ad-skip-button-slot button',
            '.ytp-skip-ad-button__text'
          ];
          var OVERLAY_CLOSE_SELECTORS = [
            '.ytp-ad-overlay-close-button',
            '.ytp-ad-overlay-close-container button'
          ];
          var CONTINUE_PROMPT_REGEX = /(continue watching|still listening|are you still watching|video paused|audio paused|tiếp tục xem|tiếp tục nghe|vẫn đang nghe|video đã tạm dừng)/i;
          var DESTRUCTIVE_DIALOG_REGEX = /(delete|remove|sign out|log out|clear history|unsubscribe|xóa|đăng xuất|hủy đăng ký)/i;

          var savedPreAdMuted = null;
          var lastSkipClickAt = 0;
          var lastFastForwardAt = 0;
          var lastAdSignature = '';
          var fastForwardAttemptsForAd = 0;
          var lastKeepAliveConfirmAt = 0;
          var lastOverlaySweepAt = 0;
          var skipClicksCount = 0;
          var fastForwardsCount = 0;
          var keepAliveConfirmsCount = 0;
          var sweepsCount = 0;
          var scheduledSweep = false;
          var cachedPlayer = null;
          var cachedVideo = null;
          var playerClassObserver = null;
          var observedPlayerNode = null;
          var adBurstIntervalId = null;
          var popupObserver = null;
          var observedPopupNode = null;

          function isYouTubeDomain() {
            try {
              var host = String((window.location && window.location.hostname) || '').toLowerCase();
              return host === 'youtube.com' || host.endsWith('.youtube.com') || host === 'youtu.be';
            } catch (_) {
              return false;
            }
          }

          function isVisibleNode(el) {
            if (!el) return false;
            if (el.hidden === true) return false;
            if (el.disabled || (el.getAttribute && (el.getAttribute('aria-disabled') === 'true' || el.getAttribute('aria-hidden') === 'true' || el.getAttribute('hidden') !== null))) {
              return false;
            }
            if (el.style && (el.style.display === 'none' || el.style.visibility === 'hidden' || el.style.opacity === '0')) {
              return false;
            }
            if (typeof el.closest === 'function' && el.closest('[aria-hidden="true"], [hidden]')) {
              return false;
            }
            if (typeof window.getComputedStyle === 'function') {
              try {
                var style = window.getComputedStyle(el);
                if (style && (style.display === 'none' || style.visibility === 'hidden' || style.opacity === '0')) {
                  return false;
                }
              } catch (_) {}
            }
            if (typeof el.getBoundingClientRect === 'function') {
              try {
                var rect = el.getBoundingClientRect();
                if (rect && (rect.width < 1 || rect.height < 1)) {
                  return false;
                }
              } catch (_) {}
            }
            return true;
          }

          function ensureCosmeticStyle() {
            if (typeof document === 'undefined' || !isYouTubeDomain()) return;
            var existing = typeof document.getElementById === 'function' ? document.getElementById(STYLE_ID) : null;
            if (!window.__gvYouTubeAdBlockEnabled) {
              if (existing && existing.parentNode) {
                existing.parentNode.removeChild(existing);
              }
              return;
            }
            if (existing) return;
            if (typeof document.createElement !== 'function') return;
            var mount = document.head || document.documentElement;
            if (!mount || typeof mount.appendChild !== 'function') return;
            var style = document.createElement('style');
            style.id = STYLE_ID;
            style.textContent = COSMETIC_CSS;
            mount.appendChild(style);
          }

          function clickTarget(el) {
            if (!el) return false;
            var target = el;
            if (typeof el.closest === 'function') {
              var btn = el.closest('button, [role="button"]');
              if (btn) target = btn;
            }
            if (!isVisibleNode(target)) return false;
            try {
              if (typeof target.click === 'function') {
                target.click();
                return true;
              }
            } catch (_) {}
            return false;
          }

          function getPlayerNode() {
            if (cachedPlayer && cachedPlayer.isConnected === true) {
              return cachedPlayer;
            }
            if (typeof document === 'undefined' || typeof document.querySelector !== 'function') {
              cachedPlayer = null;
              return null;
            }
            var found = document.querySelector('.html5-video-player');
            cachedPlayer = (found && found.isConnected === true) ? found : null;
            return found;
          }

          function findPrimaryVideo() {
            if (cachedVideo && cachedVideo.isConnected === true) {
              return cachedVideo;
            }
            if (typeof document === 'undefined' || typeof document.querySelector !== 'function') {
              cachedVideo = null;
              return null;
            }
            var found = document.querySelector('video.html5-main-video')
              || document.querySelector('.html5-video-player video')
              || document.querySelector('video');
            cachedVideo = (found && found.isConnected === true) ? found : null;
            return found;
          }

          function isPlayerShowingAd(player) {
            var p = player || getPlayerNode();
            if (!p) return false;
            if (p.classList && typeof p.classList.contains === 'function') {
              return p.classList.contains('ad-showing') || p.classList.contains('ad-interrupting');
            }
            var cls = String(p.className || '');
            return /\b(ad-showing|ad-interrupting)\b/.test(cls);
          }

          function stopAdBurstTimer() {
            if (adBurstIntervalId !== null) {
              try { clearInterval(adBurstIntervalId); } catch (_) {}
              adBurstIntervalId = null;
            }
          }

          function ensureAdBurstTimer() {
            if (adBurstIntervalId !== null) return;
            adBurstIntervalId = setInterval(function () {
              handleYouTubeAds();
            }, 300);
          }

          function restorePreAdMuteState(video) {
            stopAdBurstTimer();
            if (savedPreAdMuted === null) return;
            if (video) {
              try {
                video.muted = savedPreAdMuted;
              } catch (_) {}
            }
            savedPreAdMuted = null;
            lastAdSignature = '';
            fastForwardAttemptsForAd = 0;
          }

          function handleYouTubeAds() {
            if (!window.__gvYouTubeAdBlockEnabled || !isYouTubeDomain()) {
              restorePreAdMuteState(savedPreAdMuted !== null ? findPrimaryVideo() : null);
              return;
            }

            var now = Date.now();
            var player = getPlayerNode();
            var adActive = isPlayerShowingAd(player);

            if (!adActive) {
              if (savedPreAdMuted !== null) {
                restorePreAdMuteState(findPrimaryVideo());
              } else {
                stopAdBurstTimer();
              }
              // Only check occasional non-interrupting overlay close buttons on regular YouTube watch pages
              // (throttled to avoid DOM scans during normal music playback).
              if (player && now - lastOverlaySweepAt >= 4000 && typeof player.querySelector === 'function') {
                lastOverlaySweepAt = now;
                for (var o = 0; o < OVERLAY_CLOSE_SELECTORS.length; o++) {
                  var closeBtn = player.querySelector(OVERLAY_CLOSE_SELECTORS[o]);
                  if (closeBtn && clickTarget(closeBtn)) {
                    break;
                  }
                }
              }
              return;
            }

            ensureAdBurstTimer();

            // Close overlay ad banners if any slip past CSS while an ad is active.
            var queryScope = (player && typeof player.querySelector === 'function') ? player : document;
            if (queryScope && typeof queryScope.querySelector === 'function') {
              for (var o2 = 0; o2 < OVERLAY_CLOSE_SELECTORS.length; o2++) {
                var activeCloseBtn = queryScope.querySelector(OVERLAY_CLOSE_SELECTORS[o2]);
                if (activeCloseBtn && clickTarget(activeCloseBtn)) {
                  break;
                }
              }
            }

            // Click Skip Ad button immediately whenever visible (with short cooldown to avoid loops).
            if (now - lastSkipClickAt >= 250 && queryScope && typeof queryScope.querySelector === 'function') {
              for (var i = 0; i < SKIP_SELECTORS.length; i++) {
                var skipEl = queryScope.querySelector(SKIP_SELECTORS[i]);
                if (!skipEl && queryScope !== document && typeof document.querySelector === 'function') {
                  skipEl = document.querySelector(SKIP_SELECTORS[i]);
                }
                if (skipEl && clickTarget(skipEl)) {
                  lastSkipClickAt = now;
                  skipClicksCount += 1;
                  break;
                }
              }
            }

            var video = findPrimaryVideo();
            if (!video) return;

            // Preserve user's prior mute state before muting the ad clip.
            if (savedPreAdMuted === null) {
              savedPreAdMuted = Boolean(video.muted);
            }
            try {
              if (!video.muted) {
                video.muted = true;
              }
            } catch (_) {}

            // Bounded, throttled fast-forward for non-skippable or pre-countdown ad clips.
            var duration = Number(video.duration);
            var currentTime = Number(video.currentTime);
            var sig = String(video.currentSrc || video.src || '') + '#' + (Number.isFinite(duration) ? Math.round(duration) : 'na');
            if (sig !== lastAdSignature) {
              lastAdSignature = sig;
              fastForwardAttemptsForAd = 0;
            }
            if (Number.isFinite(duration) && duration > 0 && duration < 600 &&
                Number.isFinite(currentTime) && currentTime < duration - 0.15 &&
                fastForwardAttemptsForAd < 3 && (now - lastFastForwardAt) >= 400) {
              try {
                video.currentTime = Math.max(0, duration - 0.05);
                lastFastForwardAt = now;
                fastForwardAttemptsForAd += 1;
                fastForwardsCount += 1;
              } catch (_) {}
            }
          }

          function handleIdleContinuePrompt() {
            if (!isYouTubeDomain()) return;
            // Strictly respect Auto-Pause Inactive Media: never auto-confirm or resume while paused by GV MultiChat.
            if (window.__gvMediaBackgroundPaused) return;

            var now = Date.now();
            if (now - lastKeepAliveConfirmAt < 2000) return;
            if (typeof document === 'undefined' || typeof document.querySelectorAll !== 'function') return;

            // 1. Dedicated YouTube Music "Still listening?" renderer
            var ytMusicPrompts = document.querySelectorAll('ytmusic-you-there-renderer');
            for (var i = 0; i < ytMusicPrompts.length; i++) {
              var promptEl = ytMusicPrompts[i];
              if (!isVisibleNode(promptEl)) continue;
              var confirmBtn = promptEl.querySelector
                ? (promptEl.querySelector('#confirm-button button, #confirm-button, yt-button-renderer button, button'))
                : null;
              if (confirmBtn && clickTarget(confirmBtn)) {
                lastKeepAliveConfirmAt = now;
                keepAliveConfirmsCount += 1;
                resumeMediaAfterIdleConfirm();
                return;
              }
            }

            // 2. Generic YouTube/YTMusic confirm dialog — ONLY when text explicitly matches idle continue prompt
            //    and never matches destructive actions (delete/remove/sign out).
            var dialogs = document.querySelectorAll('yt-confirm-dialog-renderer');
            for (var j = 0; j < dialogs.length; j++) {
              var dlg = dialogs[j];
              if (!isVisibleNode(dlg)) continue;
              var text = String(dlg.textContent || '').replace(/\s+/g, ' ').trim();
              if (!text || DESTRUCTIVE_DIALOG_REGEX.test(text) || !CONTINUE_PROMPT_REGEX.test(text)) {
                continue;
              }
              var dlgConfirm = dlg.querySelector
                ? (dlg.querySelector('#confirm-button button, #confirm-button, yt-button-renderer#confirm-button button'))
                : null;
              if (dlgConfirm && clickTarget(dlgConfirm)) {
                lastKeepAliveConfirmAt = now;
                keepAliveConfirmsCount += 1;
                resumeMediaAfterIdleConfirm();
                return;
              }
            }
          }

          function resumeMediaAfterIdleConfirm() {
            if (window.__gvMediaBackgroundPaused) return;
            var media = findPrimaryVideo() || (typeof document.querySelector === 'function' ? document.querySelector('audio') : null);
            if (media && media.paused && typeof media.play === 'function') {
              try {
                var res = media.play();
                if (res && typeof res.catch === 'function') {
                  res.catch(function () {});
                }
              } catch (_) {}
            }
          }

          function refreshYouTubeActivityTimestamp() {
            if (!isYouTubeDomain() || window.__gvMediaBackgroundPaused) return;
            var host = String((window.location && window.location.hostname) || '').toLowerCase();
            var media = findPrimaryVideo() || (typeof document.querySelector === 'function' ? document.querySelector('audio') : null);
            var isMusicHost = host === 'music.youtube.com';
            if (isMusicHost || (media && !media.paused)) {
              try {
                window._lact = Date.now();
              } catch (_) {}
            }
          }

          function attachTargetedObservers() {
            if (typeof MutationObserver !== 'function' || !isYouTubeDomain()) return;

            // 1. Observe ONLY the player element's `class` attribute (NO subtree, NO `style`) so
            //    progress-bar animations, hover ripples, and scrolling cause ZERO observer wakeups.
            var player = getPlayerNode();
            if (player && player !== observedPlayerNode) {
              if (playerClassObserver) {
                try { playerClassObserver.disconnect(); } catch (_) {}
                playerClassObserver = null;
              }
              try {
                playerClassObserver = new MutationObserver(function () {
                  handleYouTubeAds();
                });
                playerClassObserver.observe(player, {
                  attributes: true,
                  attributeFilter: ['class']
                });
                observedPlayerNode = player;
              } catch (_) {
                observedPlayerNode = null;
              }
            }

            // 2. Observe ONLY the popup container's childList (shallow, NO `style`) to detect
            //    "Still listening?" / "Continue watching?" dialogs without polling or full-doc observation.
            if (!(observedPopupNode && observedPopupNode.isConnected === true) &&
                typeof document !== 'undefined' && typeof document.querySelector === 'function') {
              var popupRoot = document.querySelector('ytmusic-popup-container') || document.querySelector('ytd-popup-container');
              if (popupRoot && popupRoot !== observedPopupNode) {
                if (popupObserver) {
                  try { popupObserver.disconnect(); } catch (_) {}
                  popupObserver = null;
                }
                try {
                  popupObserver = new MutationObserver(scheduleSweep);
                  popupObserver.observe(popupRoot, {
                    childList: true,
                    subtree: false
                  });
                  observedPopupNode = popupRoot;
                } catch (_) {
                  observedPopupNode = null;
                }
              }
            }
          }

          function runSweep() {
            scheduledSweep = false;
            sweepsCount += 1;
            attachTargetedObservers();
            handleYouTubeAds();
            handleIdleContinuePrompt();
          }

          function scheduleSweep() {
            if (scheduledSweep) return;
            scheduledSweep = true;
            setTimeout(runSweep, 180);
          }

          window.__gvSetYouTubeAdBlockEnabled = function (enabled) {
            window.__gvYouTubeAdBlockEnabled = Boolean(enabled);
            ensureCosmeticStyle();
            if (window.__gvYouTubeAdBlockEnabled) {
              runSweep();
            } else {
              restorePreAdMuteState(findPrimaryVideo());
            }
            return {
              enabled: window.__gvYouTubeAdBlockEnabled,
              styleInstalled: Boolean(typeof document.getElementById === 'function' && document.getElementById(STYLE_ID))
            };
          };

          window.__gvYouTubeAdBlockerDebugState = function () {
            return {
              enabled: Boolean(window.__gvYouTubeAdBlockEnabled),
              template: String(window.__gvYouTubeTemplate || ''),
              isYouTubeDomain: isYouTubeDomain(),
              styleInstalled: Boolean(typeof document.getElementById === 'function' && document.getElementById(STYLE_ID)),
              skipClicksCount: skipClicksCount,
              fastForwardsCount: fastForwardsCount,
              keepAliveConfirmsCount: keepAliveConfirmsCount,
              sweepsCount: sweepsCount,
              observerScope: observedPlayerNode ? 'targeted-player-and-popup' : 'deferred-targeted',
              savedPreAdMuted: savedPreAdMuted
            };
          };

          function boot() {
            ensureCosmeticStyle();
            // Gentle 4s safety timer (instead of 900ms + global documentElement style observer):
            // re-binds targeted observers after SPA swaps and catches any idle prompts with zero jank.
            setInterval(function () {
              attachTargetedObservers();
              handleYouTubeAds();
              handleIdleContinuePrompt();
            }, 4000);
            setInterval(refreshYouTubeActivityTimestamp, 45000);
            runSweep();
            refreshYouTubeActivityTimestamp();
          }

          if (typeof document !== 'undefined' && document.readyState === 'loading') {
            ensureCosmeticStyle();
            window.addEventListener('DOMContentLoaded', boot, { once: true });
          } else {
            boot();
          }
          window.addEventListener('yt-navigate-finish', function () {
            cachedPlayer = null;
            cachedVideo = null;
            ensureCosmeticStyle();
            scheduleSweep();
          });
        })();
        """#
        .replacingOccurrences(of: "__ADBLOCK_ENABLED__", with: enabledLiteral)
        .replacingOccurrences(of: "__TEMPLATE_LITERAL__", with: templateLiteral)
        .replacingOccurrences(of: "__COSMETIC_CSS__", with: cosmeticCSSLiteral)
    }

    private static func hostMatches(_ host: String, suffix: String) -> Bool {
        host == suffix || host.hasSuffix(".\(suffix)")
    }

    private static func pathMatchesPrefix(_ path: String, prefix: String) -> Bool {
        if prefix.hasSuffix("/") {
            return path.hasPrefix(prefix)
        }
        return path == prefix || path.hasPrefix("\(prefix)/") || path.hasPrefix("\(prefix)?")
    }
}
