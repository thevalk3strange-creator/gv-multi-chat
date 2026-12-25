import Foundation
import JavaScriptCore
import Testing
@testable import GVMultiChatCore

@Suite("BackgroundMediaPolicy")
struct BackgroundMediaPolicyTests {
    @Test("Auto-Pause Inactive Media defaults to enabled and persists in UserDefaults")
    func autoPauseDefaultAndPersistence() throws {
        let suiteName = "com.gv.multichat.tests.media.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(BackgroundMediaPolicy.loadAutoPauseEnabled(from: defaults) == true)

        BackgroundMediaPolicy.saveAutoPauseEnabled(false, to: defaults)
        #expect(BackgroundMediaPolicy.loadAutoPauseEnabled(from: defaults) == false)

        BackgroundMediaPolicy.saveAutoPauseEnabled(true, to: defaults)
        #expect(BackgroundMediaPolicy.loadAutoPauseEnabled(from: defaults) == true)
    }

    @Test("Policy pauses inactive tabs, respects Allow Background Audio, global toggle, and window minimization")
    func pauseDecisionMatrix() {
        let youtube = ChatAccount(name: "YouTube", template: .youtube, allowBackgroundAudio: false)
        let soundcloudBg = ChatAccount(name: "SoundCloud", template: .soundcloud, allowBackgroundAudio: true)
        let zalo = ChatAccount(name: "Zalo", template: .zalo, allowBackgroundAudio: false)

        // Active tab does not pause when window is visible
        #expect(!BackgroundMediaPolicy.shouldPauseMedia(
            for: youtube,
            activeAccountID: youtube.id,
            autoPauseInactiveMedia: true
        ))

        // Inactive tab without allowBackgroundAudio pauses when global auto-pause is ON
        #expect(BackgroundMediaPolicy.shouldPauseMedia(
            for: youtube,
            activeAccountID: zalo.id,
            autoPauseInactiveMedia: true
        ))

        // Inactive tab WITH allowBackgroundAudio stays playing (SoundCloud background listening)
        #expect(!BackgroundMediaPolicy.shouldPauseMedia(
            for: soundcloudBg,
            activeAccountID: zalo.id,
            autoPauseInactiveMedia: true
        ))

        // Global toggle OFF disables auto-pause for all tabs
        #expect(!BackgroundMediaPolicy.shouldPauseMedia(
            for: youtube,
            activeAccountID: zalo.id,
            autoPauseInactiveMedia: false
        ))

        // Minimized/hidden window pauses active tab unless allowBackgroundAudio is enabled
        #expect(BackgroundMediaPolicy.shouldPauseMedia(
            for: youtube,
            activeAccountID: youtube.id,
            autoPauseInactiveMedia: true,
            isWindowHiddenOrMiniaturized: true
        ))
        #expect(!BackgroundMediaPolicy.shouldPauseMedia(
            for: soundcloudBg,
            activeAccountID: soundcloudBg.id,
            autoPauseInactiveMedia: true,
            isWindowHiddenOrMiniaturized: true
        ))
    }

    @Test("Sidebar tooltip notes Background Audio override")
    func sidebarTooltipIncludesBackgroundAudioFlag() {
        let sc = ChatAccount(name: "SoundCloud", template: .soundcloud, allowBackgroundAudio: true)
        let tooltip = SidebarLayoutHelper.tooltip(for: sc, oneBasedShortcutIndex: 6, unreadCount: 0)
        #expect(tooltip.contains("[Background Audio]"))
    }

    @Test("Injected JS media controller pauses video/audio/shadowDOM/AudioContext, blocks background play, and stays paused on return")
    func injectedJsMediaControllerLifecycle() throws {
        let ctx = try #require(JSContext())
        var jsException: String?
        ctx.exceptionHandler = { _, exception in
            jsException = exception?.toString()
        }

        // Minimal browser harness with HTMLMediaElement, Shadow DOM, AudioContext, and timers
        ctx.evaluateScript("""
        var window = this;
        window.top = window;
        window.frames = [];
        var navigator = {};
        window.webkit = { messageHandlers: { gvMultiChatBridge: { postMessage: function() {} } } };
        window.addEventListener = function() {};
        window.removeEventListener = function() {};
        function setTimeout(fn) { return 1; }
        function setInterval(fn) { return 1; }
        function DOMException(msg, name) { this.message = msg; this.name = name; }

        function HTMLMediaElement() {
          this.paused = true;
          this.playCalls = 0;
          this.pauseCalls = 0;
        }
        HTMLMediaElement.prototype.play = function() {
          this.paused = false;
          this.playCalls += 1;
          return Promise.resolve();
        };
        HTMLMediaElement.prototype.pause = function() {
          this.paused = true;
          this.pauseCalls += 1;
        };

        var AudioContext = class AudioContext {
          constructor() {
            this.state = 'running';
            this.suspendCalls = 0;
            this.resumeCalls = 0;
          }
          suspend() {
            this.state = 'suspended';
            this.suspendCalls += 1;
            return Promise.resolve();
          }
          resume() {
            this.state = 'running';
            this.resumeCalls += 1;
            return Promise.resolve();
          }
        };
        window.AudioContext = AudioContext;

        var mainVideo = new HTMLMediaElement();
        var shadowAudio = new HTMLMediaElement();
        var shadowHost = {
          shadowRoot: {
            querySelectorAll: function(sel) {
              if (sel === 'video, audio') return [shadowAudio];
              return [];
            }
          }
        };
        var document = {
          readyState: 'complete',
          title: 'YouTube',
          querySelector: function() { return null; },
          querySelectorAll: function(sel) {
            if (sel === 'video, audio') return [mainVideo];
            if (sel === '*') return [shadowHost];
            return [];
          }
        };
        """)

        // Inject the production bridge script for YouTube
        ctx.evaluateScript(WebViewScripts.bridgeScript(for: .youtube))
        #expect(jsException == nil)

        // Start playback on video, shadow audio, a detached new Audio() (not in DOM, like SoundCloud), and Web Audio context
        ctx.evaluateScript("""
        var audioCtx = new AudioContext();
        var detachedAudio = new HTMLMediaElement();
        mainVideo.play();
        shadowAudio.play();
        detachedAudio.play();
        """)
        #expect(ctx.evaluateScript("mainVideo.paused").toBool() == false)
        #expect(ctx.evaluateScript("shadowAudio.paused").toBool() == false)
        #expect(ctx.evaluateScript("detachedAudio.paused").toBool() == false)
        #expect(ctx.evaluateScript("audioCtx.state").toString() == "running")

        // Switch away -> pause background media (including detached Audio)
        let pauseResult = ctx.evaluateScript(BackgroundMediaPolicy.setPausedScript(paused: true))
        #expect(jsException == nil)
        #expect(pauseResult?.forProperty("paused").toBool() == true)
        #expect(pauseResult?.forProperty("pausedCount").toInt32() == 3)
        #expect(pauseResult?.forProperty("suspendedContextsCount").toInt32() == 1)
        #expect(ctx.evaluateScript("mainVideo.paused").toBool() == true)
        #expect(ctx.evaluateScript("shadowAudio.paused").toBool() == true)
        #expect(ctx.evaluateScript("detachedAudio.paused").toBool() == true)
        #expect(ctx.evaluateScript("audioCtx.state").toString() == "suspended")

        // Attempt background autoplay while inactive -> must stay paused & AudioContext stays suspended
        ctx.evaluateScript("""
        var bgPlayRejected = false;
        mainVideo.play().catch(function(e) { bgPlayRejected = (e && e.name === 'NotAllowedError'); });
        audioCtx.resume();
        """)
        #expect(ctx.evaluateScript("mainVideo.paused").toBool() == true)
        #expect(ctx.evaluateScript("audioCtx.state").toString() == "suspended")

        // Switch back -> unblock without auto-resuming video/audio
        let unpauseResult = ctx.evaluateScript(BackgroundMediaPolicy.setPausedScript(paused: false))
        #expect(unpauseResult?.forProperty("paused").toBool() == false)
        #expect(ctx.evaluateScript("mainVideo.paused").toBool() == true)
        #expect(ctx.evaluateScript("shadowAudio.paused").toBool() == true)

        // Explicit user play after returning works and wakes suspended AudioContext
        ctx.evaluateScript("mainVideo.play();")
        #expect(ctx.evaluateScript("mainVideo.paused").toBool() == false)
        #expect(ctx.evaluateScript("audioCtx.state").toString() == "running")
    }

    @Test("Chat channels keep DOM unread/notification bridge active while background media is paused")
    func chatBridgeUnaffectedByBackgroundMediaPause() throws {
        let ctx = try #require(JSContext())
        var jsException: String?
        ctx.exceptionHandler = { _, exception in
            jsException = exception?.toString()
        }

        ctx.evaluateScript("""
        var window = this;
        window.top = window;
        window.frames = [];
        var navigator = {};
        var postedMessages = [];
        window.webkit = {
          messageHandlers: {
            gvMultiChatBridge: {
              postMessage: function(payload) { postedMessages.push(payload); }
            }
          }
        };
        window.addEventListener = function() {};
        window.removeEventListener = function() {};
        function setTimeout(fn) { return 1; }
        function setInterval(fn) { return 1; }
        var document = {
          readyState: 'complete',
          title: 'Zalo',
          querySelector: function() { return null; },
          querySelectorAll: function() { return []; }
        };
        """)

        ctx.evaluateScript(WebViewScripts.bridgeScript(for: .zalo))
        #expect(jsException == nil)

        // Pause background media on Zalo tab
        _ = ctx.evaluateScript(BackgroundMediaPolicy.setPausedScript(paused: true))
        #expect(ctx.evaluateScript("window.__gvMediaBackgroundPaused").toBool() == true)

        // Fire a Web Notification while background media is paused -> MUST still bridge to native!
        ctx.evaluateScript("new Notification('Nguyễn Văn A', { body: 'Alo shop ơi còn hàng không?' });")
        let notifCount = ctx.evaluateScript("postedMessages.filter(function(m) { return m.type === 'notification'; }).length").toInt32()
        let notifTitle = ctx.evaluateScript("postedMessages.filter(function(m) { return m.type === 'notification'; })[0].title").toString()
        #expect(notifCount == 1)
        #expect(notifTitle == "Nguyễn Văn A")
    }

    @Test("BackgroundMediaPolicy.setPausedScript never leaks window.__gvMediaBackgroundPaused on Instagram/Meta auth pages")
    func setPausedScriptDoesNotLeakOnAuthPages() throws {
        let authContexts: [(url: String, host: String, path: String, cookie: String)] = [
            ("https://www.instagram.com/", "www.instagram.com", "/", "csrftoken=abc; mid=xyz"),
            ("https://www.instagram.com/accounts/login/", "www.instagram.com", "/accounts/login/", "csrftoken=abc"),
            ("https://www.instagram.com/accounts/login/two_factor", "www.instagram.com", "/accounts/login/two_factor", "ds_user_id=999"),
            ("https://www.instagram.com/auth_platform/codeentry/", "www.instagram.com", "/auth_platform/codeentry/", "ds_user_id=999"),
            ("https://auth.meta.com/login/", "auth.meta.com", "/login/", ""),
            ("https://www.fbsbx.com/captcha/", "www.fbsbx.com", "/captcha/", "")
        ]

        for auth in authContexts {
            for paused in [false, true] {
                let ctx = try #require(JSContext())
                var jsException: String?
                ctx.exceptionHandler = { _, exception in
                    jsException = exception?.toString()
                }
                ctx.evaluateScript("""
                var window = this;
                window.top = window;
                window.opener = null;
                window.location = {
                  href: \(QuickReplyScriptBuilder.jsStringLiteral(auth.url)),
                  protocol: 'https:',
                  hostname: \(QuickReplyScriptBuilder.jsStringLiteral(auth.host)),
                  pathname: \(QuickReplyScriptBuilder.jsStringLiteral(auth.path))
                };
                var document = {
                  cookie: \(QuickReplyScriptBuilder.jsStringLiteral(auth.cookie)),
                  querySelectorAll: function() { return []; }
                };
                """)
                _ = ctx.evaluateScript(BackgroundMediaPolicy.setPausedScript(paused: paused))
                _ = ctx.evaluateScript(BackgroundMediaPolicy.setKeepPageVisibleScript(keepVisible: paused))
                #expect(jsException == nil)
                let leakedPaused = ctx.evaluateScript("'__gvMediaBackgroundPaused' in window").toBool()
                let leakedVisible = ctx.evaluateScript("'__gvKeepPageVisible' in window").toBool()
                #expect(leakedPaused == false, "Expected no __gvMediaBackgroundPaused leak on \(auth.url) (paused=\(paused))")
                #expect(leakedVisible == false, "Expected no __gvKeepPageVisible leak on \(auth.url) (keepVisible=\(paused))")
            }
        }
    }

    @Test("SoundCloud accounts never pause when switching tabs or minimizing, including legacy and custom SoundCloud tabs")
    func soundCloudAlwaysContinuesPlayingInBackground() {
        let zalo = ChatAccount(name: "Zalo", template: .zalo, allowBackgroundAudio: false)
        let youtube = ChatAccount(name: "YouTube", template: .youtube, allowBackgroundAudio: false)
        let legacySoundCloud = ChatAccount(name: "SoundCloud Legacy", template: .soundcloud, allowBackgroundAudio: false)
        let customSoundCloud = ChatAccount(
            name: "My SoundCloud",
            template: .custom,
            urlString: "https://m.soundcloud.com/discover",
            allowBackgroundAudio: false
        )
        let customNavigated = ChatAccount(
            name: "Web Tab",
            template: .custom,
            urlString: "https://example.com",
            allowBackgroundAudio: false
        )

        #expect(BackgroundMediaPolicy.isSoundCloudHost("soundcloud.com"))
        #expect(BackgroundMediaPolicy.isSoundCloudHost("m.soundcloud.com"))
        #expect(BackgroundMediaPolicy.isSoundCloudHost("ON.SOUNDCLOUD.COM"))
        #expect(!BackgroundMediaPolicy.isSoundCloudHost("notsoundcloud.com"))
        #expect(!BackgroundMediaPolicy.isSoundCloudHost("soundcloud.com.evil.com"))
        #expect(!BackgroundMediaPolicy.isSoundCloudHost(nil))

        // Legacy SoundCloud account (allowBackgroundAudio == false) stays playing across tab switch & minimize
        #expect(BackgroundMediaPolicy.allowsBackgroundAudio(for: legacySoundCloud))
        #expect(BackgroundMediaPolicy.shouldKeepPageVisible(for: legacySoundCloud))
        #expect(BackgroundMediaPolicy.shouldPreventInactiveThrottling(for: legacySoundCloud))
        #expect(!BackgroundMediaPolicy.shouldPauseMedia(
            for: legacySoundCloud,
            activeAccountID: zalo.id,
            autoPauseInactiveMedia: true
        ))
        #expect(!BackgroundMediaPolicy.shouldPauseMedia(
            for: legacySoundCloud,
            activeAccountID: legacySoundCloud.id,
            autoPauseInactiveMedia: true,
            isWindowHiddenOrMiniaturized: true
        ))

        // Custom Website pointing to SoundCloud also stays playing across tab switch & minimize
        #expect(BackgroundMediaPolicy.allowsBackgroundAudio(for: customSoundCloud))
        #expect(BackgroundMediaPolicy.shouldKeepPageVisible(for: customSoundCloud))
        #expect(BackgroundMediaPolicy.shouldPreventInactiveThrottling(for: customSoundCloud))
        #expect(!BackgroundMediaPolicy.shouldPauseMedia(
            for: customSoundCloud,
            activeAccountID: zalo.id,
            autoPauseInactiveMedia: true
        ))

        // Custom tab navigated dynamically to SoundCloud stays playing
        let scTrackURL = URL(string: "https://soundcloud.com/artist/track")!
        #expect(!BackgroundMediaPolicy.shouldPauseMedia(
            for: customNavigated,
            activeAccountID: zalo.id,
            autoPauseInactiveMedia: true,
            currentURL: scTrackURL
        ))
        #expect(BackgroundMediaPolicy.shouldKeepPageVisible(for: customNavigated, currentURL: scTrackURL))
        #expect(BackgroundMediaPolicy.shouldPreventInactiveThrottling(for: customNavigated, currentURL: scTrackURL))

        // Non-SoundCloud tabs without allowBackgroundAudio still pause & allow throttling
        #expect(!BackgroundMediaPolicy.shouldKeepPageVisible(for: youtube))
        #expect(!BackgroundMediaPolicy.shouldPreventInactiveThrottling(for: youtube))
        #expect(BackgroundMediaPolicy.shouldPauseMedia(
            for: youtube,
            activeAccountID: zalo.id,
            autoPauseInactiveMedia: true
        ))

        // Legacy SoundCloud tooltip reflects effective background audio protection
        let tooltip = SidebarLayoutHelper.tooltip(for: legacySoundCloud, oneBasedShortcutIndex: 6, unreadCount: 0)
        #expect(tooltip.contains("[Background Audio]"))
    }

    @Test("Page visibility guard keeps SoundCloud reporting visible and blocks hidden visibilitychange events")
    func soundCloudPageVisibilityGuard() throws {
        let ctx = try #require(JSContext())
        var jsException: String?
        ctx.exceptionHandler = { _, exc in jsException = exc?.toString() }

        ctx.evaluateScript("""
        var window = this;
        window.top = window;
        window.frames = [];
        window.location = { href: 'https://soundcloud.com/discover', protocol: 'https:', hostname: 'soundcloud.com', pathname: '/discover' };
        var navigator = {};
        window.webkit = { messageHandlers: { gvMultiChatBridge: { postMessage: function() {} } } };
        var docListeners = {};
        var winListeners = {};
        window.addEventListener = function(type, fn) {
          if (!winListeners[type]) winListeners[type] = [];
          winListeners[type].push(fn);
        };
        window.removeEventListener = function() {};
        function setTimeout(fn) { return 1; }
        function setInterval(fn) { return 1; }

        var rawHidden = true;
        var rawVisibilityState = 'hidden';
        var document = {
          readyState: 'complete',
          title: 'SoundCloud',
          querySelector: function() { return null; },
          querySelectorAll: function() { return []; },
          addEventListener: function(type, fn) {
            if (!docListeners[type]) docListeners[type] = [];
            docListeners[type].push(fn);
          }
        };
        Object.defineProperty(document, 'hidden', {
          configurable: true,
          get: function() { return rawHidden; }
        });
        Object.defineProperty(document, 'visibilityState', {
          configurable: true,
          get: function() { return rawVisibilityState; }
        });
        """)

        ctx.evaluateScript(WebViewScripts.bridgeScript(for: .soundcloud))
        #expect(jsException == nil)

        // SoundCloud auto-enables keepPageVisible at document_start
        #expect(ctx.evaluateScript("window.__gvKeepPageVisible").toBool() == true)
        #expect(ctx.evaluateScript("document.hidden").toBool() == false)
        #expect(ctx.evaluateScript("document.visibilityState").toString() == "visible")

        // Page registers a visibilitychange listener after our guard; firing visibilitychange must be stopped
        ctx.evaluateScript("""
        var pageSawVisibilityChange = 0;
        document.addEventListener('visibilitychange', function() { pageSawVisibilityChange += 1; });
        var stopped = false;
        var fakeEvent = {
          type: 'visibilitychange',
          stopImmediatePropagation: function() { stopped = true; }
        };
        var list = docListeners['visibilitychange'] || [];
        for (var i = 0; i < list.length; i++) {
          list[i](fakeEvent);
          if (stopped) break;
        }
        """)
        #expect(ctx.evaluateScript("stopped").toBool() == true)
        #expect(ctx.evaluateScript("pageSawVisibilityChange").toInt32() == 0)

        // Turning keepPageVisible OFF via policy script restores underlying visibility state
        let disableRes = ctx.evaluateScript(BackgroundMediaPolicy.setKeepPageVisibleScript(keepVisible: false))
        #expect(disableRes?.forProperty("keepPageVisible").toBool() == false)
        #expect(ctx.evaluateScript("document.hidden").toBool() == true)
        #expect(ctx.evaluateScript("document.visibilityState").toString() == "hidden")
    }
}
