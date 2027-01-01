import Foundation

/// Policy and parser that filters out non-message Facebook notifications (stories, posts, comments,
/// likes, friend requests, birthdays, suggestions, generic unread summaries) while extracting clean
/// sender + real message text for genuine Messenger messages.
public enum FacebookNotificationFilter {
    public static let allowNonMessageDefaultsKey = "gvMultiChat.allowFacebookNonMessageNotifications"

    public enum SignalSource: Sendable {
        case webNotification
        case domIncomingMessage
        case unreadSummary
    }

    public struct ExtractedMessage: Equatable, Sendable {
        public let sender: String
        public let body: String
        public let didUnwrapSender: Bool
        public let derivedActionBody: Bool

        public init(
            sender: String,
            body: String,
            didUnwrapSender: Bool = false,
            derivedActionBody: Bool = false
        ) {
            self.sender = sender
            self.body = body
            self.didUnwrapSender = didUnwrapSender
            self.derivedActionBody = derivedActionBody
        }
    }

    /// Defaults to `false` (off) so Facebook feed/story/like/comment notifications stay silenced.
    public static func loadAllowNonMessageNotifications(from defaults: UserDefaults = .standard) -> Bool {
        guard defaults.object(forKey: allowNonMessageDefaultsKey) != nil else {
            return false
        }
        return defaults.bool(forKey: allowNonMessageDefaultsKey)
    }

    public static func saveAllowNonMessageNotifications(
        _ allowed: Bool,
        to defaults: UserDefaults = .standard
    ) {
        defaults.set(allowed, forKey: allowNonMessageDefaultsKey)
    }

    /// Never emit generic `"New message (N unread)"` / `"facebook unread"` fallback alerts on
    /// Facebook or Messenger — real messages must carry sender + content.
    public static func allowsUnreadSummaryFallback(for template: ChannelTemplate) -> Bool {
        template != .facebook && template != .messenger
    }

    public static func isFacebookHost(_ host: String?) -> Bool {
        guard let normalized = host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !normalized.isEmpty else {
            return false
        }
        return normalized == "facebook.com"
            || normalized.hasSuffix(".facebook.com")
            || normalized == "fb.com"
            || normalized.hasSuffix(".fb.com")
    }

    public static func isMessengerURL(_ url: URL?) -> Bool {
        guard let url else { return false }
        let host = (url.host ?? "").lowercased()
        let path = url.path.lowercased()
        if host == "messenger.com" || host.hasSuffix(".messenger.com") {
            return true
        }
        if isFacebookHost(host) {
            return isMessengerThreadOrInboxPath(path)
        }
        return false
    }

