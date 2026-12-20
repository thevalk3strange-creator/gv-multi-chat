import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { AccountStore } from '../src/main/accountStore';

describe('AccountStore persistence & recovery', () => {
  let tempDir: string;

  beforeEach(() => {
    tempDir = fs.mkdtempSync(path.join(os.tmpdir(), 'gvmc-store-test-'));
  });

  afterEach(() => {
    fs.rmSync(tempDir, { recursive: true, force: true });
  });

  it('seeds 5 default accounts on first launch and preserves IDs on reload', () => {
    const store = new AccountStore(tempDir);
    const first = store.loadAccountsWithRecovery();
    expect(first.recoveryError).toBeNull();
    expect(first.accounts.map((a) => a.template)).toEqual([
      'zalo',
      'zaloOA',
      'messenger',
      'lark',
      'pancake'
    ]);
    expect(fs.existsSync(store.accountsPath)).toBe(true);

    const second = store.loadAccountsWithRecovery();
    expect(second.accounts.map((a) => a.id)).toEqual(first.accounts.map((a) => a.id));
  });

  it('recovers from corrupted accounts.json by backing it up and seeding defaults', () => {
    const store = new AccountStore(tempDir);
    fs.writeFileSync(store.accountsPath, '{corrupted json', 'utf8');

    const recovered = store.loadAccountsWithRecovery();
    expect(recovered.recoveryError).toBeTruthy();
    expect(recovered.backupPath).toBeTruthy();
    expect(fs.existsSync(recovered.backupPath!)).toBe(true);
    expect(recovered.accounts).toHaveLength(5);

    const reloaded = store.loadAccountsWithRecovery();
    expect(reloaded.recoveryError).toBeNull();
    expect(reloaded.accounts.map((a) => a.id)).toEqual(recovered.accounts.map((a) => a.id));
  });

  it('rejects persisted accounts with unsafe javascript URLs via recovery', () => {
    const store = new AccountStore(tempDir);
    fs.writeFileSync(
      store.accountsPath,
      JSON.stringify([
        {
          id: 'bad-1',
          name: 'Evil',
          template: 'custom',
          urlString: 'javascript:alert(1)',
          colorHex: '#0068FF',
          isMuted: false,
          sortOrder: 0,
          createdAt: new Date().toISOString()
        }
      ]),
      'utf8'
    );

    const recovered = store.loadAccountsWithRecovery();
    expect(recovered.recoveryError).toMatch(/Invalid URL/);
    expect(recovered.accounts).toHaveLength(5);
  });

  it('persists compact sidebar state, selected account, autoPauseInactiveMedia, and idle sleep settings in config.json', () => {
    const store = new AccountStore(tempDir);
    expect(store.loadConfig()).toEqual({
      sidebarCompact: false,
      selectedAccountId: null,
      autoPauseInactiveMedia: true,
      idleAutoSleepEnabled: true,
      idleSleepTimeoutMinutes: 10
    });

    store.saveConfig({
      sidebarCompact: true,
      selectedAccountId: 'acc-123',
      autoPauseInactiveMedia: false,
      idleAutoSleepEnabled: false,
      idleSleepTimeoutMinutes: 15
    });
    expect(store.loadConfig()).toEqual({
      sidebarCompact: true,
      selectedAccountId: 'acc-123',
      autoPauseInactiveMedia: false,
      idleAutoSleepEnabled: false,
      idleSleepTimeoutMinutes: 15
    });

    // Legacy config.json without autoPauseInactiveMedia or idle sleep fields defaults safely
    fs.writeFileSync(
      store.configPath,
      JSON.stringify({ sidebarCompact: true, selectedAccountId: 'acc-legacy' }),
      'utf8'
    );
    expect(store.loadConfig()).toEqual({
      sidebarCompact: true,
      selectedAccountId: 'acc-legacy',
      autoPauseInactiveMedia: true,
      idleAutoSleepEnabled: true,
      idleSleepTimeoutMinutes: 10
    });

    // Corrupt timeout sanitizes to 10 minutes
    fs.writeFileSync(
      store.configPath,
      JSON.stringify({
        sidebarCompact: false,
        selectedAccountId: null,
        autoPauseInactiveMedia: true,
        idleAutoSleepEnabled: true,
        idleSleepTimeoutMinutes: 999
      }),
      'utf8'
    );
    expect(store.loadConfig().idleSleepTimeoutMinutes).toBe(10);

    fs.writeFileSync(store.configPath, 'not-json', 'utf8');
    expect(store.loadConfig()).toEqual({
      sidebarCompact: false,
      selectedAccountId: null,
      autoPauseInactiveMedia: true,
      idleAutoSleepEnabled: true,
      idleSleepTimeoutMinutes: 10
    });
  });

  it('loads legacy accounts.json without allowBackgroundAudio/keepAliveInBackground and persists per-account settings', () => {
    const store = new AccountStore(tempDir);
    fs.writeFileSync(
      store.accountsPath,
      JSON.stringify([
        {
          id: 'legacy-1',
          name: 'Legacy Zalo',
          template: 'zalo',
          urlString: 'https://chat.zalo.me',
          colorHex: '#0068FF',
          isMuted: false,
          sortOrder: 0,
          createdAt: '2026-01-01T00:00:00.000Z'
        },
        {
          id: 'legacy-yt',
          name: 'Legacy YouTube',
          template: 'youtube',
          urlString: 'https://www.youtube.com',
          colorHex: '#FF0000',
          isMuted: false,
          sortOrder: 1,
          createdAt: '2026-01-01T00:00:01.000Z'
        }
      ]),
      'utf8'
    );

    const loaded = store.loadAccountsWithRecovery();
    expect(loaded.recoveryError).toBeNull();
    expect(loaded.accounts).toHaveLength(2);
    expect(loaded.accounts[0].allowBackgroundAudio).toBe(false);
    expect(loaded.accounts[0].keepAliveInBackground).toBe(true);
    expect(loaded.accounts[1].keepAliveInBackground).toBe(false);

    loaded.accounts.push({
      id: 'sc-1',
      name: 'SoundCloud',
      template: 'soundcloud',
      urlString: 'https://soundcloud.com',
      colorHex: '#FF5500',
      isMuted: false,
      allowBackgroundAudio: true,
      adBlockEnabled: false,
      keepAliveInBackground: false,
      sortOrder: 2,
      createdAt: '2026-01-02T00:00:00.000Z'
    });
    loaded.accounts.push({
      id: 'ytm-1',
      name: 'YouTube Music',
      template: 'youtubeMusic',
      urlString: 'https://music.youtube.com',
      colorHex: '#FF0000',
      isMuted: false,
      allowBackgroundAudio: true,
      adBlockEnabled: true,
      keepAliveInBackground: false,
      sortOrder: 3,
      createdAt: '2026-01-03T00:00:00.000Z'
    });
    store.saveAccounts(loaded.accounts);

    const reloaded = store.loadAccounts();
    expect(reloaded).toHaveLength(4);
    expect(reloaded[0].adBlockEnabled).toBe(false);
    expect(reloaded[1].template).toBe('youtube');
    expect(reloaded[1].keepAliveInBackground).toBe(false);
    expect(reloaded[2].template).toBe('soundcloud');
    expect(reloaded[2].allowBackgroundAudio).toBe(true);
    expect(reloaded[2].keepAliveInBackground).toBe(false);
    expect(reloaded[3].template).toBe('youtubeMusic');
    expect(reloaded[3].allowBackgroundAudio).toBe(true);
    expect(reloaded[3].adBlockEnabled).toBe(true);
    expect(reloaded[3].keepAliveInBackground).toBe(false);
  });

  it('defaults adBlockEnabled to true for legacy YouTube accounts and respects explicit disable', () => {
    const store = new AccountStore(tempDir);
    fs.writeFileSync(
      store.accountsPath,
      JSON.stringify([
        {
          id: 'yt-legacy',
          name: 'YouTube',
          template: 'youtube',
          urlString: 'https://www.youtube.com',
          colorHex: '#FF0000',
          isMuted: false,
          sortOrder: 0,
          createdAt: '2026-01-01T00:00:00.000Z'
        },
        {
          id: 'ytm-disabled',
          name: 'YouTube Music Off',
          template: 'youtubeMusic',
          urlString: 'https://music.youtube.com',
          colorHex: '#FF0000',
          isMuted: false,
          allowBackgroundAudio: false,
          adBlockEnabled: false,
          sortOrder: 1,
          createdAt: '2026-01-02T00:00:00.000Z'
        }
      ]),
      'utf8'
    );

    const loaded = store.loadAccounts();
    expect(loaded[0].adBlockEnabled).toBe(true);
    expect(loaded[0].allowBackgroundAudio).toBe(false);
    expect(loaded[0].keepAliveInBackground).toBe(false);
    expect(loaded[1].adBlockEnabled).toBe(false);
    expect(loaded[1].allowBackgroundAudio).toBe(false);
    expect(loaded[1].keepAliveInBackground).toBe(false);
  });
});
