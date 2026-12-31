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
        "mbasic.facebook.com",
        "web.facebook.com",
        "accountscenter.facebook.com",
        "accounts.instagram.com",
        "accountscenter.instagram.com",
        "auth.meta.com",
        "accounts.meta.com",
        "login.meta.com",
        "accountscenter.meta.com",
        "auth.muse.ai",
        "www.fbsbx.com",
        "fbsbx.com",
        "connect.facebook.net",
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

    /// Marketing/corporate subdomains excluded from channel-family suffix matching (e.g., `meta.com`)
    /// so promotional links still open in the user's default external browser.
    private static let nonAppMarketingHosts: Set<String> = [
        "about.meta.com",
        "store.meta.com"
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

    public static func isAuthURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              safeWebSchemes.contains(scheme),
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            return false
        }
        return isAuthEndpoint(url: url, host: host)
    }

    /// Determines whether the parent WebView should reload/return to its channel URL after an OAuth popup closes
    /// (e.g., when COOP severed `window.opener` or Meta OIDC finished inside the popup sheet).
    public static func shouldReloadParentAfterPopupDismiss(
        parentURL: URL?,
        popupVisitedAuthFlow: Bool,
        popupLastURL: URL?,
        for account: ChatAccount
    ) -> Bool {
        guard popupVisitedAuthFlow, let parentURL else { return false }
        if isAuthURL(parentURL) {
            return true
        }
        guard let parentHost = parentURL.host?.lowercased(), !parentHost.isEmpty else {
            return false
        }
        let parentPath = parentURL.path.lowercased()
        let isRootEntryPath = parentPath.isEmpty || parentPath == "/"
        let isMetaOrSocialRootEntry = isRootEntryPath && (
            hostMatches(parentHost, suffix: "instagram.com")
                || hostMatches(parentHost, suffix: "facebook.com")
                || hostMatches(parentHost, suffix: "threads.net")
                || hostMatches(parentHost, suffix: "threads.com")
                || hostMatches(parentHost, suffix: "muse.ai")
                || hostMatches(parentHost, suffix: "tiktok.com")
        )
        guard isMetaOrSocialRootEntry else { return false }
        if let popupHost = popupLastURL?.host?.lowercased(),
           isInChannelFamily(host: popupHost, account: account) {
            return true
        }
        return false
    }

    private static func isAuthEndpoint(url: URL, host: String) -> Bool {
        if generalAuthHosts.contains(host) || hostMatches(host, suffix: "fbsbx.com") {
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
        // Facebook OAuth, OIDC, login, 2FA, checkpoint, consent, and FXCAL paths
        // used by Instagram ("Log in with Facebook"), Messenger, Threads, Pancake, SoundCloud, and Meta Business.
        if host == "www.facebook.com" || host == "facebook.com" || host == "l.facebook.com" {
            if pathHasSegmentPrefix(path, "/login")
                || path == "/login.php"
                || pathHasSegmentPrefix(path, "/aymh")
                || pathHasSegmentPrefix(path, "/oidc")
                || pathHasSegmentPrefix(path, "/oauth")
                || pathHasSegmentPrefix(path, "/checkpoint")
                || pathHasSegmentPrefix(path, "/two_step_verification")
                || pathHasSegmentPrefix(path, "/two_factor")
                || pathHasSegmentPrefix(path, "/auth_platform")
                || pathHasSegmentPrefix(path, "/privacy/consent")
                || pathHasSegmentPrefix(path, "/fxcal")
                || path == "/confirmemail.php"
                || pathHasSegmentPrefix(path, "/recover")
                || path.contains("/dialog/oauth") {
                return true
            }
        }
        // Instagram login, Facebook OIDC callback (signupviafb), FXCAL, challenge, checkpoint, and 2FA/SMS paths.
        if hostMatches(host, suffix: "instagram.com") {
            if pathHasSegmentPrefix(path, "/accounts/login")
                || pathHasSegmentPrefix(path, "/aymh")
                || pathHasSegmentPrefix(path, "/accounts/signupviafb")
                || pathHasSegmentPrefix(path, "/accounts/fbsignup")
                || pathHasSegmentPrefix(path, "/accounts/emailsignup")
                || pathHasSegmentPrefix(path, "/accounts/onetap")
                || pathHasSegmentPrefix(path, "/accounts/profile_selection")
                || pathHasSegmentPrefix(path, "/accounts/password")
                || pathHasSegmentPrefix(path, "/accounts/confirm_phone")
                || pathHasSegmentPrefix(path, "/accounts/confirm_email")
                || pathHasSegmentPrefix(path, "/accounts/send_two_factor_login_sms")
                || pathHasSegmentPrefix(path, "/accounts/suspended")
                || pathHasSegmentPrefix(path, "/accounts/access_tool")
                || pathHasSegmentPrefix(path, "/accounts/disambiguation")
                || pathHasSegmentPrefix(path, "/auth_platform")
                || pathHasSegmentPrefix(path, "/fxcal")
                || pathHasSegmentPrefix(path, "/challenge")
                || pathHasSegmentPrefix(path, "/checkpoint")
                || pathHasSegmentPrefix(path, "/consent")
                || pathHasSegmentPrefix(path, "/verify")
                || pathHasSegmentPrefix(path, "/security_code")
                || pathHasSegmentPrefix(path, "/two_factor")
                || pathHasSegmentPrefix(path, "/two_step_verification")
                || pathHasSegmentPrefix(path, "/oidc")
                || pathHasSegmentPrefix(path, "/oauth") {
                return true
            }
        }
        // Meta auth / SSO / 2FA / checkpoint paths on meta.com subdomains (excluding marketing hosts).
        if hostMatches(host, suffix: "meta.com"), !nonAppMarketingHosts.contains(host) {
            if pathHasSegmentPrefix(path, "/auth")
                || pathHasSegmentPrefix(path, "/aymh")
                || pathHasSegmentPrefix(path, "/login")
                || pathHasSegmentPrefix(path, "/accounts")
                || pathHasSegmentPrefix(path, "/oidc")
                || pathHasSegmentPrefix(path, "/oauth")
                || pathHasSegmentPrefix(path, "/two_factor")
                || pathHasSegmentPrefix(path, "/two_step_verification")
                || pathHasSegmentPrefix(path, "/checkpoint")
                || pathHasSegmentPrefix(path, "/challenge")
                || pathHasSegmentPrefix(path, "/consent")
                || pathHasSegmentPrefix(path, "/verify") {
                return true
            }
        }
        // Muse (Meta Personal AI Agent) auth, AYMH redirect cycle, OAuth/OIDC, 2FA, and checkpoint paths.
        if hostMatches(host, suffix: "muse.ai") {
            if pathHasSegmentPrefix(path, "/aymh")
                || pathHasSegmentPrefix(path, "/login")
                || pathHasSegmentPrefix(path, "/auth")
                || pathHasSegmentPrefix(path, "/oauth")
                || pathHasSegmentPrefix(path, "/oidc")
                || pathHasSegmentPrefix(path, "/two_factor")
                || pathHasSegmentPrefix(path, "/two_step_verification")
                || pathHasSegmentPrefix(path, "/checkpoint")
                || pathHasSegmentPrefix(path, "/challenge")
                || pathHasSegmentPrefix(path, "/consent")
                || pathHasSegmentPrefix(path, "/verify") {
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
        if nonAppMarketingHosts.contains(host) {
            return false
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
