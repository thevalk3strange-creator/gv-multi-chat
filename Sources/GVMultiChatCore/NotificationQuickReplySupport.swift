import Foundation
import UserNotifications

/// Notification category and action identifiers registered with `UNUserNotificationCenter`.
public enum NotificationCategoryConfig {
    public static let categoryIdentifier = "GV_CHAT_MESSAGE"
    public static let replyActionIdentifier = "GV_REPLY_ACTION"
    public static let muteActionIdentifier = "GV_MUTE_ACCOUNT_ACTION"

    public static func makeCategories() -> Set<UNNotificationCategory> {
        let replyAction = UNTextInputNotificationAction(
            identifier: replyActionIdentifier,
            title: "Reply",
            options: [],
            textInputButtonTitle: "Send",
            textInputPlaceholder: "Type a reply..."
        )
        let muteAction = UNNotificationAction(
            identifier: muteActionIdentifier,
            title: "Mute Account",
            options: []
        )
        let category = UNNotificationCategory(
            identifier: categoryIdentifier,
            actions: [replyAction, muteAction],
            intentIdentifiers: [],
            options: []
        )
        return [category]
    }
}

/// Signal emitted by the injected `window.Notification` shim inside a `WKWebView`.
public struct WebNotificationSignal: Equatable, Sendable {
    public let title: String
    public let body: String
    public let tag: String
    public let notificationId: String
    public let conversationHref: String?
    public let conversationId: String?

    public init(
        title: String,
        body: String,
        tag: String = "",
        notificationId: String = "",
        conversationHref: String? = nil,
        conversationId: String? = nil
    ) {
        self.title = title
        self.body = body
        self.tag = tag
        self.notificationId = notificationId
        self.conversationHref = NotificationPayload.normalizedOptional(conversationHref)
        self.conversationId = NotificationPayload.normalizedOptional(conversationId)
    }
}

/// Lightweight signal representing an already-existing or scroll-revealed unread row
/// so native `NotificationDedupStore` remembers it across app restarts without notifying.
public struct BaselineSeenItem: Equatable, Sendable {
    public let sender: String
    public let body: String
    public let conversationKey: String?

    public init(sender: String, body: String, conversationKey: String? = nil) {
        self.sender = sender
        self.body = body
        self.conversationKey = NotificationPayload.normalizedOptional(conversationKey)
    }
}

/// Signal emitted by the realtime DOM conversation-list observer when a new unread message arrives
/// (including when `window.Notification` is skipped by the web app or total unread is capped at `99+`).
public struct IncomingDomMessageSignal: Equatable, Sendable {
    public let sender: String
    public let body: String
    public let badgeText: String
    public let rowKey: String
    public let conversationHref: String?
    public let conversationId: String?

    public init(
        sender: String,
        body: String,
        badgeText: String = "",
        rowKey: String = "",
        conversationHref: String? = nil,
        conversationId: String? = nil
    ) {
        self.sender = sender
        self.body = body
        self.badgeText = badgeText
        self.rowKey = rowKey
        self.conversationHref = NotificationPayload.normalizedOptional(conversationHref)
        self.conversationId = NotificationPayload.normalizedOptional(conversationId)
    }
}

/// Metadata attached to every delivered macOS notification so Quick Reply and click-through
/// route strictly to the originating account and conversation.
public struct NotificationPayload: Codable, Equatable, Sendable {
    public enum UserInfoKey {
        public static let accountID = "accountID"
        public static let notificationTitle = "notificationTitle"
        public static let notificationTag = "notificationTag"
        public static let channelTemplate = "channelTemplate"
        public static let notificationId = "notificationId"
        public static let isUnreadSummary = "isUnreadSummary"
        public static let conversationHref = "conversationHref"
        public static let conversationId = "conversationId"
    }

    public let accountID: UUID
    public let notificationTitle: String
    public let notificationTag: String
    public let channelTemplate: String
    public let notificationId: String
    public let isUnreadSummary: Bool
    public let conversationHref: String?
    public let conversationId: String?

    public var senderName: String { notificationTitle }

    public static func normalizedOptional(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    public init(
        accountID: UUID,
        notificationTitle: String,
        notificationTag: String = "",
        channelTemplate: String,
        notificationId: String = "",
        isUnreadSummary: Bool = false,
        conversationHref: String? = nil,
        conversationId: String? = nil
    ) {
        self.accountID = accountID
        self.notificationTitle = notificationTitle
        self.notificationTag = notificationTag
        self.channelTemplate = channelTemplate
        self.notificationId = notificationId
        self.isUnreadSummary = isUnreadSummary
        self.conversationHref = Self.normalizedOptional(conversationHref)
        self.conversationId = Self.normalizedOptional(conversationId)
    }

    public init?(userInfo: [AnyHashable: Any]) {
        guard let rawAccountID = userInfo[UserInfoKey.accountID] as? String,
              let accountID = UUID(uuidString: rawAccountID) else {
            return nil
        }
        let title = userInfo[UserInfoKey.notificationTitle] as? String ?? ""
        let tag = userInfo[UserInfoKey.notificationTag] as? String ?? ""
        let template = userInfo[UserInfoKey.channelTemplate] as? String ?? ChannelTemplate.custom.rawValue
        let notificationId = userInfo[UserInfoKey.notificationId] as? String ?? ""
        let isUnreadSummary = (userInfo[UserInfoKey.isUnreadSummary] as? Bool)
            ?? (userInfo[UserInfoKey.isUnreadSummary] as? NSNumber)?.boolValue
            ?? false
        let conversationHref = Self.normalizedOptional(userInfo[UserInfoKey.conversationHref] as? String)
        let conversationId = Self.normalizedOptional(userInfo[UserInfoKey.conversationId] as? String)

        self.init(
            accountID: accountID,
            notificationTitle: title,
            notificationTag: tag,
            channelTemplate: template,
            notificationId: notificationId,
            isUnreadSummary: isUnreadSummary,
            conversationHref: conversationHref,
            conversationId: conversationId
        )
    }

    public func toUserInfo() -> [String: Any] {
        var info: [String: Any] = [
            UserInfoKey.accountID: accountID.uuidString,
            UserInfoKey.notificationTitle: notificationTitle,
            UserInfoKey.notificationTag: notificationTag,
            UserInfoKey.channelTemplate: channelTemplate,
            UserInfoKey.notificationId: notificationId,
            UserInfoKey.isUnreadSummary: isUnreadSummary
        ]
        if let conversationHref {
            info[UserInfoKey.conversationHref] = conversationHref
        }
        if let conversationId {
            info[UserInfoKey.conversationId] = conversationId
        }
        return info
    }

    public func apply(to content: UNMutableNotificationContent) {
        content.categoryIdentifier = NotificationCategoryConfig.categoryIdentifier
        content.userInfo = toUserInfo()
    }
}

/// Formats desktop notification `title`, `subtitle`, and `body` consistently so sender name,
/// channel/account name, and real message text are presented cleanly without generic placeholders.
public enum NotificationContentFormatter {
    public struct FormattedContent: Equatable, Sendable {
        public let title: String
        public let subtitle: String
        public let body: String
    }

    private static let genericBodies: Set<String> = [
        "new message",
        "new messages",
        "new message received",
        "you have a new message",
        "you received a new message",
        "tin nhắn mới",
        "bạn có tin nhắn mới",
        "có tin nhắn mới",
        "notification",
        "new notification",
        "unread",
        "unread message",
        "unread messages",
        "facebook unread",
        "messenger unread",
        "tin nhắn chưa đọc"
    ]

    private static let genericCountBodyRegex = try! NSRegularExpression(
        pattern: #"^(?:you have\s+)?\d+\+?\s+(?:new\s+|unread\s+)?messages?(?:\s*\(\d+\+?\s+unread\))?$|^(?:new\s+messages?\s*\(\d+\+?\s+unread\))$|^(?:bạn có\s+)?\d+\+?\s+tin nhắn (?:mới|chưa đọc)$|^(?:facebook|messenger)\s+\d*\s*unread$"#,
        options: [.caseInsensitive]
    )

    public static func format(
        accountName: String,
        senderTitle: String,
        messageBody: String,
        isUnreadSummary: Bool
    ) -> FormattedContent {
        let cleanAccount = accountName.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawCleanSender = senderTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawCleanBody = messageBody.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSender = isUnreadSummary
            ? rawCleanSender
            : UnreadNotificationGate.cleanDisplayTimestampNoise(rawCleanSender)
        let cleanBody = isUnreadSummary
            ? rawCleanBody
            : UnreadNotificationGate.cleanDisplayTimestampNoise(rawCleanBody)

        let title: String
        let subtitle: String
        if !isUnreadSummary, !cleanSender.isEmpty {
            title = truncated(cleanSender, limit: 200)
            if !cleanAccount.isEmpty,
               cleanSender.caseInsensitiveCompare(cleanAccount) != .orderedSame {
                subtitle = truncated(cleanAccount, limit: 120)
            } else {
                subtitle = ""
            }
        } else {
            title = truncated(cleanAccount.isEmpty ? "GV MultiChat" : cleanAccount, limit: 200)
            subtitle = ""
        }

        let body = truncated(cleanBody.isEmpty ? "New message" : cleanBody, limit: 500)
        return FormattedContent(title: title, subtitle: subtitle, body: body)
    }

    public static func isGenericBody(_ body: String) -> Bool {
        let normalized = ConversationMatcher.normalizeText(body)
        if normalized.isEmpty || genericBodies.contains(normalized) {
            return true
        }
        let range = NSRange(normalized.startIndex..<normalized.endIndex, in: normalized)
        return genericCountBodyRegex.firstMatch(in: normalized, range: range) != nil
    }

    public static func isGenericSenderTitle(
        _ title: String,
        accountName: String,
        templateDisplayName: String
    ) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let normalizedAccount = ConversationMatcher.normalizeText(accountName)
        let normalizedTitle = ConversationMatcher.normalizeText(trimmed)
        if !normalizedAccount.isEmpty && normalizedTitle == normalizedAccount {
            return true
        }
        return ConversationMatcher.normalizedSenderCandidates(
            from: trimmed,
            templateDisplayName: templateDisplayName
        ).isEmpty
    }

    public static func cleanDisplayBody(_ body: String) -> String {
        UnreadNotificationGate.cleanDisplayTimestampNoise(body)
    }

    public static func threadIdentifier(
        accountID: UUID,
        conversationKey: String?,
        senderTitle: String
    ) -> String {
        let normalizedKey = NotificationPayload.normalizedOptional(conversationKey)?
            .precomposedStringWithCanonicalMapping
            .lowercased()
        let senderPart = ConversationMatcher.normalizeText(senderTitle)
        let threadScope = normalizedKey ?? (senderPart.isEmpty ? "account" : senderPart)
        let hashHex = stableFNV128Hex("\(accountID.uuidString)\u{1F}\(threadScope)")
        return "gvmc-thread-\(accountID.uuidString)-\(hashHex)"
    }

