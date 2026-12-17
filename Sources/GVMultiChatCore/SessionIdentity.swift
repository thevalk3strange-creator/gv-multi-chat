import Foundation
import WebKit

/// Maps each account deterministically to an isolated persistent `WKWebsiteDataStore`.
@MainActor
public enum SessionIdentity {
    public static func storeIdentifier(for account: ChatAccount) -> UUID {
        account.id
    }

    private static var usesEphemeralSessions: Bool {
        ProcessInfo.processInfo.environment["GVMULTICHAT_EPHEMERAL_SESSIONS"] == "1"
    }

    public static func websiteDataStore(for account: ChatAccount) -> WKWebsiteDataStore {
        if usesEphemeralSessions {
            return .nonPersistent()
        }
        return WKWebsiteDataStore(forIdentifier: storeIdentifier(for: account))
    }

    public static func removeWebsiteDataStore(for accountID: UUID) async throws {
        guard !usesEphemeralSessions else { return }
        try await WKWebsiteDataStore.remove(forIdentifier: accountID)
    }
}
