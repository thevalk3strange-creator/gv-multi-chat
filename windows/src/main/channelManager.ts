import fs from 'node:fs';
import path from 'node:path';
import {
  BrowserWindow,
  Menu,
  WebContentsView,
  app,
  dialog,
  session,
  shell,
  type Session,
  type WebContents
} from 'electron';
import { normalizeAccountUrl, supportsYouTubeAdBlock } from '../shared/channels';
import { uniqueDownloadPath } from '../shared/downloadResolver';
import {
  buildIsPlayingMediaScript,
  isEffectiveKeepAlive,
  isEligibleForIdleAutoSleep,
  shouldAutoSleepAccount,
  shouldPreloadOnLaunch,
  shouldProtectPlayingAudio,
  shouldRunDomUnreadObserver,
  shouldSleepInBulkIdleAction,
  validatedRestoreUrl
} from '../shared/idleSleepPolicy';
import {
  buildBackgroundMediaPauseScript,
  buildKeepPageVisibleScript,
  shouldDisableBackgroundThrottling,
  shouldKeepPageVisibleForAccount,
  shouldPauseAccountMedia
} from '../shared/mediaPolicy';
import {
  isAuthUrl,
  isSafeExternalUrl,
  isStorageAccessAllowedOrigin,
  isTrustedChannelOrigin,
  routeInPopup,
  routeNavigation,
  shouldReloadParentAfterPopupDismiss
} from '../shared/navigationPolicy';
import type { ConversationProbeResult } from '../shared/quickReplyGuard';
import type { ChatAccount, IdleSleepTimeoutMinutes, WebNavigationState } from '../shared/types';
import { effectiveUnreadCount } from '../shared/unreadParser';
import {
  applyDesktopChromeHeaders,
  buildDesktopChromeClientHints,
  buildDesktopChromeUserAgent,
  type DesktopChromeClientHints
} from '../shared/userAgent';
import {
  buildSetYouTubeAdBlockEnabledScript,
  buildYouTubeEnhancementScript,
  extractHostnameFromUrl,
  isYouTubeHost,
  shouldApplyYouTubeAdBlock,
  shouldBlockYouTubeAdRequest
} from '../shared/youtubeAdBlocker';

export interface ChannelManagerCallbacks {
  getMainWindow: () => BrowserWindow | null;
  getAccount: (accountId: string) => ChatAccount | undefined;
  onUnreadCountChanged: (accountId: string, previousCount: number, newCount: number, currentUrl: string | null) => void;
  onWebNotification: (accountId: string, title: string, body: string, currentUrl: string | null) => void;
  onNavigationStateChanged: (accountId: string, state: WebNavigationState) => void;
  onStatusMessage: (message: string, isError: boolean) => void;
  onShortcutCommand: (command: ShortcutAction) => void;
}

export type ShortcutAction =
  | { type: 'selectIndex'; index: number }
  | { type: 'reload'; bypassCache: boolean }
  | { type: 'addAccount' }
  | { type: 'toggleSidebar' }
  | { type: 'goBack' }
  | { type: 'goForward' }
  | { type: 'toggleMute' }
  | { type: 'toggleAutoPauseInactiveMedia' }
  | { type: 'sleepAllIdleTabs' }
  | { type: 'toggleIdleAutoSleep' }
  | { type: 'setIdleSleepTimeoutMinutes'; minutes: IdleSleepTimeoutMinutes }
  | { type: 'toggleChannelDevTools' };

interface LayoutBounds {
  sidebarWidth: number;
  toolbarHeight: number;
}

const DEFAULT_NAV_STATE: WebNavigationState = {
  title: '',
  currentUrl: null,
  isLoading: false,
  canGoBack: false,
  canGoForward: false,
  lastError: null
};

/**
 * Manages isolated `WebContentsView` instances per account (`persist:gvmc-<id>`),
 * OAuth popups sharing the account partition, non-overwriting downloads, media permissions,
 * and keyboard shortcuts when a channel view holds focus.
 */
export class ChannelManager {
  private readonly callbacks: ChannelManagerCallbacks;
  private readonly views = new Map<string, WebContentsView>();
  private readonly viewByWebContentsId = new Map<number, string>();
  private readonly navStates = new Map<string, WebNavigationState>();
  private readonly unreadCounts = new Map<string, number>();
  private readonly domCounts = new Map<string, number>();
  private readonly popupsByAccount = new Map<string, Set<BrowserWindow>>();
  private readonly configuredPartitions = new Set<string>();
  private readonly reservedDownloadPaths = new Set<string>();
  private readonly mediaPermissionCache = new Map<string, boolean>();
  private readonly lastKnownUrls = new Map<string, string>();
  private readonly lastActiveAt = new Map<string, number>();
  private readonly manuallySleptAccountIds = new Set<string>();
  private readonly youtubeEnhancerInstalledAccounts = new Set<string>();

  private activeAccountId: string | null = null;
  private htmlFullscreenAccountId: string | null = null;
  private autoPauseInactiveMedia = true;
  private isWindowHiddenOrMinimized = false;
  private modalOpen = false;
  private layout: LayoutBounds = { sidebarWidth: 240, toolbarHeight: 48 };
  private readonly desktopUserAgent: string;
  private readonly desktopClientHints: DesktopChromeClientHints;

  constructor(callbacks: ChannelManagerCallbacks) {
    this.callbacks = callbacks;
    this.desktopUserAgent = buildDesktopChromeUserAgent(process.versions.chrome, process.platform);
    this.desktopClientHints = buildDesktopChromeClientHints(process.versions.chrome, process.platform);
  }

  public getDesktopUserAgent(): string {
    return this.desktopUserAgent;
  }

  public getNavigationStates(): Record<string, WebNavigationState> {
    const result: Record<string, WebNavigationState> = {};
    for (const [id, state] of this.navStates.entries()) {
      result[id] = { ...state };
    }
    return result;
  }

  public getUnreadCounts(): Record<string, number> {
    const result: Record<string, number> = {};
    for (const [id, count] of this.unreadCounts.entries()) {
      result[id] = count;
    }
    return result;
  }

  public getLoadedAccountIds(): string[] {
    const ids: string[] = [];
    for (const [id, view] of this.views.entries()) {
      if (!view.webContents.isDestroyed()) {
        ids.push(id);
      }
    }
    return ids;
  }

  public getManuallySleptAccountIds(): string[] {
    return Array.from(this.manuallySleptAccountIds);
  }

