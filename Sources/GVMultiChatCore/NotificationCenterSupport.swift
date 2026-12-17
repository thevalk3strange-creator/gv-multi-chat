import Foundation
import UserNotifications

/// Describes actionable macOS Notification Center configuration issues that prevent banners from appearing.
public enum NotificationSettingsIssue: Equatable, Sendable {
    case denied
    case bannersDisabled

    public var toolbarTitle: String {
        switch self {
        case .denied:
            return "Notifications Off"
        case .bannersDisabled:
            return "Banners Off"
        }
    }

    public var statusMessage: String {
        switch self {
        case .denied:
            return "macOS notifications are disabled for GV MultiChat."
        case .bannersDisabled:
            return "macOS notification banners are set to None — enable Banners in System Settings to see real-time alerts."
        }
    }
}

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

    /// Diagnoses whether macOS Notification Center permissions or alert style prevent desktop banners.
    public static func diagnose(
        authorizationStatus: UNAuthorizationStatus,
        alertStyle: UNAlertStyle,
        notificationCenterSetting: UNNotificationSetting
    ) -> NotificationSettingsIssue? {
        switch authorizationStatus {
        case .denied:
            return .denied
        case .authorized, .provisional:
            if alertStyle == .none || notificationCenterSetting == .disabled {
                return .bannersDisabled
            }
            return nil
        case .notDetermined:
            return nil
        @unknown default:
            return nil
        }
    }
}