    public static func deterministicRequestIdentifier(
        accountID: UUID,
        conversationKey: String?,
        senderTitle: String,
        messageBody: String
    ) -> String {
        let descriptor = UnreadNotificationGate.dedupDescriptor(
            senderOrTitle: senderTitle,
            body: messageBody,
            conversationKey: conversationKey
        )
        let convPart = descriptor?.explicitConvKey
            ?? descriptor?.senderVariants.first
            ?? ConversationMatcher.normalizeText(senderTitle)
        let bodyPart = descriptor?.normalizedBody
            ?? ConversationMatcher.normalizeText(messageBody)
        let payload = "\(accountID.uuidString)\u{1F}\(convPart)\u{1F}\(bodyPart)"
        let hashHex = stableFNV128Hex(payload)
        return "gvmc-msg-\(accountID.uuidString)-\(hashHex)"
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

    private static func truncated(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(limit - 1)) + "…"
    }
}

/// Validates thread URLs/hrefs extracted from DOM or Web Notifications before SPA/location fallback navigation.
public enum ConversationNavigationValidator {
    private static let blockedSchemes: Set<String> = [
        "javascript", "data", "vbscript", "file", "blob", "about"
    ]

    /// Returns a safe same-origin URL string (relative `#hash`, relative `/path...`, or verified same-origin `http(s)` URL),
    /// or `nil` if the input is unsafe, malformed, or cross-origin.
    public static func validatedSameOriginThreadURL(
        _ rawHref: String?,
        currentPageURL: URL?,
        accountURL: URL?
    ) -> String? {
        guard let raw = rawHref?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }

        if raw.contains(where: { $0.isNewline || $0.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) }) {
            return nil
        }

        let lower = raw.lowercased()
        for blocked in blockedSchemes {
            if lower.hasPrefix("\(blocked):") {
                return nil
            }
        }

        if raw.hasPrefix("//") || raw.contains("\\") {
            return nil
        }

        if raw.hasPrefix("#") {
            return raw.count > 1 && !raw.contains(where: \.isWhitespace) ? raw : nil
        }

        guard let baseURL = preferredOriginBase(currentPageURL: currentPageURL, accountURL: accountURL) else {
            // Without a known HTTP(S) origin, only safe relative paths are permitted.
            if raw.hasPrefix("/"), !raw.contains(where: \.isWhitespace) {
                return raw
            }
            return nil
        }

        guard let resolved = URL(string: raw, relativeTo: baseURL)?.absoluteURL,
              let scheme = resolved.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              isSameOrigin(resolved, baseURL) else {
            return nil
        }

        return resolved.absoluteString
    }

    private static func preferredOriginBase(currentPageURL: URL?, accountURL: URL?) -> URL? {
        for candidate in [currentPageURL, accountURL] {
            guard let url = candidate,
                  let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  let host = url.host,
                  !host.isEmpty else {
                continue
            }
            return url
        }
        return nil
    }

    private static func isSameOrigin(_ lhs: URL, _ rhs: URL) -> Bool {
        guard let lhsScheme = lhs.scheme?.lowercased(),
              let rhsScheme = rhs.scheme?.lowercased(),
              lhsScheme == rhsScheme,
              let lhsHost = lhs.host?.lowercased(),
              let rhsHost = rhs.host?.lowercased(),
              lhsHost == rhsHost else {
            return false
        }
        let lhsPort = lhs.port ?? defaultPort(for: lhsScheme)
        let rhsPort = rhs.port ?? defaultPort(for: rhsScheme)
        return lhsPort == rhsPort
    }

    private static func defaultPort(for scheme: String) -> Int {
        scheme == "https" ? 443 : 80
    }
}

/// Determines whether a desktop notification should be delivered given mute, app activity,
/// and active-tab/conversation focus state.
public enum NotificationDeliveryPolicy {
    public static func isWindowActive(
        isAppActive: Bool,
        isWindowVisible: Bool,
        isWindowMiniaturized: Bool,
        isWindowOccluded: Bool
    ) -> Bool {
        isAppActive && isWindowVisible && !isWindowMiniaturized && !isWindowOccluded
    }

    public static func shouldDeliver(
        isAccountMuted: Bool,
        isAppActive: Bool,
        isSelectedAccount: Bool,
        hasSpecificSender: Bool = false,
        activeConversationMatchesSender: Bool = false
    ) -> Bool {
        guard !isAccountMuted else { return false }
        if !isAppActive || !isSelectedAccount {
            return true
        }
        // Keep notifying for the selected channel when the user is viewing a different chat thread
        // or the conversation list/home screen; only suppress when the matching chat is open.
        if hasSpecificSender {
            return !activeConversationMatchesSender
        }
        return false
    }
}

/// Coordinates startup-settle suppression, session-persistent per-conversation snippet deduplication,
/// transient status filtering, and burst rate-limiting across Web Notifications, realtime DOM
/// message detections, and unread-count delta fallback notifications.
public struct UnreadNotificationGate: Sendable {
    public let settleInterval: TimeInterval
    public let webDedupInterval: TimeInterval
    public let unreadDedupInterval: TimeInterval
    public let domDedupInterval: TimeInterval
    public let maxSnippetsPerConversation: Int
    public let maxTrackedConversations: Int
    public let conversationBurstLimit: Int
    public let conversationBurstWindow: TimeInterval

    private struct AccountKey: Hashable, Sendable {
        let accountID: UUID
        let key: String
    }

    private struct SnippetRingBuffer: Sendable {
        private(set) var snippets: [String] = []

        func contains(_ snippet: String) -> Bool {
            snippets.contains(snippet)
        }

        mutating func record(_ snippet: String, limit: Int) {
            guard limit > 0 else { return }
            if let existingIndex = snippets.firstIndex(of: snippet) {
                snippets.remove(at: existingIndex)
            }
            snippets.append(snippet)
            if snippets.count > limit {
                snippets.removeFirst(snippets.count - limit)
            }
        }
    }

    private struct SnippetHistoryIndex: Sendable {
        var buffers: [AccountKey: SnippetRingBuffer] = [:]
        var order: [AccountKey] = []

        func contains(_ snippet: String, for key: AccountKey) -> Bool {
            buffers[key]?.contains(snippet) == true
        }

        mutating func record(
            _ snippet: String,
            for key: AccountKey,
            maxSnippetsPerConversation: Int,
            maxTrackedConversations: Int
        ) {
            if let idx = order.firstIndex(of: key) {
                order.remove(at: idx)
            }
            order.append(key)
            var buffer = buffers[key] ?? SnippetRingBuffer()
            buffer.record(snippet, limit: maxSnippetsPerConversation)
            buffers[key] = buffer

            while order.count > maxTrackedConversations {
                let oldest = order.removeFirst()
                buffers.removeValue(forKey: oldest)
            }
        }

        mutating func removeAll(for accountID: UUID) {
            buffers = buffers.filter { $0.key.accountID != accountID }
            order.removeAll { $0.accountID == accountID }
        }
    }

    public struct DedupDescriptor: Equatable, Sendable {
        public let senderVariants: [String]
        public let explicitConvKey: String?
        public let normalizedBody: String
    }

    private static let timeTokenPattern = #"(?:\d{1,2}:\d{2}(?:\s?(?:AM|PM|SA|CH))?|\d{1,2}/\d{1,2}(?:/\d{2,4})?|\d+\s?(?:s|sec|secs|second|seconds|m|min|mins|minute|minutes|h|hr|hrs|hour|hours|d|day|days|w|wk|wks|week|weeks|mo|mos|month|months|y|yr|yrs|year|years)(?:\s+ago)?|\d+\s?(?:giây|phút|p|tiếng|giờ|ngày|tuần|tháng|năm)(?:\s+trước)?|just now|a few seconds(?:\s+ago)?|a minute ago|an hour ago|vừa xong|vừa mới|mới đây|vài giây(?:\s+trước)?|hôm qua|hôm nay|yesterday|today|active now|active\s+\d+\s?[mhd]\s+ago|đang hoạt động|đang truy cập|vừa truy cập)"#

    private static let leadingCountBadgeRegex = try! NSRegularExpression(
        pattern: #"^\s*[\(\[]\s*[0-9][0-9,]*\+?\s*[\)\]]\s*"#
    )
    private static let trailingTimeRegex = try! NSRegularExpression(
        pattern: #"(?:\s*[·•|—–]\s*|\s+-\s+|\s+)\#(timeTokenPattern)\s*$"#,
        options: [.caseInsensitive]
    )
    private static let trailingBulletBadgeOrDayRegex = try! NSRegularExpression(
        pattern: #"(?:\s*[·•|—–]\s*|\s+-\s+)(?:[0-9][0-9,]*\+?|mon|tue|wed|thu|fri|sat|sun|t[2-7]|cn|thứ\s*[2-7]|chủ\s*nhật)\s*$"#,
        options: [.caseInsensitive]
    )
    private static let leadingTimeRegex = try! NSRegularExpression(
        pattern: #"^\s*\#(timeTokenPattern)\s*[·•|—–]\s*"#,
        options: [.caseInsensitive]
    )
    private static let transientStatusRegex = try! NSRegularExpression(
        pattern: #"^(?:(?:.+?\s+(?:is|are)\s+)?typing|.+?\s+is\s+typing|(?:.+?\s+)?(?:is\s+)?(?:recording\s+(?:audio|voice|a\s+voice\s+message)|sending\s+(?:a\s+)?(?:photo|file|sticker))|(?:.+?\s+)?(?:đang\s+nhập(?:\s+tin(?:\s+nhắn)?)?|đang\s+soạn(?:\s+tin(?:\s+nhắn)?)?|đang\s+ghi\s+âm|đang\s+thu\s+âm)|active\s+now|active\s+\d+\s*[mhd]\s+ago|online|đang\s+hoạt\s+động|đang\s+truy\s+cập|vừa\s+truy\s+cập)(?:\.{1,3}|…)?$"#,
        options: [.caseInsensitive]
    )

    private let persistentStore: NotificationDedupStore?
    private var monitorStartedAt: [UUID: Date] = [:]
    private var explicitConvHistory = SnippetHistoryIndex()
    private var senderHistory = SnippetHistoryIndex()
    private var withoutExplicitConvHistory = SnippetHistoryIndex()
    private var recentBurstTimestamps: [AccountKey: [Date]] = [:]
    private var lastNotificationByAccount: [UUID: Date] = [:]
    private var lastRichNotificationByAccount: [UUID: Date] = [:]
    private var lastSummaryByAccount: [UUID: (count: Int, at: Date)] = [:]

