import Foundation

/// Atomic JSON persistence for `ChatAccount` configurations.
public struct AccountStore: Sendable {
    public let storageURL: URL

    public init(storageURL: URL = AccountStore.defaultStorageURL()) {
        self.storageURL = storageURL
    }

    public static func defaultStorageURL(fileManager: FileManager = .default) -> URL {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("GVMultiChat", isDirectory: true)
            .appendingPathComponent("accounts.json")
    }

    public static func defaultSeedAccounts() -> [ChatAccount] {
        ChannelTemplate.defaultPresets.enumerated().map { index, template in
            ChatAccount(
                name: template.displayName,
                template: template,
                urlString: template.defaultURL.absoluteString,
                colorHex: template.defaultColorHex,
                isMuted: false,
                sortOrder: index
            )
        }
    }

    /// Loads persisted accounts, seeding defaults only when the store file does not exist yet.
    public func load() throws -> [ChatAccount] {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: storageURL.path) else {
            let defaults = Self.defaultSeedAccounts()
            try save(defaults)
            return defaults
        }

        let data = try Data(contentsOf: storageURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode([ChatAccount].self, from: data)
        return decoded.sorted {
            if $0.sortOrder != $1.sortOrder {
                return $0.sortOrder < $1.sortOrder
            }
            return $0.createdAt < $1.createdAt
        }
    }

    /// Atomically persists the provided accounts list to disk.
    public func save(_ accounts: [ChatAccount]) throws {
        let fileManager = FileManager.default
        let parentDir = storageURL.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: parentDir.path) {
            try fileManager.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(accounts)
        try data.write(to: storageURL, options: .atomic)
    }
}
