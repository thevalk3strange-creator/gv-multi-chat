export const MAX_UNREAD_COUNT = 99_999;

const LEADING_COUNT_RE = /^\s*[\(\[]\s*([0-9][0-9,]*)\+?\s*[\)\]]/;
const TRAILING_COUNT_RE = /[\(\[]\s*([0-9][0-9,]*)\+?\s*[\)\]]\s*$/;

function parseMatchedInteger(match: RegExpMatchArray | null): number | null {
  if (!match || !match[1]) {
    return null;
  }
  const digits = match[1].replace(/,/g, '');
  const parsed = Number.parseInt(digits, 10);
  if (!Number.isFinite(parsed) || parsed < 0) {
    return MAX_UNREAD_COUNT;
  }
  return Math.min(parsed, MAX_UNREAD_COUNT);
}

/**
 * Extracts unread message counts from page titles such as `(3) Messenger` or `Inbox [12+]`.
 */
export function parseUnreadCountFromTitle(title: string | null | undefined): number {
  if (!title) {
    return 0;
  }
  const leading = parseMatchedInteger(title.match(LEADING_COUNT_RE));
  if (leading !== null) {
    return leading;
  }
  const trailing = parseMatchedInteger(title.match(TRAILING_COUNT_RE));
  if (trailing !== null) {
    return trailing;
  }
  return 0;
}

/**
 * Combines page title unread signals and DOM badge counts safely, clamping to [0, MAX_UNREAD_COUNT].
 */
export function effectiveUnreadCount(title: string | null | undefined, domCount: number): number {
  const safeDom = Number.isFinite(domCount) ? Math.min(Math.max(0, Math.floor(domCount)), MAX_UNREAD_COUNT) : 0;
  return Math.max(parseUnreadCountFromTitle(title), safeDom);
}

/**
 * Formats badge text for sidebar pills and taskbar overlays (`99+` cap).
 */
export function formatUnreadBadgeText(count: number): string {
  const clamped = Number.isFinite(count) ? Math.max(0, Math.floor(count)) : 0;
  return clamped > 99 ? '99+' : String(clamped);
}
