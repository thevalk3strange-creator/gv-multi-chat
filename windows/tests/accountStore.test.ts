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

  it('persists compact sidebar state and selected account in config.json', () => {
    const store = new AccountStore(tempDir);
    expect(store.loadConfig()).toEqual({ sidebarCompact: false, selectedAccountId: null });

    store.saveConfig({ sidebarCompact: true, selectedAccountId: 'acc-123' });
    expect(store.loadConfig()).toEqual({ sidebarCompact: true, selectedAccountId: 'acc-123' });

    fs.writeFileSync(store.configPath, 'not-json', 'utf8');
    expect(store.loadConfig()).toEqual({ sidebarCompact: false, selectedAccountId: null });
  });
});