  public getLastKnownUrls(): Record<string, string> {
    const result: Record<string, string> = {};
    for (const [id, url] of this.lastKnownUrls.entries()) {
      result[id] = url;
    }
    return result;
  }

  public isAccountLoaded(accountId: string): boolean {
    const view = this.views.get(accountId);
    return Boolean(view && !view.webContents.isDestroyed());
  }

  public markAccountBecameSleepEligible(accountId: string): void {
    if (this.isAccountLoaded(accountId) && this.activeAccountId !== accountId) {
      this.lastActiveAt.set(accountId, Date.now());
    }
  }

  public preloadEligibleAccounts(accounts: ChatAccount[]): void {
    for (const account of accounts) {
      if (!shouldPreloadOnLaunch(account)) {
        continue;
      }
      if (this.manuallySleptAccountIds.has(account.id) || this.isAccountLoaded(account.id)) {
        continue;
      }
      this.createViewForAccount(account);
      this.syncBackgroundMediaStateForAccount(account.id);
    }
    this.syncVisibility();
  }

  public getAccountIdForWebContents(webContentsId: number): string | undefined {
    return this.viewByWebContentsId.get(webContentsId);
  }

  public getCurrentUrl(accountId: string): string | null {
    const view = this.views.get(accountId);
    if (!view || view.webContents.isDestroyed()) {
      return this.navStates.get(accountId)?.currentUrl ?? null;
    }
    return view.webContents.getURL() || this.navStates.get(accountId)?.currentUrl || null;
  }

  public setLayout(sidebarWidth: number, toolbarHeight: number): void {
    this.layout = { sidebarWidth, toolbarHeight };
    this.layoutActiveView();
  }

  public setModalOpen(isOpen: boolean): void {
    this.modalOpen = isOpen;
    this.syncVisibility();
    if (!isOpen) {
      this.layoutActiveView();
    }
  }

  public selectAccount(account: ChatAccount | undefined): void {
    const now = Date.now();
    const prevId = this.activeAccountId;
    const nextId = account?.id ?? null;
    if (prevId && prevId !== nextId) {
      this.lastActiveAt.set(prevId, now);
    }
    if (this.htmlFullscreenAccountId && this.htmlFullscreenAccountId !== nextId) {
      this.htmlFullscreenAccountId = null;
    }
    this.activeAccountId = nextId;
    if (account) {
      this.lastActiveAt.set(account.id, now);
      this.manuallySleptAccountIds.delete(account.id);
      if (!this.isAccountLoaded(account.id)) {
        this.createViewForAccount(account);
      }
    }
    this.syncVisibility();
    this.layoutActiveView();
    this.syncBackgroundMediaStates();
  }

  public wakeAccount(account: ChatAccount, select = false): void {
    this.manuallySleptAccountIds.delete(account.id);
    this.lastActiveAt.set(account.id, Date.now());
    if (select) {
      this.selectAccount(account);
      return;
    }
    if (!this.isAccountLoaded(account.id)) {
      this.createViewForAccount(account);
      this.syncVisibility();
      this.syncBackgroundMediaStateForAccount(account.id);
    }
  }

  public sleepAccount(accountId: string, manual = true): boolean {
    if (this.htmlFullscreenAccountId === accountId) {
      this.htmlFullscreenAccountId = null;
    }

    const popups = this.popupsByAccount.get(accountId);
    if (popups) {
      for (const popup of popups) {
        if (!popup.isDestroyed()) {
          popup.close();
        }
      }
      this.popupsByAccount.delete(accountId);
    }

    const view = this.views.get(accountId);
    let sleptView = false;
    this.youtubeEnhancerInstalledAccounts.delete(accountId);
    if (view) {
      this.views.delete(accountId);
      if (!view.webContents.isDestroyed()) {
        const captured = validatedRestoreUrl(view.webContents.getURL());
        if (captured) {
          this.lastKnownUrls.set(accountId, captured);
        }
        this.viewByWebContentsId.delete(view.webContents.id);
      }
      const win = this.callbacks.getMainWindow();
      if (win && !win.isDestroyed()) {
        try {
          win.contentView.removeChildView(view);
        } catch {
          // Ignore if already detached.
        }
      }
      if (!view.webContents.isDestroyed()) {
        view.webContents.close({ waitForBeforeUnload: false });
      }
      sleptView = true;
    }

    const currentNav = this.navStates.get(accountId);
    if (currentNav) {
      this.navStates.set(accountId, {
        ...currentNav,
        isLoading: false
      });
    }

    if (manual && this.activeAccountId === accountId) {
      this.manuallySleptAccountIds.add(accountId);
    }
    this.syncVisibility();
    return sleptView;
  }

  public async isAccountPlayingAudio(accountId: string): Promise<boolean> {
    const view = this.views.get(accountId);
    if (!view || view.webContents.isDestroyed()) {
      return false;
    }
    const wc = view.webContents;
    try {
      if (wc.isCurrentlyAudible()) {
        return true;
      }
    } catch {
      // Ignore transient WebContents errors.
    }

    const withTimeout = <T>(promise: Promise<T>, fallback: T, ms = 1500): Promise<T> =>
      new Promise<T>((resolve) => {
        let settled = false;
        const timer = setTimeout(() => {
          if (!settled) {
            settled = true;
            resolve(fallback);
          }
        }, ms);
        promise.then(
          (value) => {
            if (!settled) {
              settled = true;
              clearTimeout(timer);
              resolve(value);
            }
          },
          () => {
            if (!settled) {
              settled = true;
              clearTimeout(timer);
              resolve(fallback);
            }
          }
        );
      });

    const script = buildIsPlayingMediaScript();
    try {
      const frames = wc.mainFrame?.framesInSubtree;
      if (Array.isArray(frames) && frames.length > 0) {
        for (const frame of frames) {
          const playing = await withTimeout(frame.executeJavaScript(script, true), false);
          if (playing) {
            return true;
          }
        }
        return false;
      }
      return Boolean(await withTimeout(wc.executeJavaScript(script, true), false));
    } catch {
      return false;
    }
  }

  public syncDomObserverStateForAccount(accountId: string): void {
    const view = this.views.get(accountId);
    const account = this.callbacks.getAccount(accountId);
    if (!view || view.webContents.isDestroyed() || !account) {
      return;
    }
    const enabled = shouldRunDomUnreadObserver(account);
    try {
      view.webContents.send('channel:setDomObserver', enabled);
    } catch {
      // Ignore if WebContents is tearing down.
    }
  }