    public init(
        settleInterval: TimeInterval = 5.0,
        webDedupInterval: TimeInterval = 1.5,
        unreadDedupInterval: TimeInterval = 2.0,
        domDedupInterval: TimeInterval = 3.0,
        maxSnippetsPerConversation: Int = 25,
        maxTrackedConversations: Int = 300,
        conversationBurstLimit: Int = 4,
        conversationBurstWindow: TimeInterval = 15.0,
        persistentStore: NotificationDedupStore? = nil
    ) {
        self.settleInterval = settleInterval
        self.webDedupInterval = webDedupInterval
        self.unreadDedupInterval = unreadDedupInterval
        self.domDedupInterval = domDedupInterval
        self.maxSnippetsPerConversation = max(1, maxSnippetsPerConversation)
        self.maxTrackedConversations = max(1, maxTrackedConversations)
        self.conversationBurstLimit = max(1, conversationBurstLimit)
        self.conversationBurstWindow = max(0, conversationBurstWindow)
        self.persistentStore = persistentStore
    }

    public mutating func markMonitorStarted(for accountID: UUID, at now: Date = Date()) {
        if monitorStartedAt[accountID] == nil {
            monitorStartedAt[accountID] = now
        }
    }

    public mutating func reset(for accountID: UUID, clearHistory: Bool = true, at now: Date = Date()) {
        if clearHistory {
            monitorStartedAt.removeValue(forKey: accountID)
            lastNotificationByAccount.removeValue(forKey: accountID)
            lastRichNotificationByAccount.removeValue(forKey: accountID)
            lastSummaryByAccount.removeValue(forKey: accountID)
            explicitConvHistory.removeAll(for: accountID)
            senderHistory.removeAll(for: accountID)
            withoutExplicitConvHistory.removeAll(for: accountID)
            recentBurstTimestamps = recentBurstTimestamps.filter { $0.key.accountID != accountID }
            persistentStore?.removeAccount(accountID)
        } else {
            // Preserve session-persistent and disk-persisted notified snippet history across reloads;
            // only re-arm the startup settle window for unread-delta fallback.
            monitorStartedAt[accountID] = now
        }
    }

    /// Records baseline/scroll-revealed messages as already seen in memory and in the persistent
    /// cross-restart dedup store so scrolling, tab switching, reloading, or restarting never
    /// triggers notifications for old messages.
    public mutating func recordBaselineSeen(
        accountID: UUID,
        items: [BaselineSeenItem],
        at now: Date = Date()
    ) {
        guard !items.isEmpty else { return }
        for item in items {
            guard let descriptor = Self.dedupDescriptor(
                senderOrTitle: item.sender,
                body: item.body,
                conversationKey: item.conversationKey
            ) else {
                continue
            }
            for variant in descriptor.senderVariants {
                let senderKey = AccountKey(accountID: accountID, key: variant)
                senderHistory.record(
                    descriptor.normalizedBody,
                    for: senderKey,
                    maxSnippetsPerConversation: maxSnippetsPerConversation,
                    maxTrackedConversations: maxTrackedConversations
                )
            }
            if let convKey = descriptor.explicitConvKey {
                let explicitKey = AccountKey(accountID: accountID, key: convKey)
                explicitConvHistory.record(
                    descriptor.normalizedBody,
                    for: explicitKey,
                    maxSnippetsPerConversation: maxSnippetsPerConversation,
                    maxTrackedConversations: maxTrackedConversations
                )
            }
            if let persistentStore {
                let spec = NotificationDedupStore.watermarkSpec(accountID: accountID, descriptor: descriptor)
                persistentStore.recordWatermark(scopeKeys: spec.scopeKeys, bodyHash: spec.bodyHash, now: now)
            }
        }
    }

    public func isPastSettleWindow(for accountID: UUID, at now: Date = Date()) -> Bool {
        guard let started = monitorStartedAt[accountID] else { return true }
        return now.timeIntervalSince(started) >= settleInterval
    }

    public func hasRecentRichNotification(
        for accountID: UUID,
        within interval: TimeInterval = 3.0,
        at now: Date = Date()
    ) -> Bool {
        guard let previous = lastRichNotificationByAccount[accountID] else { return false }
        return now.timeIntervalSince(previous) < interval
    }

    public mutating func shouldDeliverWebNotification(
        accountID: UUID,
        title: String,
        body: String,
        conversationKey: String? = nil,
        at now: Date = Date()
    ) -> Bool {
        evaluateAndRecordRichNotification(
            accountID: accountID,
            senderOrTitle: title,
            body: body,
            conversationKey: conversationKey,
            at: now
        )
    }

    public mutating func shouldDeliverDomMessage(
        accountID: UUID,
        sender: String,
        body: String,
        conversationKey: String? = nil,
        at now: Date = Date()
    ) -> Bool {
        let trimmedSender = sender.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSender.isEmpty else { return false }
        return evaluateAndRecordRichNotification(
            accountID: accountID,
            senderOrTitle: trimmedSender,
            body: body,
            conversationKey: conversationKey,
            at: now
        )
    }

    public mutating func shouldDeliverUnreadDelta(
        accountID: UUID,
        previousCount: Int,
        newCount: Int,
        at now: Date = Date()
    ) -> Bool {
        guard newCount > previousCount else { return false }

        if let started = monitorStartedAt[accountID],
           now.timeIntervalSince(started) < settleInterval {
            return false
        }

        if let lastNotified = lastNotificationByAccount[accountID],
           now.timeIntervalSince(lastNotified) < unreadDedupInterval {
            return false
        }

        // Suppress title-oscillation loops (e.g. "(1) Messenger" <-> "Alice sent a message")
        // where unread count bounces 0 -> 1 without exceeding the recently notified count.
        if previousCount == 0,
           let previousSummary = lastSummaryByAccount[accountID],
           newCount <= previousSummary.count,
           now.timeIntervalSince(previousSummary.at) < 60.0 {
            return false
        }

        lastNotificationByAccount[accountID] = now
        lastSummaryByAccount[accountID] = (count: newCount, at: now)
        return true
    }

    private mutating func evaluateAndRecordRichNotification(
        accountID: UUID,
        senderOrTitle: String,
        body: String,
        conversationKey: String?,
        at now: Date
    ) -> Bool {
        guard let descriptor = Self.dedupDescriptor(
            senderOrTitle: senderOrTitle,
            body: body,
            conversationKey: conversationKey
        ) else {
            return false
        }

        // Cross-restart persistent watermark check: suppress unchanged latest message per conversation
        // across restarts while still allowing future distinct messages or subsequent repeats after new messages.
        let watermarkSpec = persistentStore != nil
            ? NotificationDedupStore.watermarkSpec(accountID: accountID, descriptor: descriptor)
            : nil
        if let persistentStore,
           let spec = watermarkSpec,
           persistentStore.matchesLatestWatermark(scopeKeys: spec.scopeKeys, bodyHash: spec.bodyHash, now: now) {
            for variant in descriptor.senderVariants {
                senderHistory.record(
                    descriptor.normalizedBody,
                    for: AccountKey(accountID: accountID, key: variant),
                    maxSnippetsPerConversation: maxSnippetsPerConversation,
                    maxTrackedConversations: maxTrackedConversations
                )
            }
            if let convKey = descriptor.explicitConvKey {
                explicitConvHistory.record(
                    descriptor.normalizedBody,
                    for: AccountKey(accountID: accountID, key: convKey),
                    maxSnippetsPerConversation: maxSnippetsPerConversation,
                    maxTrackedConversations: maxTrackedConversations
                )
            }
            return false
        }

        if let convKey = descriptor.explicitConvKey {
            let explicitKey = AccountKey(accountID: accountID, key: convKey)
            if explicitConvHistory.contains(descriptor.normalizedBody, for: explicitKey) {
                return false
            }
            if descriptor.senderVariants.contains(where: { variant in
                withoutExplicitConvHistory.contains(
                    descriptor.normalizedBody,
                    for: AccountKey(accountID: accountID, key: variant)
                )
            }) {
                // Already delivered by another source (e.g. Web Notification) without convKey.
                explicitConvHistory.record(
                    descriptor.normalizedBody,
                    for: explicitKey,
                    maxSnippetsPerConversation: maxSnippetsPerConversation,
                    maxTrackedConversations: maxTrackedConversations
                )
                return false
            }
        } else {
            if descriptor.senderVariants.contains(where: { variant in
                senderHistory.contains(
                    descriptor.normalizedBody,
                    for: AccountKey(accountID: accountID, key: variant)
                )
            }) {
                return false
            }
        }

        let burstScopeKey = descriptor.explicitConvKey
            ?? descriptor.senderVariants.first
            ?? "__unknown__"
        let burstKey = AccountKey(accountID: accountID, key: burstScopeKey)
        let activeBurstTimestamps = (recentBurstTimestamps[burstKey] ?? []).filter {
            now.timeIntervalSince($0) < conversationBurstWindow
        }
        if activeBurstTimestamps.count >= conversationBurstLimit {
            recentBurstTimestamps[burstKey] = activeBurstTimestamps
            return false
        }

        for variant in descriptor.senderVariants {
            let senderKey = AccountKey(accountID: accountID, key: variant)
            senderHistory.record(
                descriptor.normalizedBody,
                for: senderKey,
                maxSnippetsPerConversation: maxSnippetsPerConversation,
                maxTrackedConversations: maxTrackedConversations
            )
            if descriptor.explicitConvKey == nil {
                withoutExplicitConvHistory.record(
                    descriptor.normalizedBody,
                    for: senderKey,
                    maxSnippetsPerConversation: maxSnippetsPerConversation,
                    maxTrackedConversations: maxTrackedConversations
                )
            }
        }

        if let convKey = descriptor.explicitConvKey {
            let explicitKey = AccountKey(accountID: accountID, key: convKey)
            explicitConvHistory.record(
                descriptor.normalizedBody,
                for: explicitKey,
                maxSnippetsPerConversation: maxSnippetsPerConversation,
                maxTrackedConversations: maxTrackedConversations
            )
        }

        if let spec = watermarkSpec {
            persistentStore?.recordWatermark(scopeKeys: spec.scopeKeys, bodyHash: spec.bodyHash, now: now)
        }

        var updatedBurst = activeBurstTimestamps
        updatedBurst.append(now)
        recentBurstTimestamps[burstKey] = updatedBurst
        pruneBurstCache(now: now)

        lastNotificationByAccount[accountID] = now
        lastRichNotificationByAccount[accountID] = now
        return true
    }

