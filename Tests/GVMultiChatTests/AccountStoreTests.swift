import Testing
import Foundation
@testable import GVMultiChatCore

@Suite("AccountStore Persistence & CRUD")
struct AccountStoreTests {
    private func makeTempStoreURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("GVMultiChatTests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("accounts.json")
    }

    @Test("First load seeds all 5 default channels and persists them atomically")
    func firstLoadSeedsDefaults() throws {
        let url = makeTempStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let store = AccountStore(storageURL: url)
        let accounts = try store.load()

        #expect(accounts.count == 5)
        #expect(accounts.map(\.name) == ["Zalo", "Zalo OA", "Messenger", "Lark", "Pancake"])
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test("Saving empty account list stays empty on subsequent load")
    func emptyListPreservedAcrossReloads() throws {
        let url = makeTempStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let store = AccountStore(storageURL: url)
        _ = try store.load()
        try store.save([])

        let reloaded = try store.load()
        #expect(reloaded.isEmpty)
    }

    @Test("Multi-account add, edit, mute, reorder, and delete persist accurately")
    func crudLifecycle() throws {
        let url = makeTempStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let store = AccountStore(storageURL: url)
        try store.save([])

        let zalo1 = ChatAccount(
            name: "Zalo Sales 1",
            template: .zalo,
            urlString: "https://chat.zalo.me",
            colorHex: "#0068FF",
            sortOrder: 0
        )
        let zalo2 = ChatAccount(
            name: "Zalo Support 2",
            template: .zalo,
            urlString: "https://chat.zalo.me",
            colorHex: "#0095FF",
            sortOrder: 1
        )
        let custom = ChatAccount(
            name: "CRM Portal",
            template: .custom,
            urlString: "https://crm.example.com",
            colorHex: "#6E56CF",
            sortOrder: 2
        )

        var list = [zalo1, zalo2, custom]
        try store.save(list)

        var reloaded = try store.load()
        #expect(reloaded.count == 3)
        #expect(reloaded[0].id == zalo1.id)
        #expect(reloaded[1].id == zalo2.id)
        #expect(reloaded[2].template == .custom)

        // Mute and edit
        list[1].isMuted = true
        list[1].name = "Zalo VIP"
        // Reorder: move custom to index 0
        let moved = list.remove(at: 2)
        list.insert(moved, at: 0)
        for index in list.indices {
            list[index].sortOrder = index
        }
        try store.save(list)

        reloaded = try store.load()
        #expect(reloaded.map(\.name) == ["CRM Portal", "Zalo Sales 1", "Zalo VIP"])
        #expect(reloaded[2].isMuted == true)
        #expect(reloaded[0].sortOrder == 0)
    }

    @Test("URL sanitizer normalizes bare hostnames and rejects dangerous schemes")
    func urlValidation() {
        #expect(AccountURLValidator.normalizedURL(from: "chat.zalo.me")?.absoluteString == "https://chat.zalo.me")
        #expect(AccountURLValidator.normalizedURL(from: "  https://pancake.vn/orders  ")?.absoluteString == "https://pancake.vn/orders")
        #expect(AccountURLValidator.normalizedURL(from: "http://localhost:3000")?.absoluteString == "http://localhost:3000")
        #expect(AccountURLValidator.normalizedURL(from: "javascript:alert(1)") == nil)
        #expect(AccountURLValidator.normalizedURL(from: "file:///etc/passwd") == nil)
        #expect(AccountURLValidator.normalizedURL(from: "mailto:user@example.com") == nil)
        #expect(AccountURLValidator.normalizedURL(from: "tel:+84901234567") == nil)
        #expect(AccountURLValidator.normalizedURL(from: "localhost:8080/chat")?.absoluteString == "https://localhost:8080/chat")
        #expect(AccountURLValidator.normalizedURL(from: "   ") == nil)
    }

    @Test("Corrupted accounts.json is backed up and replaced with stable defaults")
    func corruptedJSONRecovery() throws {
        let url = makeTempStoreURL()
        let dir = url.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: dir) }

        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("{ invalid json".utf8).write(to: url)

        let store = AccountStore(storageURL: url)
        let recovery = store.loadWithRecovery()

        #expect(recovery.accounts.count == 5)
        #expect(recovery.recoveryErrorDescription != nil)
        #expect(recovery.backupURL != nil)
        if let backupURL = recovery.backupURL {
            #expect(FileManager.default.fileExists(atPath: backupURL.path))
        }