  public async sleepAllIdleTabs(accounts: ChatAccount[]): Promise<number> {
    const candidateIds = this.getLoadedAccountIds();
    let sleptCount = 0;

    for (const id of candidateIds) {
      if (id === this.activeAccountId) {
        continue;
      }
      const account = accounts.find((a) => a.id === id);
      const viewBeforeAwait = this.views.get(id);
      if (!account || !viewBeforeAwait || isEffectiveKeepAlive(account)) {
        continue;
      }

      const currentUrl = this.getCurrentUrl(id);
      let isPlayingAudio = false;
      if (shouldProtectPlayingAudio(account, currentUrl)) {
        isPlayingAudio = await this.isAccountPlayingAudio(id);
        if (isPlayingAudio) {
          this.lastActiveAt.set(id, Date.now());
          continue;
        }
      }

      const freshAccount = this.callbacks.getAccount(id);
      if (!freshAccount || id === this.activeAccountId || this.views.get(id) !== viewBeforeAwait) {
        continue;
      }

      if (
        shouldSleepInBulkIdleAction({
          account: freshAccount,
          activeAccountId: this.activeAccountId,
          isPlayingAudio,
          currentUrl: this.getCurrentUrl(id)
        })
      ) {
        if (this.sleepAccount(id, false)) {
          sleptCount += 1;
        }
      }
    }

    return sleptCount;
  }

  public async runIdleSleepSweep(
    accounts: ChatAccount[],
    options: { idleAutoSleepEnabled: boolean; timeoutMs: number; nowMs?: number }
  ): Promise<number> {
    if (!options.idleAutoSleepEnabled) {
      return 0;
    }
    const nowMs = options.nowMs ?? Date.now();
    const candidateIds = this.getLoadedAccountIds();
    let sleptCount = 0;

    for (const id of candidateIds) {
      const account = accounts.find((a) => a.id === id);
      const viewBeforeAwait = this.views.get(id);
      if (!account || !viewBeforeAwait) {
        continue;
      }
      const currentUrl = this.getCurrentUrl(id);
      const isInAuthFlow = isAuthUrl(currentUrl);
      if (
        !isEligibleForIdleAutoSleep({
          account,
          activeAccountId: this.activeAccountId,
          idleAutoSleepEnabled: options.idleAutoSleepEnabled,
          isInAuthFlow
        })
      ) {
        continue;
      }

      let isPlayingAudio = false;
      if (shouldProtectPlayingAudio(account, currentUrl)) {
        isPlayingAudio = await this.isAccountPlayingAudio(id);
        if (isPlayingAudio) {
          this.lastActiveAt.set(id, nowMs);
          continue;
        }
      }

      const freshAccount = this.callbacks.getAccount(id);
      if (!freshAccount || this.views.get(id) !== viewBeforeAwait) {
        continue;
      }

      const freshUrl = this.getCurrentUrl(id);
      const freshIsInAuthFlow = isAuthUrl(freshUrl);
      const lastActive = this.lastActiveAt.get(id) ?? nowMs;
      const idleElapsedMs = Math.max(0, nowMs - lastActive);
      if (
        shouldAutoSleepAccount({
          account: freshAccount,
          activeAccountId: this.activeAccountId,
          idleAutoSleepEnabled: options.idleAutoSleepEnabled,
          idleElapsedMs,
          timeoutMs: options.timeoutMs,
          isPlayingAudio,
          isInAuthFlow: freshIsInAuthFlow,
          currentUrl: freshUrl
        })
      ) {
        if (this.sleepAccount(id, false)) {
          sleptCount += 1;
        }
      }
    }

    return sleptCount;
  }

  public setAutoPauseInactiveMedia(enabled: boolean): void {
    this.autoPauseInactiveMedia = Boolean(enabled);
    this.syncBackgroundMediaStates();
  }

  public setWindowHiddenOrMinimized(hidden: boolean): void {
    const next = Boolean(hidden);
    if (this.isWindowHiddenOrMinimized === next) {
      return;
    }
    this.isWindowHiddenOrMinimized = next;
    this.syncBackgroundMediaStates();
  }

  public syncBackgroundMediaStates(): void {
    for (const accountId of this.views.keys()) {
      this.syncBackgroundMediaStateForAccount(accountId);
    }
  }

  public syncBackgroundMediaStateForAccount(accountId: string): void {
    const view = this.views.get(accountId);
    const account = this.callbacks.getAccount(accountId);
    if (!view || view.webContents.isDestroyed() || !account) {
      return;
    }

    const currentUrl = this.getCurrentUrl(accountId);
    const paused = shouldPauseAccountMedia({
      account,
      activeAccountId: this.activeAccountId,
      autoPauseInactiveMedia: this.autoPauseInactiveMedia,
      isWindowHiddenOrMinimized: this.isWindowHiddenOrMinimized,
      currentUrl
    });
    const keepPageVisible = !paused && shouldKeepPageVisibleForAccount(account, currentUrl);
    const disableBackgroundThrottling = shouldDisableBackgroundThrottling(account, currentUrl);

    const wc = view.webContents;
    try {
      wc.setBackgroundThrottling(!disableBackgroundThrottling);
      wc.setAudioMuted(paused);
    } catch {
      // Ignore if WebContents is tearing down.
    }

    // Never evaluate main-world JS on auth/login/2FA/checkpoint pages so Meta/Instagram/Google
    // anti-bot heuristics never observe injected `__gv*` globals.
    if (isAuthUrl(wc.getURL())) {
      return;
    }

    const visibilityScript = buildKeepPageVisibleScript(keepPageVisible);
    const script = buildBackgroundMediaPauseScript(paused);
    try {
      const frames = wc.mainFrame?.framesInSubtree;
      if (Array.isArray(frames) && frames.length > 0) {
        for (const frame of frames) {
          if (isAuthUrl(frame.url)) {
            continue;
          }
          void frame.executeJavaScript(visibilityScript, true).catch(() => {});
          void frame.executeJavaScript(script, true).catch(() => {});
        }
      } else {
        void wc.executeJavaScript(visibilityScript, true).catch(() => {});
        void wc.executeJavaScript(script, true).catch(() => {});
      }
    } catch {
      void wc.executeJavaScript(visibilityScript, true).catch(() => {});
      void wc.executeJavaScript(script, true).catch(() => {});
    }
  }

