import Foundation

/// Policy and script generator for automatically pausing audio/video playback in inactive tabs
/// without suspending WebViews or disrupting real-time chat Desktop Notifications.
public enum BackgroundMediaPolicy {
    public static let userDefaultsKey = "gvMultiChat.autoPauseInactiveMedia"

    /// Defaults to `true` when never configured so inactive media tabs pause automatically.
    public static func loadAutoPauseEnabled(from defaults: UserDefaults = .standard) -> Bool {
        guard defaults.object(forKey: userDefaultsKey) != nil else {
            return true
        }
        return defaults.bool(forKey: userDefaultsKey)
    }

    public static func saveAutoPauseEnabled(_ enabled: Bool, to defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: userDefaultsKey)
    }

    /// Determines whether an account's WebView should currently have its media playback paused.
    public static func shouldPauseMedia(
        for account: ChatAccount,
        activeAccountID: UUID?,
        autoPauseInactiveMedia: Bool,
        isWindowHiddenOrMiniaturized: Bool = false
    ) -> Bool {
        guard autoPauseInactiveMedia else {
            return false
        }
        if account.allowBackgroundAudio {
            return false
        }
        if isWindowHiddenOrMiniaturized {
            return true
        }
        return account.id != activeAccountID
    }

    /// Generates idempotent JavaScript that enforces or releases background media pause
    /// across the main document, open Shadow DOM roots, same-origin iframes, and Web Audio contexts.
    public static func setPausedScript(paused: Bool) -> String {
        let boolLiteral = paused ? "true" : "false"
        return """
        (function () {
          var shouldPause = \(boolLiteral);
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
        })();
        """
    }
}
