import { describe, expect, it } from 'vitest';
import { buildDesktopChromeUserAgent } from '../src/shared/userAgent';

describe('buildDesktopChromeUserAgent', () => {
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
});
