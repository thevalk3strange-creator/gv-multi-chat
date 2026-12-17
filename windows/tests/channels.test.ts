import fs from 'node:fs';
import path from 'node:path';
import { describe, expect, it } from 'vitest';
import {
  CHANNEL_CATEGORIES,
  CHANNEL_TEMPLATES,
  DEFAULT_PRESET_IDS,
  filterChannelTemplates,
  getChannelTemplate,
  normalizeAccountUrl,
  templatesInCategory
} from '../src/shared/channels';

describe('Channel catalog parity & URL validation', () => {
  it('includes exactly 21 non-AI built-in channels plus custom', () => {
    const nonCustom = CHANNEL_TEMPLATES.filter((t) => t.id !== 'custom');
    expect(nonCustom).toHaveLength(21);
    expect(CHANNEL_TEMPLATES).toHaveLength(22);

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

  it('groups channels into Messaging & Work (11), Popular Socials & Seller Hubs (10), and Custom (1)', () => {
    expect(CHANNEL_CATEGORIES.map((c) => c.id)).toEqual([
      'messagingAndWork',
      'socialAndSeller',
      'custom'
    ]);
    expect(templatesInCategory('messagingAndWork')).toHaveLength(11);
    expect(templatesInCategory('socialAndSeller')).toHaveLength(10);
    expect(templatesInCategory('custom')).toHaveLength(1);
  });

  it('bundles all 21 real PNG brand logos in windows/assets/icons', () => {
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
});
