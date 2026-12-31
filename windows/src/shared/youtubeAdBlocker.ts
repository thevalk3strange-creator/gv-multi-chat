import { supportsYouTubeAdBlock } from './channels';
import type { ChannelTemplateId, ChatAccount } from './types';

export const YOUTUBE_COSMETIC_AD_SELECTORS: readonly string[] = [
  'ytd-ad-slot-renderer',
  'ytd-in-feed-ad-layout-renderer',
  'ytd-banner-promo-renderer',
  'ytd-statement-banner-renderer',
  'ytd-primetime-promo-renderer',
  'ytd-mealbar-promo-renderer',
  'ytd-display-ad-renderer',
  'ytd-promoted-sparkles-web-renderer',
  'ytd-promoted-sparkles-text-search-renderer',
  'ytd-promoted-video-renderer',
  'ytd-compact-promoted-video-renderer',
  'ytd-action-companion-ad-renderer',
  'ytd-companion-slot-renderer',
  'ytd-player-legacy-desktop-watch-ads-renderer',
  'ytd-engagement-panel-section-list-renderer[target-id="engagement-panel-ads"]',
  '#masthead-ad',
  '#player-ads',
  '.ytp-ad-overlay-container',
  '.ytp-ad-text-overlay',
  '.ytp-ad-image-overlay',
  '.ytp-ad-module .ytp-ad-overlay-slot',
  'ytmusic-mealbar-promo-renderer',
  'ytmusic-statement-banner-renderer',
  'ytmusic-promoted-sparkles-web-renderer',
  'ytmusic-in-feed-ad-layout-renderer',
  'ytmusic-ad-slot-renderer'
];

export const YOUTUBE_SKIP_BUTTON_SELECTORS: readonly string[] = [
  '.ytp-skip-ad-button',
  '.ytp-ad-skip-button',
  '.ytp-ad-skip-button-modern',
  'button.ytp-ad-skip-button-modern',
  '.ytp-ad-skip-button-slot button',
  '.ytp-skip-ad-button__text'
];

const BLOCKED_THIRD_PARTY_HOST_SUFFIXES = [
  'doubleclick.net',
  'googlesyndication.com',
  'googleadservices.com',
  'googletagservices.com',
  '2mdn.net'
];

const BLOCKED_YOUTUBE_PATH_PREFIXES = [
  '/api/stats/ads',
  '/api/stats/atr',
  '/pagead/',
  '/ptracking',
  '/get_midroll_info',
  '/pcs/activeview',
  '/ad_data_204'
];

const BLOCKED_GOOGLE_PATH_PREFIXES = ['/pagead/', '/pcs/activeview'];

function hostMatches(host: string, suffix: string): boolean {
  return host === suffix || host.endsWith(`.${suffix}`);
}

function pathMatchesPrefix(pathname: string, prefix: string): boolean {
  if (prefix.endsWith('/')) {
    return pathname.startsWith(prefix);
  }
  return pathname === prefix || pathname.startsWith(`${prefix}/`);
}

export function isYouTubeHost(host: string | null | undefined): boolean {
  if (!host) {
    return false;
  }
  const normalized = host.trim().toLowerCase();
  if (!normalized) {
    return false;
  }
  return (
    normalized === 'youtube.com' ||
    normalized.endsWith('.youtube.com') ||
    normalized === 'youtu.be' ||
    normalized.endsWith('.youtu.be')
  );
}

export function extractHostnameFromUrl(rawUrl: string | null | undefined): string | null {
  if (!rawUrl) {
    return null;
  }
  try {
    return new URL(rawUrl).hostname.toLowerCase();
  } catch {
    return null;
  }
}

export function shouldApplyYouTubeAdBlock(
  account: Pick<ChatAccount, 'template' | 'adBlockEnabled'> | null | undefined
): boolean {
  if (!account) {
    return false;
  }
  return supportsYouTubeAdBlock(account.template) && Boolean(account.adBlockEnabled);
}

