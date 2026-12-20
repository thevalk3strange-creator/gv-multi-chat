import Foundation

/// Decision for handling links and popups triggered inside an account's WebView.
public enum NavigationRoute: Equatable, Sendable {
    case allowInApp
    case openPopup
    case openExternalBrowser
    case block
}

/// Classifies URL navigations and popup requests into in-app, OAuth popup, external browser, or blocked.
public enum NavigationPolicyRouter {
    private static let externalSchemes: Set<String> = [
        "mailto", "tel", "sms", "facetime", "facetime-audio"
    ]

    private static let safeWebSchemes: Set<String> = [
        "http", "https"
    ]

    private static let generalAuthHosts: Set<String> = [
        "accounts.google.com",
        "accounts.youtube.com",
        "consent.google.com",
        "consent.youtube.com",
        "gds.google.com",
        "myaccount.google.com",
        "ogs.google.com",
        "signin.google.com",
        "appleid.apple.com",
        "idmsa.apple.com",
        "secure.soundcloud.com",
        "login.microsoftonline.com",
        "login.live.com",
        "id.zalo.me",
        "oauth.zaloapp.com",
        "login.facebook.com",
        "m.facebook.com",
        "passport.larksuite.com",
        "accounts.larksuite.com",
        "passport.feishu.cn",
        "id.pancake.vn",
        "auth.pancake.vn",
        "oauth.telegram.org",
        "auth.tiktok.com",
        "passport.tiktok.com",
        "login.tiktok.com",
        "accounts.tiktok.com",
        "passport.tiktokv.com",
        "passport-va.tiktokv.com",
        "accounts.shopee.vn",
        "id.shopee.vn",
        "auth.lazada.vn"
    ]

    private static let safeEmbeddedSchemes: Set<String> = [
        "blob", "data"
    ]

    public static func route(
        url: URL,
        for account: ChatAccount,
        isNewWindow: Bool,
        isMainFrame: Bool = true
    ) -> NavigationRoute {
        let lowerAbsolute = url.absoluteString.lowercased()
        if lowerAbsolute == "about:blank" {
            return isNewWindow ? .openPopup : .allowInApp
        }
        if lowerAbsolute == "about:srcdoc" {
            return (!isMainFrame && !isNewWindow) ? .allowInApp : .block
        }

        guard let scheme = url.scheme?.lowercased() else {
            return .block
        }

        if externalSchemes.contains(scheme) {
            return (isMainFrame || isNewWindow) ? .openExternalBrowser : .block
        }

        if !isMainFrame && !isNewWindow && safeEmbeddedSchemes.contains(scheme) {
            return .allowInApp
        }

        guard safeWebSchemes.contains(scheme),
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            return .block
        }

        let isAuth = isAuthEndpoint(url: url, host: host)
        let isChannelFamily = isInChannelFamily(host: host, account: account)

        if isNewWindow {
            if isAuth || isChannelFamily {
                return .openPopup
            }
            return .openExternalBrowser
        }

        // Main-frame navigation: keep channel/auth flows in-app so SSO redirects succeed.
        return .allowInApp
    }

    /// Routes navigations inside a popup sheet: keeps only auth/channel-family flows in the popup
    /// and sends unrelated web links to the external browser.
    public static func routeInPopup(
        url: URL,
        for account: ChatAccount,
        isMainFrame: Bool = true
    ) -> NavigationRoute {
        let lowerAbsolute = url.absoluteString.lowercased()
        if lowerAbsolute == "about:blank" || (!isMainFrame && lowerAbsolute == "about:srcdoc") {
            return .allowInApp
        }

        guard let scheme = url.scheme?.lowercased() else {
            return .block
        }

        if externalSchemes.contains(scheme) {
            return isMainFrame ? .openExternalBrowser : .block
        }

        if !isMainFrame && safeEmbeddedSchemes.contains(scheme) {
            return .allowInApp
        }

        guard safeWebSchemes.contains(scheme),
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            return .block
        }

        if isAuthEndpoint(url: url, host: host) || isInChannelFamily(host: host, account: account) {
            return .allowInApp
        }

        return isMainFrame ? .openExternalBrowser : .allowInApp
    }

    public static func isTrustedChannelOrigin(host: String?, for account: ChatAccount) -> Bool {
        guard let host = host?.lowercased(), !host.isEmpty else { return false }
        return isInChannelFamily(host: host, account: account)
    }

    private static func isAuthEndpoint(url: URL, host: String) -> Bool {
        if generalAuthHosts.contains(host) {
            return true
        }
        let path = url.path.lowercased()
        // Google OAuth / reCAPTCHA / account verification paths
        if host == "www.google.com" || host == "google.com" {
            if pathHasSegmentPrefix(path, "/accounts")
                || pathHasSegmentPrefix(path, "/signin")
                || pathHasSegmentPrefix(path, "/recaptcha")
                || pathHasSegmentPrefix(path, "/o/oauth2") {
                return true
            }
        }
        // TikTok OAuth & passport paths used across TikTok, TikTok Shop, and Custom channels
        if hostMatches(host, suffix: "tiktok.com") || hostMatches(host, suffix: "tiktokv.com") {
            if pathHasSegmentPrefix(path, "/passport")
                || pathHasSegmentPrefix(path, "/login")
                || pathHasSegmentPrefix(path, "/v2/auth")
                || pathHasSegmentPrefix(path, "/auth")
                || pathHasSegmentPrefix(path, "/account/login")
                || pathHasSegmentPrefix(path, "/account/oauth") {
                return true
            }
        }
        // Facebook OAuth & login paths used by Messenger / Pancake / SoundCloud
        if host == "www.facebook.com" || host == "facebook.com" {
            if pathHasSegmentPrefix(path, "/login") || path.contains("/dialog/oauth") {
                return true
            }
        }
        // SoundCloud native & OAuth sign-in endpoints
        if hostMatches(host, suffix: "soundcloud.com") {
            if pathHasSegmentPrefix(path, "/signin")
                || pathHasSegmentPrefix(path, "/connect")
                || pathHasSegmentPrefix(path, "/authorize")
                || pathHasSegmentPrefix(path, "/login") {
                return true
            }
        }
        return false
    }

    private static func pathHasSegmentPrefix(_ path: String, _ prefix: String) -> Bool {
        path == prefix || path.hasPrefix("\(prefix)/")
    }

    private static func isInChannelFamily(host: String, account: ChatAccount) -> Bool {
        if let accountHost = account.url?.host?.lowercased(), hostMatches(host, suffix: accountHost) {
            return true
        }
        for suffix in account.template.allowedHostSuffixes where hostMatches(host, suffix: suffix) {
            return true
        }
        return false
    }

    private static func hostMatches(_ host: String, suffix: String) -> Bool {
        host == suffix || host.hasSuffix(".\(suffix)")
    }
}
