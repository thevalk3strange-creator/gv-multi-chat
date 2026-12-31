import type {
  ChannelCategoryId,
  ChannelCategoryInfo,
  ChannelTemplate,
  ChannelTemplateId,
  ColorPreset
} from './types';

export const CHANNEL_CATEGORIES: ChannelCategoryInfo[] = [
  { id: 'messagingAndWork', displayName: 'Messaging & Work' },
  { id: 'socialAndSeller', displayName: 'Popular Socials & Seller Hubs' },
  { id: 'custom', displayName: 'Custom' }
];

/**
 * Built-in 24 messaging, work, social, media, and seller channels + custom website preset.
 * Lark intentionally uses the public `https://www.larksuite.com/messenger` entry point.
 */
export const CHANNEL_TEMPLATES: ChannelTemplate[] = [
  // Messaging & Work (12)
  {
    id: 'zalo',
    category: 'messagingAndWork',
    displayName: 'Zalo',
    defaultUrl: 'https://chat.zalo.me',
    defaultColorHex: '#0068FF',
    shortBadgeText: 'ZL',
    iconResourceName: 'zalo',
    allowedHostSuffixes: ['zalo.me', 'zaloapp.com', 'zing.vn']
  },
  {
    id: 'zaloOA',
    category: 'messagingAndWork',
    displayName: 'Zalo OA',
    defaultUrl: 'https://oa.zalo.me/manage/oa',
    defaultColorHex: '#0052CC',
    shortBadgeText: 'OA',
    iconResourceName: 'zaloOA',
    allowedHostSuffixes: ['oa.zalo.me', 'zalo.me', 'zaloapp.com']
  },
  {
    id: 'messenger',
    category: 'messagingAndWork',
    displayName: 'Messenger',
    defaultUrl: 'https://www.messenger.com',
    defaultColorHex: '#0084FF',
    shortBadgeText: 'MS',
    iconResourceName: 'messenger',
    allowedHostSuffixes: ['messenger.com', 'facebook.com', 'fb.com', 'fbsbx.com', 'facebook.net', 'meta.com']
  },
  {
    id: 'lark',
    category: 'messagingAndWork',
    displayName: 'Lark',
    defaultUrl: 'https://www.larksuite.com/messenger',
    defaultColorHex: '#1456F0',
    shortBadgeText: 'LK',
    iconResourceName: 'lark',
    allowedHostSuffixes: ['larksuite.com', 'feishu.cn']
  },
  {
    id: 'pancake',
    category: 'messagingAndWork',
    displayName: 'Pancake',
    defaultUrl: 'https://pancake.vn',
    defaultColorHex: '#FF6B2C',
    shortBadgeText: 'PK',
    iconResourceName: 'pancake',
    allowedHostSuffixes: ['pancake.vn', 'pages.fm']
  },
  {
    id: 'telegram',
    category: 'messagingAndWork',
    displayName: 'Telegram',
    defaultUrl: 'https://web.telegram.org',
    defaultColorHex: '#229ED9',
    shortBadgeText: 'TG',
    iconResourceName: 'telegram',
    allowedHostSuffixes: ['telegram.org', 't.me']
  },
  {
    id: 'whatsapp',
    category: 'messagingAndWork',
    displayName: 'WhatsApp',
    defaultUrl: 'https://web.whatsapp.com',
    defaultColorHex: '#25D366',
    shortBadgeText: 'WA',
    iconResourceName: 'whatsapp',
    allowedHostSuffixes: ['whatsapp.com', 'whatsapp.net']
  },
  {
    id: 'discord',
    category: 'messagingAndWork',
    displayName: 'Discord',
    defaultUrl: 'https://discord.com/app',
    defaultColorHex: '#5865F2',
    shortBadgeText: 'DC',
    iconResourceName: 'discord',
    allowedHostSuffixes: ['discord.com', 'discordapp.com', 'discord.gg']
  },
  {
    id: 'slack',
    category: 'messagingAndWork',
    displayName: 'Slack',
    defaultUrl: 'https://app.slack.com',
    defaultColorHex: '#4A154B',
    shortBadgeText: 'SL',
    iconResourceName: 'slack',
    allowedHostSuffixes: ['slack.com', 'slack-edge.com']
  },
  {
    id: 'teams',
    category: 'messagingAndWork',
    displayName: 'Microsoft Teams',
    defaultUrl: 'https://teams.microsoft.com',
    defaultColorHex: '#6264A7',
    shortBadgeText: 'TM',
    iconResourceName: 'teams',
    allowedHostSuffixes: [
      'teams.microsoft.com',
      'teams.live.com',
      'cloud.microsoft',
      'microsoft.com',
      'live.com',
      'office.com',
      'microsoftonline.com'
    ]
  },
  {
    id: 'gmail',
    category: 'messagingAndWork',
    displayName: 'Gmail',
    defaultUrl: 'https://mail.google.com',
    defaultColorHex: '#EA4335',
    shortBadgeText: 'GM',
    iconResourceName: 'gmail',
    allowedHostSuffixes: ['mail.google.com', 'accounts.google.com']
  },
  {
    id: 'muse',
    category: 'messagingAndWork',
    displayName: 'Muse',
    defaultUrl: 'https://muse.ai',
    defaultColorHex: '#0081FB',
    shortBadgeText: 'MU',
    iconResourceName: 'muse',
    allowedHostSuffixes: [
      'muse.ai',
      'meta.ai',
      'meta.com',
      'facebook.com',
      'fb.com',
      'fbsbx.com',
      'facebook.net',
      'instagram.com'
    ]
  },

  // Popular Socials & Seller Hubs (12)
  {
    id: 'facebook',
    category: 'socialAndSeller',
    displayName: 'Facebook',
    defaultUrl: 'https://www.facebook.com',
    defaultColorHex: '#1877F2',
    shortBadgeText: 'FB',
    iconResourceName: 'facebook',
    allowedHostSuffixes: ['facebook.com', 'fb.com', 'messenger.com', 'fbsbx.com', 'facebook.net', 'meta.com']
  },
  {
    id: 'instagram',
    category: 'socialAndSeller',
    displayName: 'Instagram',
    defaultUrl: 'https://www.instagram.com',
    defaultColorHex: '#E4405F',
    shortBadgeText: 'IG',
    iconResourceName: 'instagram',
    allowedHostSuffixes: ['instagram.com', 'facebook.com', 'fb.com', 'fbsbx.com', 'facebook.net', 'meta.com']
  },
  {
    id: 'tiktok',
    category: 'socialAndSeller',
    displayName: 'TikTok',
    defaultUrl: 'https://www.tiktok.com',
    defaultColorHex: '#0F0F0F',
    shortBadgeText: 'TT',
    iconResourceName: 'tiktok',
    allowedHostSuffixes: ['tiktok.com', 'tiktokcdn.com', 'tiktokv.com']
  },
  {
    id: 'tiktokShop',
    category: 'socialAndSeller',
    displayName: 'TikTok Shop',
    defaultUrl: 'https://seller-vn.tiktok.com',
    defaultColorHex: '#FE2C55',
    shortBadgeText: 'TS',
    iconResourceName: 'tiktokShop',
    allowedHostSuffixes: ['tiktok.com', 'tiktokglobalshop.com', 'tiktokshop.com', 'tiktokv.com']
  },
  {
    id: 'threads',
    category: 'socialAndSeller',
    displayName: 'Threads',
    defaultUrl: 'https://www.threads.net',
    defaultColorHex: '#101010',
    shortBadgeText: 'TH',
    iconResourceName: 'threads',
    allowedHostSuffixes: ['threads.net', 'threads.com', 'instagram.com', 'facebook.com', 'fb.com', 'fbsbx.com', 'facebook.net', 'meta.com']
  },
  {
    id: 'x',
    category: 'socialAndSeller',
    displayName: 'X',
    defaultUrl: 'https://x.com',
    defaultColorHex: '#0F1419',
    shortBadgeText: 'X',
    iconResourceName: 'x',
    allowedHostSuffixes: ['x.com', 'twitter.com', 't.co']
  },
  {
    id: 'youtube',
    category: 'socialAndSeller',
    displayName: 'YouTube',
    defaultUrl: 'https://www.youtube.com',
    defaultColorHex: '#FF0000',
    shortBadgeText: 'YT',
    iconResourceName: 'youtube',
    allowedHostSuffixes: ['youtube.com', 'youtu.be', 'youtube-nocookie.com', 'googlevideo.com', 'accounts.google.com']
  },
  {
    id: 'youtubeMusic',
    category: 'socialAndSeller',
    displayName: 'YouTube Music',
    defaultUrl: 'https://music.youtube.com',
    defaultColorHex: '#FF0000',
    shortBadgeText: 'YM',
    iconResourceName: 'youtubemusic',
    allowedHostSuffixes: ['music.youtube.com', 'youtube.com', 'youtu.be', 'youtube-nocookie.com', 'googlevideo.com', 'accounts.google.com']
  },
  {
    id: 'soundcloud',
    category: 'socialAndSeller',
    displayName: 'SoundCloud',
    defaultUrl: 'https://soundcloud.com',
    defaultColorHex: '#FF5500',
    shortBadgeText: 'SC',
    iconResourceName: 'soundcloud',
    allowedHostSuffixes: ['soundcloud.com', 'sndcdn.com', 'accounts.google.com']
  },
  {
    id: 'metaBusiness',
    category: 'socialAndSeller',
    displayName: 'Meta Business',
    defaultUrl: 'https://business.facebook.com',
    defaultColorHex: '#0081FB',
    shortBadgeText: 'MB',
    iconResourceName: 'metaBusiness',
    allowedHostSuffixes: ['business.facebook.com', 'facebook.com', 'fb.com', 'instagram.com', 'fbsbx.com', 'facebook.net', 'meta.com']
  },
  {
    id: 'shopeeSeller',
    category: 'socialAndSeller',
    displayName: 'Shopee Seller',
    defaultUrl: 'https://banhang.shopee.vn',
    defaultColorHex: '#EE4D2D',
    shortBadgeText: 'SP',
    iconResourceName: 'shopeeSeller',
    allowedHostSuffixes: ['banhang.shopee.vn', 'shopee.vn', 'shopee.com']
  },
  {
    id: 'lazadaSeller',
    category: 'socialAndSeller',
    displayName: 'Lazada Seller',
    defaultUrl: 'https://sellercenter.lazada.vn',
    defaultColorHex: '#0F146D',
    shortBadgeText: 'LZ',
    iconResourceName: 'lazadaSeller',
    allowedHostSuffixes: ['sellercenter.lazada.vn', 'lazada.vn', 'lazada.com']
  },

  // Custom (1)
  {
    id: 'custom',
    category: 'custom',
    displayName: 'Custom Website',
    defaultUrl: 'https://example.com',
    defaultColorHex: '#5E5CE6',
    shortBadgeText: 'WB',
    iconResourceName: null,
    allowedHostSuffixes: []
  }
];

