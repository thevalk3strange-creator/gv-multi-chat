import type { ChannelTemplateId } from './types';

export interface ExtractedMessengerNotification {
  sender: string;
  body: string;
  didUnwrapSender: boolean;
}

const FACEBOOK_UI_CHROME_TITLES = new Set([
  'create story',
  'tạo tin',
  'your story',
  'tin của bạn',
  'stories',
  'reels',
  'thước phim',
  'watch',
  'marketplace',
  'groups',
  'nhóm',
  'events',
  'sự kiện',
  'memories',
  'kỷ niệm',
  'birthdays',
  'sinh nhật',
  'friends',
  'bạn bè',
  'friend requests',
  'lời mời kết bạn',
  'people you may know',
  'những người bạn có thể biết',
  'suggested for you',
  'gợi ý cho bạn',
  'sponsored',
  'được tài trợ',
  'contacts',
  'người liên hệ',
  'news feed',
  'bảng tin',
  'notifications',
  'thông báo',
  'new notification',
  'thông báo mới',
  'facebook',
  'facebook unread',
  'messenger unread',
  'unread'
]);

const GENERIC_BODIES = new Set([
  'new message',
  'new messages',
  'new message received',
  'you have a new message',
  'you received a new message',
  'tin nhắn mới',
  'bạn có tin nhắn mới',
  'có tin nhắn mới',
  'notification',
  'new notification',
  'unread',
  'unread message',
  'unread messages',
  'facebook unread',
  'messenger unread',
  'tin nhắn chưa đọc'
]);

const NON_MESSAGE_PATTERNS: RegExp[] = [
  /\bcreate\s+story\b/i,
  /(?:^|[\s,.;:!?()\-])tạo\s+tin(?=$|[\s,.;:!?()\-])/i,
  /\b(?:added|posted|shared|updated)\s+(?:to\s+)?(?:their|his|her|a\s+new|a)?\s*story\b/i,
  /(?:^|[\s,.;:!?()\-])(?:vừa|đã)\s+(?:thêm\s+vào|đăng|chia\s+sẻ|cập\s+nhật)\s+(?:một\s+)?tin(?=$|[\s,.;:!?()\-])/i,
  /(?:^|[\s,.;:!?()\-])(?:new\s+story\s+from|tin\s+mới\s+(?:của|từ))(?=$|[\s,.;:!?()\-])/i,
  /\b(?:posted\s+in|shared\s+a\s+post|added\s+a\s+new\s+(?:photo|video|reel)|posted\s+a\s+(?:reel|photo|video|new\s+post)|was\s+live|is\s+live\s+now|started\s+a\s+live\s+video)\b/i,
  /(?:^|[\s,.;:!?()\-])(?:đã\s+đăng\s+(?:một\s+)?(?:bài\s+viết|bài\s+đăng|ảnh|video|thước\s+phim)|đã\s+chia\s+sẻ\s+(?:một\s+)?(?:bài\s+viết|bài\s+đăng)|đang\s+phát\s+trực\s+tiếp)/i,
  /\b(?:commented\s+on|replied\s+to\s+your\s+comment|mentioned\s+you\s+in\s+a\s+comment|tagged\s+you\s+in)\b/i,
  /(?:^|[\s,.;:!?()\-])(?:đã\s+bình\s+luận|đã\s+trả\s+lời\s+bình\s+luận|đã\s+nhắc\s+đến\s+bạn\s+trong\s+(?:một\s+)?bình\s+luận|đã\s+gắn\s+thẻ\s+bạn)/i,
  /\b(?:liked|loved|reacted\s+to)\s+(?:your|a|the)\s+(?:post|photo|video|comment|reel|story|page|update)\b/i,
  /(?:^|[\s,.;:!?()\-])(?:đã\s+thích|đã\s+bày\s+tỏ\s+cảm\s+xúc\s+(?:về|với))\s+(?:bài\s+viết|bài\s+đăng|ảnh|video|bình\s+luận|thước\s+phim|tin|trang)/i,
  /\b(?:sent\s+you\s+a\s+friend\s+request|accepted\s+your\s+friend\s+request|people\s+you\s+may\s+know|suggested\s+for\s+you|birthday\s+is\s+today|memory\s+to\s+look\s+back|invited\s+you\s+to)\b/i,
  /(?:^|[\s,.;:!?()\-])(?:đã\s+gửi\s+lời\s+mời\s+kết\s+bạn|đã\s+chấp\s+nhận\s+lời\s+mời\s+kết\s+bạn|gợi\s+ý\s+kết\s+bạn|gợi\s+ý\s+cho\s+bạn|hôm\s+nay\s+là\s+sinh\s+nhật|sinh\s+nhật\s+của|bạn\s+có\s+(?:một\s+)?kỷ\s+niệm|kỷ\s+niệm\s+từ|đã\s+mời\s+bạn|sự\s+kiện\s+sắp\s+diễn\s+ra)/i
];

const POSITIVE_MESSENGER_PATTERN =
  /(?:\bsent\s+you\s+a\s+(?:message|photo|video|sticker|voice\s+message|file|gif)\b|\bsent\s+a\s+(?:message|photo|video|sticker|voice\s+message|file|gif)\b|\bnew\s+(?:direct\s+)?message\s+from\b|\breacted\s+.{1,8}\s+to\s+your\s+message\b|(?:^|[\s,.;:!?()\-])đã\s+gửi\s+(?:cho\s+bạn\s+)?(?:một\s+)?(?:tin\s+nhắn|ảnh|video|nhãn\s+dán|sticker|file|tệp|tin\s+nhắn\s+thoại)|(?:^|[\s,.;:!?()\-])tin\s+nhắn\s+mới\s+từ|(?:^|[\s,.;:!?()\-])đã\s+bày\s+tỏ\s+cảm\s+xúc\s+.{1,12}\s+(?:về|với)\s+tin\s+nhắn)/i;

