import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import {
  BrowserWindow,
  Menu,
  app,
  dialog,
  ipcMain,
  shell,
  type IpcMainEvent,
  type IpcMainInvokeEvent
} from 'electron';
import {
  ACCOUNT_COLOR_PRESETS,
  CHANNEL_CATEGORIES,
  CHANNEL_TEMPLATES,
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
  isEffectiveKeepAlive,
  sanitizeIdleSleepTimeoutMinutes
} from '../shared/idleSleepPolicy';
import { isSafeExternalUrl } from '../shared/navigationPolicy';
import type {
  AccountInputPayload,
  AccountUpdatePayload,
  AppConfig,
  ChatAccount,
  IdleSleepTimeoutMinutes,
  PendingQuickReply,
  RendererSnapshot
} from '../shared/types';
import { MAX_UNREAD_COUNT } from '../shared/unreadParser';
import { AccountStore } from './accountStore';
import { buildApplicationMenu } from './appMenu';
import { ChannelManager, type ShortcutAction } from './channelManager';
import { NotificationBridge } from './notificationBridge';

const EXPANDED_SIDEBAR_WIDTH = 240;
const COMPACT_SIDEBAR_WIDTH = 60;
const TOOLBAR_HEIGHT = 48;
const QUICK_REPLY_BAR_HEIGHT = 44;

const ALLOWED_FAVICON_MIME_TYPES = new Set([
  'image/png',
  'image/x-icon',
  'image/vnd.microsoft.icon',
  'image/jpeg',
  'image/webp',
  'image/gif'
]);

const gotSingleInstanceLock = app.requestSingleInstanceLock();
if (!gotSingleInstanceLock) {
  app.quit();
}

let mainWindow: BrowserWindow | null = null;
let accountStore: AccountStore;
let channelManager: ChannelManager;
let notificationBridge: NotificationBridge;
let accounts: ChatAccount[] = [];
let appConfig: AppConfig = {
  sidebarCompact: false,
  selectedAccountId: null,
  autoPauseInactiveMedia: true,
  idleAutoSleepEnabled: true,
  idleSleepTimeoutMinutes: DEFAULT_IDLE_SLEEP_TIMEOUT_MINUTES
};
let iconUrlMap: Record<string, string> = {};
let idleSweepTimer: ReturnType<typeof setInterval> | null = null;
let isIdleSweepRunning = false;

function resolveAssetsDir(): string {
  const packagedAssets = path.join(process.resourcesPath, 'assets');
  const localAssets = path.join(__dirname, '..', '..', 'assets');
  const candidates = app.isPackaged
    ? [packagedAssets, localAssets]
    : [localAssets, packagedAssets];
  for (const candidate of candidates) {
    if (fs.existsSync(candidate)) {
      return candidate;
    }
  }
  return candidates[0];
}

function loadIconUrlMap(): Record<string, string> {
  const assetsDir = resolveAssetsDir();
  const iconsDir = path.join(assetsDir, 'icons');
  const map: Record<string, string> = {};

  for (const template of CHANNEL_TEMPLATES) {
    if (!template.iconResourceName) {
      continue;
    }
    const pngPath = path.join(iconsDir, `${template.iconResourceName}.png`);
    if (fs.existsSync(pngPath)) {
      map[template.id] = pathToFileURL(pngPath).toString();
    }
  }
  return map;
}

function getSelectedAccount(): ChatAccount | undefined {
  if (!appConfig.selectedAccountId) {
    return undefined;
  }
  return accounts.find((acc) => acc.id === appConfig.selectedAccountId);
}

function computeTotalUnread(): number {
  const unreadMap = channelManager.getUnreadCounts();
  let sum = 0;
  for (const account of accounts) {
    if (account.isMuted) {
      continue;
    }
    const count = unreadMap[account.id] ?? 0;
    sum = Math.min(sum + Math.max(0, count), MAX_UNREAD_COUNT);
  }
  return sum;
}

function buildSnapshot(): RendererSnapshot {
  return {
    accounts: accounts.map((a) => ({ ...a })),
    selectedAccountId: appConfig.selectedAccountId,
    sidebarCompact: appConfig.sidebarCompact,
    autoPauseInactiveMedia: appConfig.autoPauseInactiveMedia,
    idleAutoSleepEnabled: appConfig.idleAutoSleepEnabled,
    idleSleepTimeoutMinutes: appConfig.idleSleepTimeoutMinutes,
    loadedAccountIds: channelManager.getLoadedAccountIds(),
    manuallySleptAccountIds: channelManager.getManuallySleptAccountIds(),
    lastKnownUrls: channelManager.getLastKnownUrls(),
    unreadCounts: channelManager.getUnreadCounts(),
    totalUnread: computeTotalUnread(),
    navigationStates: channelManager.getNavigationStates(),
    templates: CHANNEL_TEMPLATES,
    categories: CHANNEL_CATEGORIES,
    colorPresets: ACCOUNT_COLOR_PRESETS,
    iconUrls: iconUrlMap,
    platform: process.platform,
    pendingQuickReply: notificationBridge.getActivePendingQuickReply()
  };
}

