import Testing
import Foundation
@testable import GVMultiChatCore

@Suite("NavigationPolicyRouter")
struct NavigationPolicyRouterTests {
    @Test("Same host and subdomains stay in app for regular navigation")
    func sameHostAllowedInApp() {
        let account = ChatAccount(name: "Lark", template: .lark)
        let sameOrigin = URL(string: "https://hjpfp47tqaja.jp.larksuite.com/next/messenger/123")!
        let subdomain = URL(string: "https://open.larksuite.com/auth")!

        #expect(NavigationPolicyRouter.route(url: sameOrigin, for: account, isNewWindow: false) == .allowInApp)
        #expect(NavigationPolicyRouter.route(url: subdomain, for: account, isNewWindow: false) == .allowInApp)
    }

    @Test("OAuth and channel auth popups open inside controlled popup sheet")
    func oauthPopupsOpenInSheet() {
        let lark = ChatAccount(name: "Lark", template: .lark)
        let googleAuth = URL(string: "https://accounts.google.com/o/oauth2/v2/auth?client_id=abc")!
        let zaloAuth = URL(string: "https://id.zalo.me/account?continue=https://chat.zalo.me")!
        let fbAuth = URL(string: "https://www.facebook.com/login.php")!

        #expect(NavigationPolicyRouter.route(url: googleAuth, for: lark, isNewWindow: true) == .openPopup)
        #expect(NavigationPolicyRouter.route(url: zaloAuth, for: ChatAccount(name: "Zalo", template: .zalo), isNewWindow: true) == .openPopup)
        #expect(NavigationPolicyRouter.route(url: fbAuth, for: ChatAccount(name: "Messenger", template: .messenger), isNewWindow: true) == .openPopup)
    }

    @Test("External new-window links open in default browser")
    func externalLinksOpenInBrowser() {
        let zalo = ChatAccount(name: "Zalo", template: .zalo)
        let external = URL(string: "https://docs.google.com/document/d/123")!

        #expect(NavigationPolicyRouter.route(url: external, for: zalo, isNewWindow: true) == .openExternalBrowser)
    }

    @Test("Supports mailto/tel externally and blocks unsafe schemes")
    func schemeHandling() {
        let account = ChatAccount(name: "Pancake", template: .pancake)
        #expect(NavigationPolicyRouter.route(url: URL(string: "mailto:sales@example.com")!, for: account, isNewWindow: false) == .openExternalBrowser)
        #expect(NavigationPolicyRouter.route(url: URL(string: "tel:+84901234567")!, for: account, isNewWindow: false) == .openExternalBrowser)
        #expect(NavigationPolicyRouter.route(url: URL(string: "javascript:alert(1)")!, for: account, isNewWindow: false) == .block)
        #expect(NavigationPolicyRouter.route(url: URL(string: "file:///Users/test/secret")!, for: account, isNewWindow: false) == .block)
    }

    @Test("Popup sheets restrict navigation to auth and channel origins and reject about:blank redirects")
    func popupNavigationIsolation() {
        let zalo = ChatAccount(name: "Zalo", template: .zalo)
        let authURL = URL(string: "https://id.zalo.me/account")!
        let externalURL = URL(string: "https://untrusted.example.com/phish")!
        let blankURL = URL(string: "about:blank")!

        #expect(NavigationPolicyRouter.routeInPopup(url: blankURL, for: zalo) == .allowInApp)
        #expect(NavigationPolicyRouter.routeInPopup(url: authURL, for: zalo) == .allowInApp)
        #expect(NavigationPolicyRouter.routeInPopup(url: externalURL, for: zalo) == .openExternalBrowser)
    }

    @Test("Subframes allow safe embedded schemes and block background mailto auto-open")
    func subframeNavigationRules() {
        let zalo = ChatAccount(name: "Zalo", template: .zalo)
        #expect(NavigationPolicyRouter.route(url: URL(string: "about:srcdoc")!, for: zalo, isNewWindow: false, isMainFrame: false) == .allowInApp)
        #expect(NavigationPolicyRouter.route(url: URL(string: "blob:https://chat.zalo.me/123")!, for: zalo, isNewWindow: false, isMainFrame: false) == .allowInApp)
        #expect(NavigationPolicyRouter.route(url: URL(string: "data:text/html,hi")!, for: zalo, isNewWindow: false, isMainFrame: false) == .allowInApp)
        #expect(NavigationPolicyRouter.route(url: URL(string: "mailto:x@y.com")!, for: zalo, isNewWindow: false, isMainFrame: false) == .block)
    }