  public syncYouTubeAdBlockStateForAccount(accountId: string): void {
    const view = this.views.get(accountId);
    const account = this.callbacks.getAccount(accountId);
    if (!view || view.webContents.isDestroyed() || !account) {
      return;
    }

    const wc = view.webContents;
    if (supportsYouTubeAdBlock(account.template)) {
      const currentHost = extractHostnameFromUrl(wc.getURL());
      if (!isYouTubeHost(currentHost)) {
        return;
      }
      this.youtubeEnhancerInstalledAccounts.add(accountId);
      const script = buildYouTubeEnhancementScript(account.adBlockEnabled, account.template);
      void wc.executeJavaScript(script, true).catch(() => {});
    } else if (this.youtubeEnhancerInstalledAccounts.has(accountId)) {
      this.youtubeEnhancerInstalledAccounts.delete(accountId);
      const disableScript = buildSetYouTubeAdBlockEnabledScript(false);
      void wc.executeJavaScript(disableScript, true).catch(() => {});
    }
  }

  public toggleChannelDevTools(accountId: string): void {
    const popups = this.popupsByAccount.get(accountId);
    if (popups && popups.size > 0) {
      const openPopups = Array.from(popups).filter((p) => !p.isDestroyed());
      const targetPopup = openPopups.find((p) => p.isFocused()) ?? openPopups[openPopups.length - 1];
      if (targetPopup && !targetPopup.webContents.isDestroyed()) {
        if (targetPopup.webContents.isDevToolsOpened()) {
          targetPopup.webContents.closeDevTools();
        } else {
          targetPopup.webContents.openDevTools({ mode: 'detach' });
        }
        return;
      }
    }

    const view = this.views.get(accountId);
    if (!view || view.webContents.isDestroyed()) {
      return;
    }
    if (view.webContents.isDevToolsOpened()) {
      view.webContents.closeDevTools();
    } else {
      view.webContents.openDevTools({ mode: 'detach' });
    }
  }

  public updateAccountUrlIfChanged(account: ChatAccount, previousUrlString: string): void {
    if (account.urlString !== previousUrlString) {
      this.lastKnownUrls.delete(account.id);
    }
    const view = this.views.get(account.id);
    if (!view || view.webContents.isDestroyed()) {
      return;
    }
    if (account.urlString !== previousUrlString) {
      const parsed = normalizeAccountUrl(account.urlString);
      if (parsed) {
        void view.webContents.loadURL(parsed.toString(), { userAgent: this.desktopUserAgent });
      }
    }
  }

  public reloadAccount(accountId: string, bypassCache = false): void {
    const view = this.views.get(accountId);
    if (!view || view.webContents.isDestroyed()) {
      const account = this.callbacks.getAccount(accountId);
      if (account) {
        this.selectAccount(account);
      }
      return;
    }

    const currentUrl = view.webContents.getURL();
    const account = this.callbacks.getAccount(accountId);
    if (!currentUrl && account) {
      const parsed = normalizeAccountUrl(account.urlString);
      if (parsed) {
        void view.webContents.loadURL(parsed.toString(), { userAgent: this.desktopUserAgent });
        return;
      }
    }

    if (bypassCache) {
      view.webContents.reloadIgnoringCache();
    } else {
      view.webContents.reload();
    }
  }

  public goBack(accountId: string): void {
    const view = this.views.get(accountId);
    if (view && !view.webContents.isDestroyed() && view.webContents.navigationHistory.canGoBack()) {
      view.webContents.navigationHistory.goBack();
    }
  }

  public goForward(accountId: string): void {
    const view = this.views.get(accountId);
    if (view && !view.webContents.isDestroyed() && view.webContents.navigationHistory.canGoForward()) {
      view.webContents.navigationHistory.goForward();
    }
  }

  public handleUnreadIpc(webContentsId: number, rawTitle: unknown, rawDomCount: unknown): void {
    const accountId = this.viewByWebContentsId.get(webContentsId);
    if (!accountId) {
      return;
    }
    const title = typeof rawTitle === 'string' ? rawTitle.slice(0, 500) : '';
    const domCount = typeof rawDomCount === 'number' && Number.isFinite(rawDomCount) ? rawDomCount : 0;
    this.domCounts.set(accountId, domCount);
    this.updateUnreadForAccount(accountId, title, domCount);
  }

  public handleNotificationIpc(webContentsId: number, rawTitle: unknown, rawBody: unknown): void {
    const accountId = this.viewByWebContentsId.get(webContentsId);
    if (!accountId) {
      return;
    }
    const title = typeof rawTitle === 'string' ? rawTitle.slice(0, 500) : '';
    const body = typeof rawBody === 'string' ? rawBody.slice(0, 2000) : '';
    this.callbacks.onWebNotification(accountId, title, body, this.getCurrentUrl(accountId));
  }

  public async removeAccount(accountId: string, clearSessionData: boolean): Promise<void> {
    if (this.activeAccountId === accountId) {
      this.activeAccountId = null;
    }
    if (this.htmlFullscreenAccountId === accountId) {
      this.htmlFullscreenAccountId = null;
    }

    const popups = this.popupsByAccount.get(accountId);
    if (popups) {
      for (const popup of popups) {
        if (!popup.isDestroyed()) {
          popup.close();
        }
      }
      this.popupsByAccount.delete(accountId);
    }

    const view = this.views.get(accountId);
    if (view) {
      this.views.delete(accountId);
      if (!view.webContents.isDestroyed()) {
        this.viewByWebContentsId.delete(view.webContents.id);
      }
      const win = this.callbacks.getMainWindow();
      if (win && !win.isDestroyed()) {
        try {
          win.contentView.removeChildView(view);
        } catch {
          // Ignore if already detached.
        }
      }
      if (!view.webContents.isDestroyed()) {
        view.webContents.close({ waitForBeforeUnload: false });
      }
    }

    this.navStates.delete(accountId);
    this.unreadCounts.delete(accountId);
    this.domCounts.delete(accountId);
    this.lastKnownUrls.delete(accountId);
    this.lastActiveAt.delete(accountId);
    this.manuallySleptAccountIds.delete(accountId);
    this.youtubeEnhancerInstalledAccounts.delete(accountId);

    if (clearSessionData) {
      const partition = ChannelManager.partitionForAccount(accountId);
      const ses = session.fromPartition(partition);
      try {
        await ses.clearStorageData();
        await ses.clearCache();
      } catch {
        // Best-effort cleanup of partition storage.
      }
    }
  }