/**
 * Determines whether a network request inside a YouTube / YouTube Music session should be cancelled.
 * Strictly preserves `googlevideo.com`, `youtubei/v1/*`, `ytimg.com`, and Google OAuth flows.
 */
export function shouldBlockYouTubeAdRequest(
  requestUrl: string,
  contextUrl?: string | null
): boolean {
  if (contextUrl !== undefined && contextUrl !== null) {
    const contextHost = extractHostnameFromUrl(contextUrl);
    if (!isYouTubeHost(contextHost)) {
      return false;
    }
  }

  let parsed: URL;
  try {
    parsed = new URL(requestUrl);
  } catch {
    return false;
  }

  const scheme = parsed.protocol.toLowerCase();
  if (scheme !== 'http:' && scheme !== 'https:') {
    return false;
  }

  const host = parsed.hostname.toLowerCase();
  if (!host) {
    return false;
  }

  // Never block media playback streams, thumbnails, or Google OAuth/account endpoints.
  if (
    hostMatches(host, 'googlevideo.com') ||
    host === 'accounts.google.com' ||
    host === 'accounts.youtube.com' ||
    host === 'consent.google.com' ||
    host === 'consent.youtube.com' ||
    hostMatches(host, 'ytimg.com') ||
    hostMatches(host, 'ggpht.com') ||
    hostMatches(host, 'gstatic.com')
  ) {
    return false;
  }

  for (const suffix of BLOCKED_THIRD_PARTY_HOST_SUFFIXES) {
    if (hostMatches(host, suffix)) {
      return true;
    }
  }

  if (host.startsWith('adservice.google.') || host.includes('.adservice.google.')) {
    return true;
  }

  const pathname = parsed.pathname.toLowerCase();
  if (hostMatches(host, 'youtube.com')) {
    for (const prefix of BLOCKED_YOUTUBE_PATH_PREFIXES) {
      if (pathMatchesPrefix(pathname, prefix)) {
        return true;
      }
    }
  }

  if (hostMatches(host, 'google.com')) {
    for (const prefix of BLOCKED_GOOGLE_PATH_PREFIXES) {
      if (pathMatchesPrefix(pathname, prefix)) {
        return true;
      }
    }
  }

  return false;
}

export function buildSetYouTubeAdBlockEnabledScript(enabled: boolean): string {
  const boolLiteral = enabled ? 'true' : 'false';
  return `(() => {
    if (typeof window.__gvSetYouTubeAdBlockEnabled === 'function') {
      window.__gvYouTubeAdBlockEnabled = ${boolLiteral};
      return window.__gvSetYouTubeAdBlockEnabled(${boolLiteral});
    }
    if (${boolLiteral} || window.__gvYouTubeEnhancerInstalled || '__gvYouTubeAdBlockEnabled' in window) {
      window.__gvYouTubeAdBlockEnabled = ${boolLiteral};
    }
    return { enabled: ${boolLiteral}, initialized: false };
  })();`;
}

/**
 * Lightweight main-world helper script for YouTube & YouTube Music WebContentsViews:
 * cosmetic ad hiding, immediate Skip Ad clicking + bounded ad fast-forward with mute restoration,
 * and YouTube Music background keep-alive ("Still listening?" / "Continue watching?").
 */