    @Test("Trusted channel origin rejects suffix spoofing")
    func trustedOriginChecks() {
        let zalo = ChatAccount(name: "Zalo", template: .zalo)
        #expect(NavigationPolicyRouter.isTrustedChannelOrigin(host: "chat.zalo.me", for: zalo))
        #expect(NavigationPolicyRouter.isTrustedChannelOrigin(host: "zalo.me", for: zalo))
        #expect(!NavigationPolicyRouter.isTrustedChannelOrigin(host: "evilzalo.me", for: zalo))
        #expect(!NavigationPolicyRouter.isTrustedChannelOrigin(host: nil, for: zalo))
    }

    @Test("Expanded social and work channels route OAuth popups and family links accurately")
    func expandedChannelRouting() {
        let messenger = ChatAccount(name: "Messenger", template: .messenger)
        let facebookCheckpoint = URL(string: "https://www.facebook.com/checkpoint/?next")!
        #expect(NavigationPolicyRouter.route(url: facebookCheckpoint, for: messenger, isNewWindow: false) == .allowInApp)
        #expect(NavigationPolicyRouter.route(url: facebookCheckpoint, for: messenger, isNewWindow: true) == .openPopup)

        let tiktokShop = ChatAccount(name: "TikTok Shop", template: .tiktokShop)
        #expect(NavigationPolicyRouter.route(url: URL(string: "https://seller-vn.tiktok.com/orders")!, for: tiktokShop, isNewWindow: true) == .openPopup)
        #expect(NavigationPolicyRouter.route(url: URL(string: "https://evil.example.com")!, for: tiktokShop, isNewWindow: true) == .openExternalBrowser)

        let telegram = ChatAccount(name: "Telegram", template: .telegram)
        #expect(NavigationPolicyRouter.route(url: URL(string: "https://oauth.telegram.org/auth")!, for: telegram, isNewWindow: true) == .openPopup)

        let shopee = ChatAccount(name: "Shopee", template: .shopeeSeller)
        #expect(NavigationPolicyRouter.route(url: URL(string: "https://accounts.shopee.vn/login")!, for: shopee, isNewWindow: true) == .openPopup)
    }

    @Test("TikTok and TikTok Shop Google OAuth flows stay in controlled popup while non-auth links open externally")
    func tiktokGoogleOAuthRouting() {
        let accounts = [
            ChatAccount(name: "TikTok", template: .tiktok),
            ChatAccount(name: "TikTok Shop", template: .tiktokShop),
            ChatAccount(name: "Lark", template: .lark),
            ChatAccount(name: "Pancake", template: .pancake),
            ChatAccount(name: "Facebook", template: .facebook),
            ChatAccount(name: "Gmail", template: .gmail),
            ChatAccount(name: "YouTube", template: .youtube)
        ]
        let oauthPopupURLs = [
            URL(string: "https://accounts.google.com/o/oauth2/v2/auth?client_id=123&redirect_uri=gis_transform")!,
            URL(string: "https://accounts.google.com/v3/signin/identifier?flowName=GeneralOAuthFlow")!,
            URL(string: "https://accounts.google.com/gsi/transform")!,
            URL(string: "https://accounts.youtube.com/accounts/SetSID")!,
            URL(string: "https://gds.google.com/web/chip")!,
            URL(string: "https://consent.google.com/m?continue=https://accounts.google.com")!,
            URL(string: "https://myaccount.google.com/signinoptions/two-step-verification")!,
            URL(string: "https://www.google.com/accounts/Logout")!,
            URL(string: "https://www.google.com/recaptcha/enterprise/anchor?k=abc")!
        ]

        for account in accounts {
            for url in oauthPopupURLs {
                #expect(NavigationPolicyRouter.route(url: url, for: account, isNewWindow: true) == .openPopup)
                #expect(NavigationPolicyRouter.routeInPopup(url: url, for: account, isMainFrame: true) == .allowInApp)
            }

            // External Google help/docs/search links inside popup must still leave the app
            let helpURL = URL(string: "https://support.google.com/accounts/answer/123")!
            let privacyURL = URL(string: "https://policies.google.com/privacy")!
            let searchURL = URL(string: "https://www.google.com/search?q=tiktok")!
            let nonAuthAccountsSibling = URL(string: "https://www.google.com/accounts-help")!
            #expect(NavigationPolicyRouter.routeInPopup(url: helpURL, for: account, isMainFrame: true) == .openExternalBrowser)
            #expect(NavigationPolicyRouter.routeInPopup(url: privacyURL, for: account, isMainFrame: true) == .openExternalBrowser)
            #expect(NavigationPolicyRouter.routeInPopup(url: searchURL, for: account, isMainFrame: true) == .openExternalBrowser)
            #expect(NavigationPolicyRouter.routeInPopup(url: nonAuthAccountsSibling, for: account, isMainFrame: true) == .openExternalBrowser)
        }
    }