  public async probeActiveConversation(accountId: string): Promise<ConversationProbeResult> {
    const view = this.views.get(accountId);
    if (!view || view.webContents.isDestroyed()) {
      return {
        activeConversationTitle: null,
        hasFocusedComposer: false,
        currentOrigin: null
      };
    }

    let currentOrigin: string | null = null;
    try {
      const rawUrl = view.webContents.getURL();
      currentOrigin = rawUrl ? new URL(rawUrl).origin : null;
    } catch {
      currentOrigin = null;
    }

    try {
      const probe = (await view.webContents.executeJavaScript(
        `(() => {
          let activeTitle = null;
          const ariaPatterns = [
            /^(?:messages in\\s+)?conversation titled\\s+(.+)$/i,
            /^(?:messages in\\s+)?conversation with\\s+(.+)$/i,
            /^(?:tin nhắn trong\\s+)?cuộc trò chuyện có tiêu đề\\s+(.+)$/i,
            /^(?:tin nhắn trong\\s+)?cuộc trò chuyện với\\s+(.+)$/i
          ];
          const mainEl = document.querySelector('[role="main"]') || document.querySelector('main');
          if (mainEl) {
            const ariaEls = [mainEl, ...Array.from(mainEl.querySelectorAll('[aria-label]')).slice(0, 60)];
            for (const el of ariaEls) {
              const label = (el.getAttribute('aria-label') || '').replace(/\\s+/g, ' ').trim();
              for (const pattern of ariaPatterns) {
                const match = label.match(pattern);
                if (match && match[1]) {
                  activeTitle = match[1].trim().slice(0, 160);
                  break;
                }
              }
              if (activeTitle) break;
            }
          }
          const selectors = [
            '[data-testid="conversation-header"] h1',
            '[data-testid="conversation-header"] h2',
            '[role="main"] header h1',
            '[role="main"] header h2',
            '[role="main"] h1',
            '[role="main"] h2',
            '[role="main"] a[role="link"] span[dir="auto"]',
            '[role="main"] [role="button"] span[dir="auto"]',
            'header .header-title',
            'header .chat-title',
            '.chat-header .title',
            '#conversationTitle',
            '[role="main"] header [dir="auto"]'
          ];
          if (!activeTitle) {
            for (const sel of selectors) {
              const el = document.querySelector(sel);
              if (el && el.textContent && el.textContent.trim()) {
                activeTitle = el.textContent.trim().slice(0, 160);
                break;
              }
            }
          }
          const composers = document.querySelectorAll(
            '[contenteditable="true"][role="textbox"], [contenteditable="true"], textarea'
          );
          let hasComposer = false;
          for (const c of composers) {
            const rect = c.getBoundingClientRect();
            if (rect.width > 40 && rect.height > 16) {
              hasComposer = true;
              break;
            }
          }
          return { activeTitle, hasComposer };
        })();`,
        true
      )) as { activeTitle?: unknown; hasComposer?: unknown } | null;

      return {
        activeConversationTitle:
          probe && typeof probe.activeTitle === 'string' ? probe.activeTitle : null,
        hasFocusedComposer: Boolean(probe && probe.hasComposer),
        currentOrigin
      };
    } catch {
      return {
        activeConversationTitle: null,
        hasFocusedComposer: false,
        currentOrigin
      };
    }
  }

  public async sendReplyIntoActiveComposer(accountId: string, text: string): Promise<boolean> {
    const view = this.views.get(accountId);
    if (!view || view.webContents.isDestroyed()) {
      return false;
    }

    try {
      const focused = (await view.webContents.executeJavaScript(
        `(() => {
          const candidates = Array.from(document.querySelectorAll(
            '[contenteditable="true"][role="textbox"], [contenteditable="true"], textarea'
          )).filter((el) => {
            const r = el.getBoundingClientRect();
            return r.width > 40 && r.height > 16 && r.bottom > window.innerHeight * 0.35;
          });
          const target = candidates[candidates.length - 1];
          if (!target) return false;
          target.focus();
          return true;
        })();`,
        true
      )) as boolean;

      if (!focused) {
        return false;
      }

      view.webContents.focus();
      await view.webContents.insertText(text);
      view.webContents.sendInputEvent({ type: 'keyDown', keyCode: 'Return' });
      view.webContents.sendInputEvent({ type: 'keyUp', keyCode: 'Return' });
      return true;
    } catch {
      return false;
    }
  }

  public disposeAll(): void {
    for (const popups of this.popupsByAccount.values()) {
      for (const popup of popups) {
        if (!popup.isDestroyed()) {
          popup.close();
        }
      }
    }
    this.popupsByAccount.clear();

    for (const view of this.views.values()) {
      if (!view.webContents.isDestroyed()) {
        view.webContents.close({ waitForBeforeUnload: false });
      }
    }
    this.views.clear();
    this.viewByWebContentsId.clear();
    this.youtubeEnhancerInstalledAccounts.clear();
  }

  public static partitionForAccount(accountId: string): string {
    return `persist:gvmc-${accountId}`;
  }

  private createViewForAccount(account: ChatAccount): WebContentsView {
    const partition = ChannelManager.partitionForAccount(account.id);
    const ses = session.fromPartition(partition);
    this.configureSessionIfNeeded(partition, ses, account.id);

    const restored = this.lastKnownUrls.get(account.id);
    const disableBgThrottling = shouldDisableBackgroundThrottling(account, restored ?? account.urlString);
    const view = new WebContentsView({
      webPreferences: {
        partition,
        preload: path.join(__dirname, '..', 'preload', 'channelPreload.js'),
        contextIsolation: true,
        nodeIntegration: false,
        sandbox: true,
        spellcheck: true,
        backgroundThrottling: !disableBgThrottling
      }
    });

    this.views.set(account.id, view);
    this.viewByWebContentsId.set(view.webContents.id, account.id);
    this.navStates.set(account.id, { ...DEFAULT_NAV_STATE });
    if (!this.lastActiveAt.has(account.id)) {
      this.lastActiveAt.set(account.id, Date.now());
    }

    const win = this.callbacks.getMainWindow();
    if (win && !win.isDestroyed()) {
      if (account.id !== this.activeAccountId) {
        view.setVisible(false);
      }
      win.contentView.addChildView(view);
    }

    this.attachWebContentsObservers(view.webContents, account.id);
    this.attachNavigationAndPopupPolicy(view.webContents, account.id, partition);
    this.attachShortcutIntercept(view.webContents);

    const initialUrl = normalizeAccountUrl(restored ?? account.urlString);
    if (initialUrl) {
      void view.webContents.loadURL(initialUrl.toString(), { userAgent: this.desktopUserAgent });
    }

    return view;
  }

