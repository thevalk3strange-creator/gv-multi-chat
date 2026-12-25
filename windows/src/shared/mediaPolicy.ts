import { normalizeAccountUrl } from './channels';
import type { ChatAccount } from './types';

export type BackgroundAudioAccountLike = Pick<ChatAccount, 'allowBackgroundAudio'> &
  Pick<Partial<ChatAccount>, 'template' | 'urlString'>;

export interface BackgroundMediaPauseInput {
  account: Pick<ChatAccount, 'id' | 'allowBackgroundAudio'> &
    Pick<Partial<ChatAccount>, 'template' | 'urlString'>;
  activeAccountId: string | null;
  autoPauseInactiveMedia: boolean;
  isWindowHiddenOrMinimized?: boolean;
  currentUrl?: string | null;
}

/**
 * Returns true if the given host belongs to SoundCloud (`soundcloud.com` or any subdomain).
 */
export function isSoundCloudHost(host: string | null | undefined): boolean {
  if (!host) {
    return false;
  }
  const normalized = host.trim().toLowerCase();
  if (!normalized) {
    return false;
  }
  return normalized === 'soundcloud.com' || normalized.endsWith('.soundcloud.com');
}

/**
 * Returns true when an account is SoundCloud via template, configured URL, or live navigated URL.
 */
export function isSoundCloudAccount(
  account: Pick<Partial<ChatAccount>, 'template' | 'urlString'>,
  currentUrl?: string | null
): boolean {
  if (account.template === 'soundcloud') {
    return true;
  }
  if (account.urlString) {
    const parsedAccountUrl = normalizeAccountUrl(account.urlString);
    if (parsedAccountUrl && isSoundCloudHost(parsedAccountUrl.hostname)) {
      return true;
    }
  }
  if (currentUrl) {
    const parsedCurrentUrl = normalizeAccountUrl(currentUrl);
    if (parsedCurrentUrl && isSoundCloudHost(parsedCurrentUrl.hostname)) {
      return true;
    }
  }
  return false;
}

/**
 * Whether background audio playback is permitted for this account.
 * Always permits SoundCloud (including legacy accounts or custom SoundCloud tabs)
 * as well as any account with `allowBackgroundAudio === true`.
 */
export function allowsBackgroundAudioForAccount(
  account: BackgroundAudioAccountLike,
  currentUrl?: string | null
): boolean {
  return Boolean(account.allowBackgroundAudio) || isSoundCloudAccount(account, currentUrl);
}

/**
 * Whether the Page Visibility API should keep reporting `visible` while this tab is hidden
 * so music streaming players like SoundCloud do not pause or throttle playback when switching tabs.
 */
export function shouldKeepPageVisibleForAccount(
  account: BackgroundAudioAccountLike,
  currentUrl?: string | null
): boolean {
  return allowsBackgroundAudioForAccount(account, currentUrl);
}

/**
 * Whether Chromium background throttling should be disabled for this account's WebContentsView
 * so background audio streaming and track transitions never stall while hidden.
 */
export function shouldDisableBackgroundThrottling(
  account: BackgroundAudioAccountLike,
  currentUrl?: string | null
): boolean {
  return allowsBackgroundAudioForAccount(account, currentUrl);
}

/**
 * Determines whether an account's WebContentsView should currently pause/mute audio/video playback.
 * Never suspends the WebContents itself so background chat Desktop Notifications stay live.
 */
export function shouldPauseAccountMedia(input: BackgroundMediaPauseInput): boolean {
  if (!input.autoPauseInactiveMedia) {
    return false;
  }
  if (allowsBackgroundAudioForAccount(input.account, input.currentUrl)) {
    return false;
  }
  if (input.isWindowHiddenOrMinimized) {
    return true;
  }
  return input.account.id !== input.activeAccountId;
}

