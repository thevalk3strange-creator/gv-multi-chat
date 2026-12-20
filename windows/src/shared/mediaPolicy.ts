import type { ChatAccount } from './types';

export interface BackgroundMediaPauseInput {
  account: Pick<ChatAccount, 'id' | 'allowBackgroundAudio'>;
  activeAccountId: string | null;
  autoPauseInactiveMedia: boolean;
  isWindowHiddenOrMinimized?: boolean;
}

/**
 * Determines whether an account's WebContentsView should currently pause audio/video playback.
 * Never suspends the WebContents itself so background chat Desktop Notifications stay live.
 */
export function shouldPauseAccountMedia(input: BackgroundMediaPauseInput): boolean {
  if (!input.autoPauseInactiveMedia) {
    return false;
  }
  if (input.account.allowBackgroundAudio) {
    return false;
  }
  if (input.isWindowHiddenOrMinimized) {
    return true;
  }
  return input.account.id !== input.activeAccountId;
}

/**
 * Generates idempotent JS evaluated in each frame of a channel WebContents to pause/unblock
 * HTML5 `<video>`/`<audio>` elements (including open Shadow DOMs) and Web Audio contexts.
 */
export function buildBackgroundMediaPauseScript(paused: boolean): string {
  const boolLiteral = paused ? 'true' : 'false';
  return `(() => {
    var shouldPause = ${boolLiteral};
    if (typeof window.__gvSetBackgroundMediaPaused === 'function') {
      return window.__gvSetBackgroundMediaPaused(shouldPause);
    }
    window.__gvMediaBackgroundPaused = shouldPause;
    var pausedCount = 0;
    var mediaCount = 0;
    function pauseInRoot(root) {
      if (!root || typeof root.querySelectorAll !== 'function') return;
      var media = root.querySelectorAll('video, audio');
      for (var i = 0; i < media.length; i++) {
        mediaCount += 1;
        try {
          if (!media[i].paused) {
            media[i].pause();
            pausedCount += 1;
          }
        } catch (_) {}
      }
      var all = root.querySelectorAll('*');
      for (var j = 0; j < all.length; j++) {
        if (all[j].shadowRoot) {
          pauseInRoot(all[j].shadowRoot);
        }
      }
    }
    if (shouldPause && typeof document !== 'undefined') {
      pauseInRoot(document);
    }
    return { paused: shouldPause, mediaCount: mediaCount, pausedCount: pausedCount, suspendedContextsCount: 0 };
  })();`;
}
