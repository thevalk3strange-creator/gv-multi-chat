import { getChannelTemplate, normalizeAccountUrl } from './channels';
import type { ChatAccount } from './types';

export type NavigationRoute =
  | 'allowInApp'
  | 'openPopup'
  | 'openExternalBrowser'
  | 'block';

const EXTERNAL_SCHEMES = new Set([
  'mailto:',
  'tel:',
  'sms:',
  'facetime:',
  'facetime-audio:'
]);

const SAFE_WEB_SCHEMES = new Set(['http:', 'https:']);
const SAFE_EMBEDDED_SCHEMES = new Set(['blob:', 'data:']);

/**
 * Marketing/corporate subdomains excluded from channel-family suffix matching (e.g. `meta.com`)
 * so promotional links still open in the user's external browser.
 */
const NON_APP_MARKETING_HOSTS = new Set(['about.meta.com', 'store.meta.com']);

const GENERAL_AUTH_HOSTS = new Set([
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
  'login.facebook.com',
  'm.facebook.com',
  'mbasic.facebook.com',
  'web.facebook.com',
  'accountscenter.facebook.com',
  'accounts.instagram.com',
  'accountscenter.instagram.com',
  'auth.meta.com',
  'accounts.meta.com',
  'login.meta.com',
  'accountscenter.meta.com',
  'auth.muse.ai',
  'www.fbsbx.com',
  'fbsbx.com',
  'connect.facebook.net',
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
  'auth.lazada.vn'
]);

function hostMatches(host: string, suffix: string): boolean {
  return host === suffix || host.endsWith(`.${suffix}`);
}

function pathHasSegmentPrefix(path: string, prefix: string): boolean {
  return path === prefix || path.startsWith(`${prefix}/`);
}

