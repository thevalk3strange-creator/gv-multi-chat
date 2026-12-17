import Foundation

/// Evaluates whether the current process bundle supports `UNUserNotificationCenter.current()`.
public enum NotificationCenterSupport {
    /// `UNUserNotificationCenter.current()` raises an assertion if called from an unbundled
    /// executable or a bundle without a non-empty `CFBundleIdentifier`.
    public static func isAvailable(bundleURL: URL, bundleIdentifier: String?) -> Bool {
        guard bundleURL.pathExtension == "app",
              let bundleIdentifier else {
            return false
        }
        return !bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