export const DEFAULT_PRESET_IDS: ChannelTemplateId[] = [
  'zalo',
  'zaloOA',
  'messenger',
  'lark',
  'pancake'
];

export const ACCOUNT_COLOR_PRESETS: ColorPreset[] = [
  { name: 'Zalo Blue', hex: '#0068FF' },
  { name: 'Ocean Blue', hex: '#0084FF' },
  { name: 'Royal Indigo', hex: '#1456F0' },
  { name: 'Tangerine', hex: '#FF6B2C' },
  { name: 'Emerald', hex: '#10B981' },
  { name: 'Violet', hex: '#5E5CE6' },
  { name: 'Rose', hex: '#EC4899' },
  { name: 'Slate', hex: '#64748B' }
];

const TEMPLATE_BY_ID = new Map<ChannelTemplateId, ChannelTemplate>(
  CHANNEL_TEMPLATES.map((template) => [template.id, template])
);

export function getChannelTemplate(id: ChannelTemplateId | string): ChannelTemplate {
  return TEMPLATE_BY_ID.get(id as ChannelTemplateId) ?? TEMPLATE_BY_ID.get('custom')!;
}

export function isValidChannelTemplateId(id: string): id is ChannelTemplateId {
  return TEMPLATE_BY_ID.has(id as ChannelTemplateId);
}