    private mutating func pruneBurstCache(now: Date) {
        guard recentBurstTimestamps.count > maxTrackedConversations else { return }
        recentBurstTimestamps = recentBurstTimestamps.compactMapValues { timestamps in
            let valid = timestamps.filter { now.timeIntervalSince($0) < conversationBurstWindow }
            return valid.isEmpty ? nil : valid
        }
    }

    public static func isTransientStatusText(_ text: String) -> Bool {
        let collapsed = text
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !collapsed.isEmpty else { return false }
        let range = NSRange(collapsed.startIndex..<collapsed.endIndex, in: collapsed)
        return transientStatusRegex.firstMatch(in: collapsed, range: range) != nil
    }

    private static let displayTrailingTimeRegex = try! NSRegularExpression(
        pattern: #"(?:\s*[·•|—–]\s*\#(timeTokenPattern)|\s+(?:\d+[smhdwy]|just now|vừa xong|active now|đang hoạt động))\s*$"#,
        options: [.caseInsensitive]
    )

    public static func cleanDisplayTimestampNoise(_ text: String) -> String {
        cleanTimestampNoise(text, trailingRegex: displayTrailingTimeRegex)
    }

    public static func cleanTimestampAndBadgeNoise(_ text: String) -> String {
        cleanTimestampNoise(text, trailingRegex: trailingTimeRegex)
    }

    private static func cleanTimestampNoise(_ text: String, trailingRegex: NSRegularExpression) -> String {
        var s = text
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }

