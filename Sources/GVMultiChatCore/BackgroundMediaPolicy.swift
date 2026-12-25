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

    /// Returns `true` if the given host belongs to SoundCloud (`soundcloud.com` or any subdomain).
    public static func isSoundCloudHost(_ host: String?) -> Bool {
        guard let normalized = host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !normalized.isEmpty else {
            return false
        }
        return normalized == "soundcloud.com" || normalized.hasSuffix(".soundcloud.com")
    }

    /// Returns `true` when an account is SoundCloud via template, configured URL, or live navigated URL.
    public static func isSoundCloudAccount(
        _ account: ChatAccount,
        currentURL: URL? = nil
    ) -> Bool {
        account.template == .soundcloud
            || isSoundCloudHost(account.url?.host)
            || isSoundCloudHost(currentURL?.host)
    }

    /// Whether background audio playback is permitted for this account (always `true` for SoundCloud,
    /// including legacy accounts created before default background audio or custom SoundCloud tabs).
    public static func allowsBackgroundAudio(
        for account: ChatAccount,
        currentURL: URL? = nil
    ) -> Bool {
        account.allowBackgroundAudio || isSoundCloudAccount(account, currentURL: currentURL)
    }

    /// Whether the Page Visibility API should keep reporting `visible` while this tab is inactive
    /// so music streaming players like SoundCloud do not pause or throttle audio in background tabs.
    public static func shouldKeepPageVisible(
        for account: ChatAccount,
        currentURL: URL? = nil
    ) -> Bool {
        allowsBackgroundAudio(for: account, currentURL: currentURL)
    }

    /// Whether WebKit's inactive scheduling throttling should be disabled (`inactiveSchedulingPolicy = .none`)
    /// so background music streaming and next-track transitions never stall when the tab is occluded/inactive.
    public static func shouldPreventInactiveThrottling(
        for account: ChatAccount,
        currentURL: URL? = nil
    ) -> Bool {
        allowsBackgroundAudio(for: account, currentURL: currentURL)
    }

    /// Determines whether an account's WebView should currently have its media playback paused.
    public static func shouldPauseMedia(
        for account: ChatAccount,
        activeAccountID: UUID?,
        autoPauseInactiveMedia: Bool,
        isWindowHiddenOrMiniaturized: Bool = false,
        currentURL: URL? = nil
    ) -> Bool {
        guard autoPauseInactiveMedia else {
            return false
        }
        if allowsBackgroundAudio(for: account, currentURL: currentURL) {
            return false
        }
        if isWindowHiddenOrMiniaturized {
            return true
        }
        return account.id != activeAccountID
    }

    /// Generates idempotent JavaScript that enables or disables the Page Visibility keep-visible guard
    /// so background audio tabs (e.g. SoundCloud) continue reporting `document.visibilityState === 'visible'`.
    /// Strictly skips auth/login/2FA/captcha contexts so `window.__gvKeepPageVisible` never leaks
    /// into Instagram/Meta/Google verification pages.
    public static func setKeepPageVisibleScript(keepVisible: Bool) -> String {
        let boolLiteral = keepVisible ? "true" : "false"
        return """
        (function () {
        \(WebViewScripts.authContextGuardJS)
          var keep = \(boolLiteral);
          if (isAuthOrLoginContext()) {
            return { keepPageVisible: keep };
          }
          if (typeof window.__gvSetKeepPageVisible === 'function') {
            return window.__gvSetKeepPageVisible(keep);
          }
          if (keep || '__gvKeepPageVisible' in window) {
            window.__gvKeepPageVisible = keep;
          }
          return { keepPageVisible: keep };
        })();
        """
    }

    /// Generates idempotent JavaScript that enforces or releases background media pause
    /// across the main document, open Shadow DOM roots, same-origin iframes, and Web Audio contexts.
    /// Strictly skips auth/login/2FA/captcha contexts so `window.__gvMediaBackgroundPaused` never leaks
    /// into Instagram/Meta/Google verification pages.
    public static func setPausedScript(paused: Bool) -> String {
        let boolLiteral = paused ? "true" : "false"
        return """
        (function () {
        \(WebViewScripts.authContextGuardJS)
          var shouldPause = \(boolLiteral);
          if (isAuthOrLoginContext()) {
            return { paused: shouldPause, mediaCount: 0, pausedCount: 0, suspendedContextsCount: 0 };
          }
          if (typeof window.__gvSetBackgroundMediaPaused === 'function') {
            return window.__gvSetBackgroundMediaPaused(shouldPause);
          }
          if (shouldPause || '__gvMediaBackgroundPaused' in window) {
            window.__gvMediaBackgroundPaused = shouldPause;
          }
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