function refreshApplicationMenu(): void {
  Menu.setApplicationMenu(
    buildApplicationMenu(handleShortcutCommand, {
      autoPauseInactiveMedia: appConfig.autoPauseInactiveMedia,
      idleAutoSleepEnabled: appConfig.idleAutoSleepEnabled,
      idleSleepTimeoutMinutes: appConfig.idleSleepTimeoutMinutes
    })
  );
}

function updateChannelLayout(): void {
  const sidebarWidth = appConfig.sidebarCompact ? COMPACT_SIDEBAR_WIDTH : EXPANDED_SIDEBAR_WIDTH;
  const quickReplyHeight = notificationBridge.getActivePendingQuickReply() ? QUICK_REPLY_BAR_HEIGHT : 0;
  channelManager.setLayout(sidebarWidth, TOOLBAR_HEIGHT + quickReplyHeight);
}

function broadcastState(): void {
  const totalUnread = computeTotalUnread();
  notificationBridge.updateTaskbarBadge(totalUnread);
  updateChannelLayout();

  if (mainWindow && !mainWindow.isDestroyed()) {
    mainWindow.webContents.send('app:stateChanged', buildSnapshot());
  }
}

function sendStatusBanner(message: string, isError: boolean): void {
  if (mainWindow && !mainWindow.isDestroyed()) {
    mainWindow.webContents.send('app:statusBanner', { message, isError });
  }
}

function selectAccountById(accountId: string | null): void {
  if (!accountId) {
    appConfig.selectedAccountId = null;
    accountStore.saveConfig(appConfig);
    channelManager.selectAccount(undefined);
    broadcastState();
    return;
  }

  const found = accounts.find((acc) => acc.id === accountId);
  if (!found) {
    return;
  }
  appConfig.selectedAccountId = found.id;
  accountStore.saveConfig(appConfig);
  channelManager.selectAccount(found);
  broadcastState();
}

function focusAndSelectAccount(accountId: string): void {
  if (mainWindow && !mainWindow.isDestroyed()) {
    if (mainWindow.isMinimized()) {
      mainWindow.restore();
    }
    mainWindow.show();
    mainWindow.focus();
  }
  selectAccountById(accountId);
}

function handleShortcutCommand(action: ShortcutAction): void {
  switch (action.type) {
    case 'selectIndex': {
      const target = accounts[action.index - 1];
      if (target) {
        selectAccountById(target.id);
      }
      break;
    }
    case 'reload': {
      if (appConfig.selectedAccountId) {
        channelManager.reloadAccount(appConfig.selectedAccountId, action.bypassCache);
      }
      break;
    }
    case 'addAccount': {
      if (mainWindow && !mainWindow.isDestroyed()) {
        mainWindow.webContents.send('app:openAddModal');
      }
      break;
    }
    case 'toggleSidebar': {
      appConfig.sidebarCompact = !appConfig.sidebarCompact;
      accountStore.saveConfig(appConfig);
      broadcastState();
      break;
    }
    case 'goBack': {
      if (appConfig.selectedAccountId) {
        channelManager.goBack(appConfig.selectedAccountId);
      }
      break;
    }
    case 'goForward': {
      if (appConfig.selectedAccountId) {
        channelManager.goForward(appConfig.selectedAccountId);
      }
      break;
    }
    case 'toggleMute': {
      if (appConfig.selectedAccountId) {
        toggleMuteById(appConfig.selectedAccountId);
      }
      break;
    }
    case 'toggleAutoPauseInactiveMedia': {
      toggleAutoPauseInactiveMedia();
      break;
    }
    case 'sleepAllIdleTabs': {
      void sleepAllIdleTabsAction();
      break;
    }
    case 'toggleIdleAutoSleep': {
      setIdleAutoSleepEnabled(!appConfig.idleAutoSleepEnabled);
      break;
    }
    case 'setIdleSleepTimeoutMinutes': {
      setIdleSleepTimeoutMinutes(action.minutes);
      break;
    }
    case 'toggleChannelDevTools': {
      if (appConfig.selectedAccountId) {
        channelManager.toggleChannelDevTools(appConfig.selectedAccountId);
      }
      break;
    }
  }
}

function toggleAutoPauseInactiveMedia(): boolean {
  appConfig.autoPauseInactiveMedia = !appConfig.autoPauseInactiveMedia;
  accountStore.saveConfig(appConfig);
  channelManager.setAutoPauseInactiveMedia(appConfig.autoPauseInactiveMedia);
  refreshApplicationMenu();
  broadcastState();
  sendStatusBanner(
    appConfig.autoPauseInactiveMedia
      ? 'Auto-Pause Inactive Media enabled.'
      : 'Auto-Pause Inactive Media disabled.',
    false
  );
  return appConfig.autoPauseInactiveMedia;
}

