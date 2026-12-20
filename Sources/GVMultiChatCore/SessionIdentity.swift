import Foundation
import WebKit

/// Maps each account deterministically to an isolated persistent `WKWebsiteDataStore`.
@MainActor
public enum SessionIdentity {
    private static var cachedStores: [UUID: WKWebsiteDataStore] = [:]

    public static func storeIdentifier(for account: ChatAccount) -> UUID {
        account.id
    }

    private static var usesEphemeralSessions: Bool {
        ProcessInfo.processInfo.environment["GVMULTICHAT_EPHEMERAL_SESSIONS"] == "1"
    }

    public static func websiteDataStore(for account: ChatAccount) -> WKWebsiteDataStore {
        if usesEphemeralSessions {
            let ephemeral = WKWebsiteDataStore.nonPersistent()
            ephemeral.httpCookieStore.setCookiePolicy(.allow)
            return ephemeral
        }
        let id = storeIdentifier(for: account)
        if let cached = cachedStores[id] {
            return cached
        }
        let store = WKWebsiteDataStore(forIdentifier: id)
        store.httpCookieStore.setCookiePolicy(.allow)
        cachedStores[id] = store
        return store
    }

    public static func removeWebsiteDataStore(for accountID: UUID) async throws {
        cachedStores.removeValue(forKey: accountID)
        guard !usesEphemeralSessions else { return }
        try await WKWebsiteDataStore.remove(forIdentifier: accountID)
    }
}