export function buildYouTubeEnhancementScript(
  adBlockEnabled: boolean,
  template: ChannelTemplateId
): string {
  const enabledLiteral = adBlockEnabled ? 'true' : 'false';
  const templateLiteral = JSON.stringify(template);
  const cosmeticCssLiteral = JSON.stringify(
    `${YOUTUBE_COSMETIC_AD_SELECTORS.join(',\n')} { display: none !important; }`
  );
  const skipSelectorsLiteral = JSON.stringify(YOUTUBE_SKIP_BUTTON_SELECTORS);

  return `(() => {
    if (window !== window.top || window.opener) return;
    if (window.__gvYouTubeEnhancerInstalled) {
      if (typeof window.__gvSetYouTubeAdBlockEnabled === 'function') {
        window.__gvSetYouTubeAdBlockEnabled(${enabledLiteral});
      }
      return;
    }
    window.__gvYouTubeEnhancerInstalled = true;
    window.__gvYouTubeAdBlockEnabled = ${enabledLiteral};
    window.__gvYouTubeTemplate = ${templateLiteral};

    var STYLE_ID = '__gv-yt-adblock-style';
    var COSMETIC_CSS = ${cosmeticCssLiteral};
    var SKIP_SELECTORS = ${skipSelectorsLiteral};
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
      return /\\b(ad-showing|ad-interrupting)\\b/.test(cls);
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

      var queryScope = (player && typeof player.querySelector === 'function') ? player : document;
      if (queryScope && typeof queryScope.querySelector === 'function') {
        for (var o2 = 0; o2 < OVERLAY_CLOSE_SELECTORS.length; o2++) {
          var activeCloseBtn = queryScope.querySelector(OVERLAY_CLOSE_SELECTORS[o2]);
          if (activeCloseBtn && clickTarget(activeCloseBtn)) {
            break;
          }
        }
      }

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

      if (savedPreAdMuted === null) {
        savedPreAdMuted = Boolean(video.muted);
      }
      try {
        if (!video.muted) {
          video.muted = true;
        }
      } catch (_) {}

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

    function handleIdleContinuePrompt() {
      if (!isYouTubeDomain() || window.__gvMediaBackgroundPaused) return;
      var now = Date.now();
      if (now - lastKeepAliveConfirmAt < 2000) return;
      if (typeof document === 'undefined' || typeof document.querySelectorAll !== 'function') return;

      var ytMusicPrompts = document.querySelectorAll('ytmusic-you-there-renderer');
      for (var i = 0; i < ytMusicPrompts.length; i++) {
        var promptEl = ytMusicPrompts[i];
        if (!isVisibleNode(promptEl)) continue;
        var confirmBtn = promptEl.querySelector
          ? promptEl.querySelector('#confirm-button button, #confirm-button, yt-button-renderer button, button')
          : null;
        if (confirmBtn && clickTarget(confirmBtn)) {
          lastKeepAliveConfirmAt = now;
          keepAliveConfirmsCount += 1;
          resumeMediaAfterIdleConfirm();
          return;
        }
      }

      var dialogs = document.querySelectorAll('yt-confirm-dialog-renderer');
      for (var j = 0; j < dialogs.length; j++) {
        var dlg = dialogs[j];
        if (!isVisibleNode(dlg)) continue;
        var text = String(dlg.textContent || '').replace(/\\s+/g, ' ').trim();
        if (!text || DESTRUCTIVE_DIALOG_REGEX.test(text) || !CONTINUE_PROMPT_REGEX.test(text)) {
          continue;
        }
        var dlgConfirm = dlg.querySelector
          ? dlg.querySelector('#confirm-button button, #confirm-button, yt-button-renderer#confirm-button button')
          : null;
        if (dlgConfirm && clickTarget(dlgConfirm)) {
          lastKeepAliveConfirmAt = now;
          keepAliveConfirmsCount += 1;
          resumeMediaAfterIdleConfirm();
          return;
        }
      }
    }

    function refreshYouTubeActivityTimestamp() {
      if (!isYouTubeDomain() || window.__gvMediaBackgroundPaused) return;
      var host = String((window.location && window.location.hostname) || '').toLowerCase();
      var media = findPrimaryVideo() || (typeof document.querySelector === 'function' ? document.querySelector('audio') : null);
      if (host === 'music.youtube.com' || (media && !media.paused)) {
        try {
          window._lact = Date.now();
        } catch (_) {}
      }
    }

    function attachTargetedObservers() {
      if (typeof MutationObserver !== 'function' || !isYouTubeDomain()) return;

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
  })();`;
}