function setIdleAutoSleepEnabled(enabled: boolean): boolean {
  appConfig.idleAutoSleepEnabled = Boolean(enabled);
  accountStore.saveConfig(appConfig);
  if (appConfig.idleAutoSleepEnabled) {
    for (const id of channelManager.getLoadedAccountIds()) {
      channelManager.markAccountBecameSleepEligible(id);
    }
  }
  refreshApplicationMenu();
  broadcastState();
  sendStatusBanner(
    appConfig.idleAutoSleepEnabled
      ? `Idle Auto-Sleep enabled (${appConfig.idleSleepTimeoutMinutes} minutes).`
      : 'Idle Auto-Sleep disabled.',
    false
  );
  return appConfig.idleAutoSleepEnabled;
}

function setIdleSleepTimeoutMinutes(minutes: IdleSleepTimeoutMinutes): IdleSleepTimeoutMinutes {
  const sanitized = sanitizeIdleSleepTimeoutMinutes(minutes);
  appConfig.idleSleepTimeoutMinutes = sanitized;
  accountStore.saveConfig(appConfig);
  refreshApplicationMenu();
  broadcastState();
  sendStatusBanner(`Idle Auto-Sleep timeout set to ${sanitized} minutes.`, false);
  return sanitized;
}

function sleepAccountById(accountId: string): void {
  const target = accounts.find((acc) => acc.id === accountId);
  if (!target) {
    return;
  }
  channelManager.sleepAccount(accountId, true);
  broadcastState();
  sendStatusBanner(`Slept ${target.name} to free RAM.`, false);
}

function wakeAccountById(accountId: string, select = true): void {
  const target = accounts.find((acc) => acc.id === accountId);
  if (!target) {
    return;
  }
  if (select) {
    appConfig.selectedAccountId = target.id;
    accountStore.saveConfig(appConfig);
  }
  channelManager.wakeAccount(target, select);
  broadcastState();
}

async function sleepAllIdleTabsAction(): Promise<number> {
  const sleptCount = await channelManager.sleepAllIdleTabs(accounts);
  broadcastState();
  if (sleptCount > 0) {
    const suffix = sleptCount === 1 ? 'tab' : 'tabs';
    sendStatusBanner(`Slept ${sleptCount} idle ${suffix} to free RAM.`, false);
  } else {
    sendStatusBanner('No sleep-eligible idle tabs right now.', false);
  }
  return sleptCount;
}

function toggleKeepAliveInBackgroundById(accountId: string): void {
  const target = accounts.find((acc) => acc.id === accountId);
  if (!target) {
    return;
  }
  target.keepAliveInBackground = !target.keepAliveInBackground;
  accountStore.saveAccounts(accounts);
  if (isEffectiveKeepAlive(target)) {
    if (!channelManager.isAccountLoaded(accountId)) {
      channelManager.wakeAccount(target, false);
    }
    sendStatusBanner(`Keep Alive enabled for ${target.name}.`, false);
  } else {
    channelManager.markAccountBecameSleepEligible(accountId);
    sendStatusBanner(
      target.isMuted
        ? `${target.name} is muted and will auto-sleep when idle.`
        : `Idle auto-sleep enabled for ${target.name}.`,
      false
    );
  }
  broadcastState();
}

function startIdleSleepSweepTimer(): void {
  if (idleSweepTimer) {
    clearInterval(idleSweepTimer);
  }
  idleSweepTimer = setInterval(() => {
    if (isIdleSweepRunning || !appConfig.idleAutoSleepEnabled) {
      return;
    }
    isIdleSweepRunning = true;
    void channelManager
      .runIdleSleepSweep(accounts, {
        idleAutoSleepEnabled: appConfig.idleAutoSleepEnabled,
        timeoutMs: appConfig.idleSleepTimeoutMinutes * 60_000
      })
      .then((sleptCount) => {
        if (sleptCount > 0) {
          broadcastState();
        }
      })
      .finally(() => {
        isIdleSweepRunning = false;
      });
  }, 30_000);
}

function stopIdleSleepSweepTimer(): void {
  if (idleSweepTimer) {
    clearInterval(idleSweepTimer);
    idleSweepTimer = null;
  }
}

function toggleAllowBackgroundAudioById(accountId: string): void {
  const target = accounts.find((acc) => acc.id === accountId);
  if (!target) {
    return;
  }
  target.allowBackgroundAudio = !target.allowBackgroundAudio;
  accountStore.saveAccounts(accounts);
  channelManager.syncBackgroundMediaStateForAccount(accountId);
  broadcastState();
  sendStatusBanner(
    target.allowBackgroundAudio
      ? `Background audio allowed for ${target.name}.`
      : `Auto-pause restored for ${target.name}.`,
    false
  );
}

function toggleYouTubeAdBlockById(accountId: string): void {
  const target = accounts.find((acc) => acc.id === accountId);
  if (!target || !supportsYouTubeAdBlock(target.template)) {
    return;
  }
  target.adBlockEnabled = !target.adBlockEnabled;
  accountStore.saveAccounts(accounts);
  channelManager.syncYouTubeAdBlockStateForAccount(accountId);
  broadcastState();
  sendStatusBanner(
    target.adBlockEnabled
      ? `YouTube Ad-Block enabled for ${target.name}.`
      : `YouTube Ad-Block disabled for ${target.name}.`,
    false
  );
}