  private configureSessionIfNeeded(partition: string, ses: Session, accountId: string): void {
    if (this.configuredPartitions.has(partition)) {
      return;
    }
    this.configuredPartitions.add(partition);
    ses.setUserAgent(this.desktopUserAgent);

    // Filter YouTube / YouTube Music ad & tracking requests cleanly on supported accounts
    // without ever affecting googlevideo.com playback, Google OAuth popups, or non-YouTube channels.
    ses.webRequest.onBeforeRequest((details, callback) => {
      if (details.resourceType === 'mainFrame') {
        callback({ cancel: false });
        return;
      }
      const account = this.callbacks.getAccount(accountId);
      if (!shouldApplyYouTubeAdBlock(account)) {
        callback({ cancel: false });
        return;
      }
      const activeFrameUrl =
        details.webContents && !details.webContents.isDestroyed()
          ? details.webContents.getURL() || null
          : null;
      const contextUrl =
        activeFrameUrl || details.referrer || this.getCurrentUrl(accountId) || account?.urlString || null;
      if (shouldBlockYouTubeAdRequest(details.url, contextUrl)) {
        callback({ cancel: true });
        return;
      }
      callback({ cancel: false });
    });

    // Synchronize User-Agent and Sec-CH-UA* Client Hints so Meta/Instagram/Google never see
    // Electron tokens or a mismatch between spoofed Chrome UA and Chromium Client Hints.
    ses.webRequest.onBeforeSendHeaders((details, callback) => {
      const headers = applyDesktopChromeHeaders(
        details.requestHeaders,
        details.url,
        this.desktopUserAgent,
        this.desktopClientHints
      );
      callback({ requestHeaders: headers });
    });

    // Non-overwriting download handler saving directly to user's Downloads folder.
    ses.on('will-download', (_event, item) => {
      const downloadsDir = app.getPath('downloads');
      try {
        fs.mkdirSync(downloadsDir, { recursive: true });
      } catch {
        this.callbacks.onStatusMessage('Could not access Downloads directory.', true);
        item.cancel();
        return;
      }

      const destination = uniqueDownloadPath(
        downloadsDir,
        item.getFilename() || 'download',
        this.reservedDownloadPaths
      );
      this.reservedDownloadPaths.add(destination);
      item.setSavePath(destination);

      const basename = path.basename(destination);
      this.callbacks.onStatusMessage(`Downloading ${basename}...`, false);

      item.once('done', (_doneEvent, state) => {
        this.reservedDownloadPaths.delete(destination);
        if (state === 'completed') {
          this.callbacks.onStatusMessage(`Saved to Downloads: ${basename}`, false);
        } else if (state !== 'cancelled') {
          this.callbacks.onStatusMessage(`Download failed: ${basename}`, true);
        }
      });
    });

    ses.setPermissionCheckHandler((_wc, permission, requestingOrigin) => {
      const account = this.callbacks.getAccount(accountId);
      if (!account) {
        return false;
      }
      if (permission === 'storage-access' || permission === 'top-level-storage-access') {
        return isStorageAccessAllowedOrigin(requestingOrigin, account);
      }
      if (
        permission === 'notifications' ||
        permission === 'fullscreen' ||
        permission === 'mediaKeySystem' ||
        permission === 'clipboard-sanitized-write'
      ) {
        return isTrustedChannelOrigin(requestingOrigin, account);
      }
      if (permission === 'media') {
        const key = `${accountId}|${requestingOrigin}|${permission}`;
        return this.mediaPermissionCache.get(key) ?? false;
      }
      return false;
    });

    ses.setPermissionRequestHandler((webContents, permission, callback, details) => {
      const account = this.callbacks.getAccount(accountId);
      const origin = details.requestingUrl || webContents.getURL();
      if (!account) {
        callback(false);
        return;
      }

      if (permission === 'storage-access' || permission === 'top-level-storage-access') {
        callback(isStorageAccessAllowedOrigin(origin, account));
        return;
      }

      if (!isTrustedChannelOrigin(origin, account)) {
        callback(false);
        return;
      }

      if (
        permission === 'notifications' ||
        permission === 'fullscreen' ||
        permission === 'mediaKeySystem' ||
        permission === 'clipboard-sanitized-write'
      ) {
        callback(true);
        return;
      }

      if (permission === 'media' || permission === 'display-capture') {
        const cacheKey = `${accountId}|${origin}|${permission}`;
        const cached = this.mediaPermissionCache.get(cacheKey);
        if (cached !== undefined) {
          callback(cached);
          return;
        }

        const mainWindow = this.callbacks.getMainWindow();
        const promptHost = (() => {
          try {
            return new URL(origin).hostname;
          } catch {
            return origin;
          }
        })();

        const promptOptions: Electron.MessageBoxOptions = {
          type: 'question',
          buttons: ['Allow', 'Deny'],
          defaultId: 0,
          cancelId: 1,
          title: 'Camera & Microphone Access',
          message: `Allow "${account.name}" to access your camera or microphone?`,
          detail: `${promptHost} is requesting ${permission} permission for voice or video calls.`
        };

        const showPrompt = mainWindow && !mainWindow.isDestroyed()
          ? dialog.showMessageBox(mainWindow, promptOptions)
          : dialog.showMessageBox(promptOptions);

        void showPrompt.then(({ response }) => {
          const granted = response === 0;
          this.mediaPermissionCache.set(cacheKey, granted);
          callback(granted);
        });
        return;
      }

      callback(false);
    });
  }