        for _ in 0..<4 {
            let prev = s
            s = replaceMatches(leadingCountBadgeRegex, in: s, with: "")
            s = replaceMatches(trailingRegex, in: s, with: "")
            s = replaceMatches(trailingBulletBadgeOrDayRegex, in: s, with: "")
            s = replaceMatches(leadingTimeRegex, in: s, with: "")
            s = s.trimmingCharacters(in: CharacterSet(charactersIn: "·•|—– \t\r\n"))
            if s == prev {
                break
            }
        }
        return s
    }

    public static func dedupDescriptor(
        senderOrTitle: String,
        body: String,
        conversationKey: String?
    ) -> DedupDescriptor? {
        if isTransientStatusText(body) {
            return nil
        }

        let cleanedSenderOrTitle = cleanTimestampAndBadgeNoise(senderOrTitle)
        let cleanedBody = cleanTimestampAndBadgeNoise(body)
        if isTransientStatusText(cleanedBody) {
            return nil
        }

        var senderVariants = ConversationMatcher.normalizedSenderCandidates(from: cleanedSenderOrTitle)
        var effectiveBody = cleanedBody

        if senderVariants.isEmpty,
           let split = splitGenericBodySenderPrefix(cleanedBody) {
            let extracted = ConversationMatcher.normalizedSenderCandidates(from: split.sender)
            if !extracted.isEmpty {
                senderVariants = extracted
                effectiveBody = split.body
            }
        } else if !senderVariants.isEmpty,
                  let stripped = stripMatchingSenderPrefix(from: cleanedBody, senderVariants: senderVariants) {
            effectiveBody = stripped
        }

        if senderVariants.isEmpty {
            let fallback = ConversationMatcher.normalizeText(cleanedSenderOrTitle)
            if !fallback.isEmpty {
                senderVariants = [fallback]
            }
        }

        guard !senderVariants.isEmpty else { return nil }

        let normalizedEffectiveBody = ConversationMatcher.normalizeText(cleanTimestampAndBadgeNoise(effectiveBody))
        let finalBody = normalizedEffectiveBody.isEmpty ? "__unread_empty__" : normalizedEffectiveBody

        let normalizedConvKey: String?
        if let rawConv = conversationKey?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawConv.isEmpty {
            let lowered = rawConv.precomposedStringWithCanonicalMapping.lowercased()
            if senderVariants.contains(lowered) {
                normalizedConvKey = nil
            } else {
                normalizedConvKey = lowered
            }
        } else {
            normalizedConvKey = nil
        }

        return DedupDescriptor(
            senderVariants: senderVariants,
            explicitConvKey: normalizedConvKey,
            normalizedBody: finalBody
        )
    }

    private static func splitGenericBodySenderPrefix(_ body: String) -> (sender: String, body: String)? {
        guard let colonRange = body.range(of: ":") else { return nil }
        let prefix = String(body[..<colonRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let rest = String(body[colonRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard prefix.count >= 2, prefix.count <= 80, !rest.isEmpty else { return nil }
        return (prefix, rest)
    }

    private static func stripMatchingSenderPrefix(from body: String, senderVariants: [String]) -> String? {
        guard let colonRange = body.range(of: ":") else { return nil }
        let prefix = String(body[..<colonRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let rest = String(body[colonRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prefix.isEmpty, !rest.isEmpty else { return nil }
        let normPrefix = ConversationMatcher.normalizeText(prefix)
        let foldPrefix = normPrefix.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        let matches = senderVariants.contains { variant in
            if variant == normPrefix { return true }
            let foldVariant = variant.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            return foldVariant == foldPrefix
        }
        return matches ? rest : nil
    }

    private static func replaceMatches(
        _ regex: NSRegularExpression,
        in text: String,
        with template: String
    ) -> String {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
    }
}

/// Snapshot of the currently active conversation inside a channel's `WKWebView`.
public struct ActiveConversationSnapshot: Codable, Equatable, Sendable {
    public let headerCandidates: [String]
    public let pageTitle: String
    public let currentURL: String
    public let hasVisibleComposer: Bool
    public let composerKind: String
    public let isListOrHomeOnly: Bool

    public init(
        headerCandidates: [String],
        pageTitle: String = "",
        currentURL: String = "",
        hasVisibleComposer: Bool,
        composerKind: String = "none",
        isListOrHomeOnly: Bool = false
    ) {
        self.headerCandidates = headerCandidates
        self.pageTitle = pageTitle
        self.currentURL = currentURL
        self.hasVisibleComposer = hasVisibleComposer
        self.composerKind = composerKind
        self.isListOrHomeOnly = isListOrHomeOnly
    }

    public init?(dictionary: [String: Any]) {
        let headers = (dictionary["headerCandidates"] as? [Any])?.compactMap { $0 as? String } ?? []
        let pageTitle = dictionary["pageTitle"] as? String ?? ""
        let currentURL = dictionary["currentURL"] as? String ?? ""
        let hasComposer = (dictionary["hasVisibleComposer"] as? Bool)
            ?? (dictionary["hasVisibleComposer"] as? NSNumber)?.boolValue
            ?? false
        let composerKind = dictionary["composerKind"] as? String ?? "none"
        let isListOrHome = (dictionary["isListOrHomeOnly"] as? Bool)
            ?? (dictionary["isListOrHomeOnly"] as? NSNumber)?.boolValue
            ?? false

        self.init(
            headerCandidates: headers,
            pageTitle: pageTitle,
            currentURL: currentURL,
            hasVisibleComposer: hasComposer,
            composerKind: composerKind,
            isListOrHomeOnly: isListOrHome
        )
    }
}

/// Result of attempting to insert and submit a quick reply in the page DOM.
public struct QuickReplyExecutionResult: Equatable, Sendable {
    public let ok: Bool
    public let reason: String
    public let method: String

    public init(ok: Bool, reason: String = "", method: String = "") {
        self.ok = ok
        self.reason = reason
        self.method = method
    }

    public init?(dictionary: [String: Any]) {
        let ok = (dictionary["ok"] as? Bool)
            ?? (dictionary["ok"] as? NSNumber)?.boolValue
            ?? false
        let reason = dictionary["reason"] as? String ?? ""
        let method = dictionary["method"] as? String ?? ""
        self.init(ok: ok, reason: reason, method: method)
    }
}

public enum QuickReplyUncertaintyReason: String, Equatable, Sendable {
    case emptyReply
    case unreadSummaryWithoutSender
    case missingSenderTitle
    case genericSenderTitle
    case noLoadedWebView
    case noVisibleComposer
    case listOrHomeView
    case missingConversationHeader
    case headerMismatch
    case composerHasDraft
    case submissionFailed

    public var userMessage: String {
        switch self {
        case .emptyReply:
            return "Reply was empty."
        case .unreadSummaryWithoutSender:
            return "Notification was a channel unread summary without a specific conversation."
        case .missingSenderTitle:
            return "Notification did not specify a sender or conversation title."
        case .genericSenderTitle:
            return "Notification title was too generic to identify a specific conversation."
        case .noLoadedWebView:
            return "Channel web view is not loaded yet."
        case .noVisibleComposer:
            return "No active message composer was found in the current view."
        case .listOrHomeView:
            return "Channel appears to be on a list or home view rather than an open chat."
        case .missingConversationHeader:
            return "Could not read the active conversation header to verify the recipient."
        case .headerMismatch:
            return "Active chat did not match the notification sender."
        case .composerHasDraft:
            return "Composer already contained an unsent draft."
        case .submissionFailed:
            return "Could not confirm automatic submission in the web composer."
        }
    }
}

public enum ConversationMatchResult: Equatable, Sendable {
    case matched(matchedHeader: String)
    case uncertain(reason: QuickReplyUncertaintyReason)
    case mismatch(expected: String, observedHeaders: [String])

    public var isMatched: Bool {
        if case .matched = self { return true }
        return false
    }
}

/// Evaluates whether the open conversation in a channel's `WKWebView` safely matches
/// the notification's sender/conversation before any quick reply text is inserted or sent.
public enum ConversationMatcher {
    private static let genericTitles: Set<String> = [
        "zalo", "zalo oa", "messenger", "facebook", "facebook messenger", "lark",
        "feishu", "pancake", "telegram", "whatsapp", "discord", "slack",
        "instagram", "tiktok", "tiktok shop", "threads", "microsoft teams",
        "teams", "gmail", "x", "youtube", "meta business", "shopee", "shopee seller",
        "lazada", "lazada seller", "custom website",
        "new message", "new messages", "unread message", "unread messages",
        "message", "messages", "chat", "chats", "inbox", "home", "notifications",
        "notification", "tin nhắn", "tin nhắn mới", "thông báo", "trang chủ",
        "direct messages", "all messages", "tất cả tin nhắn",
        "chat info", "conversation information", "conversation details",
        "đoạn chat", "thông tin về đoạn chat", "thông tin đoạn chat",
        "end-to-end encrypted", "được mã hóa đầu cuối", "mã hóa đầu cuối",
        "message requests", "tin nhắn đang chờ", "archived chats", "đoạn chat đã lưu trữ",
        "people", "marketplace", "requests", "archive", "active now", "đang hoạt động"
    ]

    private static let leadingTitlePrefixes: [String] = [
        "new message from ",
        "new direct message from ",
        "direct message from ",
        "message from ",
        "tin nhắn mới từ ",
        "tin nhắn từ ",
        "bạn có tin nhắn mới từ "
    ]

    private static let trailingTitleSuffixes: [String] = [
        " sent you a message",
        " sent a message",
        " sent you a photo",
        " sent you a sticker",
        " sent you a voice message",
        " mentioned you",
        " đã gửi cho bạn một tin nhắn",
        " đã gửi một tin nhắn",
        " đã gửi tin nhắn",
        " đã gửi một ảnh",
        " đã nhắc đến bạn"
    ]

    private static let leadingCountRegex = try! NSRegularExpression(
        pattern: #"^\s*[\(\[]\s*[0-9][0-9,]*\+?\s*[\)\]]\s*"#
    )

    public static func evaluate(
        payload: NotificationPayload,
        snapshot: ActiveConversationSnapshot,
        accountName: String,
        templateDisplayName: String
    ) -> ConversationMatchResult {
        if payload.isUnreadSummary {
            return .uncertain(reason: .unreadSummaryWithoutSender)
        }

        let trimmedTitle = payload.notificationTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedTitle.isEmpty {
            return .uncertain(reason: .missingSenderTitle)
        }

        let senderCandidates = normalizedSenderCandidates(
            from: trimmedTitle,
            templateDisplayName: templateDisplayName
        )
        if senderCandidates.isEmpty {
            return .uncertain(reason: .genericSenderTitle)
        }

        if snapshot.isListOrHomeOnly {
            return .uncertain(reason: .listOrHomeView)
        }

        if !snapshot.hasVisibleComposer {
            return .uncertain(reason: .noVisibleComposer)
        }

        let observedPairs: [(raw: String, normalized: String)] = snapshot.headerCandidates.compactMap { raw in
            let normalized = normalizeText(raw)
            guard !normalized.isEmpty,
                  !isGenericTitle(normalized, templateDisplayName: templateDisplayName),
                  normalized != normalizeText(accountName) || senderCandidates.contains(normalized) else {
                return nil
            }
            return (raw.trimmingCharacters(in: .whitespacesAndNewlines), normalized)
        }

        if observedPairs.isEmpty {
            return .uncertain(reason: .missingConversationHeader)
        }

        for pair in observedPairs {
            for sender in senderCandidates {
                if headersMatch(observed: pair.normalized, sender: sender) {
                    return .matched(matchedHeader: pair.raw)
                }
            }
        }

        return .mismatch(
            expected: trimmedTitle,
            observedHeaders: observedPairs.map(\.raw)
        )
    }

    public static func normalizedSenderCandidates(
        from notificationTitle: String,
        templateDisplayName: String = ""
    ) -> [String] {
        var rawVariants: [String] = []
        let stripped = stripLeadingUnreadCount(notificationTitle)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stripped.isEmpty else { return [] }

        rawVariants.append(stripped)

        let lowerStripped = stripped.lowercased()
        for prefix in leadingTitlePrefixes where lowerStripped.hasPrefix(prefix) {
            rawVariants.append(String(stripped.dropFirst(prefix.count)))
        }
        for suffix in trailingTitleSuffixes where lowerStripped.hasSuffix(suffix) {
            rawVariants.append(String(stripped.dropLast(suffix.count)))
        }

        // Discord/Slack style: "Alice (#general, Server)" -> ["Alice", "#general"]
        if let parenStart = stripped.firstIndex(of: "("),
           let parenEnd = stripped.lastIndex(of: ")"),
           parenStart < parenEnd {
            let beforeParen = String(stripped[..<parenStart]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !beforeParen.isEmpty {
                rawVariants.append(beforeParen)
            }
            let inside = String(stripped[stripped.index(after: parenStart)..<parenEnd])
            for part in inside.split(separator: ",") {
                let cleaned = part.trimmingCharacters(in: .whitespacesAndNewlines)
                if cleaned.hasPrefix("#") || cleaned.count >= 3 {
                    rawVariants.append(cleaned)
                }
            }
        }

        // "Channel — Sender" or "Sender: Preview"
        for separator in [" — ", " - ", " | "] {
            if stripped.contains(separator) {
                for segment in stripped.components(separatedBy: separator) {
                    let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        rawVariants.append(trimmed)
                    }
                }
            }
        }

        var unique: [String] = []
        var seen: Set<String> = []
        for variant in rawVariants {
            let normalized = normalizeText(variant)
            guard normalized.count >= 2,
                  !isGenericTitle(normalized, templateDisplayName: templateDisplayName),
                  seen.insert(normalized).inserted else {
                continue
            }
            unique.append(normalized)
        }
        return unique
    }

    public static func normalizeText(_ text: String) -> String {
        let nfc = text.precomposedStringWithCanonicalMapping
        let stripped = stripLeadingUnreadCount(nfc)
        let components = stripped
            .lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
        return components.joined(separator: " ")
    }

    private static func stripLeadingUnreadCount(_ text: String) -> String {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return leadingCountRegex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
    }

    private static func isGenericTitle(_ normalized: String, templateDisplayName: String) -> Bool {
        if genericTitles.contains(normalized) {
            return true
        }
        let normalizedTemplate = templateDisplayName
            .precomposedStringWithCanonicalMapping
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return !normalizedTemplate.isEmpty && normalized == normalizedTemplate
    }

    private static func headersMatch(observed: String, sender: String) -> Bool {
        if observed == sender {
            return true
        }

        let observedTokens = tokenList(observed)
        let senderTokens = tokenList(sender)
        guard !observedTokens.isEmpty, !senderTokens.isEmpty else {
            return false
        }

        // Allow contiguous token-sequence containment only when the shorter candidate has
        // >= 2 tokens (e.g. "Trần Bảo" in "Trần Bảo · Active now") or >= 5 chars (preventing
        // common short single-word names like "An", "Anh", "Minh", "Nam" from matching longer names).
        let (shorterTokens, longerTokens, shorterCharCount) =
            observedTokens.count <= senderTokens.count
            ? (observedTokens, senderTokens, observed.count)
            : (senderTokens, observedTokens, sender.count)

        guard shorterTokens.count >= 2 || shorterCharCount >= 5 else {
            return false
        }

        return containsContiguousSlice(shorterTokens, in: longerTokens)
    }

    private static func tokenList(_ normalized: String) -> [String] {
        normalized
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    private static func containsContiguousSlice(_ needle: [String], in haystack: [String]) -> Bool {
        guard !needle.isEmpty, needle.count <= haystack.count else { return false }
        let limit = haystack.count - needle.count
        for start in 0...limit {
            if Array(haystack[start..<(start + needle.count)]) == needle {
                return true
            }
        }
        return false
    }
}

/// Generates safe, injection-resistant JavaScript snippets for inspecting active chat
/// headers, triggering stored Web Notification click callbacks, and submitting quick replies.
public enum QuickReplyScriptBuilder {
    /// Produces a JSON-encoded JavaScript string literal safe for inline script embedding
    /// (preserves Vietnamese diacritics & emoji, escapes quotes, newlines, `</script>`, and U+2028/U+2029).
    public static func jsStringLiteral(_ value: String) -> String {
        let encodedData = (try? JSONEncoder().encode(value)) ?? Data("\"\"".utf8)
        var literal = String(decoding: encodedData, as: UTF8.self)
        literal = literal.replacingOccurrences(of: "</", with: "<\\/")
        literal = literal.replacingOccurrences(of: "\u{2028}", with: "\\u2028")
        literal = literal.replacingOccurrences(of: "\u{2029}", with: "\\u2029")
        return literal
    }

    public static func triggerNotificationClickJS(
        notificationId: String,
        tag: String,
        title: String
    ) -> String {
        """
        (function () {
          try {
            if (typeof window.__gvTriggerNotificationClick === 'function') {
              return Boolean(window.__gvTriggerNotificationClick(\(jsStringLiteral(notificationId)), \(jsStringLiteral(tag)), \(jsStringLiteral(title))));
            }
          } catch (_) {}
          return false;
        })();
        """
    }

    public static func scrapeLatestUnreadJS(for template: ChannelTemplate) -> String {
        let templateLiteral = jsStringLiteral(template.rawValue)
        return """
        (function () {
          try {
            if (typeof window.__gvScrapeLatestUnread === 'function') {
              return window.__gvScrapeLatestUnread(\(templateLiteral));
            }
          } catch (_) {}
          return null;
        })();
        """
    }

    public static func scrapeConversationForNotificationJS(
        for template: ChannelTemplate,
        title: String,
        tag: String
    ) -> String {
        let templateLiteral = jsStringLiteral(template.rawValue)
        return """
        (function () {
          try {
            if (typeof window.__gvFindConversationForNotification === 'function') {
              return window.__gvFindConversationForNotification(\(templateLiteral), \(jsStringLiteral(title)), \(jsStringLiteral(tag)));
            }
          } catch (_) {}
          return null;
        })();
        """
    }

    /// Builds a safe, multi-strategy script that opens the exact conversation thread matching
    /// a notification payload:
    /// 1) Stored Web Notification `onclick` (if `allowNotificationClick` is true)
    /// 2) Direct DOM row click by `conversationHref` / `conversationId` / `rowKey`
    /// 3) Exact / normalized `senderName` match in the conversation list
    /// 4) Verified same-origin `validatedThreadURL` fallback when the row is virtualized out of DOM.
    public static func openConversationJS(
        for template: ChannelTemplate,
        payload: NotificationPayload,
        validatedThreadURL: String? = nil,
        allowNotificationClick: Bool = true
    ) -> String {
        let senderCandidates = ConversationMatcher.normalizedSenderCandidates(
            from: payload.notificationTitle,
            templateDisplayName: template.displayName
        )
        let candidatesData = (try? JSONEncoder().encode(senderCandidates)) ?? Data("[]".utf8)
        let candidatesLiteral = String(decoding: candidatesData, as: UTF8.self)
            .replacingOccurrences(of: "</", with: "<\\/")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")

        return """
        (function () {
          var template = \(jsStringLiteral(template.rawValue));
          var notificationId = \(jsStringLiteral(payload.notificationId));
          var notificationTag = \(jsStringLiteral(payload.notificationTag));
          var rawTitle = \(jsStringLiteral(payload.notificationTitle));
          var conversationHref = \(jsStringLiteral(payload.conversationHref ?? ""));
          var conversationId = \(jsStringLiteral(payload.conversationId ?? ""));
          var validatedThreadURL = \(jsStringLiteral(validatedThreadURL ?? ""));
          var senderCandidates = \(candidatesLiteral);
          var allowNotifClick = \(allowNotificationClick ? "true" : "false");

          if (typeof window.__gvOpenConversation === 'function') {
            try {
              var bridged = window.__gvOpenConversation({
                template: template,
                notificationId: notificationId,
                notificationTag: notificationTag,
                title: rawTitle,
                conversationHref: conversationHref,
                conversationId: conversationId,
                validatedThreadURL: validatedThreadURL,
                senderCandidates: senderCandidates,
                allowNotificationClick: allowNotifClick
              });
              if (bridged) {
                return bridged;
              }
            } catch (_) {}
          }

          if (allowNotifClick && typeof window.__gvTriggerNotificationClick === 'function') {
            try {
              if (window.__gvTriggerNotificationClick(notificationId, notificationTag, rawTitle)) {
                return { ok: true, strategy: 'webNotificationClick', switched: true };
              }
            } catch (_) {}
          }

          return { ok: false, strategy: 'unavailable', switched: false };
        })();
        """
    }

    public static func inspectActiveConversationJS(for template: ChannelTemplate) -> String {
        let templateLiteral = jsStringLiteral(template.rawValue)
        return """
        (function () {
          var template = \(templateLiteral);
          function isVisible(el) {
            if (!el) return false;
            if (el.closest && el.closest('[aria-hidden="true"]')) return false;
            if (el.getClientRects && el.getClientRects().length === 0) return false;
            if (typeof el.getBoundingClientRect === 'function') {
              var rect = el.getBoundingClientRect();
              if (rect.width < 2 || rect.height < 2) return false;
            }
            if (typeof window.getComputedStyle === 'function') {
              var style = window.getComputedStyle(el);
              if (style && (style.display === 'none' || style.visibility === 'hidden' || style.opacity === '0')) {
                return false;
              }
            }
            return true;
          }

          function isSearchInput(el) {
            if (!el) return true;
            if (el.tagName === 'INPUT' && (el.type === 'search' || el.type === 'password' || el.type === 'checkbox' || el.type === 'radio')) return true;
            var attrs = [
              el.getAttribute && el.getAttribute('aria-label'),
              el.getAttribute && el.getAttribute('placeholder'),
              el.getAttribute && el.getAttribute('name'),
              el.getAttribute && el.getAttribute('data-testid'),
              el.getAttribute && el.getAttribute('data-qa')
            ].filter(Boolean).join(' ').toLowerCase();
            return /\\b(search|tìm kiếm|tim kiem|filter|lọc)\\b/.test(attrs) || attrs.indexOf('search') !== -1 || attrs.indexOf('tìm') !== -1;
          }

          function isEditableComposer(el) {
            if (!el || !isVisible(el) || isSearchInput(el)) return false;
            if (el.disabled || el.readOnly) return false;
            if (el.getAttribute && el.getAttribute('aria-disabled') === 'true') return false;
            if (el.tagName === 'TEXTAREA') return true;
            if (el.isContentEditable || (el.getAttribute && el.getAttribute('contenteditable') === 'true')) return true;
            if (el.getAttribute && el.getAttribute('role') === 'textbox') return true;
            return false;
          }

          var siteComposerSelectors = {
            zalo: ['#richInput', '#input_line_0', '[data-id="div_Input_Msg"] [contenteditable="true"]', 'div[contenteditable="true"]'],
            zaloOA: ['textarea', 'div[contenteditable="true"]', '[role="textbox"]'],
            messenger: ['[role="main"] div[role="textbox"][contenteditable="true"]', 'div[aria-label*="Message" i][contenteditable="true"]', 'div[aria-label*="Tin nhắn" i][contenteditable="true"]'],
            facebook: ['[role="main"] div[role="textbox"][contenteditable="true"]', 'div[aria-label*="Message" i][contenteditable="true"]', 'div[aria-label*="Tin nhắn" i][contenteditable="true"]'],
            lark: ['.lark-editor [contenteditable="true"]', 'div[contenteditable="true"][class*="editor"]', 'div[role="textbox"][contenteditable="true"]'],
            pancake: ['textarea', 'div[contenteditable="true"]', '[role="textbox"]'],
            telegram: ['#editable-message-text', '.input-message-input[contenteditable="true"]', 'div[contenteditable="true"][data-placeholder]'],
            whatsapp: ['#main footer div[contenteditable="true"][role="textbox"]', 'div[contenteditable="true"][data-tab="10"]'],
            discord: ['div[role="textbox"][data-slate-editor="true"]', 'div[role="textbox"][aria-label*="Message" i]'],
            slack: ['[data-qa="message_input"] div[contenteditable="true"]', '.ql-editor[contenteditable="true"]'],
            instagram: ['main div[role="textbox"][contenteditable="true"]', 'main textarea'],
            tiktok: ['div[contenteditable="true"]', 'textarea'],
            tiktokShop: ['textarea', 'div[contenteditable="true"]'],
            threads: ['div[role="textbox"][contenteditable="true"]', 'textarea'],
            teams: ['div[role="textbox"][contenteditable="true"]', 'div[data-tid="ckeditor"] [contenteditable="true"]']
          };

          var composerSelectors = (siteComposerSelectors[template] || []).concat([
            '[role="main"] div[role="textbox"][contenteditable="true"]',
            '[role="main"] div[contenteditable="true"]',
            '[role="main"] textarea',
            'main div[role="textbox"][contenteditable="true"]',
            'footer div[contenteditable="true"]',
            'footer textarea',
            'div[role="textbox"][contenteditable="true"]',
            'div[contenteditable="true"]',
            'textarea'
          ]);

          var composer = null;
          for (var k = 0; k < composerSelectors.length; k++) {
            var cNodes = document.querySelectorAll(composerSelectors[k]);
            for (var m = 0; m < cNodes.length; m++) {
              if (isEditableComposer(cNodes[m])) {
                composer = cNodes[m];
                break;
              }
            }
            if (composer) break;
          }

          var siteHeaderSelectors = {
            zalo: [
              '#header .header-title',
              '[data-id="div_Header_Title"]',
              '[data-id*="Header_Title" i]',
              '.header-title',
              '[class*="header-title"]',
              '.chat-header .title',
              '[class*="chat-header"] [class*="title"]',
              '#header .truncate',
              '#header [class*="title"]',
              'header .truncate',
              'header h1',
              'header h2'
            ],
            zaloOA: ['.conv-header .name', '.chat-header .name', '.header-title', 'header h1', 'header h2'],
            messenger: [
              '[role="main"] header [role="heading"]',
              '[role="main"] header h1',
              '[role="main"] header h2',
              '[role="main"] header a[role="link"] span',
              '[role="main"] h1',
              '[role="main"] h2',
              '[role="main"] [role="heading"]'
            ],
            facebook: [
              '[role="main"] header [role="heading"]',
              '[role="main"] header h1',
              '[role="main"] header h2',
              '[role="main"] header a[role="link"] span',
              '[role="main"] h1',
              '[role="main"] h2',
              '[role="main"] [role="heading"]'
            ],
            lark: ['[class*="chat-header"] [class*="name"]', '[class*="chatWindow_header"] [class*="name"]', '[data-testid*="chat-header"] [class*="name"]', '.header-title'],
            pancake: ['.conversation-header [class*="name"]', '[class*="customer-name"]', '[class*="chat-header"] [class*="name"]', 'header .title'],
            telegram: ['.ChatInfo .title', '.top .peer-title', '#MiddleColumn .top .title', '.chat-info .user-title'],
            whatsapp: ['#main header span[title]', '#main header [data-testid="conversation-info-header-chat-title"]'],
            discord: ['main header h1', 'h1[class*="title"]', '[aria-label*="Channel header" i] h1'],
            slack: ['[data-qa="channel_name"]', '.p-view_header__channel_title', '[data-qa="view_header"] [data-qa*="name"]'],
            instagram: ['[role="main"] header h1', '[role="main"] header a span', 'main header a'],
            tiktok: ['[data-e2e="chat-header"] h1', '[data-e2e="chat-header"] span', '[class*="ChatHeader"] [class*="name"]'],
            tiktokShop: ['[class*="chat-header"] [class*="name"]', '[class*="customer-name"]', 'header h2'],
            threads: ['main header h1', 'main header span'],
            teams: ['[data-tid="chat-title"]', '[data-tid="channel-header"] h2', 'h2[data-tid]']
          };

          var genericHeaders = [
            '[role="main"] header h1',
            '[role="main"] header h2',
            '[role="main"] header [role="heading"]',
            '#main header h1',
            '#main header h2',
            'main header h1',
            'main header h2',
            'header h1',
            'header h2'
          ];

          var seen = Object.create(null);
          var headerCandidates = [];
          var statusOrActionNoiseRegex = /^(?:messenger|facebook|facebook messenger|chats?|messages?|đoạn chat|tin nhắn|active now|active\\s+\\d+\\s*[smhdw]\\s*ago|online|offline|typing\\.{0,3}|end-to-end encrypted|đang hoạt động|hoạt động\\s+\\d+\\s*(?:giây|phút|giờ|ngày)\\s*trước|được mã hóa đầu cuối|mã hóa đầu cuối|start a (?:voice|audio|video) call|voice call|video call|call|conversation information|chat info|open profile|view profile|search in conversation|bắt đầu gọi(?:\\s+(?:thoại|video))?|gọi thoại|gọi video|thông tin về đoạn chat|thông tin đoạn chat|tìm kiếm trong cuộc trò chuyện|xem trang cá nhân|close|đóng|back|quay lại|more options|tùy chọn khác)$/i;

          function pushCandidate(rawText) {
            if (!rawText) return;
            var rawStr = String(rawText);
            var lines = rawStr.split(/\\r?\\n/);
            for (var li = 0; li < lines.length && li < 2; li++) {
              var line = lines[li].replace(/\\s+/g, ' ').trim();
              if (line && line.length <= 140 && !statusOrActionNoiseRegex.test(line) && !seen[line]) {
                seen[line] = true;
                headerCandidates.push(line);
              }
            }
            var collapsed = rawStr.replace(/\\s+/g, ' ').trim();
            if (collapsed && collapsed.length <= 140 && !statusOrActionNoiseRegex.test(collapsed) && !seen[collapsed]) {
              seen[collapsed] = true;
              headerCandidates.push(collapsed);
            }
          }

          function isInsideMessageLog(el) {
            if (!el || typeof el.closest !== 'function') return false;
            return Boolean(
              el.closest('[role="log"]') ||
              el.closest('[role="grid"][aria-label*="Messages in conversation" i]') ||
              el.closest('[role="grid"][aria-label*="Tin nhắn trong cuộc trò chuyện" i]') ||
              el.closest('[aria-label*="Messages in conversation" i]') ||
              el.closest('[aria-label*="Tin nhắn trong cuộc trò chuyện" i]') ||
              el.closest('[data-testid*="message-container" i]')
            );
          }

          function extractMessengerAriaTitle(label) {
            if (!label) return '';
            var s = String(label).replace(/\\s+/g, ' ').trim();
            var patterns = [
              /^(?:messages in\\s+)?conversation titled\\s+(.+)$/i,
              /^(?:messages in\\s+)?conversation with\\s+(.+)$/i,
              /^(?:tin nhắn trong\\s+)?cuộc trò chuyện có tiêu đề\\s+(.+)$/i,
              /^(?:tin nhắn trong\\s+)?cuộc trò chuyện với\\s+(.+)$/i,
              /^(?:đoạn chat với|chat with)\\s+(.+)$/i
            ];
            for (var p = 0; p < patterns.length; p++) {
              var m = s.match(patterns[p]);
              if (m && m[1]) {
                return m[1].trim();
              }
            }
            return '';
          }

          function extractMessengerThreadToken(urlOrHref) {
            if (!urlOrHref) return '';
            var m = String(urlOrHref).match(/\\/(?:messages\\/)?(?:e2ee\\/)?t\\/([^/?#]+)/i);
            return (m && m[1]) ? m[1] : '';
          }

          var isMessengerLike = (template === 'messenger' || template === 'facebook');
          var activeMain = null;
          if (composer && typeof composer.closest === 'function') {
            activeMain = composer.closest('[role="main"]') || composer.closest('main');
          }
          if (!activeMain) {
            var mains = document.querySelectorAll('[role="main"], main');
            for (var mi = 0; mi < mains.length; mi++) {
              if (isVisible(mains[mi])) {
                activeMain = mains[mi];
                break;
              }
            }
          }

          if (isMessengerLike) {
            // 1. Messenger conversation aria-label on main pane or its message grid (works for 1:1, group, & E2EE chats)
            var ariaScope = activeMain || document;
            if (activeMain && activeMain.getAttribute) {
              var mainAriaTitle = extractMessengerAriaTitle(activeMain.getAttribute('aria-label'));
              if (mainAriaTitle) pushCandidate(mainAriaTitle);
            }
            if (ariaScope && typeof ariaScope.querySelectorAll === 'function') {
              var ariaNodes = ariaScope.querySelectorAll('[aria-label]');
              for (var ai = 0; ai < ariaNodes.length && ai < 80; ai++) {
                var aEl = ariaNodes[ai];
                var extracted = extractMessengerAriaTitle(aEl.getAttribute('aria-label'));
                if (extracted) {
                  pushCandidate(extracted);
                  break;
                }
              }
            }

            // 2. Top header bar of active [role="main"] (modern Messenger Comet UI renders the thread title
            //    as <a>/<div role="button">/<span dir="auto"> inside the top ~115px strip without a <header> tag).
            if (activeMain && typeof activeMain.getBoundingClientRect === 'function' && typeof activeMain.querySelectorAll === 'function') {
              var mainRect = activeMain.getBoundingClientRect();
              if (mainRect && mainRect.width >= 120 && mainRect.height >= 120) {
                var headerMaxBottom = mainRect.top + 125;
                var headerRightCutoff = mainRect.left + Math.max(mainRect.width * 0.78, mainRect.width - 140);
                var topBandSelectors = [
                  'h1, h2, h3, [role="heading"]',
                  'a[role="link"] span[dir="auto"], a[href] span[dir="auto"], [role="button"] span[dir="auto"], a[role="link"] span, a[href] span, [role="button"] span',
                  'a[role="link"], a[href]',
                  'span[dir="auto"]'
                ];
                for (var ts = 0; ts < topBandSelectors.length; ts++) {
                  var bandNodes = activeMain.querySelectorAll(topBandSelectors[ts]);
                  for (var bi = 0; bi < bandNodes.length && bi < 40; bi++) {
                    var bNode = bandNodes[bi];
                    if (!isVisible(bNode) || isInsideMessageLog(bNode)) continue;
                    if (composer && (bNode === composer || (typeof bNode.contains === 'function' && bNode.contains(composer)))) continue;
                    var bRect = bNode.getBoundingClientRect();
                    if (!bRect || bRect.top < mainRect.top - 4 || bRect.bottom > headerMaxBottom) continue;
                    if (bRect.left > headerRightCutoff) continue;
                    var bRole = bNode.getAttribute ? bNode.getAttribute('role') : '';
                    var bAria = bNode.getAttribute ? (bNode.getAttribute('aria-label') || '') : '';
                    if ((bRole === 'button' || bNode.tagName === 'BUTTON') && statusOrActionNoiseRegex.test(bAria.trim())) {
                      continue;
                    }
                    var bText = (bNode.innerText || bNode.textContent || '').trim();
                    if (bText) {
                      pushCandidate(bText);
                    }
                    if (!bText && bAria && !statusOrActionNoiseRegex.test(bAria.trim())) {
                      pushCandidate(bAria);
                    }
                  }
                }
              }
            }
          }

          var headerSelectors = (siteHeaderSelectors[template] || []).concat(genericHeaders);
          for (var i = 0; i < headerSelectors.length; i++) {
            var nodes = document.querySelectorAll(headerSelectors[i]);
            var addedForSelector = 0;
            for (var j = 0; j < nodes.length && j < 40 && addedForSelector < 10; j++) {
              var node = nodes[j];
              if (!isVisible(node)) continue;
              if (isMessengerLike && isInsideMessageLog(node)) continue;
              var text = (node.innerText || node.textContent || '').trim();
              if (!text || text.length > 140) continue;
              var beforeCount = headerCandidates.length;
              pushCandidate(text);
              if (headerCandidates.length > beforeCount) {
                addedForSelector += 1;
              }
            }
          }

          // 3. Messenger URL-token-matched sidebar fallback ONLY when a composer is open and
          //    main-pane header extraction yielded nothing (keeps strict thread identity via URL token).
          if (isMessengerLike && composer && headerCandidates.length === 0) {
            var activeToken = extractMessengerThreadToken(window.location ? window.location.pathname : '');
            if (activeToken) {
              var navLinks = document.querySelectorAll('a[href*="/t/"], a[href*="/messages/t/"]');
              for (var ni = 0; ni < navLinks.length && ni < 60; ni++) {
                var link = navLinks[ni];
                if (!isVisible(link)) continue;
                var href = link.getAttribute ? (link.getAttribute('href') || '') : '';
                if (extractMessengerThreadToken(href) !== activeToken) continue;
                var linkAria = link.getAttribute ? (link.getAttribute('aria-label') || '') : '';
                var linkSpan = link.querySelector ? link.querySelector('span[dir="auto"], span') : null;
                var linkTitle = (linkSpan && (linkSpan.innerText || linkSpan.textContent))
                  || (link.innerText || link.textContent || '').split(/\\r?\\n/)[0]
                  || linkAria;
                if (linkTitle) {
                  pushCandidate(linkTitle);
                  break;
                }
              }
            }
          }

          // 4. Last-resort Messenger page-title fallback ONLY for explicit "<Thread> | Messenger"
          //    format (never transient "<Name> sent a message" alerts) when composer is visible.
          if (isMessengerLike && composer && headerCandidates.length === 0 && document.title) {
            var rawDocTitle = String(document.title).replace(/^\\s*[\\(\\[]\\s*[0-9][0-9,]*\\+?\\s*[\\)\\]]\\s*/, '').trim();
            if (rawDocTitle && !/(sent|messaged|replied|mentioned|new message|đã gửi|đã nhắn|đã trả lời|đã nhắc|tin nhắn mới)/i.test(rawDocTitle)) {
              var titleMatch = rawDocTitle.match(/^(.+?)\\s*\\|\\s*(?:Facebook\\s+)?Messenger$/i)
                || rawDocTitle.match(/^(?:Facebook\\s+)?Messenger\\s*\\|\\s*(.+?)$/i);
              if (titleMatch && titleMatch[1]) {
                pushCandidate(titleMatch[1]);
              }
            }
          }

          var composerKind = 'none';
          if (composer) {
            composerKind = composer.tagName === 'TEXTAREA' ? 'textarea' : 'contenteditable';
          }

          var hasLoginForm = Boolean(document.querySelector('input[type="password"]'));
          return {
            headerCandidates: headerCandidates,
            pageTitle: document.title || '',
            currentURL: window.location.href || '',
            hasVisibleComposer: Boolean(composer),
            composerKind: composerKind,
            isListOrHomeOnly: !composer || hasLoginForm
          };
        })();
        """
    }

    /// Async JS function body intended for `WKWebView.callAsyncJavaScript(_:arguments:)`
    /// with arguments `["replyText": String, "template": String]`.
    public static let insertAndSubmitReplyAsyncScript: String = #"""
    function isVisible(el) {
      if (!el) return false;
      if (el.closest && el.closest('[aria-hidden="true"]')) return false;
      if (el.getClientRects().length === 0) return false;
      var rect = el.getBoundingClientRect();
      if (rect.width < 2 || rect.height < 2) return false;
      var style = window.getComputedStyle(el);
      return style.display !== 'none' && style.visibility !== 'hidden' && style.opacity !== '0';
    }

    function isSearchInput(el) {
      if (!el) return true;
      if (el.tagName === 'INPUT' && (el.type === 'search' || el.type === 'password' || el.type === 'checkbox' || el.type === 'radio')) return true;
      var attrs = [
        el.getAttribute && el.getAttribute('aria-label'),
        el.getAttribute && el.getAttribute('placeholder'),
        el.getAttribute && el.getAttribute('name'),
        el.getAttribute && el.getAttribute('data-testid'),
        el.getAttribute && el.getAttribute('data-qa')
      ].filter(Boolean).join(' ').toLowerCase();
      return /\b(search|tìm kiếm|tim kiem|filter|lọc)\b/.test(attrs) || attrs.indexOf('search') !== -1 || attrs.indexOf('tìm') !== -1;
    }

    function isEditableComposer(el) {
      if (!el || !isVisible(el) || isSearchInput(el)) return false;
      if (el.disabled || el.readOnly) return false;
      if (el.getAttribute && el.getAttribute('aria-disabled') === 'true') return false;
      if (el.tagName === 'TEXTAREA') return true;
      if (el.isContentEditable || (el.getAttribute && el.getAttribute('contenteditable') === 'true')) return true;
      if (el.getAttribute && el.getAttribute('role') === 'textbox') return true;
      return false;
    }

    var siteComposerSelectors = {
      zalo: ['#richInput', '#input_line_0', '[data-id="div_Input_Msg"] [contenteditable="true"]', 'div[contenteditable="true"]'],
      zaloOA: ['textarea', 'div[contenteditable="true"]', '[role="textbox"]'],
      messenger: ['[role="main"] div[role="textbox"][contenteditable="true"]', 'div[aria-label*="Message" i][contenteditable="true"]', 'div[aria-label*="Tin nhắn" i][contenteditable="true"]'],
      facebook: ['[role="main"] div[role="textbox"][contenteditable="true"]', 'div[aria-label*="Message" i][contenteditable="true"]', 'div[aria-label*="Tin nhắn" i][contenteditable="true"]'],
      lark: ['.lark-editor [contenteditable="true"]', 'div[contenteditable="true"][class*="editor"]', 'div[role="textbox"][contenteditable="true"]'],
      pancake: ['textarea', 'div[contenteditable="true"]', '[role="textbox"]'],
      telegram: ['#editable-message-text', '.input-message-input[contenteditable="true"]', 'div[contenteditable="true"][data-placeholder]'],
      whatsapp: ['#main footer div[contenteditable="true"][role="textbox"]', 'div[contenteditable="true"][data-tab="10"]'],
      discord: ['div[role="textbox"][data-slate-editor="true"]', 'div[role="textbox"][aria-label*="Message" i]'],
      slack: ['[data-qa="message_input"] div[contenteditable="true"]', '.ql-editor[contenteditable="true"]'],
      instagram: ['main div[role="textbox"][contenteditable="true"]', 'main textarea'],
      tiktok: ['div[contenteditable="true"]', 'textarea'],
      tiktokShop: ['textarea', 'div[contenteditable="true"]'],
      threads: ['div[role="textbox"][contenteditable="true"]', 'textarea'],
      teams: ['div[role="textbox"][contenteditable="true"]', 'div[data-tid="ckeditor"] [contenteditable="true"]']
    };

    var composerSelectors = (siteComposerSelectors[template] || []).concat([
      '[role="main"] div[role="textbox"][contenteditable="true"]',
      '[role="main"] div[contenteditable="true"]',
      '[role="main"] textarea',
      'main div[role="textbox"][contenteditable="true"]',
      'footer div[contenteditable="true"]',
      'footer textarea',
      'div[role="textbox"][contenteditable="true"]',
      'div[contenteditable="true"]',
      'textarea'
    ]);

    var composer = null;
    for (var i = 0; i < composerSelectors.length; i++) {
      var nodes = document.querySelectorAll(composerSelectors[i]);
      for (var j = 0; j < nodes.length; j++) {
        if (isEditableComposer(nodes[j])) {
          composer = nodes[j];
          break;
        }
      }
      if (composer) break;
    }

    if (!composer) {
      return { ok: false, reason: 'noVisibleComposer', method: '' };
    }

    function readComposerText(el) {
      if (el.tagName === 'TEXTAREA' || el.tagName === 'INPUT') {
        return String(el.value || '');
      }
      return String(el.textContent || '').replace(/\u200B/g, '');
    }

    if (readComposerText(composer).trim().length > 0) {
      return { ok: false, reason: 'composerHasDraft', method: '' };
    }

    composer.focus();

    if (composer.tagName === 'TEXTAREA' || composer.tagName === 'INPUT') {
      var proto = composer.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
      var desc = Object.getOwnPropertyDescriptor(proto, 'value');
      if (desc && typeof desc.set === 'function') {
        desc.set.call(composer, replyText);
      } else {
        composer.value = replyText;
      }
      composer.dispatchEvent(new InputEvent('beforeinput', { bubbles: true, cancelable: true, inputType: 'insertText', data: replyText }));
      composer.dispatchEvent(new InputEvent('input', { bubbles: true, cancelable: false, inputType: 'insertText', data: replyText }));
      composer.dispatchEvent(new Event('change', { bubbles: true }));
    } else {
      var selection = window.getSelection();
      if (selection) {
        var range = document.createRange();
        range.selectNodeContents(composer);
        range.collapse(false);
        selection.removeAllRanges();
        selection.addRange(range);
      }

      // 1. Prefer WebKit's native execCommand('insertText') which fires trusted beforeinput/input for DraftJS, Quill, Lexical, Slate, Zalo, Telegram, WhatsApp.
      try {
        document.execCommand('insertText', false, replyText);
      } catch (_) {}

      // 2. Fallback to DataTransfer paste/beforeinput for modern Lexical (Messenger) & DraftJS editors
      //    when the WebView is in the background and execCommand('insertText') is ignored.
      if (readComposerText(composer).trim().length === 0) {
        try {
          if (typeof DataTransfer === 'function') {
            var dt = new DataTransfer();
            dt.setData('text/plain', replyText);
            if (typeof InputEvent === 'function') {
              composer.dispatchEvent(new InputEvent('beforeinput', {
                bubbles: true,
                cancelable: true,
                inputType: 'insertFromPaste',
                data: replyText,
                dataTransfer: dt
              }));
            }
            if (readComposerText(composer).trim().length === 0 && typeof ClipboardEvent === 'function') {
              composer.dispatchEvent(new ClipboardEvent('paste', {
                bubbles: true,
                cancelable: true,
                clipboardData: dt
              }));
            }
          }
        } catch (_) {}
      }

      // 3. Fallback to synthetic beforeinput('insertText') for editors ignoring execCommand & DataTransfer.
      if (readComposerText(composer).trim().length === 0) {
        try {
          composer.dispatchEvent(new InputEvent('beforeinput', {
            bubbles: true,
            cancelable: true,
            inputType: 'insertText',
            data: replyText
          }));
        } catch (_) {}
      }

      // 4. Final fallback: set textContent and notify via InputEvent.
      if (readComposerText(composer).trim().length === 0) {
        composer.textContent = replyText;
        try {
          composer.dispatchEvent(new InputEvent('input', {
            bubbles: true,
            cancelable: false,
            inputType: 'insertText',
            data: replyText
          }));
        } catch (_) {
          composer.dispatchEvent(new Event('input', { bubbles: true }));
        }
      }
    }

    await new Promise(function (resolve) { setTimeout(resolve, 60); });

    if (readComposerText(composer).trim().length === 0) {
      return { ok: false, reason: 'submissionFailed', method: 'insert_empty' };
    }

    var siteSendSelectors = {
      zalo: [
        '[data-id="btn_Send_Msg"]',
        '.send-msg-btn',
        '[data-translate-title*="STR_SEND" i]',
        'div[title*="Gửi" i]',
        'div[title*="Send" i]',
        '[role="button"][aria-label*="Gửi" i]',
        'button[title*="Gửi" i]',
        'button[title*="Send" i]'
      ],
      zaloOA: ['button[type="submit"]', 'button[aria-label*="Gửi" i]', 'button[aria-label*="Send" i]'],
      messenger: [
        '[role="main"] div[aria-label*="Press enter to send" i][role="button"]',
        '[role="main"] div[aria-label*="Nhấn Enter để gửi" i][role="button"]',
        '[role="main"] [role="button"][aria-label*="Press enter to send" i]',
        '[role="main"] [role="button"][aria-label*="Nhấn Enter để gửi" i]',
        '[role="main"] div[aria-label*="Send" i][role="button"]',
        '[role="main"] div[aria-label*="Gửi" i][role="button"]',
        '[role="main"] button[aria-label*="Send" i]',
        '[role="main"] button[aria-label*="Gửi" i]'
      ],
      facebook: [
        '[role="main"] div[aria-label*="Press enter to send" i][role="button"]',
        '[role="main"] div[aria-label*="Nhấn Enter để gửi" i][role="button"]',
        '[role="main"] div[aria-label*="Send" i][role="button"]',
        '[role="main"] div[aria-label*="Gửi" i][role="button"]'
      ],
      telegram: ['button.btn-send', 'button[aria-label*="Send" i]'],
      whatsapp: ['#main footer button[data-testid="compose-btn-send"]', '#main footer button[aria-label="Send"]'],
      slack: ['[data-qa="texty_send_button"]'],
      teams: ['button[data-tid="send-button"]', 'button[name="send"]']
    };

    var sendSelectors = (siteSendSelectors[template] || []).concat([
      'button[data-testid*="send" i]',
      'button[aria-label*="Send" i]',
      'button[aria-label*="Gửi" i]',
      'div[role="button"][aria-label*="Send" i]',
      'div[role="button"][aria-label*="Gửi" i]'
    ]);

    function isClickableSend(btn) {
      if (!btn || !isVisible(btn)) return false;
      if (btn.disabled || btn.getAttribute('aria-disabled') === 'true') return false;
      var label = [
        btn.getAttribute('aria-label'),
        btn.getAttribute('title'),
        btn.textContent
      ].filter(Boolean).join(' ').toLowerCase();
      if (/(like|thumb|emoji|sticker|gif|attach|file|image|photo|voice|mic|record|cancel|close|lượt thích|thích|biểu tượng cảm xúc|nhãn dán|đính kèm|tệp|ảnh|ghi âm|thoại|hủy|đóng)/.test(label)) {
        return false;
      }
      return true;
    }

    var sendButton = null;
    for (var s = 0; s < sendSelectors.length; s++) {
      var btns = document.querySelectorAll(sendSelectors[s]);
      for (var b = 0; b < btns.length; b++) {
        if (isClickableSend(btns[b])) {
          sendButton = btns[b];
          break;
        }
      }
      if (sendButton) break;
    }

    var method = '';
    if (sendButton) {
      sendButton.click();
      method = 'send_button';
    } else {
      var kd = new KeyboardEvent('keydown', {
        key: 'Enter',
        code: 'Enter',
        keyCode: 13,
        which: 13,
        bubbles: true,
        cancelable: true
      });
      var kp = new KeyboardEvent('keypress', {
        key: 'Enter',
        code: 'Enter',
        keyCode: 13,
        which: 13,
        bubbles: true,
        cancelable: true
      });
      var ku = new KeyboardEvent('keyup', {
        key: 'Enter',
        code: 'Enter',
        keyCode: 13,
        which: 13,
        bubbles: true,
        cancelable: true
      });
      var notCancelled = composer.dispatchEvent(kd);
      composer.dispatchEvent(kp);
      composer.dispatchEvent(ku);
      method = notCancelled ? 'enter_key' : 'enter_key_handled';
    }

    await new Promise(function (resolve) { setTimeout(resolve, 140); });
    var cleared = readComposerText(composer).trim().length === 0;
    if (cleared || method === 'send_button' || method === 'enter_key_handled') {
      return { ok: true, reason: cleared ? 'cleared' : 'dispatched', method: method };
    }
    return { ok: false, reason: 'submissionFailed', method: method };
    """#
}