function toggleMuteById(accountId: string): void {
  const target = accounts.find((acc) => acc.id === accountId);
  if (!target) {
    return;
  }
  target.isMuted = !target.isMuted;
  accountStore.saveAccounts(accounts);
  channelManager.syncDomObserverStateForAccount(accountId);
  if (target.isMuted) {
    channelManager.markAccountBecameSleepEligible(accountId);
  } else if (
    isEffectiveKeepAlive(target) &&
    !channelManager.isAccountLoaded(accountId) &&
    !channelManager.getManuallySleptAccountIds().includes(accountId)
  ) {
    channelManager.wakeAccount(target, false);
  }
  broadcastState();
}

function moveAccountByOffset(accountId: string, offset: -1 | 1): void {
  const index = accounts.findIndex((acc) => acc.id === accountId);
  if (index === -1) {
    return;
  }
  const targetIndex = index + offset;
  if (targetIndex < 0 || targetIndex >= accounts.length) {
    return;
  }
  const [moved] = accounts.splice(index, 1);
  accounts.splice(targetIndex, 0, moved);
  accountStore.saveAccounts(accounts);
  broadcastState();
}

function reorderAccountById(sourceId: string, targetId: string): void {
  if (sourceId === targetId) {
    return;
  }
  const sourceIndex = accounts.findIndex((acc) => acc.id === sourceId);
  const targetIndex = accounts.findIndex((acc) => acc.id === targetId);
  if (sourceIndex === -1 || targetIndex === -1) {
    return;
  }
  const [moved] = accounts.splice(sourceIndex, 1);
  accounts.splice(targetIndex, 0, moved);
  accountStore.saveAccounts(accounts);
  broadcastState();
}

async function removeAccountById(accountId: string): Promise<void> {
  const index = accounts.findIndex((acc) => acc.id === accountId);
  if (index === -1) {
    return;
  }
  accounts.splice(index, 1);
  accountStore.saveAccounts(accounts);
  notificationBridge.clearAccountNotifications(accountId);
  await channelManager.removeAccount(accountId, true);

  if (appConfig.selectedAccountId === accountId) {
    const nextAccount = accounts[Math.min(index, accounts.length - 1)] ?? null;
    appConfig.selectedAccountId = nextAccount?.id ?? null;
    accountStore.saveConfig(appConfig);
    channelManager.selectAccount(nextAccount ?? undefined);
  }
  broadcastState();
}

function assertShellSender(event: IpcMainInvokeEvent): void {
  if (!mainWindow || mainWindow.isDestroyed() || event.sender.id !== mainWindow.webContents.id) {
    throw new Error('Unauthorized IPC sender');
  }
}