  private attachWebContentsObservers(wc: WebContents, accountId: string): void {
    const emitNav = (patch: Partial<WebNavigationState>) => {
      const current = this.navStates.get(accountId) ?? { ...DEFAULT_NAV_STATE };
      const next: WebNavigationState = {
        ...current,
        ...patch,
        canGoBack: !wc.isDestroyed() ? wc.navigationHistory.canGoBack() : false,
        canGoForward: !wc.isDestroyed() ? wc.navigationHistory.canGoForward() : false
      };
      this.navStates.set(accountId, next);
      this.callbacks.onNavigationStateChanged(accountId, next);
    };

    wc.on('page-title-updated', (_event, title) => {
      emitNav({ title });
      this.updateUnreadForAccount(accountId, title, this.domCounts.get(accountId) ?? 0);
    });

    wc.on('context-menu', (_event, params) => {
      const template: Electron.MenuItemConstructorOptions[] = [];
      if (params.selectionText) {
        template.push({ role: 'copy' });
      }
      if (params.isEditable) {
        if (params.selectionText) {
          template.push({ role: 'cut' });
        }
        template.push({ role: 'paste' }, { role: 'selectAll' });
      }
      if (params.mediaType === 'image' && params.hasImageContents) {
        if (template.length > 0) template.push({ type: 'separator' });
        template.push({
          label: 'Copy Image',
          click: () => wc.copyImageAt(params.x, params.y)
        });
      }
      if (template.length === 0) {
        return;
      }
      const win = this.callbacks.getMainWindow();
      const menu = Menu.buildFromTemplate(template);
      menu.popup({ window: win && !win.isDestroyed() ? win : undefined });
    });

    wc.on('did-start-loading', () => {
      emitNav({ isLoading: true, lastError: null });
      this.syncVisibility();
    });

    wc.on('did-stop-loading', () => {
      emitNav({
        isLoading: false,
        currentUrl: wc.getURL() || null,
        title: wc.getTitle() || ''
      });
      this.syncVisibility();
    });

    wc.on('did-navigate', (_event, url) => {
      this.domCounts.set(accountId, 0);
      const valid = validatedRestoreUrl(url);
      if (valid) {
        this.lastKnownUrls.set(accountId, valid);
      }
      emitNav({ currentUrl: url, lastError: null });
      this.syncBackgroundMediaStateForAccount(accountId);
      this.syncVisibility();
    });

    wc.on('did-navigate-in-page', (_event, url) => {
      const valid = validatedRestoreUrl(url);
      if (valid) {
        this.lastKnownUrls.set(accountId, valid);
      }
      emitNav({ currentUrl: url });
    });

    wc.on('dom-ready', () => {
      this.syncBackgroundMediaStateForAccount(accountId);
      this.syncYouTubeAdBlockStateForAccount(accountId);
      this.syncDomObserverStateForAccount(accountId);
    });

    wc.on('did-finish-load', () => {
      this.syncBackgroundMediaStateForAccount(accountId);
      this.syncYouTubeAdBlockStateForAccount(accountId);
      this.syncDomObserverStateForAccount(accountId);
    });

    wc.on('enter-html-full-screen', () => {
      this.htmlFullscreenAccountId = accountId;
      this.layoutActiveView();
    });

    wc.on('leave-html-full-screen', () => {
      if (this.htmlFullscreenAccountId === accountId) {
        this.htmlFullscreenAccountId = null;
        this.layoutActiveView();
      }
    });

    wc.on('did-fail-load', (_event, errorCode, errorDescription, _validatedURL, isMainFrame) => {
      if (!isMainFrame || errorCode === -3 /* ERR_ABORTED */) {
        return;
      }
      emitNav({
        isLoading: false,
        lastError: `${errorDescription} (code ${errorCode})`
      });
      this.syncVisibility();
      this.callbacks.onStatusMessage(`Failed to load page: ${errorDescription}`, true);
    });
  }

  private attachNavigationAndPopupPolicy(wc: WebContents, accountId: string, partition: string): void {
    wc.on('will-navigate', (event, url) => {
      const account = this.callbacks.getAccount(accountId);
      if (!account) {
        event.preventDefault();
        return;
      }
      const route = routeNavigation(url, account, { isNewWindow: false, isMainFrame: true });
      if (route === 'block') {
        event.preventDefault();
      } else if (route === 'openExternalBrowser') {
        event.preventDefault();
        if (isSafeExternalUrl(url)) {
          void shell.openExternal(url);
        }
      }
    });

    wc.setWindowOpenHandler((details) => {
      const account = this.callbacks.getAccount(accountId);
      if (!account) {
        return { action: 'deny' };
      }

      const route = routeNavigation(details.url, account, { isNewWindow: true, isMainFrame: true });
      if (route === 'openPopup' || route === 'allowInApp') {
        const mainWindow = this.callbacks.getMainWindow();
        return {
          action: 'allow',
          overrideBrowserWindowOptions: {
            width: 520,
            height: 680,
            minWidth: 380,
            minHeight: 460,
            title: `${account.name} — Sign In`,
            parent: mainWindow && !mainWindow.isDestroyed() ? mainWindow : undefined,
            autoHideMenuBar: true,
            webPreferences: {
              partition,
              contextIsolation: true,
              nodeIntegration: false,
              sandbox: true
            }
          }
        };
      }

      if (route === 'openExternalBrowser' && isSafeExternalUrl(details.url)) {
        void shell.openExternal(details.url);
      }

      return { action: 'deny' };
    });

    wc.on('did-create-window', (popupWindow) => {
      this.configurePopupWindow(popupWindow, accountId, partition);
    });
  }

