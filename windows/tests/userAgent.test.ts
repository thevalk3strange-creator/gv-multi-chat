import { describe, expect, it } from 'vitest';
import {
  applyDesktopChromeHeaders,
  buildDesktopChromeClientHints,
  buildDesktopChromeUserAgent
} from '../src/shared/userAgent';

describe('buildDesktopChromeUserAgent & Client Hints', () => {
  it('generates clean Chrome desktop UA without Electron or app tokens', () => {
    const winUa = buildDesktopChromeUserAgent('134.0.6998.89', 'win32');
    expect(winUa).toBe(
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.6998.89 Safari/537.36'
    );
    expect(winUa).not.toContain('Electron');
    expect(winUa).not.toContain('GVMultiChat');

    const macUa = buildDesktopChromeUserAgent('134.0.6998.89', 'darwin');
    expect(macUa).toContain('Macintosh; Intel Mac OS X 10_15_7');
    expect(macUa).toContain('Chrome/134.0.6998.89');

    const fallback = buildDesktopChromeUserAgent('invalid', 'win32');
    expect(fallback).toContain('Chrome/134.0.0.0');
  });

  it('builds matching Sec-CH-UA Client Hints and synchronizes outgoing headers without duplicates', () => {
    const ua = buildDesktopChromeUserAgent('134.0.6998.89', 'win32');
    const hints = buildDesktopChromeClientHints('134.0.6998.89', 'win32');

    expect(hints.secChUa).toBe('"Chromium";v="134", "Google Chrome";v="134", "Not-A.Brand";v="99"');
    expect(hints.secChUaFullVersionList).toBe(
      '"Chromium";v="134.0.6998.89", "Google Chrome";v="134.0.6998.89", "Not-A.Brand";v="99.0.0.0"'
    );
    expect(hints.secChUaFullVersion).toBe('"134.0.6998.89"');
    expect(hints.secChUaMobile).toBe('?0');
    expect(hints.secChUaPlatform).toBe('"Windows"');

    const syncedHttps = applyDesktopChromeHeaders(
      {
        'user-agent': 'Electron/45.8.1',
        'sec-ch-ua': '"Not_A Brand";v="8", "Chromium";v="134"',
        'sec-ch-ua-full-version-list': '"Chromium";v="134.0.6998.89"',
        'sec-ch-ua-platform': '"Windows"'
      },
      'https://www.instagram.com/api/v1/web/accounts/send_two_factor_login_sms/',
      ua,
      hints
    );

    expect(syncedHttps['User-Agent']).toBe(ua);
    expect(syncedHttps['user-agent']).toBeUndefined();
    expect(syncedHttps['Sec-CH-UA']).toBe(hints.secChUa);
    expect(syncedHttps['sec-ch-ua']).toBeUndefined();
    expect(syncedHttps['Sec-CH-UA-Mobile']).toBe('?0');
    expect(syncedHttps['Sec-CH-UA-Platform']).toBe('"Windows"');
    expect(syncedHttps['Sec-CH-UA-Full-Version-List']).toBe(hints.secChUaFullVersionList);
    expect(syncedHttps['Sec-CH-UA-Full-Version']).toBeUndefined();

    // Unsolicited high-entropy headers are NOT added when absent
    const syncedMinimal = applyDesktopChromeHeaders(
      {},
      'https://www.instagram.com/accounts/login/',
      ua,
      hints
    );
    expect(syncedMinimal['Sec-CH-UA']).toBe(hints.secChUa);
    expect(syncedMinimal['Sec-CH-UA-Full-Version-List']).toBeUndefined();
    expect(syncedMinimal['Sec-CH-UA-Full-Version']).toBeUndefined();
  });
});
