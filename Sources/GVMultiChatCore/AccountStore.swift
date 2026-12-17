import Foundation

/// Result of loading persisted accounts with optional corruption recovery metadata.
public struct AccountLoadResult: Sendable {
    public let accounts: [ChatAccount]
    public let backupURL: URL?
    public let recoveryErrorDescription: String?

    public init(accounts: [ChatAccount], backupURL: URL? = nil, recoveryErrorDescription: String? = nil) {
        self.accounts = accounts
        self.backupURL = backupURL
        self.recoveryErrorDescription = recoveryErrorDescription
    }
}

/// Atomic JSON persistence for `ChatAccount` configurations.
public struct AccountStore: Sendable {
    public let storageURL: URL

    public init(storageURL: URL = AccountStore.defaultStorageURL()) {
        self.storageURL = storageURL
    }

    public static func defaultStorageURL(fileManager: FileManager = .default) -> URL {
        if let customDir = ProcessInfo.processInfo.environment["GVMULTICHAT_DATA_DIR"],
           !customDir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return URL(fileURLWithPath: customDir, isDirectory: true)
                .appendingPathComponent("accounts.json")
        }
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

    /// Loads accounts and, if the persisted file is unreadable or corrupted, backs it up
    /// before seeding and persisting fresh defaults so account UUIDs stay stable across launches.
    public func loadWithRecovery() -> AccountLoadResult {
        do {
            return AccountLoadResult(accounts: try load())
        } catch {
            let fileManager = FileManager.default
            var backupURL: URL?
            if fileManager.fileExists(atPath: storageURL.path) {
                let timestamp = ISO8601DateFormatter()
                    .string(from: Date())
                    .replacingOccurrences(of: ":", with: "-")
                let candidate = storageURL
                    .deletingLastPathComponent()
                    .appendingPathComponent("accounts.corrupt-\(timestamp)-\(UUID().uuidString.prefix(6)).json")
                do {
                    try fileManager.moveItem(at: storageURL, to: candidate)
                    backupURL = candidate
                } catch {
                    // Best-effort backup; proceed to seed clean defaults.
                }
            }

            let defaults = Self.defaultSeedAccounts()
            try? save(defaults)
            return AccountLoadResult(
                accounts: defaults,
                backupURL: backupURL,
                recoveryErrorDescription: error.localizedDescription
            )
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