function validateAccountInput(raw: unknown): AccountInputPayload {
  if (!raw || typeof raw !== 'object') {
    throw new Error('Invalid account payload');
  }
  const obj = raw as Record<string, unknown>;
  const templateId =
    typeof obj.template === 'string' && isValidChannelTemplateId(obj.template)
      ? obj.template
      : 'custom';
  const template = getChannelTemplate(templateId);

  const rawName = typeof obj.name === 'string' ? obj.name.trim().slice(0, 80) : '';
  const name = rawName || template.displayName;

  const rawUrl = typeof obj.urlString === 'string' ? obj.urlString : template.defaultUrl;
  const parsedUrl = normalizeAccountUrl(rawUrl);
  if (!parsedUrl) {
    throw new Error('Please enter a valid http:// or https:// URL.');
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

  return {
    name,
    template: template.id,
    urlString: parsedUrl.toString(),
    colorHex,
    isMuted,
    allowBackgroundAudio,
    adBlockEnabled,
    keepAliveInBackground
  };
}

function showAccountContextMenu(accountId: string): void {
  if (!mainWindow || mainWindow.isDestroyed()) {
    return;
  }
  const index = accounts.findIndex((acc) => acc.id === accountId);
  if (index === -1) {
    return;
  }
  const account = accounts[index];
  const isLoaded = channelManager.isAccountLoaded(account.id);
  const menu = Menu.buildFromTemplate([
    isLoaded
      ? {
          label: 'Sleep Tab (Free RAM)',
          click: () => sleepAccountById(account.id)
        }
      : {
          label: 'Wake Tab',
          click: () => wakeAccountById(account.id, true)
        },
    {
      label: 'Reload',
      click: () => {
        selectAccountById(account.id);
        channelManager.reloadAccount(account.id, false);
      }
    },
    {
      label: 'Hard Reload (Bypass Cache)',
      click: () => {
        selectAccountById(account.id);
        channelManager.reloadAccount(account.id, true);
      }
    },
    { type: 'separator' },
    {
      label: account.isMuted ? 'Unmute Notifications' : 'Mute Notifications',
      click: () => toggleMuteById(account.id)
    },
    {
      label: account.allowBackgroundAudio ? 'Pause Media When Inactive' : 'Allow Background Audio',
      click: () => toggleAllowBackgroundAudioById(account.id)
    },
    ...(supportsYouTubeAdBlock(account.template)
      ? [
          {
            label: account.adBlockEnabled ? 'Disable YouTube Ad-Block' : 'Enable YouTube Ad-Block',
            click: () => toggleYouTubeAdBlockById(account.id)
          }
        ]
      : []),
    {
      label: account.keepAliveInBackground
        ? 'Allow Auto-Sleep When Idle'
        : 'Keep Alive (Prevent Auto-Sleep)',
      click: () => toggleKeepAliveInBackgroundById(account.id)
    },
    {
      label: 'Edit Account...',
      click: () => {
        if (mainWindow && !mainWindow.isDestroyed()) {
          mainWindow.webContents.send('app:openEditModal', { ...account });
        }
      }
    },
    { type: 'separator' },
    {
      label: 'Move Up',
      enabled: index > 0,
      click: () => moveAccountByOffset(account.id, -1)
    },
    {
      label: 'Move Down',
      enabled: index < accounts.length - 1,
      click: () => moveAccountByOffset(account.id, 1)
    },
    { type: 'separator' },
    {
      label: 'Remove Account...',
      click: () => {
        if (mainWindow && !mainWindow.isDestroyed()) {
          mainWindow.webContents.send('app:confirmRemoveAccount', { ...account });
        }
      }
    }
  ]);

  menu.popup({ window: mainWindow });
}

function sniffRasterImageMime(bytes: Buffer): string | null {
  if (bytes.length < 4) return null;
  if (bytes[0] === 0x89 && bytes[1] === 0x50 && bytes[2] === 0x4e && bytes[3] === 0x47) {
    return 'image/png';
  }
  if (bytes[0] === 0x00 && bytes[1] === 0x00 && bytes[2] === 0x01 && bytes[3] === 0x00) {
    return 'image/x-icon';
  }
  if (bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff) {
    return 'image/jpeg';
  }
  if (bytes[0] === 0x47 && bytes[1] === 0x49 && bytes[2] === 0x46) {
    return 'image/gif';
  }
  if (bytes.length >= 12 && bytes.subarray(0, 4).toString('ascii') === 'RIFF' && bytes.subarray(8, 12).toString('ascii') === 'WEBP') {
    return 'image/webp';
  }
  return null;
}

async function fetchSafeFaviconDataUrl(rawUrl: string): Promise<string | null> {
  const parsed = normalizeAccountUrl(rawUrl);
  if (!parsed) {
    return null;
  }

  const candidates = [
    `${parsed.origin}/apple-touch-icon.png`,
    `${parsed.origin}/favicon.ico`
  ];

  for (const candidate of candidates) {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 5000);
    try {
      const response = await fetch(candidate, {
        signal: controller.signal,
        headers: {
          'User-Agent': channelManager.getDesktopUserAgent()
        }
      });
      if (!response.ok) {
        continue;
      }
      const contentType = (response.headers.get('content-type') || '').split(';')[0].trim().toLowerCase();
      if (contentType && !ALLOWED_FAVICON_MIME_TYPES.has(contentType)) {
        continue;
      }
      const arrayBuf = await response.arrayBuffer();
      if (arrayBuf.byteLength === 0 || arrayBuf.byteLength > 512_000) {
        continue;
      }
      const buffer = Buffer.from(arrayBuf);
      const sniffedMime = sniffRasterImageMime(buffer);
      if (!sniffedMime) {
        continue;
      }
      const mime = ALLOWED_FAVICON_MIME_TYPES.has(contentType) ? contentType : sniffedMime;
      return `data:${mime};base64,${buffer.toString('base64')}`;
    } catch {
      // Try next candidate.
    } finally {
      clearTimeout(timer);
    }
  }
  return null;
}

