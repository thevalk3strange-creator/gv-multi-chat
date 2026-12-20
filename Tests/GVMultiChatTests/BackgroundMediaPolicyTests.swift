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
}
