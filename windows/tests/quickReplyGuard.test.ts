import { describe, expect, it } from 'vitest';
import {
  buildWindowsQuickReplyToastXml,
  escapeXml,
  evaluateQuickReplySafety,
  sanitizeQuickReplyText
} from '../src/shared/quickReplyGuard';
import type { PendingQuickReply } from '../src/shared/types';

function makePending(overrides: Partial<PendingQuickReply> = {}): PendingQuickReply {
  return {
    notificationId: 'notif-1',
    accountId: 'acc-1',
    accountName: 'Zalo Sales',
    senderTitle: 'Nguyen Van A',
    body: 'Cho minh hoi gia san pham',
    expectedOrigin: 'https://chat.zalo.me',
    createdAt: 1_000_000,
    ...overrides
  };
}

describe('QuickReplyGuard & XML escaping', () => {
  it('allows quick reply when origin, active conversation, composer, and freshness match', () => {
    const decision = evaluateQuickReplySafety(
      makePending(),
      {
        activeConversationTitle: '(2) Nguyen Van A',
        hasFocusedComposer: true,
        currentOrigin: 'https://chat.zalo.me'
      },
      '  Chào anh A!  ',
      1_005_000
    );
    expect(decision.allowed).toBe(true);
    expect(decision.sanitizedText).toBe('Chào anh A!');
  });

  it('blocks quick reply when user switched to a different chat thread', () => {
    const decision = evaluateQuickReplySafety(
      makePending({ senderTitle: 'Alice' }),
      {
        activeConversationTitle: 'Bob',
        hasFocusedComposer: true,
        currentOrigin: 'https://chat.zalo.me'
      },
      'Hello Alice',
      1_005_000
    );
    expect(decision.allowed).toBe(false);
    expect(decision.reason).toContain('Bob');
    expect(decision.sanitizedText).toBe('Hello Alice');
  });

  it('blocks quick reply when channel navigated to a different origin or expired', () => {
    const originMismatch = evaluateQuickReplySafety(
      makePending(),
      {
        activeConversationTitle: 'Nguyen Van A',
        hasFocusedComposer: true,
        currentOrigin: 'https://evil.example.com'
      },
      'Hi',
      1_005_000
    );
    expect(originMismatch.allowed).toBe(false);

    const expired = evaluateQuickReplySafety(
      makePending(),
      {
        activeConversationTitle: 'Nguyen Van A',
        hasFocusedComposer: true,
        currentOrigin: 'https://chat.zalo.me'
      },
      'Hi',
      1_000_000 + 11 * 60 * 1000
    );
    expect(expired.allowed).toBe(false);
  });

  it('blocks quick reply when conversation cannot be verified or composer is absent', () => {
    const noTitle = evaluateQuickReplySafety(
      makePending(),
      {
        activeConversationTitle: null,
        hasFocusedComposer: true,
        currentOrigin: 'https://chat.zalo.me'
      },
      'Hi',
      1_005_000
    );
    expect(noTitle.allowed).toBe(false);

    const noComposer = evaluateQuickReplySafety(
      makePending(),
      {
        activeConversationTitle: 'Nguyen Van A',
        hasFocusedComposer: false,
        currentOrigin: 'https://chat.zalo.me'
      },
      'Hi',
      1_005_000
    );
    expect(noComposer.allowed).toBe(false);
  });

  it('escapes XML entities in Windows Toast XML and strips control characters', () => {
    expect(escapeXml(`Alice & <Bob> "test" 'ok'`)).toBe(
      'Alice &amp; &lt;Bob&gt; &quot;test&quot; &apos;ok&apos;'
    );
    const xml = buildWindowsQuickReplyToastXml({
      notificationId: 'n1',
      accountId: 'a1',
      title: 'Msg <script>alert(1)</script>',
      body: '1 & 2'
    });
    expect(xml).toContain('Msg &lt;script&gt;alert(1)&lt;/script&gt;');
    expect(xml).toContain('1 &amp; 2');
    expect(sanitizeQuickReplyText('Hi\x00\x07 there\nline2')).toBe('Hi there\nline2');
  });
});