export function isAuthEndpoint(url: URL): boolean {
  const host = url.hostname.toLowerCase();
  if (GENERAL_AUTH_HOSTS.has(host) || hostMatches(host, 'fbsbx.com')) {
    return true;
  }

  const path = url.pathname.toLowerCase();

  // Google OAuth / reCAPTCHA / account verification paths
  if (host === 'www.google.com' || host === 'google.com') {
    if (
      pathHasSegmentPrefix(path, '/accounts') ||
      pathHasSegmentPrefix(path, '/signin') ||
      pathHasSegmentPrefix(path, '/recaptcha') ||
      pathHasSegmentPrefix(path, '/o/oauth2')
    ) {
      return true;
    }
  }

  // Facebook OAuth, OIDC, login, 2FA, checkpoint, consent, and FXCAL paths
  if (host === 'www.facebook.com' || host === 'facebook.com' || host === 'l.facebook.com') {
    if (
      pathHasSegmentPrefix(path, '/login') ||
      path === '/login.php' ||
      pathHasSegmentPrefix(path, '/aymh') ||
      pathHasSegmentPrefix(path, '/oidc') ||
      pathHasSegmentPrefix(path, '/oauth') ||
      pathHasSegmentPrefix(path, '/checkpoint') ||
      pathHasSegmentPrefix(path, '/two_step_verification') ||
      pathHasSegmentPrefix(path, '/two_factor') ||
      pathHasSegmentPrefix(path, '/auth_platform') ||
      pathHasSegmentPrefix(path, '/privacy/consent') ||
      pathHasSegmentPrefix(path, '/fxcal') ||
      path === '/confirmemail.php' ||
      pathHasSegmentPrefix(path, '/recover') ||
      path.includes('/dialog/oauth')
    ) {
      return true;
    }
  }

  // Instagram login, Facebook OIDC callback (signupviafb), FXCAL, challenge, checkpoint, and 2FA/SMS paths
  if (hostMatches(host, 'instagram.com')) {
    if (
      pathHasSegmentPrefix(path, '/accounts/login') ||
      pathHasSegmentPrefix(path, '/aymh') ||
      pathHasSegmentPrefix(path, '/accounts/signupviafb') ||
      pathHasSegmentPrefix(path, '/accounts/fbsignup') ||
      pathHasSegmentPrefix(path, '/accounts/emailsignup') ||
      pathHasSegmentPrefix(path, '/accounts/onetap') ||
      pathHasSegmentPrefix(path, '/accounts/profile_selection') ||
      pathHasSegmentPrefix(path, '/accounts/password') ||
      pathHasSegmentPrefix(path, '/accounts/confirm_phone') ||
      pathHasSegmentPrefix(path, '/accounts/confirm_email') ||
      pathHasSegmentPrefix(path, '/accounts/send_two_factor_login_sms') ||
      pathHasSegmentPrefix(path, '/accounts/suspended') ||
      pathHasSegmentPrefix(path, '/accounts/access_tool') ||
      pathHasSegmentPrefix(path, '/accounts/disambiguation') ||
      pathHasSegmentPrefix(path, '/auth_platform') ||
      pathHasSegmentPrefix(path, '/fxcal') ||
      pathHasSegmentPrefix(path, '/challenge') ||
      pathHasSegmentPrefix(path, '/checkpoint') ||
      pathHasSegmentPrefix(path, '/consent') ||
      pathHasSegmentPrefix(path, '/verify') ||
      pathHasSegmentPrefix(path, '/security_code') ||
      pathHasSegmentPrefix(path, '/two_factor') ||
      pathHasSegmentPrefix(path, '/two_step_verification') ||
      pathHasSegmentPrefix(path, '/oidc') ||
      pathHasSegmentPrefix(path, '/oauth')
    ) {
      return true;
    }
  }

  // Meta auth / SSO / 2FA / checkpoint paths on meta.com subdomains (excluding marketing hosts)
  if (hostMatches(host, 'meta.com') && !NON_APP_MARKETING_HOSTS.has(host)) {
    if (
      pathHasSegmentPrefix(path, '/auth') ||
      pathHasSegmentPrefix(path, '/aymh') ||
      pathHasSegmentPrefix(path, '/login') ||
      pathHasSegmentPrefix(path, '/accounts') ||
      pathHasSegmentPrefix(path, '/oidc') ||
      pathHasSegmentPrefix(path, '/oauth') ||
      pathHasSegmentPrefix(path, '/two_factor') ||
      pathHasSegmentPrefix(path, '/two_step_verification') ||
      pathHasSegmentPrefix(path, '/checkpoint') ||
      pathHasSegmentPrefix(path, '/challenge') ||
      pathHasSegmentPrefix(path, '/consent') ||
      pathHasSegmentPrefix(path, '/verify')
    ) {
      return true;
    }
  }

  // Muse (Meta Personal AI Agent) auth, AYMH redirect cycle, OAuth/OIDC, 2FA, and checkpoint paths
  if (hostMatches(host, 'muse.ai')) {
    if (
      pathHasSegmentPrefix(path, '/aymh') ||
      pathHasSegmentPrefix(path, '/login') ||
      pathHasSegmentPrefix(path, '/auth') ||
      pathHasSegmentPrefix(path, '/oauth') ||
      pathHasSegmentPrefix(path, '/oidc') ||
      pathHasSegmentPrefix(path, '/two_factor') ||
      pathHasSegmentPrefix(path, '/two_step_verification') ||
      pathHasSegmentPrefix(path, '/checkpoint') ||
      pathHasSegmentPrefix(path, '/challenge') ||
      pathHasSegmentPrefix(path, '/consent') ||
      pathHasSegmentPrefix(path, '/verify')
    ) {
      return true;
    }
  }

  // TikTok passport / OAuth endpoints
  if (hostMatches(host, 'tiktok.com') || hostMatches(host, 'tiktokv.com')) {
    if (
      pathHasSegmentPrefix(path, '/passport') ||
      pathHasSegmentPrefix(path, '/login') ||
      pathHasSegmentPrefix(path, '/v2/auth') ||
      pathHasSegmentPrefix(path, '/auth') ||
      pathHasSegmentPrefix(path, '/account/login') ||
      pathHasSegmentPrefix(path, '/account/oauth')
    ) {
      return true;
    }
  }

  // Lark / Feishu passport endpoints
  if (host.endsWith('.larksuite.com') || host === 'larksuite.com') {
    if (pathHasSegmentPrefix(path, '/accounts') || path.includes('/passport')) {
      return true;
    }
  }

  // SoundCloud native & OAuth sign-in endpoints
  if (hostMatches(host, 'soundcloud.com')) {
    if (
      path.startsWith('/signin') ||
      path.startsWith('/connect') ||
      path.startsWith('/authorize') ||
      path.startsWith('/login')
    ) {
      return true;
    }
  }

  return false;
}