function registerIpcHandlers(): void {
  ipcMain.handle('app:getSnapshot', (event) => {
    assertShellSender(event);
    return buildSnapshot();
  });

  ipcMain.handle('accounts:select', (event, rawAccountId: unknown) => {
    assertShellSender(event);
    if (typeof rawAccountId !== 'string') {
      throw new Error('Invalid accountId');
    }
    selectAccountById(rawAccountId);
  });

  ipcMain.handle('accounts:add', (event, rawPayload: unknown) => {
    assertShellSender(event);
    const input = validateAccountInput(rawPayload);
    const newAccount: ChatAccount = {
      id: crypto.randomUUID(),
      name: input.name,
      template: input.template,
      urlString: input.urlString,
      colorHex: input.colorHex,
      isMuted: input.isMuted,
      allowBackgroundAudio: input.allowBackgroundAudio,
      adBlockEnabled: Boolean(input.adBlockEnabled),
      keepAliveInBackground:
        input.keepAliveInBackground ?? (!input.isMuted && defaultKeepAliveForTemplate(input.template)),
      sortOrder: accounts.length,
      createdAt: new Date().toISOString()
    };
    accounts.push(newAccount);
    accountStore.saveAccounts(accounts);
    appConfig.selectedAccountId = newAccount.id;
    accountStore.saveConfig(appConfig);
    channelManager.selectAccount(newAccount);
    broadcastState();
    return newAccount;
  });

  ipcMain.handle('accounts:update', (event, rawPayload: unknown) => {
    assertShellSender(event);
    if (!rawPayload || typeof rawPayload !== 'object') {
      throw new Error('Invalid update payload');
    }
    const rawId = (rawPayload as AccountUpdatePayload).id;
    if (typeof rawId !== 'string') {
      throw new Error('Missing account id');
    }
    const existing = accounts.find((acc) => acc.id === rawId);
    if (!existing) {
      return null;
    }

    const input = validateAccountInput(rawPayload);
    const previousUrl = existing.urlString;
    const wasEffectiveKeepAlive = isEffectiveKeepAlive(existing);
    existing.name = input.name;
    existing.template = input.template;
    existing.urlString = input.urlString;
    existing.colorHex = input.colorHex;
    existing.isMuted = input.isMuted;
    existing.allowBackgroundAudio = input.allowBackgroundAudio;
    existing.adBlockEnabled = Boolean(input.adBlockEnabled);
    if (typeof input.keepAliveInBackground === 'boolean') {
      existing.keepAliveInBackground = input.keepAliveInBackground;
    }

    const isNowEffectiveKeepAlive = isEffectiveKeepAlive(existing);
    accountStore.saveAccounts(accounts);
    channelManager.updateAccountUrlIfChanged(existing, previousUrl);
    channelManager.syncBackgroundMediaStateForAccount(existing.id);
    channelManager.syncYouTubeAdBlockStateForAccount(existing.id);
    channelManager.syncDomObserverStateForAccount(existing.id);
    if (wasEffectiveKeepAlive && !isNowEffectiveKeepAlive) {
      channelManager.markAccountBecameSleepEligible(existing.id);
    } else if (!wasEffectiveKeepAlive && isNowEffectiveKeepAlive && !channelManager.isAccountLoaded(existing.id)) {
      channelManager.wakeAccount(existing, false);
    }
    broadcastState();
    return { ...existing };
  });

  ipcMain.handle('accounts:remove', async (event, rawAccountId: unknown) => {
    assertShellSender(event);
    if (typeof rawAccountId !== 'string') {
      throw new Error('Invalid accountId');
    }
    await removeAccountById(rawAccountId);
  });

  ipcMain.handle('accounts:toggleMute', (event, rawAccountId: unknown) => {
    assertShellSender(event);
    if (typeof rawAccountId !== 'string') {
      throw new Error('Invalid accountId');
    }
    toggleMuteById(rawAccountId);
  });

  ipcMain.handle('accounts:toggleAllowBackgroundAudio', (event, rawAccountId: unknown) => {
    assertShellSender(event);
    if (typeof rawAccountId !== 'string') {
      throw new Error('Invalid accountId');
    }
    toggleAllowBackgroundAudioById(rawAccountId);
  });

  ipcMain.handle('accounts:toggleYouTubeAdBlock', (event, rawAccountId: unknown) => {
    assertShellSender(event);
    if (typeof rawAccountId !== 'string') {
      throw new Error('Invalid accountId');
    }
    toggleYouTubeAdBlockById(rawAccountId);
  });

  ipcMain.handle('accounts:toggleKeepAliveInBackground', (event, rawAccountId: unknown) => {
    assertShellSender(event);
    if (typeof rawAccountId !== 'string') {
      throw new Error('Invalid accountId');
    }
    toggleKeepAliveInBackgroundById(rawAccountId);
  });

  ipcMain.handle('app:toggleAutoPauseInactiveMedia', (event) => {
    assertShellSender(event);
    return toggleAutoPauseInactiveMedia();
  });

  ipcMain.handle('accounts:sleep', (event, rawAccountId: unknown) => {
    assertShellSender(event);
    if (typeof rawAccountId !== 'string') {
      throw new Error('Invalid accountId');
    }
    sleepAccountById(rawAccountId);
  });

  ipcMain.handle('accounts:wake', (event, rawAccountId: unknown) => {
    assertShellSender(event);
    if (typeof rawAccountId !== 'string') {
      throw new Error('Invalid accountId');
    }
    wakeAccountById(rawAccountId, true);
  });

  ipcMain.handle('app:sleepAllIdleTabs', async (event) => {
    assertShellSender(event);
    return sleepAllIdleTabsAction();
  });

  ipcMain.handle('app:setIdleAutoSleepEnabled', (event, rawEnabled: unknown) => {
    assertShellSender(event);
    return setIdleAutoSleepEnabled(Boolean(rawEnabled));
  });

  ipcMain.handle('app:setIdleSleepTimeoutMinutes', (event, rawMinutes: unknown) => {
    assertShellSender(event);
    return setIdleSleepTimeoutMinutes(sanitizeIdleSleepTimeoutMinutes(rawMinutes));
  });

  ipcMain.handle('accounts:move', (event, rawAccountId: unknown, rawOffset: unknown) => {
    assertShellSender(event);
    if (typeof rawAccountId !== 'string' || (rawOffset !== -1 && rawOffset !== 1)) {
      throw new Error('Invalid move arguments');
    }
    moveAccountByOffset(rawAccountId, rawOffset);
  });

  ipcMain.handle('accounts:reorder', (event, rawSourceId: unknown, rawTargetId: unknown) => {
    assertShellSender(event);
    if (typeof rawSourceId !== 'string' || typeof rawTargetId !== 'string') {
      throw new Error('Invalid reorder arguments');
    }
    reorderAccountById(rawSourceId, rawTargetId);
  });

  ipcMain.handle('accounts:contextMenu', (event, rawAccountId: unknown) => {
    assertShellSender(event);
    if (typeof rawAccountId !== 'string') {
      throw new Error('Invalid accountId');
    }
    showAccountContextMenu(rawAccountId);
  });

  ipcMain.handle('channel:reload', (event, rawAccountId: unknown, rawBypassCache: unknown) => {
    assertShellSender(event);
    if (typeof rawAccountId !== 'string') {
      throw new Error('Invalid accountId');
    }
    const wasLoaded = channelManager.isAccountLoaded(rawAccountId);
    channelManager.reloadAccount(rawAccountId, Boolean(rawBypassCache));
    if (!wasLoaded) {
      broadcastState();
    }
  });

  ipcMain.handle('channel:goBack', (event) => {
    assertShellSender(event);
    if (appConfig.selectedAccountId) {
      channelManager.goBack(appConfig.selectedAccountId);
    }
  });

  ipcMain.handle('channel:goForward', (event) => {
    assertShellSender(event);
    if (appConfig.selectedAccountId) {
      channelManager.goForward(appConfig.selectedAccountId);
    }
  });

  ipcMain.handle('channel:openInBrowser', async (event) => {
    assertShellSender(event);
    const account = getSelectedAccount();
    if (!account) {
      return;
    }
    const targetUrl = channelManager.getCurrentUrl(account.id) || account.urlString;
    if (isSafeExternalUrl(targetUrl)) {
      await shell.openExternal(targetUrl);
    }
  });

  ipcMain.handle('app:toggleSidebar', (event) => {
    assertShellSender(event);
    appConfig.sidebarCompact = !appConfig.sidebarCompact;
    accountStore.saveConfig(appConfig);
    broadcastState();
    return appConfig.sidebarCompact;
  });

  ipcMain.handle('app:setModalOpen', (event, isOpen: unknown) => {
    assertShellSender(event);
    channelManager.setModalOpen(Boolean(isOpen));
  });

  ipcMain.handle('app:fetchFavicon', async (event, rawUrl: unknown) => {
    assertShellSender(event);
    if (typeof rawUrl !== 'string') {
      return null;
    }
    return fetchSafeFaviconDataUrl(rawUrl);
  });

  ipcMain.handle('quickReply:submit', async (event, rawNotificationId: unknown, rawText: unknown) => {
    assertShellSender(event);
    if (typeof rawNotificationId !== 'string' || typeof rawText !== 'string') {
      return { sent: false, reason: 'Invalid quick reply payload.' };
    }
    return notificationBridge.handleQuickReplySubmission(rawNotificationId, rawText);
  });

  ipcMain.handle('quickReply:dismiss', (event, rawNotificationId: unknown) => {
    assertShellSender(event);
    if (typeof rawNotificationId === 'string') {
      notificationBridge.dismissQuickReply(rawNotificationId);
      broadcastState();
    }
  });

  // Channel WebContentsView -> Main bridge (validated strictly by registered WebContents ID)
  ipcMain.on('channel:unread', (event: IpcMainEvent, payload: unknown) => {
    if (!channelManager.getAccountIdForWebContents(event.sender.id)) {
      return;
    }
    if (!payload || typeof payload !== 'object') {
      return;
    }
    const data = payload as Record<string, unknown>;
    channelManager.handleUnreadIpc(event.sender.id, data.title, data.domCount);
  });

  ipcMain.on('channel:notification', (event: IpcMainEvent, payload: unknown) => {
    if (!channelManager.getAccountIdForWebContents(event.sender.id)) {
      return;
    }
    if (!payload || typeof payload !== 'object') {
      return;
    }
    const data = payload as Record<string, unknown>;
    channelManager.handleNotificationIpc(event.sender.id, data.title, data.body);
  });
}

