import vm from 'node:vm';
import { describe, expect, it } from 'vitest';
import {
  allowsBackgroundAudioForAccount,
  buildBackgroundMediaPauseScript,
  buildKeepPageVisibleScript,
  isSoundCloudAccount,
  isSoundCloudHost,
  shouldDisableBackgroundThrottling,
  shouldKeepPageVisibleForAccount,
  shouldPauseAccountMedia
} from '../src/shared/mediaPolicy';

describe('Background media auto-pause policy', () => {
  it('pauses inactive tabs when auto-pause is enabled and allowBackgroundAudio is false', () => {
    expect(
      shouldPauseAccountMedia({
        account: { id: 'yt-1', allowBackgroundAudio: false },
        activeAccountId: 'zalo-1',
        autoPauseInactiveMedia: true
      })
    ).toBe(true);

    expect(
      shouldPauseAccountMedia({
        account: { id: 'yt-1', allowBackgroundAudio: false },
        activeAccountId: 'yt-1',
        autoPauseInactiveMedia: true
      })
    ).toBe(false);
  });

  it('keeps SoundCloud/background-audio-enabled tabs playing when inactive or minimized', () => {
    expect(
      shouldPauseAccountMedia({
        account: { id: 'sc-1', allowBackgroundAudio: true },
        activeAccountId: 'zalo-1',
        autoPauseInactiveMedia: true
      })
    ).toBe(false);

    expect(
      shouldPauseAccountMedia({
        account: { id: 'sc-1', allowBackgroundAudio: true },
        activeAccountId: 'sc-1',
        autoPauseInactiveMedia: true,
        isWindowHiddenOrMinimized: true
      })
    ).toBe(false);
  });

  it('pauses active tab when window is minimized/hidden unless allowBackgroundAudio or global off', () => {
    expect(
      shouldPauseAccountMedia({
        account: { id: 'yt-1', allowBackgroundAudio: false },
        activeAccountId: 'yt-1',
        autoPauseInactiveMedia: true,
        isWindowHiddenOrMinimized: true
      })
    ).toBe(true);

    expect(
      shouldPauseAccountMedia({
        account: { id: 'yt-1', allowBackgroundAudio: false },
        activeAccountId: 'yt-1',
        autoPauseInactiveMedia: false,
        isWindowHiddenOrMinimized: true
      })
    ).toBe(false);
  });

  it('generated fallback script pauses document and shadow-DOM media elements without auto-resuming', () => {
    const mainVideo = {
      paused: false,
      pause() {
        this.paused = true;
      }
    };
    const shadowAudio = {
      paused: false,
      pause() {
        this.paused = true;
      }
    };
    const shadowHost = {
      shadowRoot: {
        querySelectorAll(sel: string) {
          return sel === 'video, audio' ? [shadowAudio] : [];
        }
      }
    };

    const sandbox: Record<string, unknown> = {
      window: {} as Record<string, unknown>,
      document: {
        querySelectorAll(sel: string) {
          if (sel === 'video, audio') return [mainVideo];
          if (sel === '*') return [shadowHost];
          return [];
        }
      }
    };
    const context = vm.createContext(sandbox);

    const pauseRes = vm.runInContext(buildBackgroundMediaPauseScript(true), context) as {
      paused: boolean;
      mediaCount: number;
      pausedCount: number;
    };
    expect(pauseRes.paused).toBe(true);
    expect(pauseRes.mediaCount).toBe(2);
    expect(pauseRes.pausedCount).toBe(2);
    expect(mainVideo.paused).toBe(true);
    expect(shadowAudio.paused).toBe(true);
    expect((sandbox.window as Record<string, unknown>).__gvMediaBackgroundPaused).toBe(true);

    const unpauseRes = vm.runInContext(buildBackgroundMediaPauseScript(false), context) as {
      paused: boolean;
    };
    expect(unpauseRes.paused).toBe(false);
    expect((sandbox.window as Record<string, unknown>).__gvMediaBackgroundPaused).toBe(false);
    expect(mainVideo.paused).toBe(true);
    expect(shadowAudio.paused).toBe(true);
  });

  it('never leaks window.__gvMediaBackgroundPaused on Instagram/Meta auth, 2FA, or captcha frames', () => {
    const authContexts = [
      { url: 'https://www.instagram.com/', host: 'www.instagram.com', path: '/', cookie: 'csrftoken=abc; mid=xyz' },
      { url: 'https://www.instagram.com/accounts/login/', host: 'www.instagram.com', path: '/accounts/login/', cookie: 'csrftoken=abc' },
      { url: 'https://www.instagram.com/auth_platform/codeentry/', host: 'www.instagram.com', path: '/auth_platform/codeentry/', cookie: 'ds_user_id=999' },
      { url: 'https://auth.meta.com/login/', host: 'auth.meta.com', path: '/login/', cookie: '' },
      { url: 'https://www.fbsbx.com/captcha/', host: 'www.fbsbx.com', path: '/captcha/', cookie: '' }
    ];

    for (const auth of authContexts) {
      for (const paused of [false, true]) {
        const winObj: Record<string, unknown> = {
          opener: null,
          location: {
            href: auth.url,
            protocol: 'https:',
            hostname: auth.host,
            pathname: auth.path
          }
        };
        winObj.top = winObj;
        const sandbox: Record<string, unknown> = {
          window: winObj,
          document: {
            cookie: auth.cookie,
            querySelectorAll: () => []
          }
        };
        vm.runInContext(buildBackgroundMediaPauseScript(paused), vm.createContext(sandbox));
        vm.runInContext(buildKeepPageVisibleScript(paused), vm.createContext(sandbox));
        expect('__gvMediaBackgroundPaused' in winObj).toBe(false);
        expect('__gvKeepPageVisible' in winObj).toBe(false);
      }
    }
  });

  it('never pauses/mutes SoundCloud across tab switch or minimize, including legacy and custom SoundCloud tabs', () => {
    expect(isSoundCloudHost('soundcloud.com')).toBe(true);
    expect(isSoundCloudHost('m.soundcloud.com')).toBe(true);
    expect(isSoundCloudHost('ON.SOUNDCLOUD.COM')).toBe(true);
    expect(isSoundCloudHost('notsoundcloud.com')).toBe(false);
    expect(isSoundCloudHost('soundcloud.com.evil.com')).toBe(false);
    expect(isSoundCloudHost(null)).toBe(false);

    const legacySoundCloud = {
      id: 'sc-legacy',
      template: 'soundcloud' as const,
      urlString: 'https://soundcloud.com',
      allowBackgroundAudio: false
    };
    const customSoundCloud = {
      id: 'custom-sc',
      template: 'custom' as const,
      urlString: 'https://m.soundcloud.com/discover',
      allowBackgroundAudio: false
    };
    const customNavigated = {
      id: 'custom-web',
      template: 'custom' as const,
      urlString: 'https://example.com',
      allowBackgroundAudio: false
    };
    const youtube = {
      id: 'yt-1',
      template: 'youtube' as const,
      urlString: 'https://www.youtube.com',
      allowBackgroundAudio: false
    };

    expect(isSoundCloudAccount(legacySoundCloud)).toBe(true);
    expect(isSoundCloudAccount(customSoundCloud)).toBe(true);
    expect(isSoundCloudAccount(customNavigated, 'https://soundcloud.com/artist/track')).toBe(true);
    expect(isSoundCloudAccount(youtube)).toBe(false);

    expect(allowsBackgroundAudioForAccount(legacySoundCloud)).toBe(true);
    expect(shouldKeepPageVisibleForAccount(legacySoundCloud)).toBe(true);
    expect(shouldDisableBackgroundThrottling(legacySoundCloud)).toBe(true);
    expect(shouldKeepPageVisibleForAccount(youtube)).toBe(false);
    expect(shouldDisableBackgroundThrottling(youtube)).toBe(false);

    // Switching away from SoundCloud or minimizing window must NEVER pause or mute SoundCloud
    expect(
      shouldPauseAccountMedia({
        account: legacySoundCloud,
        activeAccountId: 'zalo-1',
        autoPauseInactiveMedia: true
      })
    ).toBe(false);
    expect(
      shouldPauseAccountMedia({
        account: legacySoundCloud,
        activeAccountId: 'sc-legacy',
        autoPauseInactiveMedia: true,
        isWindowHiddenOrMinimized: true
      })
    ).toBe(false);
    expect(
      shouldPauseAccountMedia({
        account: customSoundCloud,
        activeAccountId: 'zalo-1',
        autoPauseInactiveMedia: true
      })
    ).toBe(false);
    expect(
      shouldPauseAccountMedia({
        account: customNavigated,
        activeAccountId: 'zalo-1',
        autoPauseInactiveMedia: true,
        currentUrl: 'https://soundcloud.com/artist/track'
      })
    ).toBe(false);
  });

  it('generated keep-page-visible script updates flag and delegates to preload helper', () => {
    let calledWith: boolean | null = null;
    const sandbox: Record<string, unknown> = {
      window: {
        __gvSetKeepPageVisible(enabled: boolean) {
          calledWith = enabled;
          return { keepPageVisible: enabled };
        }
      }
    };
    const ctx = vm.createContext(sandbox);

    const enabledRes = vm.runInContext(buildKeepPageVisibleScript(true), ctx) as {
      keepPageVisible: boolean;
    };
    expect(enabledRes.keepPageVisible).toBe(true);
    expect(calledWith).toBe(true);

    const disabledRes = vm.runInContext(buildKeepPageVisibleScript(false), ctx) as {
      keepPageVisible: boolean;
    };
    expect(disabledRes.keepPageVisible).toBe(false);
    expect(calledWith).toBe(false);
  });
});