export function defaultAllowBackgroundAudioForTemplate(id: ChannelTemplateId): boolean {
  return id === 'youtubeMusic' || id === 'soundcloud';
}

export function supportsYouTubeAdBlock(id: ChannelTemplateId): boolean {
  return id === 'youtube' || id === 'youtubeMusic';
}

export function templatesInCategory(category: ChannelCategoryId): ChannelTemplate[] {
  return CHANNEL_TEMPLATES.filter((template) => template.category === category);
}

export function filterChannelTemplates(query: string, category?: ChannelCategoryId): ChannelTemplate[] {
  const normalized = query.trim().toLowerCase();
  const base = category ? templatesInCategory(category) : CHANNEL_TEMPLATES;
  if (!normalized) {
    return base;
  }
  return base.filter(
    (template) =>
      template.displayName.toLowerCase().includes(normalized) ||
      template.defaultUrl.toLowerCase().includes(normalized) ||
      template.id.toLowerCase().includes(normalized)
  );
}

const BLOCKED_SCHEMES = new Set(['javascript', 'file', 'data', 'vbscript', 'blob']);

function isNonPortSchemePrefix(raw: string, colonIndex: number): boolean {
  const prefix = raw.slice(0, colonIndex);
  if (!prefix || !/^[a-zA-Z0-9+.-]+$/.test(prefix)) {
    return false;
  }
  const afterColon = raw.slice(colonIndex + 1);
  const portEnd = afterColon.search(/[/?#]/);
  const portSegment = portEnd === -1 ? afterColon : afterColon.slice(0, portEnd);
  const isPort = portSegment.length > 0 && /^\d+$/.test(portSegment);
  return !isPort;
}

/**
 * Validates and normalizes user-entered or persisted URLs to safe `http:` or `https:` URLs.
 */
export function normalizeAccountUrl(raw: string): URL | null {
  const trimmed = raw.trim();
  if (!trimmed) {
    return null;
  }

  const lower = trimmed.toLowerCase();
  for (const scheme of BLOCKED_SCHEMES) {
    if (lower.startsWith(`${scheme}:`)) {
      return null;
    }
  }

  let candidate: string;
  if (lower.startsWith('http://') || lower.startsWith('https://')) {
    candidate = trimmed;
  } else if (trimmed.includes('://')) {
    return null;
  } else {
    const colonIndex = trimmed.indexOf(':');
    if (colonIndex !== -1 && isNonPortSchemePrefix(trimmed, colonIndex)) {
      return null;
    }
    candidate = `https://${trimmed}`;
  }

  try {
    const parsed = new URL(candidate);
    const scheme = parsed.protocol.toLowerCase();
    if ((scheme !== 'http:' && scheme !== 'https:') || !parsed.hostname) {
      return null;
    }
    return parsed;
  } catch {
    return null;
  }
}

export function normalizeHexColor(hex: string | undefined, fallback = '#0068FF'): string {
  if (!hex) {
    return fallback;
  }
  const cleaned = hex.trim();
  return /^#[0-9a-fA-F]{6}$/.test(cleaned) ? cleaned.toUpperCase() : fallback;
}
