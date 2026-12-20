import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import {
  DEFAULT_PRESET_IDS,
  defaultAllowBackgroundAudioForTemplate,
  getChannelTemplate,
  isValidChannelTemplateId,
  normalizeAccountUrl,
  normalizeHexColor,
  supportsYouTubeAdBlock
} from '../shared/channels';
import {
  DEFAULT_IDLE_SLEEP_TIMEOUT_MINUTES,
  defaultKeepAliveForTemplate,
  sanitizeIdleSleepTimeoutMinutes
} from '../shared/idleSleepPolicy';
import type { AppConfig, ChatAccount } from '../shared/types';

export interface AccountLoadResult {
  accounts: ChatAccount[];
  backupPath: string | null;
  recoveryError: string | null;
}

const DEFAULT_CONFIG: AppConfig = {
  sidebarCompact: false,
  selectedAccountId: null,
  autoPauseInactiveMedia: true,
  idleAutoSleepEnabled: true,
  idleSleepTimeoutMinutes: DEFAULT_IDLE_SLEEP_TIMEOUT_MINUTES
};

/**
 * Atomic JSON persistence for `accounts.json` and `config.json`.
 */
export class AccountStore {
  public readonly storageDir: string;
  public readonly accountsPath: string;
  public readonly configPath: string;

  constructor(storageDir: string) {
    this.storageDir = storageDir;
    this.accountsPath = path.join(storageDir, 'accounts.json');
    this.configPath = path.join(storageDir, 'config.json');
  }

  public static defaultSeedAccounts(): ChatAccount[] {
    const now = new Date().toISOString();
    return DEFAULT_PRESET_IDS.map((templateId, index) => {
      const template = getChannelTemplate(templateId);
      return {
        id: crypto.randomUUID(),
        name: template.displayName,
        template: template.id,
        urlString: template.defaultUrl,
        colorHex: template.defaultColorHex,
        isMuted: false,
        allowBackgroundAudio: defaultAllowBackgroundAudioForTemplate(template.id),
        adBlockEnabled: supportsYouTubeAdBlock(template.id),
        keepAliveInBackground: defaultKeepAliveForTemplate(template.id),
        sortOrder: index,
        createdAt: now
      };
    });
  }

  public loadAccounts(): ChatAccount[] {
    if (!fs.existsSync(this.accountsPath)) {
      const defaults = AccountStore.defaultSeedAccounts();
      this.saveAccounts(defaults);
      return defaults;
    }

    const rawText = fs.readFileSync(this.accountsPath, 'utf8');
    const parsed: unknown = JSON.parse(rawText);
    if (!Array.isArray(parsed)) {
      throw new Error('accounts.json root value must be an array');
    }

    const validated = parsed.map((entry, idx) => this.validateAccountRecord(entry, idx));
    return validated.sort((a, b) => {
      if (a.sortOrder !== b.sortOrder) {
        return a.sortOrder - b.sortOrder;
      }
      return a.createdAt.localeCompare(b.createdAt);
    });
  }

  public loadAccountsWithRecovery(): AccountLoadResult {
    try {
      return {
        accounts: this.loadAccounts(),
        backupPath: null,
        recoveryError: null
      };
    } catch (error) {
      let backupPath: string | null = null;
      if (fs.existsSync(this.accountsPath)) {
        const stamp = new Date().toISOString().replace(/[:.]/g, '-');
        const suffix = crypto.randomBytes(3).toString('hex');
        const candidate = path.join(this.storageDir, `accounts.corrupt-${stamp}-${suffix}.json`);
        try {
          fs.renameSync(this.accountsPath, candidate);
          backupPath = candidate;
        } catch {
          // Best-effort backup; continue to clean seed.
        }
      }

      const defaults = AccountStore.defaultSeedAccounts();
      try {
        this.saveAccounts(defaults);
      } catch {
        // Ignore secondary write error during recovery.
      }
      return {
        accounts: defaults,
        backupPath,
        recoveryError: error instanceof Error ? error.message : String(error)
      };
    }
  }

  public saveAccounts(accounts: ChatAccount[]): void {
    const normalized = accounts.map((account, index) => ({
      ...account,
      sortOrder: index
    }));
    this.writeJsonAtomic(this.accountsPath, normalized);
  }

