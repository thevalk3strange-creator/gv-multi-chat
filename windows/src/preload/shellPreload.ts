import { contextBridge, ipcRenderer, type IpcRendererEvent } from 'electron';
import type {
  AccountInputPayload,
  AccountUpdatePayload,
  ChatAccount,
  GVMultiChatAPI,
  IdleSleepTimeoutMinutes,
  QuickReplyDraftPrompt,
  RendererSnapshot,
  StatusBannerPayload
} from '../shared/types';

function subscribe<T>(channel: string, callback: (payload: T) => void): () => void {
  const listener = (_event: IpcRendererEvent, payload: T) => callback(payload);
  ipcRenderer.on(channel, listener);
  return () => ipcRenderer.removeListener(channel, listener);
}

function subscribeVoid(channel: string, callback: () => void): () => void {
  const listener = () => callback();
  ipcRenderer.on(channel, listener);
  return () => ipcRenderer.removeListener(channel, listener);
}

const api: GVMultiChatAPI = {
  getSnapshot: () => ipcRenderer.invoke('app:getSnapshot'),
  selectAccount: (accountId: string) => ipcRenderer.invoke('accounts:select', accountId),
  addAccount: (payload: AccountInputPayload) => ipcRenderer.invoke('accounts:add', payload),
  updateAccount: (payload: AccountUpdatePayload) => ipcRenderer.invoke('accounts:update', payload),
  removeAccount: (accountId: string) => ipcRenderer.invoke('accounts:remove', accountId),
  toggleMute: (accountId: string) => ipcRenderer.invoke('accounts:toggleMute', accountId),
  toggleAllowBackgroundAudio: (accountId: string) =>
    ipcRenderer.invoke('accounts:toggleAllowBackgroundAudio', accountId),
  toggleYouTubeAdBlock: (accountId: string) =>
    ipcRenderer.invoke('accounts:toggleYouTubeAdBlock', accountId),
  toggleKeepAliveInBackground: (accountId: string) =>
    ipcRenderer.invoke('accounts:toggleKeepAliveInBackground', accountId),
  toggleAutoPauseInactiveMedia: () => ipcRenderer.invoke('app:toggleAutoPauseInactiveMedia'),
  sleepAccount: (accountId: string) => ipcRenderer.invoke('accounts:sleep', accountId),
  wakeAccount: (accountId: string) => ipcRenderer.invoke('accounts:wake', accountId),
  sleepAllIdleTabs: () => ipcRenderer.invoke('app:sleepAllIdleTabs'),
  setIdleAutoSleepEnabled: (enabled: boolean) => ipcRenderer.invoke('app:setIdleAutoSleepEnabled', enabled),
  setIdleSleepTimeoutMinutes: (minutes: IdleSleepTimeoutMinutes) =>
    ipcRenderer.invoke('app:setIdleSleepTimeoutMinutes', minutes),
  moveAccount: (accountId: string, offset: -1 | 1) => ipcRenderer.invoke('accounts:move', accountId, offset),
  reorderAccount: (sourceId: string, targetId: string) =>
    ipcRenderer.invoke('accounts:reorder', sourceId, targetId),
  reloadAccount: (accountId: string, bypassCache = false) =>
    ipcRenderer.invoke('channel:reload', accountId, bypassCache),
  goBack: () => ipcRenderer.invoke('channel:goBack'),
  goForward: () => ipcRenderer.invoke('channel:goForward'),
  openInBrowser: () => ipcRenderer.invoke('channel:openInBrowser'),
  toggleSidebar: () => ipcRenderer.invoke('app:toggleSidebar'),
  setModalOpen: (isOpen: boolean) => ipcRenderer.invoke('app:setModalOpen', isOpen),
  showAccountContextMenu: (accountId: string) => ipcRenderer.invoke('accounts:contextMenu', accountId),
  fetchFaviconDataUrl: (rawUrl: string) => ipcRenderer.invoke('app:fetchFavicon', rawUrl),
  submitQuickReply: (notificationId: string, replyText: string) =>
    ipcRenderer.invoke('quickReply:submit', notificationId, replyText),
  dismissQuickReply: (notificationId: string) => ipcRenderer.invoke('quickReply:dismiss', notificationId),
  onStateChanged: (callback: (snapshot: RendererSnapshot) => void) =>
    subscribe<RendererSnapshot>('app:stateChanged', callback),
  onStatusBanner: (callback: (banner: StatusBannerPayload) => void) =>
    subscribe<StatusBannerPayload>('app:statusBanner', callback),
  onOpenAddModal: (callback: () => void) => subscribeVoid('app:openAddModal', callback),
  onOpenEditModal: (callback: (account: ChatAccount) => void) =>
    subscribe<ChatAccount>('app:openEditModal', callback),
  onConfirmRemoveAccount: (callback: (account: ChatAccount) => void) =>
    subscribe<ChatAccount>('app:confirmRemoveAccount', callback),
  onQuickReplyDraft: (callback: (draft: QuickReplyDraftPrompt) => void) =>
    subscribe<QuickReplyDraftPrompt>('app:quickReplyDraft', callback)
};

contextBridge.exposeInMainWorld('gvmc', api);
