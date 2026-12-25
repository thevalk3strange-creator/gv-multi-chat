import { getChannelTemplate, normalizeAccountUrl } from './channels';
import {
  allowsBackgroundAudioForAccount,
  type BackgroundAudioAccountLike
} from './mediaPolicy';
import type {
  ChannelTemplateId,
  ChatAccount,
  IdleSleepTimeoutMinutes
} from './types';

export const IDLE_SLEEP_TIMEOUT_OPTIONS: readonly IdleSleepTimeoutMinutes[] = [5, 10, 15, 30];
export const DEFAULT_IDLE_SLEEP_TIMEOUT_MINUTES: IdleSleepTimeoutMinutes = 10;

const DOM_OBSERVER_TEMPLATES = new Set<ChannelTemplateId>([
  'zalo',
  'zaloOA',
  'messenger',
  'lark',
  'pancake',
  'telegram',
  'whatsapp',
  'discord',
  'slack',
  'teams',
  'tiktokShop',
  'metaBusiness',
  'shopeeSeller',
  'lazadaSeller'
]);

export function sanitizeIdleSleepTimeoutMinutes(raw: unknown): IdleSleepTimeoutMinutes {
  if (typeof raw === 'number' && Number.isFinite(raw)) {
    const rounded = Math.round(raw);
    if (rounded === 5 || rounded === 10 || rounded === 15 || rounded === 30) {
      return rounded;
    }
  }
  return DEFAULT_IDLE_SLEEP_TIMEOUT_MINUTES;
}

/**
 * Messaging & Work channels default to staying alive in the background for real-time notifications;
 * Social, Media, Seller, and Custom channels default to lazy-load & idle auto-sleep.
 */
export function defaultKeepAliveForTemplate(templateId: ChannelTemplateId): boolean {
  return getChannelTemplate(templateId).category === 'messagingAndWork';
}

/**
 * Whether a live, unmuted tab for this template benefits from DOM conversation-list observation.
 * Heavy media/social feeds, webmail (title-based), and arbitrary custom sites skip it to save CPU/RAM.
 */
export function needsDomUnreadObserverForTemplate(templateId: ChannelTemplateId): boolean {
  return DOM_OBSERVER_TEMPLATES.has(templateId);
}

/**
 * Muted accounts never stay keep-alive because they do not require background real-time notifications.
 */
export function isEffectiveKeepAlive(
  account: Pick<ChatAccount, 'isMuted' | 'keepAliveInBackground'>
): boolean {
  return !account.isMuted && Boolean(account.keepAliveInBackground);
}

/**
 * Smart startup preload policy: only preload unmuted keep-alive accounts; lazy-load everything else on click.
 */
export function shouldPreloadOnLaunch(
  account: Pick<ChatAccount, 'isMuted' | 'keepAliveInBackground'>
): boolean {
  return isEffectiveKeepAlive(account);
}

/**
 * Whether a live WebContents should run the DOM unread MutationObserver + periodic polling interval.
 */
export function shouldRunDomUnreadObserver(
  account: Pick<ChatAccount, 'template' | 'isMuted'>
): boolean {
  if (account.isMuted) {
    return false;
  }
  return needsDomUnreadObserverForTemplate(account.template);
}

export interface IdleAutoSleepEligibilityInput {
  account: Pick<ChatAccount, 'id' | 'isMuted' | 'keepAliveInBackground'>;
  activeAccountId: string | null;
  idleAutoSleepEnabled: boolean;
  isInAuthFlow?: boolean;
}

export function isEligibleForIdleAutoSleep(input: IdleAutoSleepEligibilityInput): boolean {
  if (!input.idleAutoSleepEnabled) {
    return false;
  }
  if (input.isInAuthFlow) {
    return false;
  }
  if (input.account.id === input.activeAccountId) {
    return false;
  }
  if (isEffectiveKeepAlive(input.account)) {
    return false;
  }
  return true;
}

/**
 * Whether an account should be probed for live audio playback and protected from idle/bulk sleep while playing.
 * Always covers SoundCloud (including legacy or custom SoundCloud tabs) and any account with `allowBackgroundAudio`.
 */