  public loadConfig(): AppConfig {
    if (!fs.existsSync(this.configPath)) {
      return { ...DEFAULT_CONFIG };
    }
    try {
      const rawText = fs.readFileSync(this.configPath, 'utf8');
      const parsed = JSON.parse(rawText) as Partial<AppConfig> | null;
      if (!parsed || typeof parsed !== 'object') {
        return { ...DEFAULT_CONFIG };
      }
      return {
        sidebarCompact: Boolean(parsed.sidebarCompact),
        selectedAccountId:
          typeof parsed.selectedAccountId === 'string' && parsed.selectedAccountId.trim()
            ? parsed.selectedAccountId
            : null,
        autoPauseInactiveMedia:
          typeof parsed.autoPauseInactiveMedia === 'boolean'
            ? parsed.autoPauseInactiveMedia
            : true,
        idleAutoSleepEnabled:
          typeof parsed.idleAutoSleepEnabled === 'boolean'
            ? parsed.idleAutoSleepEnabled
            : true,
        idleSleepTimeoutMinutes: sanitizeIdleSleepTimeoutMinutes(parsed.idleSleepTimeoutMinutes)
      };
    } catch {
      return { ...DEFAULT_CONFIG };
    }
  }

  public saveConfig(config: AppConfig): void {
    this.writeJsonAtomic(this.configPath, {
      sidebarCompact: Boolean(config.sidebarCompact),
      selectedAccountId: config.selectedAccountId ?? null,
      autoPauseInactiveMedia: config.autoPauseInactiveMedia !== false,
      idleAutoSleepEnabled: config.idleAutoSleepEnabled !== false,
      idleSleepTimeoutMinutes: sanitizeIdleSleepTimeoutMinutes(config.idleSleepTimeoutMinutes)
    });
  }

  private validateAccountRecord(entry: unknown, fallbackIndex: number): ChatAccount {
    if (!entry || typeof entry !== 'object') {
      throw new Error(`Invalid account record at index ${fallbackIndex}`);
    }
    const obj = entry as Record<string, unknown>;
    const id = typeof obj.id === 'string' && obj.id.trim() ? obj.id.trim() : '';
    if (!id) {
      throw new Error(`Missing account id at index ${fallbackIndex}`);
    }

    const templateId =
      typeof obj.template === 'string' && isValidChannelTemplateId(obj.template)
        ? obj.template
        : 'custom';
    const template = getChannelTemplate(templateId);

    const rawName = typeof obj.name === 'string' ? obj.name.trim() : '';
    const name = rawName || template.displayName;

    const rawUrl = typeof obj.urlString === 'string' ? obj.urlString : template.defaultUrl;
    const validUrl = normalizeAccountUrl(rawUrl);
    if (!validUrl) {
      throw new Error(`Invalid URL for account "${name}"`);
    }

    const colorHex = normalizeHexColor(
      typeof obj.colorHex === 'string' ? obj.colorHex : undefined,
      template.defaultColorHex
    );
    const isMuted = Boolean(obj.isMuted);
    const allowBackgroundAudio =
      typeof obj.allowBackgroundAudio === 'boolean'
        ? obj.allowBackgroundAudio
        : defaultAllowBackgroundAudioForTemplate(template.id);
    const adBlockEnabled = supportsYouTubeAdBlock(template.id)
      ? typeof obj.adBlockEnabled === 'boolean'
        ? obj.adBlockEnabled
        : true
      : false;
    const keepAliveInBackground =
      typeof obj.keepAliveInBackground === 'boolean'
        ? obj.keepAliveInBackground
        : !isMuted && defaultKeepAliveForTemplate(template.id);
    const sortOrder =
      typeof obj.sortOrder === 'number' && Number.isFinite(obj.sortOrder)
        ? Math.floor(obj.sortOrder)
        : fallbackIndex;
    const createdAt =
      typeof obj.createdAt === 'string' && !Number.isNaN(Date.parse(obj.createdAt))
        ? obj.createdAt
        : new Date().toISOString();

    return {
      id,
      name,
      template: template.id,
      urlString: validUrl.toString(),
      colorHex,
      isMuted,
      allowBackgroundAudio,
      adBlockEnabled,
      keepAliveInBackground,
      sortOrder,
      createdAt
    };
  }

  private writeJsonAtomic(filePath: string, data: unknown): void {
    fs.mkdirSync(this.storageDir, { recursive: true });
    const tmpPath = path.join(
      this.storageDir,
      `${path.basename(filePath)}.${process.pid}.${Date.now()}.${crypto.randomBytes(3).toString('hex')}.tmp`
    );
    const serialized = JSON.stringify(data, null, 2) + '\n';
    fs.writeFileSync(tmpPath, serialized, { encoding: 'utf8', mode: 0o600 });
    fs.renameSync(tmpPath, filePath);
  }
}
