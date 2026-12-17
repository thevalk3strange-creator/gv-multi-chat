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
        "appleid.apple.com",
        "login.microsoftonline.com",
        "id.zalo.me",
        "oauth.zaloapp.com",
        "login.facebook.com",
        "m.facebook.com",
        "passport.larksuite.com",
        "accounts.larksuite.com",
        "passport.feishu.cn",
        "id.pancake.vn",
        "auth.pancake.vn"
    ]

    public static func route(
        url: URL,
        for account: ChatAccount,
        isNewWindow: Bool
    ) -> NavigationRoute {
        if url.absoluteString.lowercased() == "about:blank" {
            return isNewWindow ? .openPopup : .allowInApp
        }

        guard let scheme = url.scheme?.lowercased() else {
            return .block
        }

        if externalSchemes.contains(scheme) {
            return .openExternalBrowser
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

    private static func isAuthEndpoint(url: URL, host: String) -> Bool {
        if generalAuthHosts.contains(host) {
            return true
        }
        // Facebook OAuth & login paths used by Messenger / Pancake
        if host == "www.facebook.com" || host == "facebook.com" {
            let path = url.path.lowercased()
            if path.hasPrefix("/login") || path.contains("/dialog/oauth") || path.hasPrefix("/v") && path.contains("/dialog/oauth") {
                return true
            }
        }
        return false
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