export function isInChannelFamily(host: string, account: ChatAccount): boolean {
  const lowerHost = host.toLowerCase();
  const accountUrl = normalizeAccountUrl(account.urlString);
  if (accountUrl && hostMatches(lowerHost, accountUrl.hostname.toLowerCase())) {
    return true;
  }

  if (NON_APP_MARKETING_HOSTS.has(lowerHost)) {
    return false;
  }

  const template = getChannelTemplate(account.template);
  return template.allowedHostSuffixes.some((suffix) => hostMatches(lowerHost, suffix.toLowerCase()));
}

export function isAuthUrl(rawUrl: string | null | undefined): boolean {
  if (!rawUrl) {
    return false;
  }
  try {
    const parsed = new URL(rawUrl);
    if (!SAFE_WEB_SCHEMES.has(parsed.protocol.toLowerCase()) || !parsed.hostname) {
      return false;
    }
    return isAuthEndpoint(parsed);
  } catch {
    return false;
  }
}

export function isTrustedChannelOrigin(rawUrl: string | null | undefined, account: ChatAccount): boolean {
  if (!rawUrl) {
    return false;
  }
  try {
    const parsed = new URL(rawUrl);
    if (!SAFE_WEB_SCHEMES.has(parsed.protocol.toLowerCase()) || !parsed.hostname) {
      return false;
    }
    return isInChannelFamily(parsed.hostname, account);
  } catch {
    return false;
  }
}

/**
 * Allows Storage Access API (`storage-access` / `top-level-storage-access`) for trusted channel-family
 * origins as well as known first-party/SSO auth origins (Meta, Facebook, Instagram, fbsbx, Google, etc.)
 * while denying arbitrary third-party trackers.
 */
export function isStorageAccessAllowedOrigin(
  rawUrl: string | null | undefined,
  account: ChatAccount
): boolean {
  if (!rawUrl) {
    return false;
  }
  try {
    const parsed = new URL(rawUrl);
    if (!SAFE_WEB_SCHEMES.has(parsed.protocol.toLowerCase()) || !parsed.hostname) {
      return false;
    }
    const host = parsed.hostname.toLowerCase();
    if (isInChannelFamily(host, account)) {
      return true;
    }
    if (GENERAL_AUTH_HOSTS.has(host) || hostMatches(host, 'fbsbx.com')) {
      return true;
    }
    return isAuthEndpoint(parsed);
  } catch {
    return false;
  }
}

/**
 * Determines whether the parent WebContentsView should reload/return to its channel URL after an OAuth
 * popup closes (e.g., when COOP severed `window.opener` or Meta OIDC completed inside the popup).
 */
export function shouldReloadParentAfterPopupDismiss(options: {
  parentUrl: string | null | undefined;
  popupVisitedAuthFlow: boolean;
  popupLastUrl: string | null | undefined;
  account: ChatAccount;
}): boolean {
  const { parentUrl, popupVisitedAuthFlow, popupLastUrl, account } = options;
  if (!popupVisitedAuthFlow || !parentUrl) {
    return false;
  }
  if (isAuthUrl(parentUrl)) {
    return true;
  }
  let parsedParent: URL;
  try {
    parsedParent = new URL(parentUrl);
  } catch {
    return false;
  }
  const parentHost = parsedParent.hostname.toLowerCase();
  if (!parentHost) {
    return false;
  }
  const parentPath = parsedParent.pathname.toLowerCase();
  const isRootEntryPath = parentPath === '' || parentPath === '/';
  const isMetaOrSocialRootEntry =
    isRootEntryPath &&
    (hostMatches(parentHost, 'instagram.com') ||
      hostMatches(parentHost, 'facebook.com') ||
      hostMatches(parentHost, 'threads.net') ||
      hostMatches(parentHost, 'threads.com') ||
      hostMatches(parentHost, 'muse.ai') ||
      hostMatches(parentHost, 'tiktok.com'));

  if (!isMetaOrSocialRootEntry || !popupLastUrl) {
    return false;
  }
  return isTrustedChannelOrigin(popupLastUrl, account);
}