export function shouldProtectPlayingAudio(
  account: BackgroundAudioAccountLike,
  currentUrl?: string | null
): boolean {
  return allowsBackgroundAudioForAccount(account, currentUrl);
}

export interface IdleAutoSleepDecisionInput extends IdleAutoSleepEligibilityInput {
  account: Pick<ChatAccount, 'id' | 'isMuted' | 'keepAliveInBackground' | 'allowBackgroundAudio'> &
    Pick<Partial<ChatAccount>, 'template' | 'urlString'>;
  idleElapsedMs: number;
  timeoutMs: number;
  isPlayingAudio?: boolean;
  currentUrl?: string | null;
}

export function shouldAutoSleepAccount(input: IdleAutoSleepDecisionInput): boolean {
  if (!isEligibleForIdleAutoSleep(input)) {
    return false;
  }
  if (shouldProtectPlayingAudio(input.account, input.currentUrl) && input.isPlayingAudio) {
    return false;
  }
  if (!Number.isFinite(input.timeoutMs) || input.timeoutMs <= 0) {
    return false;
  }
  return input.idleElapsedMs >= input.timeoutMs;
}

export interface BulkIdleSleepInput {
  account: Pick<ChatAccount, 'id' | 'isMuted' | 'keepAliveInBackground' | 'allowBackgroundAudio'> &
    Pick<Partial<ChatAccount>, 'template' | 'urlString'>;
  activeAccountId: string | null;
  isPlayingAudio?: boolean;
  currentUrl?: string | null;
}

/**
 * Bulk "Sleep All Idle Tabs" protects the active tab, effective keep-alive channels,
 * and tabs currently playing allowed background audio.
 */
export function shouldSleepInBulkIdleAction(input: BulkIdleSleepInput): boolean {
  if (input.account.id === input.activeAccountId) {
    return false;
  }
  if (isEffectiveKeepAlive(input.account)) {
    return false;
  }
  if (shouldProtectPlayingAudio(input.account, input.currentUrl) && input.isPlayingAudio) {
    return false;
  }
  return true;
}

export function validatedRestoreUrl(rawUrl: string | null | undefined): string | null {
  if (!rawUrl) {
    return null;
  }
  const parsed = normalizeAccountUrl(rawUrl);
  return parsed ? parsed.toString() : null;
}

/**
 * Generates idempotent JS to detect active HTML5 media playback (including open Shadow DOM,
 * detached Audio elements tracked by the channel preload controller, and SoundCloud active player).
 */
export function buildIsPlayingMediaScript(): string {
  return `(() => {
    if (typeof window.__gvIsPlayingMedia === 'function') {
      return Boolean(window.__gvIsPlayingMedia());
    }
    function isSoundCloudHost() {
      try {
        var host = String((window.location && window.location.hostname) || '').toLowerCase();
        return host === 'soundcloud.com' || host.slice(-15) === '.soundcloud.com';
      } catch (_) {
        return false;
      }
    }
    function hasPlayingInRoot(root) {
      if (!root || typeof root.querySelectorAll !== 'function') return false;
      var media = root.querySelectorAll('video, audio');
      for (var i = 0; i < media.length; i++) {
        var el = media[i];
        if (el && !el.paused && !el.ended && (el.readyState === undefined || el.readyState > 0)) {
          return true;
        }
      }
      var all = root.querySelectorAll('*');
      for (var j = 0; j < all.length; j++) {
        if (all[j].shadowRoot && hasPlayingInRoot(all[j].shadowRoot)) {
          return true;
        }
      }
      return false;
    }
    if (typeof document !== 'undefined' && hasPlayingInRoot(document)) {
      return true;
    }
    if (isSoundCloudHost() && typeof document !== 'undefined' && typeof document.querySelector === 'function') {
      try {
        if (document.querySelector('.playControl.playing, button.playControl[title*="Pause" i], button.playControl[aria-label*="Pause" i]')) {
          return true;
        }
      } catch (_) {}
    }
    return false;
  })();`;
}
