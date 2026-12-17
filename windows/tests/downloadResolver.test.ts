import path from 'node:path';
import { describe, expect, it } from 'vitest';
import { sanitizeDownloadFilename, uniqueDownloadPath } from '../src/shared/downloadResolver';

describe('DownloadPathResolver', () => {
  it('sanitizes traversal paths and invalid filename characters', () => {
    expect(sanitizeDownloadFilename('../../evil.exe')).toBe('evil.exe');
    expect(sanitizeDownloadFilename('C:\\temp\\invoice:2026?.pdf')).toBe('invoice_2026_.pdf');
    expect(sanitizeDownloadFilename('..')).toBe('download');
    expect(sanitizeDownloadFilename('   ')).toBe('download');
  });

  it('generates non-overwriting destination paths across disk and reserved sets', () => {
    const dir = path.join('/tmp', 'downloads');
    const existing = new Set<string>([
      path.join(dir, 'report.pdf'),
      path.join(dir, 'report (1).pdf')
    ]);
    const reserved = new Set<string>([path.join(dir, 'report (2).pdf')]);

    const resolved = uniqueDownloadPath(dir, 'report.pdf', reserved, (p) => existing.has(p));
    expect(resolved).toBe(path.join(dir, 'report (3).pdf'));

    const fresh = uniqueDownloadPath(dir, 'photo.png', reserved, (p) => existing.has(p));
    expect(fresh).toBe(path.join(dir, 'photo.png'));
  });
});
