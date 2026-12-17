import fs from 'node:fs';
import path from 'node:path';

/**
 * Sanitizes a browser-suggested download filename so path traversal and invalid OS characters cannot escape.
 */
export function sanitizeDownloadFilename(raw: string): string {
  const trimmed = raw.trim();
  const normalizedSlashes = trimmed.replace(/\\/g, '/');
  const leaf = path.posix.basename(normalizedSlashes);
  const cleaned = leaf
    .replace(/[/:*?"<>|\x00-\x1F]/g, '_')
    .trim()
    .replace(/\.+$/, '');

  if (!cleaned || cleaned === '.' || cleaned === '..') {
    return 'download';
  }
  return cleaned;
}

/**
 * Resolves a non-overwriting destination path inside `directory`, honoring both disk state and in-flight reservations.
 */
export function uniqueDownloadPath(
  directory: string,
  suggestedFilename: string,
  reservedPaths: ReadonlySet<string> = new Set(),
  existsFn: (candidate: string) => boolean = (p) => fs.existsSync(p)
): string {
  const sanitized = sanitizeDownloadFilename(suggestedFilename);
  const initialCandidate = path.join(directory, sanitized);
  if (!reservedPaths.has(initialCandidate) && !existsFn(initialCandidate)) {
    return initialCandidate;
  }

  const ext = path.extname(sanitized);
  const stem = ext ? sanitized.slice(0, -ext.length) : sanitized;

  let counter = 1;
  while (true) {
    const numberedName = ext ? `${stem} (${counter})${ext}` : `${stem} (${counter})`;
    const candidate = path.join(directory, numberedName);
    if (!reservedPaths.has(candidate) && !existsFn(candidate)) {
      return candidate;
    }
    counter += 1;
  }
}
