import type { PendingQuickReply } from './types';

export interface ConversationProbeResult {
  activeConversationTitle: string | null;
  hasFocusedComposer: boolean;
  currentOrigin: string | null;
}

export interface QuickReplySafetyDecision {
  allowed: boolean;
  reason?: string;
  sanitizedText: string;
}

const MAX_QUICK_REPLY_LENGTH = 2000;
const QUICK_REPLY_TTL_MS = 10 * 60 * 1000; // 10 minutes

/**
 * Escapes untrusted text safely for inclusion in Windows Toast XML attributes or text nodes.
 */
export function escapeXml(raw: string): string {
  return raw
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&apos;');
}

/**
 * Normalizes a conversation or notification sender label for reliable comparison.
 * Strips unread prefix counters, trailing status labels, and collapses whitespace.
 */
export function normalizeConversationLabel(raw: string | null | undefined): string {
  if (!raw) {
    return '';
  }
  return raw
    .replace(/^\s*[\(\[]\s*\d+\+?\s*[\)\]]\s*/g, '')
    .replace(/\s+/g, ' ')
    .trim()
    .toLowerCase();
}

/**
 * Sanitizes quick-reply text: trims outer whitespace, strips control characters (except newline/tab),
 * and enforces a bounded payload length.
 */
export function sanitizeQuickReplyText(raw: string): string {
  const cleaned = raw.replace(/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]/g, '').trim();
  if (cleaned.length <= MAX_QUICK_REPLY_LENGTH) {
    return cleaned;
  }
  return cleaned.slice(0, MAX_QUICK_REPLY_LENGTH);
}

/**
 * Conversation-match safety guard:
 * Prevents a quick reply sent from a notification from going to the wrong recipient when the user
 * has navigated away, switched conversations, or the notification is stale.
 */
export function evaluateQuickReplySafety(
  pending: PendingQuickReply,
  probe: ConversationProbeResult,
  replyText: string,
  nowMs: number = Date.now()
): QuickReplySafetyDecision {
  const sanitizedText = sanitizeQuickReplyText(replyText);
  if (!sanitizedText) {
    return {
      allowed: false,
      reason: 'Reply text is empty.',
      sanitizedText: ''
    };
  }

  if (nowMs - pending.createdAt > QUICK_REPLY_TTL_MS) {
    return {
      allowed: false,
      reason: 'Notification expired. Open the conversation directly to send your reply.',
      sanitizedText
    };
  }

  if (pending.expectedOrigin && probe.currentOrigin !== pending.expectedOrigin) {
    return {
      allowed: false,
      reason: 'Channel navigated to a different origin; reply was held to protect the wrong chat.',
      sanitizedText
    };
  }

  const expectedLabel = normalizeConversationLabel(pending.senderTitle);
  const activeLabel = normalizeConversationLabel(probe.activeConversationTitle);

  if (!expectedLabel || expectedLabel === normalizeConversationLabel(pending.accountName)) {
    return {
      allowed: false,
      reason: 'Could not verify the exact sender conversation; focus the thread to reply safely.',
      sanitizedText
    };
  }

  if (!activeLabel) {
    return {
      allowed: false,
      reason: `Cannot confirm "${pending.senderTitle}" is the open thread; reply held in draft.`,
      sanitizedText
    };
  }

  const expectedTokens = expectedLabel.split(/[^a-z0-9\u00C0-\u024F\u1E00-\u1EFF]+/i).filter(Boolean);
  const activeTokens = activeLabel.split(/[^a-z0-9\u00C0-\u024F\u1E00-\u1EFF]+/i).filter(Boolean);
  const hasContiguousTokens = (needle: string[], haystack: string[]): boolean => {
    if (needle.length === 0 || needle.length > haystack.length) return false;
    for (let start = 0; start <= haystack.length - needle.length; start += 1) {
      let ok = true;
      for (let k = 0; k < needle.length; k += 1) {
        if (haystack[start + k] !== needle[k]) {
          ok = false;
          break;
        }
      }
      if (ok) return true;
    }
    return false;
  };
  const shorterTokens = expectedTokens.length <= activeTokens.length ? expectedTokens : activeTokens;
  const longerTokens = expectedTokens.length <= activeTokens.length ? activeTokens : expectedTokens;
  const shorterChars = Math.min(expectedLabel.length, activeLabel.length);
  const matches =
    activeLabel === expectedLabel ||
    ((shorterTokens.length >= 2 || shorterChars >= 5) && hasContiguousTokens(shorterTokens, longerTokens));

  if (!matches) {
    return {
      allowed: false,
      reason: `Active conversation ("${probe.activeConversationTitle}") does not match "${pending.senderTitle}".`,
      sanitizedText
    };
  }

  if (!probe.hasFocusedComposer) {
    return {
      allowed: false,
      reason: `No active message composer found for "${pending.senderTitle}".`,
      sanitizedText
    };
  }

  return {
    allowed: true,
    sanitizedText
  };
}

/**
 * Builds a Windows Toast XML payload with an inline text input and Reply/Open actions.
 * Every interpolated field is XML-escaped so notification titles/bodies cannot inject XML tags.
 */
export function buildWindowsQuickReplyToastXml(params: {
  notificationId: string;
  accountId: string;
  title: string;
  body: string;
}): string {
  const safeTitle = escapeXml(params.title || 'GV MultiChat');
  const safeBody = escapeXml(params.body || 'New message received');
  const safeArgs = escapeXml(
    `action=reply&notificationId=${encodeURIComponent(params.notificationId)}&accountId=${encodeURIComponent(params.accountId)}`
  );
  const safeOpenArgs = escapeXml(
    `action=open&notificationId=${encodeURIComponent(params.notificationId)}&accountId=${encodeURIComponent(params.accountId)}`
  );

  return [
    `<toast launch="${safeOpenArgs}">`,
    `  <visual>`,
    `    <binding template="ToastGeneric">`,
    `      <text>${safeTitle}</text>`,
    `      <text>${safeBody}</text>`,
    `    </binding>`,
    `  </visual>`,
    `  <actions>`,
    `    <input id="quickReply" type="text" placeHolderContent="Reply safely in channel..." />`,
    `    <action content="Reply" activationType="foreground" arguments="${safeArgs}" hint-inputId="quickReply" />`,
    `  </actions>`,
    `</toast>`
  ].join('\n');
}
