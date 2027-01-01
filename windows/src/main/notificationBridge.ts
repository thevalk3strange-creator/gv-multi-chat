import crypto from 'node:crypto';
import { BrowserWindow, Notification, app, nativeImage } from 'electron';
import {
  allowsUnreadSummaryFallback,
  extractMessengerSenderAndBody,
  shouldAllowFacebookOrMessengerNotification
} from '../shared/facebookNotificationFilter';
import {
  escapeXml,
  evaluateQuickReplySafety,
  type ConversationProbeResult
} from '../shared/quickReplyGuard';
import { formatUnreadBadgeText } from '../shared/unreadParser';
import type { ChatAccount, PendingQuickReply } from '../shared/types';

export interface NotificationBridgeDeps {
  getMainWindow: () => BrowserWindow | null;
  getAccount: (accountId: string) => ChatAccount | undefined;
  isAppFocused: () => boolean;
  focusAndSelectAccount: (accountId: string) => void;
  probeActiveConversation: (accountId: string) => Promise<ConversationProbeResult>;
  sendReplyIntoActiveComposer: (accountId: string, text: string) => Promise<boolean>;
  onPendingQuickReplyChanged: (pending: PendingQuickReply | null) => void;
  onQuickReplyDraftRequired: (accountId: string, senderTitle: string, draftText: string, reason: string) => void;
  onStatusMessage: (message: string, isError: boolean) => void;
}

const DEDUP_INTERVAL_MS = 1500;
const MAX_TRACKED_PENDING = 25;

/**
 * Bridges channel web notifications and unread increments to OS notifications (Windows Toast / macOS),
 * Windows taskbar overlay icon badges, and conversation-guarded Quick Reply actions.
 */
export class NotificationBridge {
  private readonly deps: NotificationBridgeDeps;
  private readonly recentByAccount = new Map<string, number>();
  private readonly pendingReplies = new Map<string, PendingQuickReply>();
  private activeBannerQuickReplyId: string | null = null;
  private lastOverlayBadgeKey = '';

  constructor(deps: NotificationBridgeDeps) {
    this.deps = deps;
  }

  public getActivePendingQuickReply(): PendingQuickReply | null {
    if (!this.activeBannerQuickReplyId) {
      return null;
    }
    return this.pendingReplies.get(this.activeBannerQuickReplyId) ?? null;
  }

  public updateTaskbarBadge(totalUnread: number): void {
    const win = this.deps.getMainWindow();
    if (!win || win.isDestroyed()) {
      return;
    }

    if (process.platform === 'darwin') {
      app.setBadgeCount(Math.max(0, totalUnread));
      return;
    }

    if (process.platform !== 'win32') {
      return;
    }

    if (totalUnread <= 0) {
      if (this.lastOverlayBadgeKey !== '') {
        this.lastOverlayBadgeKey = '';
        win.setOverlayIcon(null, '');
      }
      return;
    }

    const label = formatUnreadBadgeText(totalUnread);
    if (this.lastOverlayBadgeKey === label) {
      return;
    }
    this.lastOverlayBadgeKey = label;

    const svg = [
      '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 32 32">',
      '  <circle cx="16" cy="16" r="15" fill="#E11D48" stroke="#FFFFFF" stroke-width="2"/>',
      `  <text x="16" y="21" text-anchor="middle" font-family="Segoe UI, Arial, sans-serif" font-size="${label.length >= 3 ? 11 : 14}" font-weight="700" fill="#FFFFFF">${escapeXml(label)}</text>`,
      '</svg>'
    ].join('');

    const dataUrl = `data:image/svg+xml;base64,${Buffer.from(svg, 'utf8').toString('base64')}`;
    const img = nativeImage.createFromDataURL(dataUrl);
    if (!img.isEmpty()) {
      win.setOverlayIcon(img, `${totalUnread} unread messages`);
    }
  }

  public postWebNotificationIfEligible(
    account: ChatAccount,
    title: string,
    body: string,
    currentUrl: string | null
  ): void {
    if (account.isMuted || this.deps.isAppFocused()) {
      return;
    }
    if (
      !shouldAllowFacebookOrMessengerNotification({
        template: account.template,
        accountName: account.name,
        title,
        body,
        currentUrl
      })
    ) {
      return;
    }
    if (!this.shouldDeliver(account.id)) {
      return;
    }

    const extracted = extractMessengerSenderAndBody(title, body, account.name);
    const senderTitle = this.truncate(extracted.sender || account.name, 160);
    const cleanBody = this.truncate(extracted.body || 'New message received', 450);
    const expectedOrigin = this.extractOrigin(currentUrl ?? account.urlString);

    this.deliver({
      account,
      senderTitle,
      displayTitle: senderTitle === account.name ? account.name : `${account.name} — ${senderTitle}`,
      body: cleanBody,
      expectedOrigin,
      allowQuickReply: senderTitle !== account.name
    });
  }

  public postUnreadIncreaseIfEligible(
    account: ChatAccount,
    previousCount: number,
    newCount: number,
    currentUrl: string | null
  ): void {
    if (newCount <= previousCount || account.isMuted || this.deps.isAppFocused()) {
      return;
    }
    if (!allowsUnreadSummaryFallback(account.template)) {
      return;
    }
    if (!this.shouldDeliver(account.id)) {
      return;
    }

    const delta = newCount - previousCount;
    const body =
      delta === 1
        ? `You have 1 new unread message (${newCount} total).`
        : `You have ${delta} new unread messages (${newCount} total).`;

    this.deliver({
      account,
      senderTitle: account.name,
      displayTitle: account.name,
      body,
      expectedOrigin: this.extractOrigin(currentUrl ?? account.urlString),
      allowQuickReply: false
    });
  }

