import { describe, expect, it } from 'vitest';
import {
  MAX_UNREAD_COUNT,
  effectiveUnreadCount,
  formatUnreadBadgeText,
  parseUnreadCountFromTitle
} from '../src/shared/unreadParser';

describe('UnreadTitleParser', () => {
  it('extracts leading and trailing unread counts from page titles', () => {
    expect(parseUnreadCountFromTitle('(3) Messenger')).toBe(3);
    expect(parseUnreadCountFromTitle('[12] Zalo')).toBe(12);
    expect(parseUnreadCountFromTitle('(1,250) Gmail - Inbox')).toBe(1250);
    expect(parseUnreadCountFromTitle('Pancake (7)')).toBe(7);
    expect(parseUnreadCountFromTitle('(99+) TikTok')).toBe(99);
    expect(parseUnreadCountFromTitle('Zalo Web')).toBe(0);
    expect(parseUnreadCountFromTitle('')).toBe(0);
    expect(parseUnreadCountFromTitle(null)).toBe(0);
  });

  it('clamps unread counts and combines title with DOM badge fallback', () => {
    expect(effectiveUnreadCount('(4) Zalo', 9)).toBe(9);
    expect(effectiveUnreadCount('(15) Zalo', 2)).toBe(15);
    expect(effectiveUnreadCount('Zalo', -5)).toBe(0);
    expect(effectiveUnreadCount('Zalo', Number.NaN)).toBe(0);
    expect(effectiveUnreadCount('Zalo', 500_000)).toBe(MAX_UNREAD_COUNT);
  });

  it('formats badge text with 99+ cap', () => {
    expect(formatUnreadBadgeText(0)).toBe('0');
    expect(formatUnreadBadgeText(1)).toBe('1');
    expect(formatUnreadBadgeText(99)).toBe('99');
    expect(formatUnreadBadgeText(100)).toBe('99+');
  });
});
