export interface ParsedChromeVersion {
  full: string;
  major: string;
}

export interface DesktopChromeClientHints {
  secChUa: string;
  secChUaFullVersionList: string;
  secChUaFullVersion: string;
  secChUaMobile: string;
  secChUaPlatform: string;
}

export function parseChromeVersion(chromeVersion: string | undefined): ParsedChromeVersion {
  const full =
    chromeVersion && /^\d+\.\d+\.\d+\.\d+$/.test(chromeVersion.trim())
      ? chromeVersion.trim()
      : '134.0.0.0';
  const major = full.split('.')[0] || '134';
  return { full, major };
}

/**
 * Builds a clean standard Chrome desktop User-Agent string matching Electron's embedded Chromium version,
 * stripping `Electron/...` and app name tokens so Google, Facebook, Instagram, and TikTok treat it as modern Chromium desktop.
 */
export function buildDesktopChromeUserAgent(
  chromeVersion: string | undefined,
  platform: NodeJS.Platform = process.platform
): string {
  const { full } = parseChromeVersion(chromeVersion);

  if (platform === 'darwin') {
    return `Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/${full} Safari/537.36`;
  }
  if (platform === 'linux') {
    return `Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/${full} Safari/537.36`;
  }
  return `Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/${full} Safari/537.36`;
}

/**
 * Builds `Sec-CH-UA*` Client Hints aligned with `buildDesktopChromeUserAgent` so Meta/Instagram/Google
 * never observe a mismatch between `User-Agent` (`Chrome/<ver>`) and Electron's default Client Hints.
 */
export function buildDesktopChromeClientHints(
  chromeVersion: string | undefined,
  platform: NodeJS.Platform = process.platform
): DesktopChromeClientHints {
  const { full, major } = parseChromeVersion(chromeVersion);
  const secChUaPlatform =
    platform === 'darwin' ? '"macOS"' : platform === 'linux' ? '"Linux"' : '"Windows"';

  return {
    secChUa: `"Chromium";v="${major}", "Google Chrome";v="${major}", "Not-A.Brand";v="99"`,
    secChUaFullVersionList: `"Chromium";v="${full}", "Google Chrome";v="${full}", "Not-A.Brand";v="99.0.0.0"`,
    secChUaFullVersion: `"${full}"`,
    secChUaMobile: '?0',
    secChUaPlatform
  };
}

function deleteHeaderCaseInsensitive(headers: Record<string, string>, lowerTarget: string): boolean {
  let existed = false;
  for (const key of Object.keys(headers)) {
    if (key.toLowerCase() === lowerTarget) {
      delete headers[key];
      existed = true;
    }
  }
  return existed;
}

/**
 * Normalizes outgoing HTTP `User-Agent` and `Sec-CH-UA*` Client Hints headers on Chromium/Electron requests.
 * Low-entropy hints (`Sec-CH-UA`, `Sec-CH-UA-Mobile`, `Sec-CH-UA-Platform`) are synced on HTTPS or whenever
 * Client Hints are already present; high-entropy version hints are synced only when already requested by the server.
 */
export function applyDesktopChromeHeaders(
  requestHeaders: Record<string, string>,
  requestUrl: string,
  userAgent: string,
  clientHints: DesktopChromeClientHints
): Record<string, string> {
  const headers: Record<string, string> = { ...requestHeaders };

  deleteHeaderCaseInsensitive(headers, 'user-agent');
  headers['User-Agent'] = userAgent;

  const isHttps = requestUrl.trim().toLowerCase().startsWith('https://');
  const hadSecChUa = deleteHeaderCaseInsensitive(headers, 'sec-ch-ua');
  const hadSecChUaMobile = deleteHeaderCaseInsensitive(headers, 'sec-ch-ua-mobile');
  const hadSecChUaPlatform = deleteHeaderCaseInsensitive(headers, 'sec-ch-ua-platform');
  const hadFullVersionList = deleteHeaderCaseInsensitive(headers, 'sec-ch-ua-full-version-list');
  const hadFullVersion = deleteHeaderCaseInsensitive(headers, 'sec-ch-ua-full-version');

  if (isHttps || hadSecChUa || hadSecChUaMobile || hadSecChUaPlatform) {
    headers['Sec-CH-UA'] = clientHints.secChUa;
    headers['Sec-CH-UA-Mobile'] = clientHints.secChUaMobile;
    headers['Sec-CH-UA-Platform'] = clientHints.secChUaPlatform;
  }

  if (hadFullVersionList) {
    headers['Sec-CH-UA-Full-Version-List'] = clientHints.secChUaFullVersionList;
  }

  if (hadFullVersion) {
    headers['Sec-CH-UA-Full-Version'] = clientHints.secChUaFullVersion;
  }

  return headers;
}
