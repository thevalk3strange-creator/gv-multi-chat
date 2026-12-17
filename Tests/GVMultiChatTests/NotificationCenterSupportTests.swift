import Foundation
import Testing
import UserNotifications
@testable import GVMultiChatCore

@Suite("NotificationCenterSupport")
struct NotificationCenterSupportTests {
    @Test("Allows UNUserNotificationCenter for .app bundles with a valid bundle identifier")
    func allowsValidAppBundle() {
        let appURL = URL(fileURLWithPath: "/Applications/GVMultiChat.app")
        #expect(NotificationCenterSupport.isAvailable(bundleURL: appURL, bundleIdentifier: "com.gv.multichat"))
    }

    @Test("Disables UNUserNotificationCenter for unbundled binaries and test bundles")
    func rejectsUnbundledExecutables() {
        let cliURL = URL(fileURLWithPath: "/usr/local/bin/GVMultiChat")
        let xctestURL = URL(fileURLWithPath: "/tmp/GVMultiChatPackageTests.xctest")

        #expect(!NotificationCenterSupport.isAvailable(bundleURL: cliURL, bundleIdentifier: "com.gv.multichat"))
        #expect(!NotificationCenterSupport.isAvailable(bundleURL: xctestURL, bundleIdentifier: "com.gv.multichat.tests"))
    }

    @Test("Disables UNUserNotificationCenter when bundle identifier is missing or blank")
    func rejectsMissingOrBlankBundleIdentifier() {
        let appURL = URL(fileURLWithPath: "/Applications/GVMultiChat.app")

        #expect(!NotificationCenterSupport.isAvailable(bundleURL: appURL, bundleIdentifier: nil))
        #expect(!NotificationCenterSupport.isAvailable(bundleURL: appURL, bundleIdentifier: ""))
        #expect(!NotificationCenterSupport.isAvailable(bundleURL: appURL, bundleIdentifier: "   "))
    }

    @Test("Diagnoses denied permissions and disabled banner alert style accurately")
    func diagnosesSettingsIssues() {
        #expect(
            NotificationCenterSupport.diagnose(
                authorizationStatus: .denied,
                alertStyle: .banner,
                notificationCenterSetting: .enabled
            ) == .denied
        )
        #expect(
            NotificationCenterSupport.diagnose(
                authorizationStatus: .authorized,
                alertStyle: .none,
                notificationCenterSetting: .enabled
            ) == .bannersDisabled
        )
        #expect(
            NotificationCenterSupport.diagnose(
                authorizationStatus: .authorized,
                alertStyle: .banner,
                notificationCenterSetting: .enabled
            ) == nil
        )
        #expect(
            NotificationCenterSupport.diagnose(
                authorizationStatus: .notDetermined,
                alertStyle: .none,
                notificationCenterSetting: .notSupported
            ) == nil
        )
    }
}
