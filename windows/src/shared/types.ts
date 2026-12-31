export type ChannelCategoryId = 'messagingAndWork' | 'socialAndSeller' | 'custom';

export type ChannelTemplateId =
  | 'zalo'
  | 'zaloOA'
  | 'messenger'
  | 'lark'
  | 'pancake'
  | 'telegram'
  | 'whatsapp'
  | 'discord'
  | 'slack'
  | 'teams'
  | 'gmail'
  | 'muse'
  | 'facebook'
  | 'instagram'
  | 'tiktok'
  | 'tiktokShop'
  | 'threads'
  | 'x'
  | 'youtube'
  | 'youtubeMusic'
  | 'soundcloud'
  | 'metaBusiness'
  | 'shopeeSeller'
  | 'lazadaSeller'
  | 'custom';

export interface ChannelTemplate {
  id: ChannelTemplateId;
  category: ChannelCategoryId;
  displayName: string;
  defaultUrl: string;
  defaultColorHex: string;
  shortBadgeText: string;
  iconResourceName: string | null;
  allowedHostSuffixes: string[];
}

export interface ChannelCategoryInfo {
  id: ChannelCategoryId;
  displayName: string;
}

export type IdleSleepTimeoutMinutes = 5 | 10 | 15 | 30;

export interface ChatAccount {
  id: string;
  name: string;
  template: ChannelTemplateId;
  urlString: string;
  colorHex: string;
  isMuted: boolean;
  allowBackgroundAudio: boolean;
  adBlockEnabled: boolean;
  keepAliveInBackground: boolean;
  sortOrder: number;
  createdAt: string;
}

export interface AppConfig {
  sidebarCompact: boolean;
  selectedAccountId: string | null;
  autoPauseInactiveMedia: boolean;
  idleAutoSleepEnabled: boolean;
  idleSleepTimeoutMinutes: IdleSleepTimeoutMinutes;
}

export interface WebNavigationState {
  title: string;
  currentUrl: string | null;
  isLoading: boolean;
  canGoBack: boolean;
  canGoForward: boolean;
  lastError: string | null;
}

export interface StatusBannerPayload {
  message: string;
  isError: boolean;
}

export interface PendingQuickReply {
  notificationId: string;
  accountId: string;
  accountName: string;
  senderTitle: string;
  body: string;
  expectedOrigin: string | null;
  createdAt: number;
  heldReason?: string;
  draftText?: string;
}

export interface QuickReplyDraftPrompt {
  notificationId: string;
  accountId: string;
  senderTitle: string;
  draftText: string;
  reason: string;
}

export interface AccountInputPayload {
  name: string;
  template: ChannelTemplateId;
  urlString: string;
  colorHex: string;
  isMuted: boolean;
  allowBackgroundAudio: boolean;
  adBlockEnabled?: boolean;
  keepAliveInBackground?: boolean;
}

export interface AccountUpdatePayload extends AccountInputPayload {
  id: string;
}

export interface ColorPreset {
  name: string;
  hex: string;
}

export interface RendererSnapshot {
  accounts: ChatAccount[];
  selectedAccountId: string | null;
  sidebarCompact: boolean;
  autoPauseInactiveMedia: boolean;
  idleAutoSleepEnabled: boolean;
  idleSleepTimeoutMinutes: IdleSleepTimeoutMinutes;
  loadedAccountIds: string[];
  manuallySleptAccountIds: string[];
  lastKnownUrls: Record<string, string>;
  unreadCounts: Record<string, number>;
  totalUnread: number;
  navigationStates: Record<string, WebNavigationState>;
  templates: ChannelTemplate[];
  categories: ChannelCategoryInfo[];
  colorPresets: ColorPreset[];
  iconUrls: Record<string, string>;
  platform: NodeJS.Platform;
  pendingQuickReply: PendingQuickReply | null;
}

export interface GVMultiChatAPI {
  getSnapshot(): Promise<RendererSnapshot>;
  selectAccount(accountId: string): Promise<void>;
  addAccount(payload: AccountInputPayload): Promise<ChatAccount>;
  updateAccount(payload: AccountUpdatePayload): Promise<ChatAccount | null>;
  removeAccount(accountId: string): Promise<void>;
  toggleMute(accountId: string): Promise<void>;
  toggleAllowBackgroundAudio(accountId: string): Promise<void>;
  toggleYouTubeAdBlock(accountId: string): Promise<void>;
  toggleKeepAliveInBackground(accountId: string): Promise<void>;
  toggleAutoPauseInactiveMedia(): Promise<boolean>;
  sleepAccount(accountId: string): Promise<void>;
  wakeAccount(accountId: string): Promise<void>;
  sleepAllIdleTabs(): Promise<number>;
  setIdleAutoSleepEnabled(enabled: boolean): Promise<boolean>;
  setIdleSleepTimeoutMinutes(minutes: IdleSleepTimeoutMinutes): Promise<IdleSleepTimeoutMinutes>;
  moveAccount(accountId: string, offset: -1 | 1): Promise<void>;
  reorderAccount(sourceId: string, targetId: string): Promise<void>;
  reloadAccount(accountId: string, bypassCache?: boolean): Promise<void>;
  goBack(): Promise<void>;
  goForward(): Promise<void>;
  openInBrowser(): Promise<void>;
  toggleSidebar(): Promise<boolean>;
  setModalOpen(isOpen: boolean): Promise<void>;
  showAccountContextMenu(accountId: string): Promise<void>;
  fetchFaviconDataUrl(rawUrl: string): Promise<string | null>;
  submitQuickReply(notificationId: string, replyText: string): Promise<{ sent: boolean; reason?: string }>;
  dismissQuickReply(notificationId: string): Promise<void>;
  onStateChanged(callback: (snapshot: RendererSnapshot) => void): () => void;
  onStatusBanner(callback: (banner: StatusBannerPayload) => void): () => void;
  onOpenAddModal(callback: () => void): () => void;
  onOpenEditModal(callback: (account: ChatAccount) => void): () => void;
  onConfirmRemoveAccount(callback: (account: ChatAccount) => void): () => void;
  onQuickReplyDraft(callback: (draft: QuickReplyDraftPrompt) => void): () => void;
}
