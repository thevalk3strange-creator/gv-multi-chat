import Foundation

/// Lightweight, bounded, privacy-preserving persistent deduplication watermark cache stored in
/// its own file (`notification-dedup-cache.json`) so restarting GV MultiChat never re-notifies
/// unchanged old messages, while allowing genuine future repeats (e.g. a second photo or "Ok"
/// sent later after another message) to notify normally. Never touches `accounts.json`.
public final class NotificationDedupStore: @unchecked Sendable {
    private struct WatermarkEntry: Codable, Equatable {
        let bodyHash: String
        let updatedAt: TimeInterval
    }

    private struct PersistedEnvelope: Codable {
        let version: Int
        let watermarks: [String: WatermarkEntry]
    }

    public static let defaultTTLSeconds: TimeInterval = 14 * 24 * 3600 // 14 days
    public static let defaultMaxEntries: Int = 2000

    public let storageURL: URL?
    public let ttlSeconds: TimeInterval
    public let maxEntries: Int

    private let lock = NSLock()
    private let ioQueue = DispatchQueue(label: "com.gv.multichat.dedup-store.io", qos: .utility)
    private var watermarks: [String: WatermarkEntry] = [:]
    private var pendingWrite = false

    public static func defaultStorageURL() -> URL {
        if let customDir = ProcessInfo.processInfo.environment["GVMULTICHAT_DATA_DIR"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !customDir.isEmpty {
            return URL(fileURLWithPath: customDir, isDirectory: true)
                .appendingPathComponent("notification-dedup-cache.json", isDirectory: false)
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("GVMultiChat", isDirectory: true)
            .appendingPathComponent("notification-dedup-cache.json", isDirectory: false)
    }

    public init(
        storageURL: URL? = NotificationDedupStore.defaultStorageURL(),
        ttlSeconds: TimeInterval = NotificationDedupStore.defaultTTLSeconds,
        maxEntries: Int = NotificationDedupStore.defaultMaxEntries,
        now: Date = Date()
    ) {
        self.storageURL = storageURL
        self.ttlSeconds = max(60, ttlSeconds)
        self.maxEntries = max(50, maxEntries)
        loadFromDisk(now: now)
    }

    /// Returns `true` if any of the conversation scope keys currently has a persisted watermark
    /// matching `bodyHash` within `ttlSeconds`.
    public func matchesLatestWatermark(
        scopeKeys: [String],
        bodyHash: String,
        now: Date = Date()
    ) -> Bool {
        guard !scopeKeys.isEmpty, !bodyHash.isEmpty else { return false }
        let cutoff = now.timeIntervalSince1970 - ttlSeconds
        lock.lock()
        defer { lock.unlock() }
        for key in scopeKeys {
            if let entry = watermarks[key],
               entry.updatedAt >= cutoff,
               entry.bodyHash == bodyHash {
                return true
            }
        }
        return false
    }

    /// Updates the latest-body watermark for each conversation scope key and schedules an
    /// ordered atomic disk write on the serial I/O queue.
    public func recordWatermark(
        scopeKeys: [String],
        bodyHash: String,
        now: Date = Date(),
        waitForWrite: Bool = false
    ) {
        guard !scopeKeys.isEmpty, !bodyHash.isEmpty else { return }
        let entry = WatermarkEntry(bodyHash: bodyHash, updatedAt: now.timeIntervalSince1970)
        lock.lock()
        for key in scopeKeys where !key.isEmpty {
            watermarks[key] = entry
        }
        pruneLocked(now: now)
        pendingWrite = true
        lock.unlock()

        schedulePersist(wait: waitForWrite)
    }

    /// Clears all persisted watermarks belonging to a specific account (used when removing an account).
    public func removeAccount(_ accountID: UUID) {
        let prefix = "\(accountID.uuidString):"
        lock.lock()
        let beforeCount = watermarks.count
        watermarks = watermarks.filter { !$0.key.hasPrefix(prefix) }
        let changed = watermarks.count != beforeCount
        if changed {
            pendingWrite = true
        }
        lock.unlock()

        if changed {
            schedulePersist(wait: false)
        }
    }

    /// Synchronously drains any pending serialized disk write before app exit or test inspection.
    public func flush() {
        schedulePersist(wait: true)
    }

    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return watermarks.count
    }

    /// Builds privacy-preserving hashed conversation scope keys + hashed body (no plaintext stored on disk).
    public static func watermarkSpec(
        accountID: UUID,
        descriptor: UnreadNotificationGate.DedupDescriptor
    ) -> (scopeKeys: [String], bodyHash: String) {
        var scopes: [String] = []
        let prefix = accountID.uuidString
        if let convKey = descriptor.explicitConvKey, !convKey.isEmpty {
            scopes.append("\(prefix):c:\(stableFNV128Hex("conv\u{1F}\(convKey)"))")
        }
        for variant in descriptor.senderVariants {
            scopes.append("\(prefix):s:\(stableFNV128Hex("sender\u{1F}\(variant)"))")
        }
        let bodyHash = stableFNV128Hex("body\u{1F}\(descriptor.normalizedBody)")
        return (scopes, bodyHash)
    }

    private func schedulePersist(wait: Bool) {
        guard storageURL != nil else { return }
        let writeBlock: @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            self.lock.lock()
            guard self.pendingWrite else {
                self.lock.unlock()
                return
            }
            let snapshot = self.watermarks
            self.pendingWrite = false
            self.lock.unlock()
            self.writeSnapshotToDisk(snapshot)
        }
        if wait {
            ioQueue.sync(execute: writeBlock)
        } else {
            ioQueue.async(execute: writeBlock)
        }
    }

    private func loadFromDisk(now: Date) {
        guard let storageURL,
              FileManager.default.fileExists(atPath: storageURL.path),
              let data = try? Data(contentsOf: storageURL),
              let envelope = try? JSONDecoder().decode(PersistedEnvelope.self, from: data),
              envelope.version == 2 else {
            return
        }
        lock.lock()
        watermarks = envelope.watermarks
        pruneLocked(now: now)
        lock.unlock()
    }

    private func pruneLocked(now: Date) {
        let cutoff = now.timeIntervalSince1970 - ttlSeconds
        watermarks = watermarks.filter { $0.value.updatedAt >= cutoff }
        if watermarks.count > maxEntries {
            let sorted = watermarks.sorted { $0.value.updatedAt > $1.value.updatedAt }
            watermarks = Dictionary(uniqueKeysWithValues: sorted.prefix(maxEntries).map { ($0.key, $0.value) })
        }
    }

    private func writeSnapshotToDisk(_ snapshot: [String: WatermarkEntry]) {
        guard let storageURL else { return }
        let directory = storageURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let envelope = PersistedEnvelope(version: 2, watermarks: snapshot)
            let data = try JSONEncoder().encode(envelope)
            try data.write(to: storageURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: storageURL.path)
        } catch {
            // Best-effort cache write; never disrupt notifications or accounts.json.
        }
    }

    private static func stableFNV128Hex(_ input: String) -> String {
        var h1: UInt64 = 0xcbf29ce484222325
        var h2: UInt64 = 0xaf63bd4c8601b7df
        let prime1: UInt64 = 0x100000001b3
        let prime2: UInt64 = 0x100000001b5
        for byte in input.utf8 {
            h1 ^= UInt64(byte)
            h1 = h1 &* prime1
            h2 = h2 &* prime2
            h2 ^= UInt64(byte) &+ 0x9e
        }
        return String(format: "%016llx%016llx", h1, h2)
    }
}