function createMainWindow(): void {
  const assetsDir = resolveAssetsDir();
  const windowIconPath =
    process.platform === 'win32'
      ? path.join(assetsDir, 'icon.ico')
      : path.join(assetsDir, 'icon.png');

  mainWindow = new BrowserWindow({
    width: 1280,
    height: 820,
    minWidth: 920,
    minHeight: 600,
    title: 'GV MultiChat',
    icon: fs.existsSync(windowIconPath) ? windowIconPath : undefined,
    backgroundColor: '#0F172A',
    webPreferences: {
      preload: path.join(__dirname, '..', 'preload', 'shellPreload.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true
    }
  });

  // Prevent the shell renderer from navigating away or opening unexpected popups.
  mainWindow.webContents.on('will-navigate', (event, url) => {
    if (!url.startsWith('file://')) {
      event.preventDefault();
    }
  });
  mainWindow.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));

  mainWindow.on('resize', () => updateChannelLayout());
  mainWindow.on('maximize', () => updateChannelLayout());
  mainWindow.on('unmaximize', () => updateChannelLayout());
  mainWindow.on('minimize', () => {
    channelManager.setWindowHiddenOrMinimized(true);
  });
  mainWindow.on('hide', () => {
    channelManager.setWindowHiddenOrMinimized(true);
  });
  mainWindow.on('restore', () => {
    channelManager.setWindowHiddenOrMinimized(false);
    updateChannelLayout();
  });
  mainWindow.on('show', () => {
    channelManager.setWindowHiddenOrMinimized(false);
    updateChannelLayout();
  });

  mainWindow.on('closed', () => {
    mainWindow = null;
  });

  const rendererHtmlPath = path.join(__dirname, '..', 'renderer', 'index.html');
  void mainWindow.loadFile(rendererHtmlPath).then(() => {
    const selected = getSelectedAccount();
    channelManager.selectAccount(selected);
    channelManager.preloadEligibleAccounts(accounts);
    startIdleSleepSweepTimer();
    broadcastState();
  });
}

