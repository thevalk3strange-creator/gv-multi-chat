import vm from 'node:vm';
import { describe, expect, it } from 'vitest';
import {
  buildBackgroundMediaPauseScript,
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
});
