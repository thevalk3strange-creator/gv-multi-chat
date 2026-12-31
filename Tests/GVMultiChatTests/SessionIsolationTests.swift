import Testing
import Foundation
import WebKit
@testable import GVMultiChatCore

@Suite("Session Isolation Mapping")
struct SessionIsolationTests {
    @Test("Distinct accounts of the same template produce unique data store identifiers")
    @MainActor
    func isolatedStoreIdentifiers() {
        let accountA = ChatAccount(name: "Zalo 1", template: .zalo)
        let accountB = ChatAccount(name: "Zalo 2", template: .zalo)

        let idA = SessionIdentity.storeIdentifier(for: accountA)
        let idB = SessionIdentity.storeIdentifier(for: accountB)

        #expect(idA == accountA.id)
        #expect(idB == accountB.id)
        #expect(idA != idB)

        let storeA = SessionIdentity.websiteDataStore(for: accountA)
        let storeA2 = SessionIdentity.websiteDataStore(for: accountA)
        let storeB = SessionIdentity.websiteDataStore(for: accountB)

        #expect(storeA === storeA2)
        #expect(storeA.isPersistent)
        #expect(storeB.isPersistent)
        #expect(storeA.identifier == accountA.id)
        #expect(storeB.identifier == accountB.id)
        #expect(storeA.identifier != storeB.identifier)

        let museA = ChatAccount(name: "Muse Personal", template: .muse)
        let museB = ChatAccount(name: "Muse Work", template: .muse)
        let museStoreA = SessionIdentity.websiteDataStore(for: museA)
        let museStoreB = SessionIdentity.websiteDataStore(for: museB)
        #expect(museStoreA.isPersistent)
        #expect(museStoreB.isPersistent)
        #expect(museStoreA.identifier == museA.id)
        #expect(museStoreB.identifier == museB.id)
        #expect(museStoreA.identifier != museStoreB.identifier)
    }
}