const GENERIC_UNREAD_RE =
  /^(?:(?:facebook|messenger|facebook\s+messenger)\s+)?(?:unread(?:\s+messages?)?|\d+\+?\s*(?:new\s+)?unread(?:\s+messages?)?|you\s+have\s+\d+\s+(?:new\s+)?(?:unread\s+)?messages?|new\s+messages?\s*\(\d+\s+unread\)|tin\s+nhắn\s+chưa\s+đọc)$/i;

function normalizeText(raw: string): string {
  return String(raw || '')
    .normalize('NFC')
    .replace(/^\s*[\(\[]\s*[0-9][0-9,]*\+?\s*[\)\]]\s*/, '')
    .replace(/\s+/g, ' ')
    .trim()
    .toLowerCase();
}

export function allowsUnreadSummaryFallback(template: ChannelTemplateId): boolean {
  return template !== 'facebook' && template !== 'messenger';
}

export function isMessengerUrl(rawUrl: string | null | undefined): boolean {
  if (!rawUrl) return false;
  try {
    const parsed = new URL(rawUrl);
    const host = parsed.hostname.toLowerCase();
    const path = parsed.pathname.toLowerCase();
    if (host === 'messenger.com' || host.endsWith('.messenger.com')) {
      return true;
    }
    if (host === 'facebook.com' || host.endsWith('.facebook.com') || host === 'fb.com' || host.endsWith('.fb.com')) {
      return path.startsWith('/messages') || path.startsWith('/t/') || path.startsWith('/e2ee/t/');
    }
  } catch {
    return false;
  }
  return false;
}

export function isFacebookNonMessageContent(title: string, body: string): boolean {
  const normTitle = normalizeText(title);
  if (normTitle && FACEBOOK_UI_CHROME_TITLES.has(normTitle) && normTitle !== 'facebook') {
    return true;
  }
  const combined = `${normTitle} ${normalizeText(body)}`.trim();
  if (!combined) return false;
  return NON_MESSAGE_PATTERNS.some((re) => re.test(combined));
}

export function extractMessengerSenderAndBody(
  rawTitle: string,
  rawBody: string,
  accountName: string
): ExtractedMessengerNotification {
  const cleanTitle = String(rawTitle || '').replace(/\s+/g, ' ').trim();
  const cleanBody = String(rawBody || '').replace(/\s+/g, ' ').trim();
  const normTitle = normalizeText(cleanTitle);
  const normAccount = normalizeText(accountName);

  const isGenericTitle =
    !normTitle ||
    normTitle === normAccount ||
    normTitle === 'messenger' ||
    normTitle === 'facebook' ||
    normTitle === 'facebook messenger' ||
    FACEBOOK_UI_CHROME_TITLES.has(normTitle);

  if (isGenericTitle) {
    const colonIdx = cleanBody.indexOf(':');
    if (colonIdx >= 2 && colonIdx <= 80) {
      const prefix = cleanBody.slice(0, colonIdx).trim();
      const rest = cleanBody.slice(colonIdx + 1).trim();
      const lowerPrefix = prefix.toLowerCase();
      if (
        rest.length > 0 &&
        lowerPrefix !== 'http' &&
        lowerPrefix !== 'https' &&
        !/^\d+$/.test(prefix) &&
        !FACEBOOK_UI_CHROME_TITLES.has(normalizeText(prefix))
      ) {
        return { sender: prefix, body: rest, didUnwrapSender: true };
      }
    }
  }

  return { sender: cleanTitle, body: cleanBody, didUnwrapSender: false };
}

export function shouldAllowFacebookOrMessengerNotification(params: {
  template: ChannelTemplateId;
  accountName: string;
  title: string;
  body: string;
  currentUrl: string | null;
  allowFacebookNonMessage?: boolean;
}): boolean {
  const { template, accountName, title, body, currentUrl, allowFacebookNonMessage = false } = params;
  if (template !== 'facebook' && template !== 'messenger') {
    return true;
  }

  const extracted = extractMessengerSenderAndBody(title, body, accountName);
  const normSender = normalizeText(extracted.sender);
  const normBody = normalizeText(extracted.body);
  const genericSender =
    !normSender ||
    normSender === normalizeText(accountName) ||
    normSender === 'facebook' ||
    normSender === 'messenger' ||
    FACEBOOK_UI_CHROME_TITLES.has(normSender);
  const genericBody = !normBody || GENERIC_BODIES.has(normBody) || GENERIC_UNREAD_RE.test(normBody);

  if (genericSender && genericBody) {
    return false;
  }
  if (GENERIC_UNREAD_RE.test(normalizeText(title)) && genericBody) {
    return false;
  }

  if (!allowFacebookNonMessage) {
    const normTitle = normalizeText(title);
    if (normTitle === 'create story' || normTitle === 'tạo tin' || normTitle === 'facebook unread' || normTitle === 'messenger unread') {
      return false;
    }
    if (template === 'facebook' && isFacebookNonMessageContent(title, body)) {
      return false;
    }
  }

  if (template === 'facebook' && !allowFacebookNonMessage) {
    const combined = `${title} ${body}`;
    if (!isMessengerUrl(currentUrl) && !POSITIVE_MESSENGER_PATTERN.test(combined)) {
      return false;
    }
  }

  return true;
}
