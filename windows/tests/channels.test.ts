import fs from 'node:fs';
import path from 'node:path';
import { describe, expect, it } from 'vitest';
import {
  CHANNEL_CATEGORIES,
  CHANNEL_TEMPLATES,
  DEFAULT_PRESET_IDS,
  defaultAllowBackgroundAudioForTemplate,
  filterChannelTemplates,
  getChannelTemplate,
  normalizeAccountUrl,
  supportsYouTubeAdBlock,
  templatesInCategory
} from '../src/shared/channels';

describe('Channel catalog parity & URL validation', () => {
  it('includes exactly 24 built-in channels plus custom', () => {
    const nonCustom = CHANNEL_TEMPLATES.filter((t) => t.id !== 'custom');
    expect(nonCustom).toHaveLength(24);
    expect(CHANNEL_TEMPLATES).toHaveLength(25);

    const ids = new Set(CHANNEL_TEMPLATES.map((t) => t.id));
    expect(ids.has('chatgpt' as never)).toBe(false);
    expect(ids.has('claude' as never)).toBe(false);
    expect(ids.has('gemini' as never)).toBe(false);
  });

  it('seeds the 5 default presets with public Lark URL', () => {
    expect(DEFAULT_PRESET_IDS).toEqual(['zalo', 'zaloOA', 'messenger', 'lark', 'pancake']);
    const lark = getChannelTemplate('lark');
    expect(lark.defaultUrl).toBe('https://www.larksuite.com/messenger');
  });

  it('groups channels into Messaging & Work (12), Popular Socials & Seller Hubs (12), and Custom (1)', () => {
    expect(CHANNEL_CATEGORIES.map((c) => c.id)).toEqual([
      'messagingAndWork',
      'socialAndSeller',
      'custom'
    ]);
    expect(templatesInCategory('messagingAndWork')).toHaveLength(12);
    expect(templatesInCategory('socialAndSeller')).toHaveLength(12);
    expect(templatesInCategory('custom')).toHaveLength(1);
  });

  it('bundles all 24 real PNG brand logos in windows/assets/icons', () => {
    const iconsDir = path.resolve(__dirname, '..', 'assets', 'icons');
    for (const template of CHANNEL_TEMPLATES) {
      if (template.id === 'custom') {
        expect(template.iconResourceName).toBeNull();
        continue;
      }
      expect(template.iconResourceName).toBeTruthy();
      const iconPath = path.join(iconsDir, `${template.iconResourceName}.png`);
      expect(fs.existsSync(iconPath), `Missing icon file ${iconPath}`).toBe(true);
      expect(fs.statSync(iconPath).size).toBeGreaterThan(500);
    }
  });

  it('filters channel templates by display name or URL', () => {
    expect(filterChannelTemplates('shopee').map((t) => t.id)).toEqual(['shopeeSeller']);
    expect(filterChannelTemplates('tiktok').map((t) => t.id)).toEqual(['tiktok', 'tiktokShop']);
    expect(filterChannelTemplates('larksuite.com').map((t) => t.id)).toEqual(['lark']);
    expect(filterChannelTemplates('sound').map((t) => t.id)).toEqual(['soundcloud']);
    expect(filterChannelTemplates('youtube music').map((t) => t.id)).toEqual(['youtubeMusic']);
    expect(filterChannelTemplates('muse').map((t) => t.id)).toEqual(['muse']);
  });

  it('includes SoundCloud, YouTube, and YouTube Music media metadata and defaults', () => {
    const sc = getChannelTemplate('soundcloud');
    expect(sc.displayName).toBe('SoundCloud');
    expect(sc.defaultUrl).toBe('https://soundcloud.com');
    expect(sc.allowedHostSuffixes).toContain('soundcloud.com');
    expect(sc.allowedHostSuffixes).toContain('sndcdn.com');
    expect(defaultAllowBackgroundAudioForTemplate('soundcloud')).toBe(true);
    expect(supportsYouTubeAdBlock('soundcloud')).toBe(false);

    const yt = getChannelTemplate('youtube');
    expect(yt.defaultUrl).toBe('https://www.youtube.com');
    expect(yt.allowedHostSuffixes).toContain('youtube-nocookie.com');
    expect(yt.allowedHostSuffixes).toContain('googlevideo.com');
    expect(defaultAllowBackgroundAudioForTemplate('youtube')).toBe(false);
    expect(supportsYouTubeAdBlock('youtube')).toBe(true);

    const ytm = getChannelTemplate('youtubeMusic');
    expect(ytm.displayName).toBe('YouTube Music');
    expect(ytm.defaultUrl).toBe('https://music.youtube.com');
    expect(ytm.iconResourceName).toBe('youtubemusic');
    expect(ytm.shortBadgeText).toBe('YM');
    expect(ytm.allowedHostSuffixes).toContain('music.youtube.com');
    expect(ytm.allowedHostSuffixes).toContain('youtube.com');
    expect(ytm.allowedHostSuffixes).toContain('youtu.be');
    expect(ytm.allowedHostSuffixes).toContain('googlevideo.com');
    expect(ytm.allowedHostSuffixes).toContain('accounts.google.com');
    expect(defaultAllowBackgroundAudioForTemplate('youtubeMusic')).toBe(true);
    expect(supportsYouTubeAdBlock('youtubeMusic')).toBe(true);

    expect(defaultAllowBackgroundAudioForTemplate('zalo')).toBe(false);
    expect(defaultAllowBackgroundAudioForTemplate('tiktok')).toBe(false);
    expect(supportsYouTubeAdBlock('zalo')).toBe(false);
  });

  it('normalizes valid URLs and rejects unsafe schemes', () => {
    expect(normalizeAccountUrl('chat.zalo.me')?.toString()).toBe('https://chat.zalo.me/');
    expect(normalizeAccountUrl('http://localhost:3000/chat')?.toString()).toBe(
      'http://localhost:3000/chat'
    );
    expect(normalizeAccountUrl('localhost:8080/app')?.toString()).toBe('https://localhost:8080/app');
    expect(normalizeAccountUrl('javascript:alert(1)')).toBeNull();
    expect(normalizeAccountUrl('file:///etc/passwd')).toBeNull();
    expect(normalizeAccountUrl('data:text/html,<h1>x</h1>')).toBeNull();
    expect(normalizeAccountUrl('vbscript:msgbox(1)')).toBeNull();
    expect(normalizeAccountUrl('mailto:test@example.com')).toBeNull();
    expect(normalizeAccountUrl('   ')).toBeNull();
  });

  it('includes Meta SSO and sandboxed auth host suffixes across Meta channel families', () => {
    for (const id of ['instagram', 'facebook', 'messenger', 'metaBusiness', 'threads', 'muse'] as const) {
      const tpl = getChannelTemplate(id);
      expect(tpl.allowedHostSuffixes).toContain('facebook.com');
      expect(tpl.allowedHostSuffixes).toContain('fb.com');
      expect(tpl.allowedHostSuffixes).toContain('fbsbx.com');
      expect(tpl.allowedHostSuffixes).toContain('facebook.net');
      expect(tpl.allowedHostSuffixes).toContain('meta.com');
    }
    const muse = getChannelTemplate('muse');
    expect(muse.displayName).toBe('Muse');
    expect(muse.defaultUrl).toBe('https://muse.ai');
    expect(muse.shortBadgeText).toBe('MU');
    expect(muse.iconResourceName).toBe('muse');
    expect(muse.allowedHostSuffixes).toContain('muse.ai');
    expect(muse.allowedHostSuffixes).toContain('meta.ai');
    expect(muse.allowedHostSuffixes).toContain('instagram.com');
    expect(muse.allowedHostSuffixes).not.toContain('metaaiusercontent.com');
    expect(getChannelTemplate('tiktokShop').allowedHostSuffixes).toContain('tiktokv.com');
  });
});