export function isSafeExternalUrl(rawUrl: string): boolean {
  try {
    const parsed = new URL(rawUrl);
    const protocol = parsed.protocol.toLowerCase();
    if (SAFE_WEB_SCHEMES.has(protocol)) {
      return Boolean(parsed.hostname);
    }
    return EXTERNAL_SCHEMES.has(protocol);
  } catch {
    return false;
  }
}

/**
 * Classifies top-level navigations and `window.open` / `target="_blank"` requests inside a channel WebContentsView.
 */
export function routeNavigation(
  rawUrl: string,
  account: ChatAccount,
  options: { isNewWindow: boolean; isMainFrame?: boolean }
): NavigationRoute {
  const { isNewWindow, isMainFrame = true } = options;
  const trimmed = rawUrl.trim();
  const lower = trimmed.toLowerCase();

  if (lower === 'about:blank' || lower === '') {
    return isNewWindow ? 'openPopup' : 'allowInApp';
  }
  if (lower === 'about:srcdoc') {
    return !isMainFrame && !isNewWindow ? 'allowInApp' : 'block';
  }

  let parsed: URL;
  try {
    parsed = new URL(trimmed);
  } catch {
    return 'block';
  }

  const scheme = parsed.protocol.toLowerCase();
  if (EXTERNAL_SCHEMES.has(scheme)) {
    return isMainFrame || isNewWindow ? 'openExternalBrowser' : 'block';
  }

  if (!isMainFrame && !isNewWindow && SAFE_EMBEDDED_SCHEMES.has(scheme)) {
    return 'allowInApp';
  }

  if (!SAFE_WEB_SCHEMES.has(scheme) || !parsed.hostname) {
    return 'block';
  }

  const host = parsed.hostname.toLowerCase();
  const auth = isAuthEndpoint(parsed);
  const channelFamily = isInChannelFamily(host, account);

  if (isNewWindow) {
    return auth || channelFamily ? 'openPopup' : 'openExternalBrowser';
  }

  return 'allowInApp';
}

/**
 * Routes navigations inside an OAuth popup window so only auth/channel-family flows stay inside the popup
 * while unrelated web links open in the user's default browser.
 */
export function routeInPopup(
  rawUrl: string,
  account: ChatAccount,
  isMainFrame = true
): NavigationRoute {
  const trimmed = rawUrl.trim();
  const lower = trimmed.toLowerCase();

  if (lower === 'about:blank' || (!isMainFrame && lower === 'about:srcdoc')) {
    return 'allowInApp';
  }

  let parsed: URL;
  try {
    parsed = new URL(trimmed);
  } catch {
    return 'block';
  }

  const scheme = parsed.protocol.toLowerCase();
  if (EXTERNAL_SCHEMES.has(scheme)) {
    return isMainFrame ? 'openExternalBrowser' : 'block';
  }

  if (!isMainFrame && SAFE_EMBEDDED_SCHEMES.has(scheme)) {
    return 'allowInApp';
  }

  if (!SAFE_WEB_SCHEMES.has(scheme) || !parsed.hostname) {
    return 'block';
  }

  if (isAuthEndpoint(parsed) || isInChannelFamily(parsed.hostname.toLowerCase(), account)) {
    return 'allowInApp';
  }

  return isMainFrame ? 'openExternalBrowser' : 'allowInApp';
}
