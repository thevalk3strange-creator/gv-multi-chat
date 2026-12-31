import vm from 'node:vm';
import { describe, expect, it } from 'vitest';
import {
  buildSetYouTubeAdBlockEnabledScript,
  buildYouTubeEnhancementScript,
  shouldApplyYouTubeAdBlock,
  shouldBlockYouTubeAdRequest
} from '../src/shared/youtubeAdBlocker';

describe('YouTube & YouTube Music Ad-Blocker and Keep-Alive', () => {
  it('enables ad-block only for YouTube and YouTube Music accounts when toggled on', () => {
    expect(shouldApplyYouTubeAdBlock({ template: 'youtube', adBlockEnabled: true })).toBe(true);
    expect(shouldApplyYouTubeAdBlock({ template: 'youtubeMusic', adBlockEnabled: true })).toBe(true);
    expect(shouldApplyYouTubeAdBlock({ template: 'youtube', adBlockEnabled: false })).toBe(false);
    expect(shouldApplyYouTubeAdBlock({ template: 'youtubeMusic', adBlockEnabled: false })).toBe(false);
    expect(shouldApplyYouTubeAdBlock({ template: 'zalo', adBlockEnabled: true })).toBe(false);
    expect(shouldApplyYouTubeAdBlock({ template: 'soundcloud', adBlockEnabled: true })).toBe(false);
    expect(shouldApplyYouTubeAdBlock(null)).toBe(false);
  });

  it('blocks YouTube ad/tracking endpoints while preserving playback, API, OAuth, and non-YouTube channels', () => {
    const blockedUrls = [
      'https://googleads.g.doubleclick.net/pagead/id',
      'https://static.doubleclick.net/instream/ad_status.js',
      'https://pagead2.googlesyndication.com/pagead/js/adsbygoogle.js',
      'https://www.googleadservices.com/pagead/conversion.js',
      'https://www.googletagservices.com/tag/js/gpt.js',
      'https://s0.2mdn.net/ads/studio/Enabler.js',
      'https://adservice.google.com/adsid/integrator.js',
      'https://www.youtube.com/api/stats/ads?adformat=1',
      'https://music.youtube.com/api/stats/ads?adformat=2',
      'https://www.youtube.com/api/stats/atr?ns=yt',
      'https://www.youtube.com/pagead/interaction/?ai=1',
      'https://music.youtube.com/pagead/adview',
      'https://www.youtube.com/ptracking?video_id=123',
      'https://www.youtube.com/get_midroll_info?v=abc',
      'https://www.youtube.com/pcs/activeview?xai=1',
      'https://www.youtube.com/ad_data_204?v=1',
      'https://www.google.com/pagead/1p-user-list/123'
    ];

    for (const url of blockedUrls) {
      expect(shouldBlockYouTubeAdRequest(url, 'https://www.youtube.com/watch?v=abc')).toBe(true);
      expect(shouldBlockYouTubeAdRequest(url, 'https://music.youtube.com/watch?v=abc')).toBe(true);
    }

    const allowedUrls = [
      'https://rr1---sn-abc.googlevideo.com/videoplayback?expire=999999',
      'https://www.youtube.com/youtubei/v1/player?key=abc',
      'https://music.youtube.com/youtubei/v1/browse?key=abc',
      'https://www.youtube.com/youtubei/v1/search?key=abc',
      'https://www.youtube.com/youtubei/v1/next?key=abc',
      'https://i.ytimg.com/vi/abc/hqdefault.jpg',
      'https://yt3.ggpht.com/avatar',
      'https://accounts.google.com/o/oauth2/v2/auth?client_id=123',
      'https://accounts.youtube.com/accounts/CheckConnection',
      'https://consent.youtube.com/m?continue=https://music.youtube.com',
      'about:blank',
      'not-a-valid-url'
    ];

    for (const url of allowedUrls) {
      expect(shouldBlockYouTubeAdRequest(url, 'https://www.youtube.com/watch?v=abc')).toBe(false);
      expect(shouldBlockYouTubeAdRequest(url, 'https://music.youtube.com/watch?v=abc')).toBe(false);
    }

    // Non-YouTube pages (and Google OAuth pages) must never have requests cancelled
    const nonYouTubeContexts = [
      'https://chat.zalo.me/',
      'https://www.facebook.com/',
      'https://www.tiktok.com/',
      'https://accounts.google.com/v3/signin',
      'https://soundcloud.com/'
    ];
    for (const ctxUrl of nonYouTubeContexts) {
      expect(
        shouldBlockYouTubeAdRequest('https://googleads.g.doubleclick.net/pagead/id', ctxUrl)
      ).toBe(false);
    }
  });

  it('auto-skips ads, restores mute state, toggles cosmetic CSS, and keeps YouTube Music alive without touching destructive dialogs', () => {
    let fakeNow = 10_000;
    const intervals: Array<() => void> = [];
    const styleNodes: Record<string, { id: string; textContent: string; parentNode: unknown }> = {};
    const head = {
      appendChild(el: { id: string; textContent: string; parentNode: unknown }) {
        el.parentNode = head;
        styleNodes[el.id] = el;
      },
      removeChild(el: { id: string; parentNode: unknown }) {
        delete styleNodes[el.id];
        el.parentNode = null;
      }
    };

    const playerClasses = new Set(['html5-video-player', 'ad-showing']);
    const mainVideo = {
      muted: false,
      paused: false,
      duration: 15,
      currentTime: 0,
      currentSrc: 'https://rr1.googlevideo.com/ad1',
      play() {
        this.paused = false;
        return Promise.resolve();
      }
    };

    let skipClicks = 0;
    let skipVisible = true;
    const skipButton = {
      disabled: false,
      getAttribute: () => null,
      getBoundingClientRect: () => (skipVisible ? { width: 80, height: 32 } : { width: 0, height: 0 }),
      click() {
        skipClicks += 1;
      }
    };

    let keepAliveVisible = false;
    let keepAliveClicks = 0;
    const keepAlivePrompt = {
      getAttribute: () => null,
      getBoundingClientRect: () =>
        keepAliveVisible ? { width: 200, height: 80 } : { width: 0, height: 0 },
      querySelector: () => ({
        disabled: false,
        getAttribute: () => null,
        getBoundingClientRect: () => ({ width: 60, height: 28 }),
        click() {
          keepAliveClicks += 1;
          keepAliveVisible = false;
        }
      })
    };

    let destructiveClicks = 0;
    const destructiveDialog = {
      textContent: 'Delete playlist permanently?',
      getAttribute: () => null,
      getBoundingClientRect: () => ({ width: 220, height: 90 }),
      querySelector: () => ({
        getAttribute: () => null,
        getBoundingClientRect: () => ({ width: 60, height: 28 }),
        click() {
          destructiveClicks += 1;
        }
      })
    };

    const windowObj: Record<string, unknown> = {
      location: { hostname: 'music.youtube.com', href: 'https://music.youtube.com/watch?v=1' },
      addEventListener: () => {},
      removeEventListener: () => {},
      _lact: 1000,
      __gvMediaBackgroundPaused: false
    };
    windowObj.top = windowObj;

    const sandbox: Record<string, unknown> = {
      window: windowObj,
      Date: { now: () => fakeNow },
      setTimeout: (fn: () => void) => {
        fn();
        return 1;
      },
      setInterval: (fn: () => void) => {
        intervals.push(fn);
        return intervals.length;
      },
      document: {
        readyState: 'complete',
        head,
        documentElement: head,
        createElement: () => ({ id: '', textContent: '', parentNode: null }),
        getElementById: (id: string) => styleNodes[id] ?? null,
        querySelector: (sel: string) => {
          if (sel === '.ytp-skip-ad-button') return skipButton;
          if (sel === 'video.html5-main-video') return mainVideo;
          if (sel === '.html5-video-player') {
            return { classList: { contains: (c: string) => playerClasses.has(c) } };
          }
          return null;
        },
        querySelectorAll: (sel: string) => {
          if (sel === 'ytmusic-you-there-renderer') return keepAliveVisible ? [keepAlivePrompt] : [];
          if (sel === 'yt-confirm-dialog-renderer') return [destructiveDialog];
          return [];
        }
      }
    };

    const context = vm.createContext(sandbox);
    vm.runInContext(buildYouTubeEnhancementScript(true, 'youtubeMusic'), context);

    expect(Boolean(styleNodes['__gv-yt-adblock-style'])).toBe(true);
    expect(skipClicks).toBe(1);
    expect(mainVideo.muted).toBe(true);
    expect(mainVideo.currentTime).toBeGreaterThan(14);
    expect(windowObj._lact).toBe(10_000);
    expect(destructiveClicks).toBe(0);

    // Bounded fast-forward check: max 3 attempts per ad clip
    skipVisible = false;
    for (let i = 0; i < 6; i += 1) {
      fakeNow += 1000;
      mainVideo.currentTime = 1;
      intervals[0]();
    }
    const debugAfterBound = (windowObj.__gvYouTubeAdBlockerDebugState as () => {
      fastForwardsCount: number;
    })();
    expect(debugAfterBound.fastForwardsCount).toBe(3);

    // Ad ends -> pre-ad mute state (false) is restored cleanly
    playerClasses.delete('ad-showing');
    fakeNow += 1000;
    intervals[0]();
    expect(mainVideo.muted).toBe(false);

    // Respects Auto-Pause Inactive Media: does NOT confirm "Still listening?" while paused by GV MultiChat
    mainVideo.paused = true;
    keepAliveVisible = true;
    windowObj.__gvMediaBackgroundPaused = true;
    fakeNow += 5000;
    intervals[0]();
    expect(keepAliveClicks).toBe(0);
    expect(mainVideo.paused).toBe(true);

    // When background audio is allowed, confirms "Still listening?" and resumes audio
    windowObj.__gvMediaBackgroundPaused = false;
    fakeNow += 5000;
    intervals[0]();
    expect(keepAliveClicks).toBe(1);
    expect(mainVideo.paused).toBe(false);
    expect(destructiveClicks).toBe(0);

    // Runtime toggle OFF removes cosmetic CSS; toggle ON restores it
    vm.runInContext(buildSetYouTubeAdBlockEnabledScript(false), context);
    expect(Boolean(styleNodes['__gv-yt-adblock-style'])).toBe(false);
    vm.runInContext(buildSetYouTubeAdBlockEnabledScript(true), context);
    expect(Boolean(styleNodes['__gv-yt-adblock-style'])).toBe(true);
  });

  it('does not leak window.__gvYouTubeAdBlockEnabled when disabling on uninitialized non-YouTube pages', () => {
    const winObj: Record<string, unknown> = {};
    const sandbox: Record<string, unknown> = { window: winObj };
    vm.runInContext(buildSetYouTubeAdBlockEnabledScript(false), vm.createContext(sandbox));
    expect('__gvYouTubeAdBlockEnabled' in winObj).toBe(false);
  });

  it('uses targeted player/popup MutationObservers instead of global documentElement style observation', () => {
    let fakeNow = 10_000;
    const intervals: Array<{ fn: () => void; ms: number }> = [];
    const observed: Array<{ target: unknown; opts: Record<string, unknown> }> = [];
    let reflows = 0;

    const docEl = { id: 'html', isConnected: true };
    const player = {
      id: 'movie_player',
      isConnected: true,
      classList: { contains: () => false },
      querySelector: () => null
    };
    const popupContainer = { id: 'ytmusic-popup-container', isConnected: true };
    const hiddenDialog = {
      hidden: true,
      style: { display: 'none' },
      getAttribute: (name: string) => (name === 'hidden' ? '' : null),
      getBoundingClientRect: () => {
        reflows += 1;
        return { width: 0, height: 0 };
      }
    };
    const mainVideo = { isConnected: true, muted: false, paused: false, duration: 180, currentTime: 25 };

    class MockMutationObserver {
      observe(target: unknown, opts: Record<string, unknown>) {
        observed.push({ target, opts });
      }
      disconnect() {}
    }

    const windowObj: Record<string, unknown> = {
      location: { hostname: 'music.youtube.com', href: 'https://music.youtube.com/watch?v=1' },
      addEventListener: () => {},
      removeEventListener: () => {},
      __gvMediaBackgroundPaused: false,
      getComputedStyle: () => {
        reflows += 1;
        return { display: 'none', visibility: 'hidden', opacity: '0' };
      }
    };
    windowObj.top = windowObj;

    const sandbox: Record<string, unknown> = {
      window: windowObj,
      MutationObserver: MockMutationObserver,
      Date: { now: () => fakeNow },
      setTimeout: (fn: () => void) => {
        fn();
        return 1;
      },
      setInterval: (fn: () => void, ms: number) => {
        intervals.push({ fn, ms });
        return intervals.length;
      },
      clearInterval: () => {},
      document: {
        readyState: 'complete',
        head: { appendChild: () => {}, removeChild: () => {} },
        documentElement: docEl,
        createElement: () => ({ id: '', textContent: '' }),
        getElementById: () => null,
        querySelector: (sel: string) => {
          if (sel === '.html5-video-player') return player;
          if (sel === 'video.html5-main-video') return mainVideo;
          if (sel === 'ytmusic-popup-container') return popupContainer;
          return null;
        },
        querySelectorAll: (sel: string) => (sel === 'yt-confirm-dialog-renderer' ? [hiddenDialog] : [])
      }
    };

    const context = vm.createContext(sandbox);
    vm.runInContext(buildYouTubeEnhancementScript(true, 'youtubeMusic'), context);

    expect(observed.some((r) => r.target === docEl)).toBe(false);
    expect(
      observed.some(
        (r) => Array.isArray(r.opts.attributeFilter) && r.opts.attributeFilter.includes('style')
      )
    ).toBe(false);
    expect(observed.some((r) => r.target === player && r.opts.attributes === true && !r.opts.subtree)).toBe(true);
    expect(observed.some((r) => r.target === popupContainer && r.opts.childList === true && r.opts.subtree === false)).toBe(true);
    expect(intervals[0].ms).toBeGreaterThanOrEqual(3000);
    expect(reflows).toBe(0);
  });
});
