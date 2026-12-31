import vm from 'node:vm';
import { describe, expect, it } from 'vitest';
import {
  DEFAULT_IDLE_SLEEP_TIMEOUT_MINUTES,
  IDLE_SLEEP_TIMEOUT_OPTIONS,
  buildIsPlayingMediaScript,
  defaultKeepAliveForTemplate,
  isEffectiveKeepAlive,
  needsDomUnreadObserverForTemplate,
  sanitizeIdleSleepTimeoutMinutes,
  shouldAutoSleepAccount,
  shouldPreloadOnLaunch,
  shouldProtectPlayingAudio,
  shouldRunDomUnreadObserver,
  shouldSleepInBulkIdleAction,
  validatedRestoreUrl
} from '../src/shared/idleSleepPolicy';
import type { ChannelTemplateId } from '../src/shared/types';

describe('IdleSleepPolicy & Smart Preload (Windows parity)', () => {
  it('sanitizes timeout options and defaults to 10 minutes', () => {
    expect(DEFAULT_IDLE_SLEEP_TIMEOUT_MINUTES).toBe(10);
    expect(IDLE_SLEEP_TIMEOUT_OPTIONS).toEqual([5, 10, 15, 30]);

    for (const option of IDLE_SLEEP_TIMEOUT_OPTIONS) {
      expect(sanitizeIdleSleepTimeoutMinutes(option)).toBe(option);
    }

    expect(sanitizeIdleSleepTimeoutMinutes(0)).toBe(10);
    expect(sanitizeIdleSleepTimeoutMinutes(-5)).toBe(10);
    expect(sanitizeIdleSleepTimeoutMinutes(999)).toBe(10);
    expect(sanitizeIdleSleepTimeoutMinutes('15')).toBe(10);
    expect(sanitizeIdleSleepTimeoutMinutes(undefined)).toBe(10);
  });

  it('defaults keepAliveInBackground to true for Messaging & Work and false for Social/Media/Seller/Custom', () => {
    const keepAliveTemplates: ChannelTemplateId[] = [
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
      'gmail',
      'muse'
    ];
    for (const id of keepAliveTemplates) {
      expect(defaultKeepAliveForTemplate(id)).toBe(true);
      expect(shouldPreloadOnLaunch({ isMuted: false, keepAliveInBackground: true })).toBe(true);
    }

    const lazyTemplates: ChannelTemplateId[] = [
      'youtube',
      'youtubeMusic',
      'soundcloud',
      'tiktok',
      'facebook',
      'instagram',
      'threads',
      'x',
      'tiktokShop',
      'metaBusiness',
      'shopeeSeller',
      'lazadaSeller',
      'custom'
    ];
    for (const id of lazyTemplates) {
      expect(defaultKeepAliveForTemplate(id)).toBe(false);
    }
  });

  it('never preloads muted tabs even if keepAliveInBackground was previously true', () => {
    expect(isEffectiveKeepAlive({ isMuted: true, keepAliveInBackground: true })).toBe(false);
    expect(shouldPreloadOnLaunch({ isMuted: true, keepAliveInBackground: true })).toBe(false);
    expect(shouldPreloadOnLaunch({ isMuted: false, keepAliveInBackground: false })).toBe(false);
    expect(shouldPreloadOnLaunch({ isMuted: false, keepAliveInBackground: true })).toBe(true);
  });

  it('auto-sleep protects active tab, keep-alive chats, and playing background audio; sleeps idle social/muted/paused tabs', () => {
    const timeoutMs = 10 * 60_000;

    // Active tab NEVER auto-sleeps even when muted & social
    expect(
      shouldAutoSleepAccount({
        account: { id: 'yt-1', isMuted: true, keepAliveInBackground: false, allowBackgroundAudio: false },
        activeAccountId: 'yt-1',
        idleAutoSleepEnabled: true,
        idleElapsedMs: 3_600_000,
        timeoutMs
      })
    ).toBe(false);

    // Unmuted keep-alive chat tab NEVER auto-sleeps
    expect(
      shouldAutoSleepAccount({
        account: { id: 'zalo-1', isMuted: false, keepAliveInBackground: true, allowBackgroundAudio: false },
        activeAccountId: 'yt-1',
        idleAutoSleepEnabled: true,
        idleElapsedMs: 3_600_000,
        timeoutMs
      })
    ).toBe(false);

    // Muted chat tab DOES auto-sleep after timeout
    expect(
      shouldAutoSleepAccount({
        account: { id: 'zalo-muted', isMuted: true, keepAliveInBackground: true, allowBackgroundAudio: false },
        activeAccountId: 'zalo-1',
        idleAutoSleepEnabled: true,
        idleElapsedMs: timeoutMs,
        timeoutMs
      })
    ).toBe(true);

    // Inactive YouTube does not sleep before timeout, sleeps at timeout
    expect(
      shouldAutoSleepAccount({
        account: { id: 'yt-1', isMuted: false, keepAliveInBackground: false, allowBackgroundAudio: false },
        activeAccountId: 'zalo-1',
        idleAutoSleepEnabled: true,
        idleElapsedMs: timeoutMs - 1,
        timeoutMs
      })
    ).toBe(false);
    expect(
      shouldAutoSleepAccount({
        account: { id: 'yt-1', isMuted: false, keepAliveInBackground: false, allowBackgroundAudio: false },
        activeAccountId: 'zalo-1',
        idleAutoSleepEnabled: true,
        idleElapsedMs: timeoutMs,
        timeoutMs
      })
    ).toBe(true);

    // SoundCloud with allowBackgroundAudio stays awake while playing, sleeps after pausing past timeout
    expect(
      shouldAutoSleepAccount({
        account: { id: 'sc-1', isMuted: false, keepAliveInBackground: false, allowBackgroundAudio: true },
        activeAccountId: 'zalo-1',
        idleAutoSleepEnabled: true,
        idleElapsedMs: timeoutMs * 2,
        timeoutMs,
        isPlayingAudio: true
      })
    ).toBe(false);
    expect(
      shouldAutoSleepAccount({
        account: { id: 'sc-1', isMuted: false, keepAliveInBackground: false, allowBackgroundAudio: true },
        activeAccountId: 'zalo-1',
        idleAutoSleepEnabled: true,
        idleElapsedMs: timeoutMs,
        timeoutMs,
        isPlayingAudio: false
      })
    ).toBe(true);

    // Global switch OFF disables all auto-sleep
    expect(
      shouldAutoSleepAccount({
        account: { id: 'yt-1', isMuted: false, keepAliveInBackground: false, allowBackgroundAudio: false },
        activeAccountId: 'zalo-1',
        idleAutoSleepEnabled: false,
        idleElapsedMs: 3_600_000,
        timeoutMs
      })
    ).toBe(false);

    // Tab currently on an auth/2FA/OTP page never auto-sleeps while waiting for code entry
    expect(
      shouldAutoSleepAccount({
        account: { id: 'ig-1', isMuted: false, keepAliveInBackground: false, allowBackgroundAudio: false },
        activeAccountId: 'zalo-1',
        idleAutoSleepEnabled: true,
        idleElapsedMs: 3_600_000,
        timeoutMs,
        isInAuthFlow: true
      })
    ).toBe(false);
  });

  it('bulk Sleep All Idle Tabs protects active tab, keep-alive chats, and playing background audio', () => {
    expect(
      shouldSleepInBulkIdleAction({
        account: { id: 'zalo-1', isMuted: false, keepAliveInBackground: true, allowBackgroundAudio: false },
        activeAccountId: 'zalo-1'
      })
    ).toBe(false);
    expect(
      shouldSleepInBulkIdleAction({
        account: { id: 'msg-1', isMuted: false, keepAliveInBackground: true, allowBackgroundAudio: false },
        activeAccountId: 'zalo-1'
      })
    ).toBe(false);
    expect(
      shouldSleepInBulkIdleAction({
        account: { id: 'msg-muted', isMuted: true, keepAliveInBackground: true, allowBackgroundAudio: false },
        activeAccountId: 'zalo-1'
      })
    ).toBe(true);
    expect(
      shouldSleepInBulkIdleAction({
        account: { id: 'sc-1', isMuted: false, keepAliveInBackground: false, allowBackgroundAudio: true },
        activeAccountId: 'zalo-1',
        isPlayingAudio: true
      })
    ).toBe(false);
    expect(
      shouldSleepInBulkIdleAction({
        account: { id: 'sc-1', isMuted: false, keepAliveInBackground: false, allowBackgroundAudio: true },
        activeAccountId: 'zalo-1',
        isPlayingAudio: false
      })
    ).toBe(true);
  });

  it('skips DOM unread observer for muted tabs and heavy social/media channels', () => {
    expect(needsDomUnreadObserverForTemplate('zalo')).toBe(true);
    expect(needsDomUnreadObserverForTemplate('messenger')).toBe(true);
    expect(needsDomUnreadObserverForTemplate('youtube')).toBe(false);
    expect(needsDomUnreadObserverForTemplate('youtubeMusic')).toBe(false);
    expect(needsDomUnreadObserverForTemplate('soundcloud')).toBe(false);
    expect(needsDomUnreadObserverForTemplate('tiktok')).toBe(false);
    expect(needsDomUnreadObserverForTemplate('facebook')).toBe(false);
    expect(needsDomUnreadObserverForTemplate('instagram')).toBe(false);
    expect(needsDomUnreadObserverForTemplate('threads')).toBe(false);
    expect(needsDomUnreadObserverForTemplate('x')).toBe(false);
    expect(needsDomUnreadObserverForTemplate('muse')).toBe(false);

    expect(shouldRunDomUnreadObserver({ template: 'zalo', isMuted: false })).toBe(true);
    expect(shouldRunDomUnreadObserver({ template: 'zalo', isMuted: true })).toBe(false);
    expect(shouldRunDomUnreadObserver({ template: 'youtube', isMuted: false })).toBe(false);
    expect(shouldRunDomUnreadObserver({ template: 'youtubeMusic', isMuted: false })).toBe(false);
    expect(shouldRunDomUnreadObserver({ template: 'muse', isMuted: false })).toBe(false);
  });

  it('validates restore URLs and detects playing HTML5/ShadowDOM media in VM', () => {
    expect(validatedRestoreUrl('https://www.youtube.com/watch?v=123')).toBe(
      'https://www.youtube.com/watch?v=123'
    );
    expect(validatedRestoreUrl('about:blank')).toBeNull();
    expect(validatedRestoreUrl('javascript:alert(1)')).toBeNull();
    expect(validatedRestoreUrl(null)).toBeNull();

    const audio = { paused: true, ended: false, readyState: 4 };
    const shadowVideo = { paused: true, ended: false, readyState: 4 };
    const sandbox: Record<string, unknown> = {
      window: {},
      document: {
        querySelectorAll(sel: string) {
          if (sel === 'video, audio') return [audio];
          if (sel === '*') {
            return [
              {
                shadowRoot: {
                  querySelectorAll(innerSel: string) {
                    return innerSel === 'video, audio' ? [shadowVideo] : [];
                  }
                }
              }
            ];
          }
          return [];
        }
      }
    };
    const ctx = vm.createContext(sandbox);
    expect(vm.runInContext(buildIsPlayingMediaScript(), ctx)).toBe(false);

    shadowVideo.paused = false;
    expect(vm.runInContext(buildIsPlayingMediaScript(), ctx)).toBe(true);

    shadowVideo.paused = true;
    expect(vm.runInContext(buildIsPlayingMediaScript(), ctx)).toBe(false);
  });

  it('protects legacy and custom SoundCloud tabs from auto-sleep and bulk sleep while playing, and detects SoundCloud player bar', () => {
    const timeoutMs = 10 * 60_000;
    const legacySoundCloud = {
      id: 'sc-legacy',
      template: 'soundcloud' as const,
      urlString: 'https://soundcloud.com',
      isMuted: false,
      keepAliveInBackground: false,
      allowBackgroundAudio: false
    };
    const customSoundCloud = {
      id: 'custom-sc',
      template: 'custom' as const,
      urlString: 'https://m.soundcloud.com/stream',
      isMuted: false,
      keepAliveInBackground: false,
      allowBackgroundAudio: false
    };
    const genericCustom = {
      id: 'custom-web',
      template: 'custom' as const,
      urlString: 'https://example.com',
      isMuted: false,
      keepAliveInBackground: false,
      allowBackgroundAudio: false
    };

    expect(shouldProtectPlayingAudio(legacySoundCloud)).toBe(true);
    expect(shouldProtectPlayingAudio(customSoundCloud)).toBe(true);
    expect(shouldProtectPlayingAudio(genericCustom, 'https://soundcloud.com/artist/track')).toBe(true);
    expect(shouldProtectPlayingAudio(genericCustom)).toBe(false);

    // Protected while playing audio
    expect(
      shouldAutoSleepAccount({
        account: legacySoundCloud,
        activeAccountId: 'zalo-1',
        idleAutoSleepEnabled: true,
        idleElapsedMs: timeoutMs * 3,
        timeoutMs,
        isPlayingAudio: true
      })
    ).toBe(false);
    expect(
      shouldAutoSleepAccount({
        account: customSoundCloud,
        activeAccountId: 'zalo-1',
        idleAutoSleepEnabled: true,
        idleElapsedMs: timeoutMs * 3,
        timeoutMs,
        isPlayingAudio: true
      })
    ).toBe(false);
    expect(
      shouldSleepInBulkIdleAction({
        account: legacySoundCloud,
        activeAccountId: 'zalo-1',
        isPlayingAudio: true
      })
    ).toBe(false);
    expect(
      shouldSleepInBulkIdleAction({
        account: genericCustom,
        activeAccountId: 'zalo-1',
        isPlayingAudio: true,
        currentUrl: 'https://soundcloud.com/artist/track'
      })
    ).toBe(false);

    // Still sleeps when paused past timeout
    expect(
      shouldAutoSleepAccount({
        account: legacySoundCloud,
        activeAccountId: 'zalo-1',
        idleAutoSleepEnabled: true,
        idleElapsedMs: timeoutMs,
        timeoutMs,
        isPlayingAudio: false
      })
    ).toBe(true);

    // Fallback playing script detects SoundCloud active player bar on soundcloud.com host
    let playerPlaying = false;
    const scSandbox: Record<string, unknown> = {
      window: {
        location: { hostname: 'soundcloud.com' }
      },
      document: {
        querySelector(sel: string) {
          if (sel.includes('playControl')) {
            return playerPlaying ? { className: 'playControl playing' } : null;
          }
          return null;
        },
        querySelectorAll() {
          return [];
        }
      }
    };
    const scCtx = vm.createContext(scSandbox);
    expect(vm.runInContext(buildIsPlayingMediaScript(), scCtx)).toBe(false);
    playerPlaying = true;
    expect(vm.runInContext(buildIsPlayingMediaScript(), scCtx)).toBe(true);
  });
});