    @Test("TikTok passport and OAuth callback endpoints route cleanly across TikTok, TikTok Shop, and Custom")
    func tiktokPassportAndCallbackRouting() {
        let tiktok = ChatAccount(name: "TikTok", template: .tiktok)
        let shop = ChatAccount(name: "TikTok Shop", template: .tiktokShop)
        let custom = ChatAccount(name: "Custom TikTok", template: .custom, urlString: "https://www.tiktok.com")

        let tiktokAuthURLs = [
            URL(string: "https://auth.tiktok.com/v2/auth/authorize")!,
            URL(string: "https://passport.tiktok.com/login")!,
            URL(string: "https://www.tiktok.com/passport/web/auth/login/")!,
            URL(string: "https://passport-va.tiktokv.com/passport/web/login/")!,
            URL(string: "https://seller-vn.tiktok.com/account/oauth/google")!
        ]

        for account in [tiktok, shop, custom] {
            for url in tiktokAuthURLs {
                #expect(NavigationPolicyRouter.route(url: url, for: account, isNewWindow: true) == .openPopup)
                #expect(NavigationPolicyRouter.routeInPopup(url: url, for: account, isMainFrame: true) == .allowInApp)
            }
        }
    }

    @Test("SoundCloud supports native, Google, Apple, and Facebook OAuth popups while escaping external links")
    func soundcloudOAuthAndNavigationRouting() {
        let soundcloud = ChatAccount(name: "SoundCloud", template: .soundcloud)
        let authURLs = [
            URL(string: "https://secure.soundcloud.com/connect")!,
            URL(string: "https://soundcloud.com/signin")!,
            URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!,
            URL(string: "https://appleid.apple.com/auth/authorize")!,
            URL(string: "https://idmsa.apple.com/appleauth/auth/signin")!,
            URL(string: "https://www.facebook.com/v18.0/dialog/oauth")!
        ]

        for url in authURLs {
            #expect(NavigationPolicyRouter.route(url: url, for: soundcloud, isNewWindow: true) == .openPopup)
            #expect(NavigationPolicyRouter.routeInPopup(url: url, for: soundcloud, isMainFrame: true) == .allowInApp)
        }

        let external = URL(string: "https://bandcamp.example.com/merch")!
        #expect(NavigationPolicyRouter.route(url: external, for: soundcloud, isNewWindow: true) == .openExternalBrowser)
        #expect(NavigationPolicyRouter.routeInPopup(url: external, for: soundcloud, isMainFrame: true) == .openExternalBrowser)
    }

