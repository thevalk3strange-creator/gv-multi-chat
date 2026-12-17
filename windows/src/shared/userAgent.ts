/**
 * Builds a clean standard Chrome desktop User-Agent string matching Electron's embedded Chromium version,
 * stripping `Electron/...` and app name tokens so Google, Facebook, and TikTok treat it as modern Chromium desktop.
 */
export function buildDesktopChromeUserAgent(
  chromeVersion: string | undefined,
  platform: NodeJS.Platform = process.platform
): string {
  const safeVersion =
    chromeVersion && /^\d+\.\d+\.\d+\.\d+$/.test(chromeVersion.trim())
      ? chromeVersion.trim()
      : '134.0.0.0';

  if (platform === 'darwin') {
    return `Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/${safeVersion} Safari/537.36`;
  }
  if (platform === 'linux') {
    return `Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/${safeVersion} Safari/537.36`;
  }
  return `Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/${safeVersion} Safari/537.36`;
}