const MEDIA_AUTH_CONTEXT_GUARD_JS = `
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
          'auth.lazada.vn': true
        };
        if (authExactHosts[host] || host.slice(-10) === '.fbsbx.com') {
          return true;
        }
        if ((host === 'www.google.com' || host === 'google.com') &&
            /^\\/(accounts|signin|recaptcha|o\\/oauth2)(\\/|$)/.test(path)) {
          return true;
        }
        if (host === 'facebook.com' || host.slice(-13) === '.facebook.com') {
          if (/^\\/(login(\\.php)?|oidc|oauth|checkpoint|two_step_verification|two_factor|auth_platform|privacy\\/consent|fxcal|confirmemail\\.php|recover)(\\/|$)/.test(path) ||
              path.indexOf('/dialog/oauth') !== -1) {
            return true;
          }
          if (typeof document !== 'undefined' && typeof document.cookie === 'string' &&
              !/(?:^|;\\s*)c_user=\\d+/.test(document.cookie) &&
              !/^\\/messages(\\/|$)/.test(path)) {
            return true;
          }
        }
        if (host === 'instagram.com' || host.slice(-14) === '.instagram.com') {
          if (/^\\/(accounts\\/(login|signupviafb|fbsignup|emailsignup|onetap|password|profile_selection|confirm_phone|confirm_email|send_two_factor_login_sms|suspended|access_tool|disambiguation)|auth_platform|oidc|oauth|fxcal|challenge|checkpoint|consent|verify|security_code|two_factor|two_step_verification)(\\/|$)/.test(path)) {
            return true;
          }
          if (typeof document !== 'undefined' && typeof document.cookie === 'string' &&
              !/(?:^|;\\s*)ds_user_id=\\d+/.test(document.cookie) &&
              !/^\\/direct(\\/|$)/.test(path)) {
            return true;
          }
        }
        if ((host === 'meta.com' || host.slice(-9) === '.meta.com') &&
            host !== 'about.meta.com' && host !== 'store.meta.com' &&
            /^\\/(auth|login|accounts|oidc|oauth|two_factor|two_step_verification|checkpoint|challenge|consent|verify)(\\/|$)/.test(path)) {
          return true;
        }
        if ((host === 'threads.net' || host.slice(-12) === '.threads.net' ||
             host === 'threads.com' || host.slice(-12) === '.threads.com') &&
            /^\\/(login|accounts\\/login|oidc|oauth|fxcal|challenge|checkpoint|auth_platform)(\\/|$)/.test(path)) {
          return true;
        }
        if ((host === 'tiktok.com' || host.slice(-11) === '.tiktok.com' ||
             host === 'tiktokv.com' || host.slice(-12) === '.tiktokv.com') &&
            /^\\/(passport|login|v2\\/auth|auth|account\\/login|account\\/oauth)(\\/|$)/.test(path)) {
          return true;
        }
        return false;
      } catch (_) {
        return false;
      }
    }
`;

/**
 * Generates idempotent JS to toggle the Page Visibility keep-visible guard in a channel WebContents.
 * Strictly skips auth/login/2FA/captcha contexts so \`window.__gvKeepPageVisible\` never leaks
 * into Instagram/Meta/Google verification pages.
 */
export function buildKeepPageVisibleScript(keepVisible: boolean): string {
  const boolLiteral = keepVisible ? 'true' : 'false';
  return `(() => {
    ${MEDIA_AUTH_CONTEXT_GUARD_JS}
    var keep = ${boolLiteral};
    if (isAuthOrLoginContext()) {
      return { keepPageVisible: keep };
    }
    if (typeof window.__gvSetKeepPageVisible === 'function') {
      return window.__gvSetKeepPageVisible(keep);
    }
    if (keep || '__gvKeepPageVisible' in window) {
      window.__gvKeepPageVisible = keep;
    }
    return { keepPageVisible: keep };
  })();`;
}

/**
 * Generates idempotent JS evaluated in each frame of a channel WebContents to pause/unblock
 * HTML5 \`<video>\`/\`<audio>\` elements (including open Shadow DOMs) and Web Audio contexts.
 * Strictly skips auth/login/2FA/captcha contexts so \`window.__gvMediaBackgroundPaused\` never
 * leaks into Instagram/Meta/Google verification pages.
 */
export function buildBackgroundMediaPauseScript(paused: boolean): string {
  const boolLiteral = paused ? 'true' : 'false';
  return `(() => {
    ${MEDIA_AUTH_CONTEXT_GUARD_JS}
    var shouldPause = ${boolLiteral};
    if (isAuthOrLoginContext()) {
      return { paused: shouldPause, mediaCount: 0, pausedCount: 0, suspendedContextsCount: 0 };
    }
    if (typeof window.__gvSetBackgroundMediaPaused === 'function') {
      return window.__gvSetBackgroundMediaPaused(shouldPause);
    }
    if (shouldPause || '__gvMediaBackgroundPaused' in window) {
      window.__gvMediaBackgroundPaused = shouldPause;
    }
    var pausedCount = 0;
    var mediaCount = 0;
    function pauseInRoot(root) {
      if (!root || typeof root.querySelectorAll !== 'function') return;
      var media = root.querySelectorAll('video, audio');
      for (var i = 0; i < media.length; i++) {
        mediaCount += 1;
        try {
          if (!media[i].paused) {
            media[i].pause();
            pausedCount += 1;
          }
        } catch (_) {}
      }
      var all = root.querySelectorAll('*');
      for (var j = 0; j < all.length; j++) {
        if (all[j].shadowRoot) {
          pauseInRoot(all[j].shadowRoot);
        }
      }
    }
    if (shouldPause && typeof document !== 'undefined') {
      pauseInRoot(document);
    }
    return { paused: shouldPause, mediaCount: mediaCount, pausedCount: pausedCount, suspendedContextsCount: 0 };
  })();`;
}
