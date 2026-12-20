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

export function isAuthEndpoint(url: URL): boolean {
  const host = url.hostname.toLowerCase();
  if (GENERAL_AUTH_HOSTS.has(host)) {
    return true;
  }

  const path = url.pathname.toLowerCase();

  // Google OAuth / reCAPTCHA / account verification paths
  if (host === 'www.google.com' || host === 'google.com') {
    if (
      path === '/accounts' ||
      path.startsWith('/accounts/') ||
      path === '/signin' ||
      path.startsWith('/signin/') ||
      path === '/recaptcha' ||
      path.startsWith('/recaptcha/') ||
      path === '/o/oauth2' ||
      path.startsWith('/o/oauth2/')
    ) {
      return true;
    }
  }

  // Facebook OAuth & login dialogs used by Messenger / Pancake / Instagram
  if (host === 'www.facebook.com' || host === 'facebook.com') {
    if (path.startsWith('/login') || path.includes('/dialog/oauth')) {
      return true;
    }
  }

  // TikTok passport / login endpoints
  if (host === 'www.tiktok.com' || host === 'tiktok.com') {
    if (path.startsWith('/passport') || path.startsWith('/login') || path.startsWith('/auth')) {
      return true;
    }
  }

  // Lark / Feishu passport endpoints
  if (host.endsWith('.larksuite.com') || host === 'larksuite.com') {
    if (path.startsWith('/accounts') || path.includes('/passport')) {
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

  const template = getChannelTemplate(account.template);
  return template.allowedHostSuffixes.some((suffix) => hostMatches(lowerHost, suffix.toLowerCase()));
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