  public dismissQuickReply(notificationId: string): void {
    this.pendingReplies.delete(notificationId);
    if (this.activeBannerQuickReplyId === notificationId) {
      this.activeBannerQuickReplyId = null;
      this.deps.onPendingQuickReplyChanged(null);
    }
  }

  public async handleQuickReplySubmission(
    notificationId: string,
    rawReplyText: string
  ): Promise<{ sent: boolean; reason?: string }> {
    const pending = this.pendingReplies.get(notificationId);
    if (!pending) {
      return { sent: false, reason: 'Notification context is no longer active.' };
    }

    const account = this.deps.getAccount(pending.accountId);
    if (!account) {
      this.dismissQuickReply(notificationId);
      return { sent: false, reason: 'Account was removed.' };
    }

    const probe = await this.deps.probeActiveConversation(account.id);
    const decision = evaluateQuickReplySafety(pending, probe, rawReplyText);

    if (!decision.allowed) {
      const reason = decision.reason ?? 'Conversation mismatch detected.';
      if (decision.sanitizedText) {
        pending.heldReason = reason;
        pending.draftText = decision.sanitizedText;
        this.activeBannerQuickReplyId = notificationId;
        this.deps.onPendingQuickReplyChanged({ ...pending });
        this.deps.onQuickReplyDraftRequired(account.id, pending.senderTitle, decision.sanitizedText, reason);
      }
      this.deps.focusAndSelectAccount(account.id);
      this.deps.onStatusMessage(`Quick reply held for safety: ${reason}`, true);
      return { sent: false, reason };
    }

    const injected = await this.deps.sendReplyIntoActiveComposer(account.id, decision.sanitizedText);
    if (!injected) {
      const reason = 'Could not focus the message composer safely.';
      pending.heldReason = reason;
      pending.draftText = decision.sanitizedText;
      this.activeBannerQuickReplyId = notificationId;
      this.deps.onPendingQuickReplyChanged({ ...pending });
      this.deps.focusAndSelectAccount(account.id);
      this.deps.onQuickReplyDraftRequired(account.id, pending.senderTitle, decision.sanitizedText, reason);
      this.deps.onStatusMessage(reason, true);
      return { sent: false, reason };
    }

    this.dismissQuickReply(notificationId);
    this.deps.onStatusMessage(`Reply sent to ${pending.senderTitle} (${account.name}).`, false);
    return { sent: true };
  }

  public clearAccountNotifications(accountId: string): void {
    for (const [id, entry] of this.pendingReplies.entries()) {
      if (entry.accountId === accountId) {
        this.pendingReplies.delete(id);
        if (this.activeBannerQuickReplyId === id) {
          this.activeBannerQuickReplyId = null;
          this.deps.onPendingQuickReplyChanged(null);
        }
      }
    }
  }

  private deliver(params: {
    account: ChatAccount;
    senderTitle: string;
    displayTitle: string;
    body: string;
    expectedOrigin: string | null;
    allowQuickReply: boolean;
  }): void {
    const notificationId = crypto.randomUUID();
    const pending: PendingQuickReply = {
      notificationId,
      accountId: params.account.id,
      accountName: params.account.name,
      senderTitle: params.senderTitle,
      body: params.body,
      expectedOrigin: params.expectedOrigin,
      createdAt: Date.now()
    };

    if (params.allowQuickReply) {
      this.trackPendingReply(pending);
    }

    if (!Notification.isSupported()) {
      return;
    }

    const options: Electron.NotificationConstructorOptions = {
      title: params.displayTitle,
      body: params.body,
      silent: false
    };

    if (params.allowQuickReply && (process.platform === 'win32' || process.platform === 'darwin')) {
      options.hasReply = true;
      options.replyPlaceholder = `Reply to ${params.senderTitle}...`;
    }

    const notification = new Notification(options);

    notification.on('click', () => {
      this.deps.focusAndSelectAccount(params.account.id);
      if (params.allowQuickReply && this.pendingReplies.has(notificationId)) {
        this.activeBannerQuickReplyId = notificationId;
        this.deps.onPendingQuickReplyChanged(pending);
      }
    });

    notification.on('reply', (event, legacyReply) => {
      const replyText = typeof event?.reply === 'string' ? event.reply : legacyReply;
      void this.handleQuickReplySubmission(notificationId, replyText ?? '');
    });

    notification.show();
  }

  private trackPendingReply(pending: PendingQuickReply): void {
    this.pendingReplies.set(pending.notificationId, pending);
    this.activeBannerQuickReplyId = pending.notificationId;
    this.deps.onPendingQuickReplyChanged(pending);

    while (this.pendingReplies.size > MAX_TRACKED_PENDING) {
      const oldestKey = this.pendingReplies.keys().next().value;
      if (!oldestKey) {
        break;
      }
      this.pendingReplies.delete(oldestKey);
      if (this.activeBannerQuickReplyId === oldestKey) {
        this.activeBannerQuickReplyId = null;
        this.deps.onPendingQuickReplyChanged(null);
      }
    }
  }

  private shouldDeliver(accountId: string): boolean {
    const now = Date.now();
    const last = this.recentByAccount.get(accountId);
    if (last !== undefined && now - last < DEDUP_INTERVAL_MS) {
      return false;
    }
    this.recentByAccount.set(accountId, now);
    return true;
  }

  private extractOrigin(rawUrl: string): string | null {
    try {
      return new URL(rawUrl).origin;
    } catch {
      return null;
    }
  }

  private truncate(text: string, maxLength: number): string {
    if (text.length <= maxLength) {
      return text;
    }
    return `${text.slice(0, maxLength - 1)}…`;
  }
}