  private configurePopupWindow(popupWindow: BrowserWindow, accountId: string, partition: string): void {
    popupWindow.webContents.setUserAgent(this.desktopUserAgent);

    let tracked = this.popupsByAccount.get(accountId);
    if (!tracked) {
      tracked = new Set();
      this.popupsByAccount.set(accountId, tracked);
    }
    tracked.add(popupWindow);

    let popupVisitedAuthFlow = isAuthUrl(popupWindow.webContents.getURL());
    let popupLastUrl: string | null = popupWindow.webContents.getURL() || null;

    const recordPopupUrl = (url: string) => {
      if (url && url.toLowerCase() !== 'about:blank') {
        popupLastUrl = url;
        if (isAuthUrl(url)) {
          popupVisitedAuthFlow = true;
        }
      }
    };

    popupWindow.webContents.on('did-navigate', (_event, url) => recordPopupUrl(url));
    popupWindow.webContents.on('did-navigate-in-page', (_event, url) => recordPopupUrl(url));

    popupWindow.once('closed', () => {
      const remaining = this.popupsByAccount.get(accountId);
      remaining?.delete(popupWindow);
      if (!remaining || remaining.size === 0) {
        this.syncParentAfterAuthPopupIfNeeded(accountId, popupVisitedAuthFlow, popupLastUrl);
      }
    });

    popupWindow.webContents.on('will-navigate', (event, url) => {
      const account = this.callbacks.getAccount(accountId);
      if (!account) {
        event.preventDefault();
        return;
      }
      const route = routeInPopup(url, account, true);
      if (route === 'block') {
        event.preventDefault();
      } else if (route === 'openExternalBrowser') {
        event.preventDefault();
        if (isSafeExternalUrl(url)) {
          void shell.openExternal(url);
        }
      } else {
        recordPopupUrl(url);
      }
    });

    popupWindow.webContents.setWindowOpenHandler((details) => {
      const account = this.callbacks.getAccount(accountId);
      if (!account) {
        return { action: 'deny' };
      }
      const route = routeInPopup(details.url, account, true);
      if (route === 'allowInApp' || route === 'openPopup') {
        const normalized = details.url.trim().toLowerCase();
        if (normalized === '' || normalized === 'about:blank') {
          return {
            action: 'allow',
            overrideBrowserWindowOptions: {
              width: 540,
              height: 700,
              minWidth: 380,
              minHeight: 460,
              title: `${account.name} — Sign In`,
              parent: !popupWindow.isDestroyed() ? popupWindow : undefined,
              autoHideMenuBar: true,
              webPreferences: {
                partition,
                contextIsolation: true,
                nodeIntegration: false,
                sandbox: true
              }
            }
          };
        }
        void popupWindow.loadURL(details.url, { userAgent: this.desktopUserAgent });
        return { action: 'deny' };
      }
      if (route === 'openExternalBrowser' && isSafeExternalUrl(details.url)) {
        void shell.openExternal(details.url);
      }
      return { action: 'deny' };
    });

    popupWindow.webContents.on('did-create-window', (childPopup) => {
      this.configurePopupWindow(childPopup, accountId, partition);
    });
  }

  private syncParentAfterAuthPopupIfNeeded(
    accountId: string,
    popupVisitedAuthFlow: boolean,
    popupLastUrl: string | null
  ): void {
    const account = this.callbacks.getAccount(accountId);
    const view = this.views.get(accountId);
    if (!account || !view || view.webContents.isDestroyed()) {
      return;
    }
    const parentUrl = view.webContents.getURL() || this.navStates.get(accountId)?.currentUrl || null;
    if (
      !shouldReloadParentAfterPopupDismiss({
        parentUrl,
        popupVisitedAuthFlow,
        popupLastUrl,
        account
      })
    ) {
      return;
    }
    const accountUrl = normalizeAccountUrl(account.urlString);
    if (parentUrl && isAuthUrl(parentUrl) && accountUrl && isTrustedChannelOrigin(popupLastUrl, account)) {
      void view.webContents.loadURL(accountUrl.toString(), { userAgent: this.desktopUserAgent });
    } else {
      view.webContents.reload();
    }
  }

  private attachShortcutIntercept(wc: WebContents): void {
    wc.on('before-input-event', (event, input) => {
      if (input.type !== 'keyDown') {
        return;
      }
      const primaryMod = process.platform === 'darwin' ? input.meta : input.control;
      if (!primaryMod || input.alt) {
        return;
      }

      const key = input.key.toLowerCase();
      if (/^[1-9]$/.test(key) && !input.shift) {
        event.preventDefault();
        this.callbacks.onShortcutCommand({ type: 'selectIndex', index: Number(key) });
        return;
      }
      if (key === '\\' && !input.shift) {
        event.preventDefault();
        this.callbacks.onShortcutCommand({ type: 'toggleSidebar' });
        return;
      }
      if (key === 'n' && !input.shift) {
        event.preventDefault();
        this.callbacks.onShortcutCommand({ type: 'addAccount' });
        return;
      }
      if (key === 'r') {
        event.preventDefault();
        this.callbacks.onShortcutCommand({ type: 'reload', bypassCache: input.shift });
        return;
      }
      if (key === '[' && !input.shift) {
        event.preventDefault();
        this.callbacks.onShortcutCommand({ type: 'goBack' });
        return;
      }
      if (key === ']' && !input.shift) {
        event.preventDefault();
        this.callbacks.onShortcutCommand({ type: 'goForward' });
        return;
      }
      if (key === 'm' && input.shift) {
        event.preventDefault();
        this.callbacks.onShortcutCommand({ type: 'toggleMute' });
        return;
      }
      if (key === 'p' && input.shift) {
        event.preventDefault();
        this.callbacks.onShortcutCommand({ type: 'toggleAutoPauseInactiveMedia' });
        return;
      }
      if (key === 'z' && input.shift) {
        event.preventDefault();
        this.callbacks.onShortcutCommand({ type: 'sleepAllIdleTabs' });
        return;
      }
      if (key === 'i' && input.shift) {
        event.preventDefault();
        this.callbacks.onShortcutCommand({ type: 'toggleChannelDevTools' });
      }
    });
  }

  private updateUnreadForAccount(accountId: string, title: string, domCount: number): void {
    const previous = this.unreadCounts.get(accountId) ?? 0;
    const next = effectiveUnreadCount(title, domCount);
    if (previous !== next) {
      this.unreadCounts.set(accountId, next);
      this.callbacks.onUnreadCountChanged(accountId, previous, next, this.getCurrentUrl(accountId));
    }
  }

  private syncVisibility(): void {
    for (const [id, view] of this.views.entries()) {
      const nav = this.navStates.get(id);
      const hasErrorOverlay = Boolean(nav?.lastError && !nav.isLoading);
      const isManuallySlept = this.manuallySleptAccountIds.has(id);
      const shouldShow = !this.modalOpen && !hasErrorOverlay && !isManuallySlept && id === this.activeAccountId;
      view.setVisible(shouldShow);
    }
  }

  private layoutActiveView(): void {
    const win = this.callbacks.getMainWindow();
    if (!win || win.isDestroyed() || !this.activeAccountId) {
      return;
    }
    const activeView = this.views.get(this.activeAccountId);
    if (!activeView) {
      return;
    }
    const [width, height] = win.getContentSize();
    if (this.htmlFullscreenAccountId === this.activeAccountId) {
      activeView.setBounds({ x: 0, y: 0, width: Math.max(0, width), height: Math.max(0, height) });
      return;
    }
    const x = Math.max(0, Math.round(this.layout.sidebarWidth));
    const y = Math.max(0, Math.round(this.layout.toolbarHeight));
    const viewWidth = Math.max(0, width - x);
    const viewHeight = Math.max(0, height - y);
    activeView.setBounds({ x, y, width: viewWidth, height: viewHeight });
  }
}
