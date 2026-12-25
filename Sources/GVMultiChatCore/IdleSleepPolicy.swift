import Foundation

/// Configurable idle timeout options for automatic tab sleep.
public enum IdleSleepTimeout: Int, Codable, CaseIterable, Equatable, Sendable, Identifiable {
    case fiveMinutes = 5
    case tenMinutes = 10
    case fifteenMinutes = 15
    case thirtyMinutes = 30

    public static let defaultTimeout: IdleSleepTimeout = .tenMinutes

    public var id: Int { rawValue }

    public var minutes: Int { rawValue }

    public var seconds: TimeInterval {
        TimeInterval(rawValue * 60)
    }

    public var displayLabel: String {
        "\(rawValue) minutes"
    }

    public var shortLabel: String {
        "\(rawValue)m"
    }

    public static func sanitized(minutes: Int) -> IdleSleepTimeout {
        IdleSleepTimeout(rawValue: minutes) ?? .defaultTimeout
    }
}

/// Clean-room policy for Smart Preload/Lazy-Load, Idle Auto-Sleep, Manual Sleep,
/// and lightweight DOM observer gating to minimize WebKit/Electron RAM usage.
public enum IdleSleepPolicy {
    public static let enabledDefaultsKey = "gvMultiChat.idleAutoSleepEnabled"
    public static let timeoutMinutesDefaultsKey = "gvMultiChat.idleSleepTimeoutMinutes"

    /// Idle Auto-Sleep defaults to enabled (`true`) when never configured.
    public static func loadAutoSleepEnabled(from defaults: UserDefaults = .standard) -> Bool {
        guard defaults.object(forKey: enabledDefaultsKey) != nil else {
            return true
        }
        return defaults.bool(forKey: enabledDefaultsKey)
    }

    public static func saveAutoSleepEnabled(_ enabled: Bool, to defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: enabledDefaultsKey)
    }

    /// Idle timeout defaults to 10 minutes and sanitizes out-of-range values safely.
    public static func loadTimeout(from defaults: UserDefaults = .standard) -> IdleSleepTimeout {
        guard defaults.object(forKey: timeoutMinutesDefaultsKey) != nil else {
            return .defaultTimeout
        }
        let raw = defaults.integer(forKey: timeoutMinutesDefaultsKey)
        return IdleSleepTimeout.sanitized(minutes: raw)
    }

    public static func saveTimeout(_ timeout: IdleSleepTimeout, to defaults: UserDefaults = .standard) {
        defaults.set(timeout.rawValue, forKey: timeoutMinutesDefaultsKey)
    }

    /// Effective keep-alive status. Muted accounts never stay keep-alive because they
    /// do not require background real-time desktop notification monitoring.
    public static func isEffectiveKeepAlive(for account: ChatAccount) -> Bool {
        !account.isMuted && account.keepAliveInBackground
    }

    /// Smart startup preload decision:
    /// - Always skip muted accounts (lazy-load on click).
    /// - Only preload accounts with `keepAliveInBackground == true` (e.g. unmuted chat channels).
    /// - Social/media/seller/custom tabs lazy-load on first click unless user explicitly enabled Keep Alive.
    public static func shouldPreloadOnLaunch(for account: ChatAccount) -> Bool {
        isEffectiveKeepAlive(for: account)
    }

    /// Whether a live WebView for this account should run the heavy `document.body`
    /// MutationObserver + periodic DOM unread polling scanner.
    public static func shouldRunDomUnreadObserver(for account: ChatAccount) -> Bool {
        guard !account.isMuted else {
            return false
        }
        return account.template.needsDomUnreadObserver
    }

    /// Whether a loaded account is eligible for automatic idle sleep (ignoring elapsed time and live audio state).
    public static func isEligibleForIdleAutoSleep(
        for account: ChatAccount,
        activeAccountID: UUID?,
        idleAutoSleepEnabled: Bool,
        isInAuthFlow: Bool = false
    ) -> Bool {
        guard idleAutoSleepEnabled else {
            return false
        }
        if isInAuthFlow {
            return false
        }
        if account.id == activeAccountID {
            return false
        }
        if isEffectiveKeepAlive(for: account) {
            return false
        }
        return true
    }

    /// Whether a tab should be probed for live audio playback and protected from idle/bulk sleep while playing.
    /// Always protects SoundCloud (including legacy or custom SoundCloud tabs) and any account with `allowBackgroundAudio`.
    public static func shouldProtectPlayingAudio(
        for account: ChatAccount,
        currentURL: URL? = nil
    ) -> Bool {
        BackgroundMediaPolicy.allowsBackgroundAudio(for: account, currentURL: currentURL)
    }

    /// Full auto-sleep decision including elapsed idle duration, active auth/2FA flow, and active background audio playback.
    public static func shouldAutoSleep(
        for account: ChatAccount,
        activeAccountID: UUID?,
        idleAutoSleepEnabled: Bool,
        idleElapsedSeconds: TimeInterval,
        timeoutSeconds: TimeInterval,
        isPlayingAudio: Bool = false,
        isInAuthFlow: Bool = false,
        currentURL: URL? = nil
    ) -> Bool {
        guard isEligibleForIdleAutoSleep(
            for: account,
            activeAccountID: activeAccountID,
            idleAutoSleepEnabled: idleAutoSleepEnabled,
            isInAuthFlow: isInAuthFlow
        ) else {
            return false
        }
        if shouldProtectPlayingAudio(for: account, currentURL: currentURL) && isPlayingAudio {
            return false
        }
        guard timeoutSeconds > 0 else {
            return false
        }
        return idleElapsedSeconds >= timeoutSeconds
    }

    /// Determines whether an account should be slept by the manual "Sleep All Idle Tabs" action.
    /// Protects the active tab, keep-alive notification channels, and tabs currently playing allowed background audio.
    public static func shouldSleepInBulkIdleAction(
        for account: ChatAccount,
        activeAccountID: UUID?,
        isPlayingAudio: Bool = false,
        currentURL: URL? = nil
    ) -> Bool {
        if account.id == activeAccountID {
            return false
        }
        if isEffectiveKeepAlive(for: account) {
            return false
        }
        if shouldProtectPlayingAudio(for: account, currentURL: currentURL) && isPlayingAudio {
            return false
        }
        return true
    }

    /// Validates a captured URL before persisting it as the last known URL for wake restoration.
    public static func validatedRestoreURL(from rawURL: URL?) -> URL? {
        guard let rawURL else { return nil }
        return AccountURLValidator.normalizedURL(from: rawURL.absoluteString)
    }

    /// Generates idempotent JavaScript that checks whether any HTML5 media element (DOM, open Shadow DOM,
    /// detached `new Audio()`, SoundCloud active player bar, or same-origin iframe) is actively playing right now.
    public static let isPlayingMediaScript: String = """
    (function () {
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
    })();
    """

    /// Generates idempotent JavaScript to dynamically enable or disable the heavy DOM unread observer
    /// when a live account is muted/unmuted or its template changes.
    public static func setDomObserverEnabledScript(enabled: Bool) -> String {
        let boolLiteral = enabled ? "true" : "false"
        return """
        (function () {
          window.__gvDomUnreadObserverEnabled = \(boolLiteral);
          if (typeof window.__gvSetDomObserverEnabled === 'function') {
            return Boolean(window.__gvSetDomObserverEnabled(\(boolLiteral)));
          }
          return \(boolLiteral);
        })();
        """
    }
}