        // Subsequent load returns the exact same stabilized UUIDs
        let reloaded = try store.load()
        #expect(reloaded.map(\.id) == recovery.accounts.map(\.id))
    }

    @Test("Default storage URL resolves under Application Support/GVMultiChat/accounts.json")
    func defaultStoragePath() {
        let url = AccountStore.defaultStorageURL()
        #expect(url.path.hasSuffix("/Library/Application Support/GVMultiChat/accounts.json"))
    }

    @Test("Legacy accounts.json without allowBackgroundAudio decodes cleanly without triggering recovery")
    func legacyAccountsDecodeBackwardCompatibly() throws {
        let url = makeTempStoreURL()
        let dir = url.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let legacyJSON = """
        [
          {
            "colorHex": "#0068FF",
            "createdAt": "2026-01-01T00:00:00Z",
            "id": "11111111-1111-1111-1111-111111111111",
            "isMuted": false,
            "name": "Zalo Legacy",
            "sortOrder": 0,
            "template": "zalo",
            "urlString": "https://chat.zalo.me"
          }
        ]
        """
        try Data(legacyJSON.utf8).write(to: url)

        let store = AccountStore(storageURL: url)
        let result = store.loadWithRecovery()
        #expect(result.recoveryErrorDescription == nil)
        #expect(result.backupURL == nil)
        #expect(result.accounts.count == 1)
        #expect(result.accounts[0].name == "Zalo Legacy")
        #expect(result.accounts[0].allowBackgroundAudio == false)
        #expect(result.accounts[0].keepAliveInBackground == true)
    }

    @Test("Legacy social and muted accounts decode with keepAliveInBackground = false, and overrides persist")
    func keepAliveInBackgroundRoundTripAndLegacyDefaults() throws {
        let url = makeTempStoreURL()
        let dir = url.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let legacyJSON = """
        [
          {
            "colorHex": "#FF0000",
            "createdAt": "2026-01-01T00:00:00Z",
            "id": "22222222-2222-2222-2222-222222222222",
            "isMuted": false,
            "name": "YouTube Legacy",
            "sortOrder": 0,
            "template": "youtube",
            "urlString": "https://www.youtube.com"
          },
          {
            "colorHex": "#0068FF",
            "createdAt": "2026-01-01T00:00:01Z",
            "id": "33333333-3333-3333-3333-333333333333",
            "isMuted": true,
            "name": "Muted Zalo Legacy",
            "sortOrder": 1,
            "template": "zalo",
            "urlString": "https://chat.zalo.me"
          }
        ]
        """
        try Data(legacyJSON.utf8).write(to: url)

        let store = AccountStore(storageURL: url)
        let loaded = store.loadWithRecovery()
        #expect(loaded.recoveryErrorDescription == nil)
        #expect(loaded.accounts.count == 2)
        #expect(loaded.accounts[0].keepAliveInBackground == false)
        #expect(loaded.accounts[1].keepAliveInBackground == false)

        var updated = loaded.accounts
        updated[0].keepAliveInBackground = true
        try store.save(updated)

        let reloaded = try store.load()
        #expect(reloaded[0].keepAliveInBackground == true)
        #expect(reloaded[1].keepAliveInBackground == false)
    }

    @Test("allowBackgroundAudio persists across save and reload")
    func allowBackgroundAudioRoundTrip() throws {
        let url = makeTempStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let store = AccountStore(storageURL: url)
        let sc = ChatAccount(
            name: "SoundCloud Work Music",
            template: .soundcloud,
            allowBackgroundAudio: true,
            sortOrder: 0
        )
        let yt = ChatAccount(
            name: "YouTube",
            template: .youtube,
            allowBackgroundAudio: false,
            sortOrder: 1
        )
        try store.save([sc, yt])

        let reloaded = try store.load()
        #expect(reloaded.count == 2)
        #expect(reloaded[0].template == .soundcloud)
        #expect(reloaded[0].allowBackgroundAudio == true)
        #expect(reloaded[1].template == .youtube)
        #expect(reloaded[1].allowBackgroundAudio == false)
        #expect(reloaded[1].adBlockEnabled == true)
    }

    @Test("YouTube Music defaults allowBackgroundAudio and adBlockEnabled to true while respecting user overrides")
    func youtubeMusicDefaultsAndOverridesRoundTrip() throws {
        let url = makeTempStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let store = AccountStore(storageURL: url)
        let ytmDefault = ChatAccount(name: "YouTube Music", template: .youtubeMusic, sortOrder: 0)
        #expect(ytmDefault.allowBackgroundAudio == true)
        #expect(ytmDefault.adBlockEnabled == true)

        let ytmDisabled = ChatAccount(
            name: "YouTube Music Strict",
            template: .youtubeMusic,
            allowBackgroundAudio: false,
            adBlockEnabled: false,
            sortOrder: 1
        )
        let ytDefault = ChatAccount(name: "YouTube", template: .youtube, sortOrder: 2)
        #expect(ytDefault.allowBackgroundAudio == false)
        #expect(ytDefault.adBlockEnabled == true)

        try store.save([ytmDefault, ytmDisabled, ytDefault])
        let reloaded = try store.load()
        #expect(reloaded.count == 3)
        #expect(reloaded[0].allowBackgroundAudio == true)
        #expect(reloaded[0].adBlockEnabled == true)
        #expect(reloaded[1].allowBackgroundAudio == false)
        #expect(reloaded[1].adBlockEnabled == false)
        #expect(reloaded[2].allowBackgroundAudio == false)
        #expect(reloaded[2].adBlockEnabled == true)
    }

    @Test("Muse account persists cleanly with isolated URL, default keepAlive, and muted override")
    func museAccountPersistenceAndDefaults() throws {
        let url = makeTempStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let store = AccountStore(storageURL: url)
        let museActive = ChatAccount(name: "Muse", template: .muse, sortOrder: 0)
        let museMuted = ChatAccount(name: "Muse Muted", template: .muse, isMuted: true, sortOrder: 1)

        #expect(museActive.urlString == "https://muse.ai")
        #expect(museActive.keepAliveInBackground == true)
        #expect(museActive.allowBackgroundAudio == false)
        #expect(museActive.adBlockEnabled == false)
        #expect(museMuted.isMuted == true)
        #expect(museMuted.keepAliveInBackground == false)

        try store.save([museActive, museMuted])
        let reloaded = try store.load()
        #expect(reloaded.count == 2)
        #expect(reloaded[0].template == .muse)
        #expect(reloaded[0].urlString == "https://muse.ai")
        #expect(reloaded[0].keepAliveInBackground == true)
        #expect(reloaded[1].template == .muse)
        #expect(reloaded[1].isMuted == true)
        #expect(reloaded[1].keepAliveInBackground == false)
    }
}
