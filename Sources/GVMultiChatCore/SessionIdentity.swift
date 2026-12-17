import Foundation
import WebKit

/// Maps each account deterministically to an isolated persistent `WKWebsiteDataStore`.
@MainActor
public enum SessionIdentity {
    public static func storeIdentifier(for account: ChatAccount) -> UUID {
        account.id
    }

    public static func websiteDataStore(for account: ChatAccount) -> WKWebsiteDataStore {
        WKWebsiteDataStore(forIdentifier: storeIdentifier(for: account))
    }

    public static func removeWebsiteDataStore(for accountID: UUID) async throws {
        try await WKWebsiteDataStore.remove(forIdentifier: accountID)
    }
}