if (gotSingleInstanceLock) {
  app.setAppUserModelId('com.gv.multichat');
  // Allow seamless next-track transitions and background audio playback (e.g. SoundCloud, YouTube Music)
  // while mediaPolicy still enforces Auto-Pause Inactive Media for non-background-audio tabs.
  app.commandLine.appendSwitch('autoplay-policy', 'no-user-gesture-required');

  app.on('second-instance', () => {
    if (mainWindow && !mainWindow.isDestroyed()) {
      if (mainWindow.isMinimized()) {
        mainWindow.restore();
      }
      mainWindow.show();
      mainWindow.focus();
    }
  });

  app.whenReady().then(() => {
    const userDataDir = app.getPath('userData');
    accountStore = new AccountStore(userDataDir);
    iconUrlMap = loadIconUrlMap();

    const loadResult = accountStore.loadAccountsWithRecovery();
    accounts = loadResult.accounts;
    appConfig = accountStore.loadConfig();

    if (!appConfig.selectedAccountId || !accounts.some((acc) => acc.id === appConfig.selectedAccountId)) {
      appConfig.selectedAccountId = accounts[0]?.id ?? null;
      accountStore.saveConfig(appConfig);
    }

    channelManager = new ChannelManager({
      getMainWindow: () => mainWindow,
      getAccount: (id) => accounts.find((acc) => acc.id === id),
      onUnreadCountChanged: (accountId, previousCount, newCount, currentUrl) => {
        const account = accounts.find((acc) => acc.id === accountId);
        if (account) {
          notificationBridge.postUnreadIncreaseIfEligible(account, previousCount, newCount, currentUrl);
        }
        broadcastState();
      },
      onWebNotification: (accountId, title, body, currentUrl) => {
        const account = accounts.find((acc) => acc.id === accountId);
        if (account) {
          notificationBridge.postWebNotificationIfEligible(account, title, body, currentUrl);
        }
      },
      onNavigationStateChanged: () => {
        broadcastState();
      },
      onStatusMessage: (message, isError) => {
        sendStatusBanner(message, isError);
      },
      onShortcutCommand: handleShortcutCommand
    });

    app.userAgentFallback = channelManager.getDesktopUserAgent();
    channelManager.setAutoPauseInactiveMedia(appConfig.autoPauseInactiveMedia);

    notificationBridge = new NotificationBridge({
      getMainWindow: () => mainWindow,
      getAccount: (id) => accounts.find((acc) => acc.id === id),
      isAppFocused: () => Boolean(mainWindow && !mainWindow.isDestroyed() && mainWindow.isFocused()),
      focusAndSelectAccount: (id) => focusAndSelectAccount(id),
      probeActiveConversation: (id) => channelManager.probeActiveConversation(id),
      sendReplyIntoActiveComposer: (id, text) => channelManager.sendReplyIntoActiveComposer(id, text),
      onPendingQuickReplyChanged: (_pending: PendingQuickReply | null) => {
        broadcastState();
      },
      onQuickReplyDraftRequired: (accountId, senderTitle, draftText, reason) => {
        const pending = notificationBridge.getActivePendingQuickReply();
        if (mainWindow && !mainWindow.isDestroyed() && pending) {
          mainWindow.webContents.send('app:quickReplyDraft', {
            notificationId: pending.notificationId,
            accountId,
            senderTitle,
            draftText,
            reason
          });
        }
      },
      onStatusMessage: (message, isError) => {
        sendStatusBanner(message, isError);
      }
    });

    refreshApplicationMenu();
    registerIpcHandlers();
    createMainWindow();

    if (loadResult.recoveryError) {
      const msg = loadResult.backupPath
        ? `Recovered from unreadable accounts.json (backup: ${path.basename(loadResult.backupPath)}).`
        : `Failed to read accounts.json: ${loadResult.recoveryError}`;
      setTimeout(() => sendStatusBanner(msg, true), 400);
    }
  }).catch((err) => {
    dialog.showErrorBox('GV MultiChat Startup Error', String(err));
    app.quit();
  });

  app.on('window-all-closed', () => {
    stopIdleSleepSweepTimer();
    channelManager?.disposeAll();
    app.quit();
  });

  app.on('before-quit', () => {
    stopIdleSleepSweepTimer();
    channelManager?.disposeAll();
  });
}