    @Test("YouTube Music allows YouTube/Google OAuth flows and media family while sending unrelated links externally")
    func youtubeMusicOAuthAndNavigationRouting() {
        let ytm = ChatAccount(name: "YouTube Music", template: .youtubeMusic)
        let inFamilyAndAuthURLs = [
            URL(string: "https://music.youtube.com/watch?v=dQw4w9WgXcQ")!,
            URL(string: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")!,
            URL(string: "https://youtu.be/dQw4w9WgXcQ")!,
            URL(string: "https://rr1---sn-abc.googlevideo.com/videoplayback?id=1")!,
            URL(string: "https://accounts.google.com/o/oauth2/v2/auth?client_id=ytm")!,
            URL(string: "https://accounts.youtube.com/accounts/SetSID")!,
            URL(string: "https://consent.youtube.com/m?continue=https://music.youtube.com")!
        ]

        for url in inFamilyAndAuthURLs {
            #expect(NavigationPolicyRouter.route(url: url, for: ytm, isNewWindow: false) == .allowInApp)
            #expect(NavigationPolicyRouter.route(url: url, for: ytm, isNewWindow: true) == .openPopup)
            #expect(NavigationPolicyRouter.routeInPopup(url: url, for: ytm, isMainFrame: true) == .allowInApp)
        }

        let external = URL(string: "https://open.spotify.com/track/123")!
        #expect(NavigationPolicyRouter.route(url: external, for: ytm, isNewWindow: true) == .openExternalBrowser)
        #expect(NavigationPolicyRouter.routeInPopup(url: external, for: ytm, isMainFrame: true) == .openExternalBrowser)
    }

    @Test("Instagram direct sign-in and Log in with Facebook OIDC/Meta Accounts Center stay in-app and in popups while marketing links open externally")
    func instagramAndFacebookOIDCRouting() {
        let instagram = ChatAccount(name: "Instagram", template: .instagram)
        let threads = ChatAccount(name: "Threads", template: .threads)
        let metaBusiness = ChatAccount(name: "Meta Business", template: .metaBusiness)
        let customIG = ChatAccount(name: "Custom IG", template: .custom, urlString: "https://www.instagram.com")

        let metaAuthURLs = [
            URL(string: "https://www.instagram.com/accounts/login/")!,
            URL(string: "https://www.instagram.com/accounts/login/two_factor?next=%2F")!,
            URL(string: "https://www.instagram.com/accounts/login/two_step_verification?flow=two_factor_login")!,
            URL(string: "https://www.instagram.com/accounts/send_two_factor_login_sms/")!,
            URL(string: "https://www.instagram.com/accounts/confirm_phone/")!,
            URL(string: "https://www.instagram.com/accounts/signupviafb/?code=abc&state=xyz")!,
            URL(string: "https://www.instagram.com/fxcal/disclosure/?next=%2F")!,
            URL(string: "https://www.instagram.com/challenge/123/")!,
            URL(string: "https://www.instagram.com/checkpoint/123/")!,
            URL(string: "https://www.instagram.com/auth_platform/codeentry/")!,
            URL(string: "https://www.instagram.com/accounts/suspended/")!,
            URL(string: "https://www.instagram.com/verify/")!,
            URL(string: "https://www.instagram.com/security_code/")!,
            URL(string: "https://www.instagram.com/consent/")!,
            URL(string: "https://www.instagram.com/two_factor/")!,
            URL(string: "https://accounts.instagram.com/accounts/login/")!,
            URL(string: "https://accountscenter.instagram.com/profiles/")!,
            URL(string: "https://www.facebook.com/oidc/?app_id=124024574287414&redirect_uri=https%3A%2F%2Fwww.instagram.com%2Faccounts%2Fsignupviafb%2F")!,
            URL(string: "https://www.facebook.com/login.php?next=https%3A%2F%2Fwww.facebook.com%2Foidc%2F")!,
            URL(string: "https://www.facebook.com/v21.0/dialog/oauth?client_id=124024574287414")!,
            URL(string: "https://www.facebook.com/two_step_verification/authentication/")!,
            URL(string: "https://www.facebook.com/checkpoint/?next")!,
            URL(string: "https://www.facebook.com/privacy/consent/?flow=ig")!,
            URL(string: "https://web.facebook.com/login.php")!,
            URL(string: "https://m.facebook.com/login.php")!,
            URL(string: "https://accountscenter.facebook.com/")!,
            URL(string: "https://auth.meta.com/login/")!,
            URL(string: "https://accountscenter.meta.com/profiles/")!,
            URL(string: "https://www.meta.com/login/")!,
            URL(string: "https://www.fbsbx.com/captcha/recaptcha/iframe/")!,
            URL(string: "https://connect.facebook.net/en_US/sdk.js")!
        ]

        for account in [instagram, threads, metaBusiness, customIG] {
            for url in metaAuthURLs {
                #expect(NavigationPolicyRouter.route(url: url, for: account, isNewWindow: false) == .allowInApp)
                #expect(NavigationPolicyRouter.route(url: url, for: account, isNewWindow: true) == .openPopup)
                #expect(NavigationPolicyRouter.routeInPopup(url: url, for: account, isMainFrame: true) == .allowInApp)
            }

            // Non-auth Meta marketing/external links must still open in external browser
            let aboutMeta = URL(string: "https://about.meta.com/")!
            let storeMeta = URL(string: "https://store.meta.com/")!
            let metaAI = URL(string: "https://www.meta.ai/")!
            let unrelated = URL(string: "https://evil.example.com/phish")!
            #expect(NavigationPolicyRouter.route(url: aboutMeta, for: account, isNewWindow: true) == .openExternalBrowser)
            #expect(NavigationPolicyRouter.routeInPopup(url: aboutMeta, for: account, isMainFrame: true) == .openExternalBrowser)
            #expect(NavigationPolicyRouter.route(url: storeMeta, for: account, isNewWindow: true) == .openExternalBrowser)
            #expect(NavigationPolicyRouter.routeInPopup(url: storeMeta, for: account, isMainFrame: true) == .openExternalBrowser)
            #expect(NavigationPolicyRouter.route(url: metaAI, for: account, isNewWindow: true) == .openExternalBrowser)
            #expect(NavigationPolicyRouter.routeInPopup(url: unrelated, for: account, isMainFrame: true) == .openExternalBrowser)
            #expect(!NavigationPolicyRouter.isTrustedChannelOrigin(host: "about.meta.com", for: account))
            #expect(!NavigationPolicyRouter.isTrustedChannelOrigin(host: "store.meta.com", for: account))
        }
        #expect(NavigationPolicyRouter.isTrustedChannelOrigin(host: "auth.meta.com", for: instagram))
        #expect(NavigationPolicyRouter.isTrustedChannelOrigin(host: "accountscenter.meta.com", for: instagram))
        #expect(NavigationPolicyRouter.isAuthURL(URL(string: "https://www.meta.com/login/")!))
        #expect(NavigationPolicyRouter.isAuthURL(URL(string: "https://www.instagram.com/security_code/")!))
        #expect(!NavigationPolicyRouter.isAuthURL(URL(string: "https://about.meta.com/login/")!))
    }

    @Test("Popup dismiss reload helper refreshes stuck login tabs without disturbing active chat pages")
    func popupDismissParentSyncPolicy() {
        let instagram = ChatAccount(name: "Instagram", template: .instagram)

        // Parent stuck on Instagram login or Facebook OIDC -> should reload after auth popup closes
        #expect(
            NavigationPolicyRouter.shouldReloadParentAfterPopupDismiss(
                parentURL: URL(string: "https://www.instagram.com/accounts/login/")!,
                popupVisitedAuthFlow: true,
                popupLastURL: URL(string: "https://www.instagram.com/")!,
                for: instagram
            )
        )
        #expect(
            NavigationPolicyRouter.shouldReloadParentAfterPopupDismiss(
                parentURL: URL(string: "https://www.facebook.com/oidc/?app_id=124024574287414")!,
                popupVisitedAuthFlow: true,
                popupLastURL: URL(string: "https://www.instagram.com/")!,
                for: instagram
            )
        )
        #expect(
            NavigationPolicyRouter.shouldReloadParentAfterPopupDismiss(
                parentURL: URL(string: "https://www.instagram.com/")!,
                popupVisitedAuthFlow: true,
                popupLastURL: URL(string: "https://www.instagram.com/accounts/signupviafb/?code=123")!,
                for: instagram
            )
        )

        // Active DM inbox or non-auth popup -> must NOT reload parent
        #expect(
            !NavigationPolicyRouter.shouldReloadParentAfterPopupDismiss(
                parentURL: URL(string: "https://www.instagram.com/direct/inbox/")!,
                popupVisitedAuthFlow: true,
                popupLastURL: URL(string: "https://www.instagram.com/")!,
                for: instagram
            )
        )
        #expect(
            !NavigationPolicyRouter.shouldReloadParentAfterPopupDismiss(
                parentURL: URL(string: "https://www.instagram.com/")!,
                popupVisitedAuthFlow: false,
                popupLastURL: URL(string: "https://www.instagram.com/p/abc123/")!,
                for: instagram
            )
        )
    }

    @Test("Muse routes Meta/Muse AYMH and OAuth flows in-app while isolating untrusted and marketing links")
    func museAuthAYMHAndIsolationRouting() {
        let muse = ChatAccount(name: "Muse", template: .muse)
        let inFamilyAndAuthURLs = [
            URL(string: "https://muse.ai/")!,
            URL(string: "https://muse.ai/chat")!,
            URL(string: "https://agent.meta.ai/")!,
            URL(string: "https://auth.muse.ai/aymh/?origin=https%3A%2F%2Fmuse.ai")!,
            URL(string: "https://www.facebook.com/aymh/redirect-cycle/?t=6")!,
            URL(string: "https://www.instagram.com/aymh/redirect-cycle/?t=6")!,
            URL(string: "https://auth.meta.com/aymh/redirect-cycle/?t=6")!,
            URL(string: "https://accountscenter.meta.com/profiles/")!,
            URL(string: "https://www.facebook.com/login.php")!,
            URL(string: "https://muse.ai/login")!,
            URL(string: "https://muse.ai/two_factor")!
        ]

        for url in inFamilyAndAuthURLs {
            #expect(NavigationPolicyRouter.route(url: url, for: muse, isNewWindow: false) == .allowInApp)
            #expect(NavigationPolicyRouter.route(url: url, for: muse, isNewWindow: true) == .openPopup)
            #expect(NavigationPolicyRouter.routeInPopup(url: url, for: muse, isMainFrame: true) == .allowInApp)
        }

        // Auth URL detection protects login/AYMH cycles from main-world JS injection and idle sleep
        #expect(NavigationPolicyRouter.isAuthURL(URL(string: "https://auth.muse.ai/aymh/?origin=https%3A%2F%2Fmuse.ai")!))
        #expect(NavigationPolicyRouter.isAuthURL(URL(string: "https://www.facebook.com/aymh/redirect-cycle/?t=6")!))
        #expect(NavigationPolicyRouter.isAuthURL(URL(string: "https://www.instagram.com/aymh/redirect-cycle/?t=6")!))
        #expect(NavigationPolicyRouter.isAuthURL(URL(string: "https://auth.meta.com/aymh/redirect-cycle/?t=6")!))
        #expect(NavigationPolicyRouter.isAuthURL(URL(string: "https://muse.ai/login")!))
        #expect(!NavigationPolicyRouter.isAuthURL(URL(string: "https://muse.ai/chat")!))

        // Popup dismiss refreshes root Muse landing page after OAuth without disturbing /chat
        #expect(
            NavigationPolicyRouter.shouldReloadParentAfterPopupDismiss(
                parentURL: URL(string: "https://muse.ai/")!,
                popupVisitedAuthFlow: true,
                popupLastURL: URL(string: "https://muse.ai/chat")!,
                for: muse
            )
        )
        #expect(
            !NavigationPolicyRouter.shouldReloadParentAfterPopupDismiss(
                parentURL: URL(string: "https://muse.ai/chat")!,
                popupVisitedAuthFlow: true,
                popupLastURL: URL(string: "https://muse.ai/chat")!,
                for: muse
            )
        )

        // External, marketing, and untrusted user-content preview origins must escape to external browser
        let externalURLs = [
            URL(string: "https://about.meta.com/")!,
            URL(string: "https://store.meta.com/")!,
            URL(string: "https://evil.example.com/phish")!,
            URL(string: "https://sandbox.s.metaaiusercontent.com/preview")!
        ]
        for url in externalURLs {
            #expect(NavigationPolicyRouter.route(url: url, for: muse, isNewWindow: true) == .openExternalBrowser)
            #expect(NavigationPolicyRouter.routeInPopup(url: url, for: muse, isMainFrame: true) == .openExternalBrowser)
            #expect(!NavigationPolicyRouter.isTrustedChannelOrigin(host: url.host, for: muse))
        }
    }
}