    public static func isMessengerThreadOrInboxPath(_ rawPathOrHref: String?) -> Bool {
        guard let raw = rawPathOrHref?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return false
        }
        let lower = raw.lowercased()
        if lower.contains("messenger.com/") {
            return true
        }
        let pathOnly: String
        if let parsed = URL(string: raw), parsed.scheme != nil {
            let host = (parsed.host ?? "").lowercased()
            if host == "messenger.com" || host.hasSuffix(".messenger.com") {
                return true
            }
            pathOnly = parsed.path.lowercased()
        } else {
            pathOnly = lower
        }
        return pathOnly.hasPrefix("/messages")
            || pathOnly.hasPrefix("/t/")
            || pathOnly.hasPrefix("/e2ee/t/")
            || pathOnly.contains("/messages/t/")
            || pathOnly.contains("/messages/e2ee/t/")
    }

    private static let nonMessageFacebookPaths: [String] = [
        "/stories", "/story", "/posts", "/permalink", "/photo", "/photos",
        "/video", "/videos", "/watch", "/reel", "/reels", "/groups",
        "/events", "/friends", "/marketplace", "/notifications", "/memories",
        "/live", "/gaming", "/pages", "/ads", "/fundraisers", "/profile.php",
        "/people", "/bookmarks", "/saved", "/feeds"
    ]

    public static func isNonMessageFacebookHref(_ rawHref: String?) -> Bool {
        guard let raw = rawHref?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return false
        }
        if isMessengerThreadOrInboxPath(raw) {
            return false
        }
        let pathOnly: String
        if let parsed = URL(string: raw), parsed.scheme != nil {
            guard isFacebookHost(parsed.host) else { return false }
            pathOnly = parsed.path.lowercased()
        } else {
            pathOnly = raw.lowercased()
        }
        for prefix in nonMessageFacebookPaths {
            if pathOnly == prefix || pathOnly.hasPrefix("\(prefix)/") || pathOnly.hasPrefix("\(prefix)?") {
                return true
            }
        }
        return false
    }

    /// Titles that are NEVER real conversation senders on Facebook or Messenger.
    private static let strictStoryOrUnreadChromeTitles: Set<String> = [
        "create story", "tạo tin", "your story", "tin của bạn",
        "facebook unread", "messenger unread", "unread",
        "new notification", "thông báo mới"
    ]

    /// Feed-navigation chrome titles blocked on Facebook feed tabs (NOT applied to Messenger/Zalo/Slack
    /// group chat names like "Events", "Gaming", "Friends", or "Contacts").
    private static let facebookFeedChromeTitles: Set<String> = [
        "stories", "reels", "thước phim", "watch", "marketplace", "groups", "nhóm",
        "events", "sự kiện", "memories", "kỷ niệm", "birthdays", "sinh nhật",
        "friends", "bạn bè", "friend requests", "lời mời kết bạn",
        "people you may know", "những người bạn có thể biết",
        "suggested for you", "gợi ý cho bạn", "sponsored", "được tài trợ",
        "contacts", "người liên hệ", "news feed", "bảng tin", "feeds",
        "notifications", "thông báo", "facebook",
        "saved", "đã lưu", "pages", "trang", "gaming", "trò chơi"
    ]

    private static let nonMessagePatternRegexes: [NSRegularExpression] = {
        let patterns: [String] = [
            // Stories
            #"\bcreate\s+story\b"#,
            #"\btạo\s+tin\b"#,
            #"\b(?:added|posted|shared|updated)\s+(?:to\s+)?(?:their|his|her|a\s+new|a)?\s*story\b"#,
            #"\b(?:vừa|đã)\s+(?:thêm\s+vào|đăng|chia\s+sẻ|cập\s+nhật)\s+(?:một\s+)?tin\b"#,
            #"\b(?:new\s+story\s+from|tin\s+mới\s+(?:của|từ))\b"#,
            #"\b(?:mentioned\s+you\s+in\s+(?:their|a)\s+story|đã\s+nhắc\s+đến\s+bạn\s+trong\s+(?:một\s+)?tin)\b"#,
            #"\breplied\s+to\s+your\s+story\b"#,

            // Posts, reels, videos, photos, live
            #"\b(?:posted\s+in|shared\s+a\s+post|added\s+a\s+new\s+(?:photo|video|reel)|posted\s+a\s+(?:reel|photo|video|new\s+post)|new\s+post\s+in|new\s+reel)\b"#,
            #"\b(?:was\s+live|is\s+live\s+now|started\s+a\s+live\s+video|went\s+live)\b"#,
            #"\b(?:đã\s+đăng\s+(?:một\s+)?(?:bài\s+viết|bài\s+đăng|ảnh|video|thước\s+phim|trạng\s+thái)|đã\s+chia\s+sẻ\s+(?:một\s+)?(?:bài\s+viết|bài\s+đăng|ảnh|video|thước\s+phim)|đã\s+thêm\s+(?:một\s+)?(?:ảnh|video|thước\s+phim)\s+mới)\b"#,
            #"\b(?:đang\s+phát\s+trực\s+tiếp|đã\s+phát\s+trực\s+tiếp|bài\s+(?:viết|đăng)\s+mới\s+trong)\b"#,
            #"\b(?:updated\s+(?:their|his|her)\s+(?:profile\s+picture|cover\s+photo)|đã\s+cập\s+nhật\s+ảnh\s+(?:đại\s+diện|bìa))\b"#,

            // Comments, replies to comments, post tags/mentions
            #"\b(?:commented\s+on|replied\s+to\s+your\s+comment|mentioned\s+you\s+in\s+a\s+comment|tagged\s+you\s+in)\b"#,
            #"\b(?:đã\s+bình\s+luận|đã\s+trả\s+lời\s+bình\s+luận|đã\s+nhắc\s+đến\s+bạn\s+trong\s+(?:một\s+)?bình\s+luận|đã\s+gắn\s+thẻ\s+bạn)\b"#,

            // Likes & reactions on posts/photos/videos/comments/stories (NOT Messenger "reacted to your message")
            #"\b(?:liked|loved|reacted\s+to)\s+(?:your|a|the)\s+(?:post|photo|video|comment|reel|story|page|update|status|share)\b"#,
            #"\b(?:and\s+\d+\s+others?\s+(?:liked|reacted)|và\s+\d+\s+người\s+khác\s+đã\s+(?:thích|bày\s+tỏ))\b"#,
            #"\b(?:đã\s+thích|đã\s+bày\s+tỏ\s+cảm\s+xúc\s+(?:về|với))\s+(?:bài\s+viết|bài\s+đăng|ảnh|video|bình\s+luận|thước\s+phim|tin|trang)\b"#,

            // Friends, birthdays, memories, events, groups, suggestions, marketplace, pokes
            #"\b(?:sent\s+you\s+a\s+friend\s+request|accepted\s+your\s+friend\s+request|friend\s+suggestion|people\s+you\s+may\s+know|started\s+following\s+you|poked\s+you)\b"#,
            #"\b(?:đã\s+gửi\s+lời\s+mời\s+kết\s+bạn|đã\s+chấp\s+nhận\s+lời\s+mời\s+kết\s+bạn|gợi\s+ý\s+kết\s+bạn|những\s+người\s+bạn\s+có\s+thể\s+biết|bắt\s+đầu\s+theo\s+dõi\s+bạn|đã\s+chọc\s+bạn)\b"#,
            #"\b(?:birthday\s+is\s+today|it'?s\s+.+?'s\s+birthday|hôm\s+nay\s+là\s+sinh\s+nhật|sinh\s+nhật\s+của)\b"#,
            #"\b(?:memory\s+to\s+look\s+back|memories\s+from|bạn\s+có\s+(?:một\s+)?kỷ\s+niệm|kỷ\s+niệm\s+từ)\b"#,
            #"\b(?:suggested\s+for\s+you|gợi\s+ý\s+cho\s+bạn|recommended\s+for\s+you|đề\s+xuất\s+cho\s+bạn)\b"#,
            #"\b(?:invited\s+you\s+to\s+(?:like|join|follow|an?\s+event)|đã\s+mời\s+bạn\s+(?:thích|tham\s+gia|theo\s+dõi|sự\s+kiện))\b"#,
            #"\b(?:upcoming\s+event|event\s+starts|sự\s+kiện\s+sắp\s+diễn\s+ra)\b"#,
            #"\b(?:new\s+listing\s+in\s+marketplace|listed\s+in\s+marketplace)\b"#
        ]
        return patterns.compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }
    }()

    private static let genericUnreadPlaceholderRegex = try! NSRegularExpression(
        pattern: #"^(?:(?:facebook|messenger|facebook\s+messenger)\s+)?(?:unread(?:\s+messages?)?|\d+\+?\s*(?:new\s+)?unread(?:\s+messages?)?|you\s+have\s+\d+\s+unread(?:\s+messages?)?|new\s+messages?\s*\(\d+\s+unread\)|\d+\s+new\s+messages?\s*\(\d+\s+unread\)|tin\s+nhắn\s+chưa\s+đọc|\d+\+?\s*tin\s+nhắn\s+chưa\s+đọc)$"#,
        options: [.caseInsensitive]
    )

    private static let positiveMessengerSignalRegex = try! NSRegularExpression(
        pattern: #"(?:\bsent\s+you\s+a\s+(?:message|photo|video|sticker|voice\s+message|file|gif|link)\b|\bsent\s+a\s+(?:message|photo|video|sticker|voice\s+message|file|gif|attachment)\b|\bnew\s+(?:direct\s+)?message\s+from\b|\breacted\s+.{1,8}\s+to\s+your\s+message\b|\bmessaged\s+you\b|\bđã\s+gửi\s+(?:cho\s+bạn\s+)?(?:một\s+)?(?:tin\s+nhắn|ảnh|video|nhãn\s+dán|sticker|file|tệp|tin\s+nhắn\s+thoại|đoạn\s+ghi\s+âm|gif)\b|\btin\s+nhắn\s+mới\s+từ\b|\bđã\s+bày\s+tỏ\s+cảm\s+xúc\s+.{1,12}\s+(?:về|với)\s+tin\s+nhắn\b)"#,
        options: [.caseInsensitive]
    )

    /// Returns `true` when `title` or `body` is clearly a Facebook UI chrome label or non-message social alert.
    public static func isFacebookNonMessageContent(title: String, body: String) -> Bool {
        let normTitle = ConversationMatcher.normalizeText(title)
        let normBody = ConversationMatcher.normalizeText(body)
        if !normTitle.isEmpty {
            if strictStoryOrUnreadChromeTitles.contains(normTitle) {
                return true
            }
            if facebookFeedChromeTitles.contains(normTitle) && normTitle != "facebook" {
                return true
            }
        }
        let combined = [normTitle, normBody].filter { !$0.isEmpty }.joined(separator: " ")
        guard !combined.isEmpty else { return false }
        let range = NSRange(combined.startIndex..<combined.endIndex, in: combined)
        for regex in nonMessagePatternRegexes {
            if regex.firstMatch(in: combined, range: range) != nil {
                return true
            }
        }
        return false
    }

    public static func isGenericUnreadPlaceholder(_ text: String) -> Bool {
        let norm = ConversationMatcher.normalizeText(text)
        guard !norm.isEmpty else { return true }
        let range = NSRange(norm.startIndex..<norm.endIndex, in: norm)
        return genericUnreadPlaceholderRegex.firstMatch(in: norm, range: range) != nil
    }

    /// Central gate deciding whether a notification for `template` should be delivered.
    public static func shouldAllowNotification(
        template: ChannelTemplate,
        accountName: String,
        currentURL: URL? = nil,
        title: String,
        body: String,
        tag: String = "",
        conversationHref: String? = nil,
        conversationId: String? = nil,
        source: SignalSource,
        allowFacebookNonMessage: Bool = false
    ) -> Bool {
        let isFacebookChannel = (template == .facebook)
        let isMessengerChannel = (template == .messenger)
        let isFacebookWebSurface = isFacebookChannel || isFacebookHost(currentURL?.host)

        if source == .unreadSummary && !allowsUnreadSummaryFallback(for: template) {
            return false
        }

        // Only apply Facebook/Messenger rules to Facebook, Messenger, or pages hosted on facebook.com.
        guard isFacebookChannel || isMessengerChannel || isFacebookWebSurface else {
            return true
        }

        // Always reject generic unread count placeholders like "facebook unread", "1 unread",
        // or "Facebook" / "New message" without a real sender & content.
        let extracted = extractMessengerSenderAndBody(
            rawTitle: title,
            rawBody: body,
            accountName: accountName,
            templateDisplayName: template.displayName
        )
        let senderIsGeneric = isGenericChannelOrChromeTitle(
            extracted.sender,
            accountName: accountName,
            templateDisplayName: template.displayName
        )
        let bodyIsGeneric = NotificationContentFormatter.isGenericBody(extracted.body)
            || isGenericUnreadPlaceholder(extracted.body)
        if senderIsGeneric && bodyIsGeneric {
            return false
        }
        if isGenericUnreadPlaceholder(title) && (bodyIsGeneric || body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
            return false
        }

        // Always reject explicit story chrome ("Create story" / "Tạo tin") on both Facebook & Messenger,
        // and reject all Facebook feed/social patterns + non-message URLs on Facebook surfaces.
        if !allowFacebookNonMessage {
            let normTitle = ConversationMatcher.normalizeText(title)
            if strictStoryOrUnreadChromeTitles.contains(normTitle) {
                return false
            }
            if isNonMessageFacebookHref(conversationHref) {
                return false
            }
            if (isFacebookChannel || isFacebookWebSurface) && isFacebookNonMessageContent(title: title, body: body) {
                return false
            }
        }

        // Strict allowlist for `.facebook` accounts: unless non-message Facebook notifications are
        // explicitly opted in, ONLY allow verified Messenger messages (Messenger href/path, explicit
        // Messenger message phrasing, or DOM message from `/messages`).
        if isFacebookChannel && !allowFacebookNonMessage {
            let hasMessengerHref = isMessengerThreadOrInboxPath(conversationHref)
                || isMessengerThreadOrInboxPath(tag)
                || isMessengerURL(currentURL)
            let hasMessengerTag = tag.lowercased().contains("messenger")
                || tag.lowercased().contains("thread")
                || tag.lowercased().contains("mid.")
            let combined = [title, body].joined(separator: " ")
            let combinedRange = NSRange(combined.startIndex..<combined.endIndex, in: combined)
            let hasExplicitMessagePhrase = positiveMessengerSignalRegex.firstMatch(in: combined, range: combinedRange) != nil
            let isFromMessagesDom = (source == .domIncomingMessage) && isMessengerURL(currentURL)

            guard hasMessengerHref || hasMessengerTag || hasExplicitMessagePhrase || isFromMessagesDom else {
                return false
            }
            // Even when on /messages, reject chrome senders like "Create story".
            let normExtracted = ConversationMatcher.normalizeText(extracted.sender)
            if strictStoryOrUnreadChromeTitles.contains(normExtracted)
                || facebookFeedChromeTitles.contains(normExtracted) {
                return false
            }
        }

        return true
    }

    private static let leadingMessagePrefixes: [String] = [
        "new direct message from ",
        "new message from ",
        "direct message from ",
        "message from ",
        "tin nhắn mới từ ",
        "tin nhắn từ ",
        "bạn có tin nhắn mới từ "
    ]

    private static let actionSuffixMappings: [(suffix: String, derivedBody: String?)] = [
        (" sent you a photo", "Sent a photo"),
        (" sent a photo", "Sent a photo"),
        (" sent you a video", "Sent a video"),
        (" sent a video", "Sent a video"),
        (" sent you a sticker", "Sent a sticker"),
        (" sent a sticker", "Sent a sticker"),
        (" sent you a voice message", "Sent a voice message"),
        (" sent a voice message", "Sent a voice message"),
        (" sent you a file", "Sent a file"),
        (" sent a file", "Sent a file"),
        (" sent you a gif", "Sent a GIF"),
        (" sent a gif", "Sent a GIF"),
        (" sent an attachment", "Sent an attachment"),
        (" sent you a message", nil),
        (" sent a message", nil),
        (" messaged you", nil),
        (" mentioned you", "Mentioned you"),
        (" đã gửi cho bạn một ảnh", "Đã gửi một ảnh"),
        (" đã gửi một ảnh", "Đã gửi một ảnh"),
        (" đã gửi ảnh", "Đã gửi ảnh"),
        (" đã gửi cho bạn một video", "Đã gửi một video"),
        (" đã gửi một video", "Đã gửi một video"),
        (" đã gửi cho bạn một nhãn dán", "Đã gửi một nhãn dán"),
        (" đã gửi một nhãn dán", "Đã gửi một nhãn dán"),
        (" đã gửi một sticker", "Đã gửi một sticker"),
        (" đã gửi cho bạn một tin nhắn thoại", "Đã gửi tin nhắn thoại"),
        (" đã gửi một tin nhắn thoại", "Đã gửi tin nhắn thoại"),
        (" đã gửi tin nhắn thoại", "Đã gửi tin nhắn thoại"),
        (" đã gửi một đoạn ghi âm", "Đã gửi đoạn ghi âm"),
        (" đã gửi cho bạn một tệp", "Đã gửi một tệp"),
        (" đã gửi một tệp", "Đã gửi một tệp"),
        (" đã gửi một file", "Đã gửi một file"),
        (" đã gửi cho bạn một tin nhắn", nil),
        (" đã gửi một tin nhắn", nil),
        (" đã gửi tin nhắn", nil),
        (" đã nhắn tin cho bạn", nil),
        (" đã nhắc đến bạn", "Đã nhắc đến bạn")
    ]

    private static let reactionPatternRegex = try! NSRegularExpression(
        pattern: #"^(.+?)\s+(reacted\s+.+?\s+to\s+your\s+message|đã\s+bày\s+tỏ\s+cảm\s+xúc\s+.+?\s+(?:về|với)\s+tin\s+nhắn(?:\s+của\s+bạn)?)$"#,
        options: [.caseInsensitive]
    )

    /// Extracts a clean sender name and real message body from Messenger / Facebook / chat
    /// notifications (unwrapping generic `"Messenger"`/`"Facebook"` titles with `"Sender: Body"`
    /// payloads, action-wrapped titles, media/reaction alerts, and multiline snippets).
    public static func extractMessengerSenderAndBody(
        rawTitle: String,
        rawBody: String,
        accountName: String,
        templateDisplayName: String
    ) -> ExtractedMessage {
        let cleanTitle = normalizeMultiline(UnreadNotificationGate.cleanDisplayTimestampNoise(rawTitle))
        let cleanBody = normalizeMultiline(UnreadNotificationGate.cleanDisplayTimestampNoise(rawBody))

        let titleIsGeneric = isGenericChannelOrChromeTitle(
            cleanTitle,
            accountName: accountName,
            templateDisplayName: templateDisplayName
        )

        // Case 1: Title is generic ("Messenger", "Facebook", "(1) Messenger", or empty) -> extract sender from body.
        if titleIsGeneric {
            // 1a. "Sender: Message body"
            if let split = splitSenderColonBody(cleanBody) {
                return ExtractedMessage(
                    sender: split.sender,
                    body: split.body,
                    didUnwrapSender: true
                )
            }
            // 1b. "Sender reacted ❤️ to your message" / Vietnamese reaction
            if let reaction = splitReactionPhrase(cleanBody) {
                return ExtractedMessage(
                    sender: reaction.sender,
                    body: reaction.action,
                    didUnwrapSender: true,
                    derivedActionBody: true
                )
            }
            // 1c. "Sender sent you a photo" / "Sender đã gửi cho bạn một tin nhắn"
            if let action = unwrapActionTitle(cleanBody) {
                return ExtractedMessage(
                    sender: action.sender,
                    body: action.derivedBody ?? cleanBody,
                    didUnwrapSender: true,
                    derivedActionBody: action.derivedBody != nil
                )
            }
            return ExtractedMessage(sender: cleanTitle, body: cleanBody)
        }

        // Case 2: Title itself wraps the sender ("Tin nhắn mới từ Phúc Vinh", "Phúc Vinh đã gửi một ảnh",
        // "Phúc Vinh reacted ❤️ to your message").
        if let reaction = splitReactionPhrase(cleanTitle) {
            let finalBody = NotificationContentFormatter.isGenericBody(cleanBody) || cleanBody.isEmpty
                ? reaction.action
                : cleanBody
            return ExtractedMessage(
                sender: reaction.sender,
                body: finalBody,
                didUnwrapSender: true,
                derivedActionBody: NotificationContentFormatter.isGenericBody(cleanBody) || cleanBody.isEmpty
            )
        }

        if let unwrapped = unwrapActionTitle(cleanTitle) {
            let bodyNeedsFallback = cleanBody.isEmpty || NotificationContentFormatter.isGenericBody(cleanBody)
            let finalBody = (bodyNeedsFallback ? unwrapped.derivedBody : nil) ?? cleanBody
            return ExtractedMessage(
                sender: unwrapped.sender,
                body: finalBody,
                didUnwrapSender: true,
                derivedActionBody: bodyNeedsFallback && unwrapped.derivedBody != nil
            )
        }

        // Case 3: Title is already the sender name (e.g., "Phúc Vinh"), strip redundant "Phúc Vinh: " from body.
        var finalBody = cleanBody
        if let split = splitSenderColonBody(cleanBody),
           ConversationMatcher.normalizeText(split.sender) == ConversationMatcher.normalizeText(cleanTitle) {
            finalBody = split.body
        }
        return ExtractedMessage(sender: cleanTitle, body: finalBody)
    }

    private static func isGenericChannelOrChromeTitle(
        _ title: String,
        accountName: String,
        templateDisplayName: String
    ) -> Bool {
        let norm = ConversationMatcher.normalizeText(title)
        if norm.isEmpty { return true }
        if strictStoryOrUnreadChromeTitles.contains(norm) { return true }
        let normTemplate = templateDisplayName.lowercased()
        if normTemplate == "facebook" && facebookFeedChromeTitles.contains(norm) {
            return true
        }
        return NotificationContentFormatter.isGenericSenderTitle(
            title,
            accountName: accountName,
            templateDisplayName: templateDisplayName
        )
    }

    private static func normalizeMultiline(_ text: String) -> String {
        text
            .replacingOccurrences(of: #"\s*\r?\n\s*"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func splitSenderColonBody(_ text: String) -> (sender: String, body: String)? {
        guard let colonRange = text.range(of: ":") else { return nil }
        let prefix = String(text[..<colonRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let rest = String(text[colonRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard prefix.count >= 2, prefix.count <= 80, !rest.isEmpty else { return nil }
        // Avoid splitting URLs ("https://...") or timestamps ("15:30").
        let lowerPrefix = prefix.lowercased()
        if lowerPrefix == "http" || lowerPrefix == "https" || prefix.allSatisfy(\.isNumber) {
            return nil
        }
        if strictStoryOrUnreadChromeTitles.contains(ConversationMatcher.normalizeText(prefix)) {
            return nil
        }
        return (prefix, rest)
    }

    private static func splitReactionPhrase(_ text: String) -> (sender: String, action: String)? {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = reactionPatternRegex.firstMatch(in: text, range: range),
              match.numberOfRanges >= 3,
              let senderRange = Range(match.range(at: 1), in: text),
              let actionRange = Range(match.range(at: 2), in: text) else {
            return nil
        }
        let sender = String(text[senderRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        let actionRaw = String(text[actionRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard sender.count >= 2, !actionRaw.isEmpty else { return nil }
        let capitalizedAction = actionRaw.prefix(1).uppercased() + actionRaw.dropFirst()
        return (sender, capitalizedAction)
    }

    private static func unwrapActionTitle(_ text: String) -> (sender: String, derivedBody: String?)? {
        let lower = text.lowercased()
        for prefix in leadingMessagePrefixes where lower.hasPrefix(prefix) {
            let sender = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if sender.count >= 2 {
                return (sender, nil)
            }
        }
        for mapping in actionSuffixMappings where lower.hasSuffix(mapping.suffix) {
            let sender = String(text.dropLast(mapping.suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if sender.count >= 2 {
                return (sender, mapping.derivedBody)
            }
        }
        return nil
    }
}
