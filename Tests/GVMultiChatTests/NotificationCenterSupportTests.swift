import Foundation
import Testing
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
}
