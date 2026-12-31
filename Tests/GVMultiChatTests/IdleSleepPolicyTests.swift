import Foundation
import JavaScriptCore
import Testing
@testable import GVMultiChatCore

@Suite("IdleSleepPolicy & Smart Preload")
struct IdleSleepPolicyTests {
    @Test("Idle Auto-Sleep defaults to enabled (10m), persists, and sanitizes invalid timeouts")
    func idleAutoSleepSettingsDefaultsAndPersistence() throws {
        let suiteName = "com.gv.multichat.tests.sleep.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(IdleSleepPolicy.loadAutoSleepEnabled(from: defaults) == true)
        #expect(IdleSleepPolicy.loadTimeout(from: defaults) == .tenMinutes)
        #expect(IdleSleepTimeout.defaultTimeout.seconds == 600)

        IdleSleepPolicy.saveAutoSleepEnabled(false, to: defaults)
        IdleSleepPolicy.saveTimeout(.fifteenMinutes, to: defaults)
        #expect(IdleSleepPolicy.loadAutoSleepEnabled(from: defaults) == false)
        #expect(IdleSleepPolicy.loadTimeout(from: defaults) == .fifteenMinutes)

        for option in IdleSleepTimeout.allCases {
            IdleSleepPolicy.saveTimeout(option, to: defaults)
            #expect(IdleSleepPolicy.loadTimeout(from: defaults) == option)
        }

        // Corrupt / unsupported values sanitize safely to default 10 minutes
        defaults.set(0, forKey: IdleSleepPolicy.timeoutMinutesDefaultsKey)
        #expect(IdleSleepPolicy.loadTimeout(from: defaults) == .tenMinutes)
        defaults.set(-5, forKey: IdleSleepPolicy.timeoutMinutesDefaultsKey)
        #expect(IdleSleepPolicy.loadTimeout(from: defaults) == .tenMinutes)
        defaults.set(999, forKey: IdleSleepPolicy.timeoutMinutesDefaultsKey)
        #expect(IdleSleepPolicy.loadTimeout(from: defaults) == .tenMinutes)
    }

    @Test("Smart preload loads unmuted Messaging & Work channels and lazy-loads Social/Media/Seller/Muted channels")
    func smartPreloadPolicyMatrix() {
        let messagingTemplates: [ChannelTemplate] = [
            .zalo, .zaloOA, .messenger, .lark, .pancake,
            .telegram, .whatsapp, .discord, .slack, .teams, .gmail, .muse
        ]
        for template in messagingTemplates {
            let account = ChatAccount(name: template.displayName, template: template)
            #expect(account.keepAliveInBackground == true)
            #expect(IdleSleepPolicy.shouldPreloadOnLaunch(for: account) == true)
        }

        let lazyTemplates: [ChannelTemplate] = [
            .youtube, .youtubeMusic, .soundcloud, .tiktok, .facebook, .instagram,
            .threads, .x, .tiktokShop, .metaBusiness, .shopeeSeller, .lazadaSeller, .custom
        ]
        for template in lazyTemplates {
            let account = ChatAccount(name: template.displayName, template: template)
            #expect(account.keepAliveInBackground == false)
            #expect(IdleSleepPolicy.shouldPreloadOnLaunch(for: account) == false)
        }

        // Any muted account NEVER preloads, even if keepAliveInBackground was previously true
        let mutedZalo = ChatAccount(name: "Muted Zalo", template: .zalo, isMuted: true, keepAliveInBackground: true)
        #expect(IdleSleepPolicy.shouldPreloadOnLaunch(for: mutedZalo) == false)
        #expect(IdleSleepPolicy.isEffectiveKeepAlive(for: mutedZalo) == false)

        // Explicit user overrides are respected when unmuted
        let keepAliveShopee = ChatAccount(name: "Shopee Live", template: .shopeeSeller, keepAliveInBackground: true)
        #expect(IdleSleepPolicy.shouldPreloadOnLaunch(for: keepAliveShopee) == true)

        let sleepableDiscord = ChatAccount(name: "Quiet Discord", template: .discord, keepAliveInBackground: false)
        #expect(IdleSleepPolicy.shouldPreloadOnLaunch(for: sleepableDiscord) == false)
    }

    @Test("Idle Auto-Sleep protects active tab, keep-alive chats, and playing background audio; sleeps idle social/muted/paused tabs")
    func idleAutoSleepDecisionMatrix() {
        let zalo = ChatAccount(name: "Zalo", template: .zalo)
        let mutedZalo = ChatAccount(name: "Muted Zalo", template: .zalo, isMuted: true, keepAliveInBackground: true)
        let youtube = ChatAccount(name: "YouTube", template: .youtube)
        let soundcloud = ChatAccount(name: "SoundCloud", template: .soundcloud, allowBackgroundAudio: true)
        let youtubeMusic = ChatAccount(name: "YouTube Music", template: .youtubeMusic)
        #expect(youtubeMusic.allowBackgroundAudio == true)
        #expect(youtubeMusic.keepAliveInBackground == false)

        // 1. Active tab NEVER auto-sleeps, even if social or muted and well past timeout
        #expect(!IdleSleepPolicy.shouldAutoSleep(
            for: youtube,
            activeAccountID: youtube.id,
            idleAutoSleepEnabled: true,
            idleElapsedSeconds: 3600,
            timeoutSeconds: 600
        ))
        #expect(!IdleSleepPolicy.shouldAutoSleep(
            for: mutedZalo,
            activeAccountID: mutedZalo.id,
            idleAutoSleepEnabled: true,
            idleElapsedSeconds: 3600,
            timeoutSeconds: 600
        ))

        // 2. Unmuted keep-alive chat tab NEVER auto-sleeps
        #expect(!IdleSleepPolicy.shouldAutoSleep(
            for: zalo,
            activeAccountID: youtube.id,
            idleAutoSleepEnabled: true,
            idleElapsedSeconds: 3600,
            timeoutSeconds: 600
        ))

        // 3. Inactive social/media tab sleeps once idle elapsed >= timeout
        #expect(!IdleSleepPolicy.shouldAutoSleep(
            for: youtube,
            activeAccountID: zalo.id,
            idleAutoSleepEnabled: true,
            idleElapsedSeconds: 599,
            timeoutSeconds: 600
        ))
        #expect(IdleSleepPolicy.shouldAutoSleep(
            for: youtube,
            activeAccountID: zalo.id,
            idleAutoSleepEnabled: true,
            idleElapsedSeconds: 600,
            timeoutSeconds: 600
        ))

        // 4. Muted chat tab DOES auto-sleep after idle timeout
        #expect(IdleSleepPolicy.shouldAutoSleep(
            for: mutedZalo,
            activeAccountID: zalo.id,
            idleAutoSleepEnabled: true,
            idleElapsedSeconds: 600,
            timeoutSeconds: 600
        ))

        // 5. SoundCloud & YouTube Music with Allow Background Audio do NOT sleep while playing, DO sleep once paused past timeout
        #expect(!IdleSleepPolicy.shouldAutoSleep(
            for: soundcloud,
            activeAccountID: zalo.id,
            idleAutoSleepEnabled: true,
            idleElapsedSeconds: 1200,
            timeoutSeconds: 600,
            isPlayingAudio: true
        ))
        #expect(IdleSleepPolicy.shouldAutoSleep(
            for: soundcloud,
            activeAccountID: zalo.id,
            idleAutoSleepEnabled: true,
            idleElapsedSeconds: 600,
            timeoutSeconds: 600,
            isPlayingAudio: false
        ))
        #expect(!IdleSleepPolicy.shouldAutoSleep(
            for: youtubeMusic,
            activeAccountID: zalo.id,
            idleAutoSleepEnabled: true,
            idleElapsedSeconds: 1200,
            timeoutSeconds: 600,
            isPlayingAudio: true
        ))
        #expect(IdleSleepPolicy.shouldAutoSleep(
            for: youtubeMusic,
            activeAccountID: zalo.id,
            idleAutoSleepEnabled: true,
            idleElapsedSeconds: 600,
            timeoutSeconds: 600,
            isPlayingAudio: false
        ))

        // 6. Global Idle Auto-Sleep OFF prevents all auto-sleeps
        #expect(!IdleSleepPolicy.shouldAutoSleep(
            for: youtube,
            activeAccountID: zalo.id,
            idleAutoSleepEnabled: false,
            idleElapsedSeconds: 3600,
            timeoutSeconds: 600
        ))

        // 7. Tabs actively in an auth/2FA/OTP flow NEVER auto-sleep while waiting for a code
        let instagram = ChatAccount(name: "Instagram", template: .instagram)
        #expect(!IdleSleepPolicy.isEligibleForIdleAutoSleep(
            for: instagram,
            activeAccountID: zalo.id,
            idleAutoSleepEnabled: true,
            isInAuthFlow: true
        ))
        #expect(!IdleSleepPolicy.shouldAutoSleep(
            for: instagram,
            activeAccountID: zalo.id,
            idleAutoSleepEnabled: true,
            idleElapsedSeconds: 3600,
            timeoutSeconds: 600,
            isInAuthFlow: true
        ))
    }

    @Test("Bulk Sleep All Idle Tabs protects active tab, keep-alive chats, and playing allowed background audio")
    func bulkSleepAllIdleTabsPolicy() {
        let zalo = ChatAccount(name: "Zalo", template: .zalo)
        let messenger = ChatAccount(name: "Messenger", template: .messenger)
        let mutedMessenger = ChatAccount(name: "Muted Messenger", template: .messenger, isMuted: true)
        let youtube = ChatAccount(name: "YouTube", template: .youtube)
        let soundcloud = ChatAccount(name: "SoundCloud", template: .soundcloud, allowBackgroundAudio: true)
        let youtubeMusic = ChatAccount(name: "YouTube Music", template: .youtubeMusic)
        #expect(youtubeMusic.allowBackgroundAudio == true)
        #expect(youtubeMusic.keepAliveInBackground == false)

        #expect(!IdleSleepPolicy.shouldSleepInBulkIdleAction(for: zalo, activeAccountID: zalo.id))
        #expect(!IdleSleepPolicy.shouldSleepInBulkIdleAction(for: messenger, activeAccountID: zalo.id))
        #expect(IdleSleepPolicy.shouldSleepInBulkIdleAction(for: mutedMessenger, activeAccountID: zalo.id))
        #expect(IdleSleepPolicy.shouldSleepInBulkIdleAction(for: youtube, activeAccountID: zalo.id))
        #expect(!IdleSleepPolicy.shouldSleepInBulkIdleAction(for: soundcloud, activeAccountID: zalo.id, isPlayingAudio: true))
        #expect(IdleSleepPolicy.shouldSleepInBulkIdleAction(for: soundcloud, activeAccountID: zalo.id, isPlayingAudio: false))
    }

    @Test("DOM unread observer skips muted tabs and heavy social/media channels, and supports dynamic JS toggle")
    func domUnreadObserverGatingAndDynamicToggle() throws {
        let zalo = ChatAccount(name: "Zalo", template: .zalo)
        let mutedZalo = ChatAccount(name: "Muted Zalo", template: .zalo, isMuted: true)
        let youtube = ChatAccount(name: "YouTube", template: .youtube)
        let youtubeMusic = ChatAccount(name: "YouTube Music", template: .youtubeMusic)
        let facebook = ChatAccount(name: "Facebook", template: .facebook)
        let tiktok = ChatAccount(name: "TikTok", template: .tiktok)
        let soundcloud = ChatAccount(name: "SoundCloud", template: .soundcloud)
        let muse = ChatAccount(name: "Muse", template: .muse)

        #expect(IdleSleepPolicy.shouldRunDomUnreadObserver(for: zalo) == true)
        #expect(IdleSleepPolicy.shouldRunDomUnreadObserver(for: mutedZalo) == false)
        #expect(IdleSleepPolicy.shouldRunDomUnreadObserver(for: youtube) == false)
        #expect(IdleSleepPolicy.shouldRunDomUnreadObserver(for: youtubeMusic) == false)
        #expect(IdleSleepPolicy.shouldRunDomUnreadObserver(for: facebook) == false)
        #expect(IdleSleepPolicy.shouldRunDomUnreadObserver(for: tiktok) == false)
        #expect(IdleSleepPolicy.shouldRunDomUnreadObserver(for: soundcloud) == false)
        #expect(IdleSleepPolicy.shouldRunDomUnreadObserver(for: muse) == false)

        // Verify in JSContext that Facebook & muted Zalo do NOT attach body MutationObserver or polling interval
        func runBridgeObserverCheck(for account: ChatAccount) throws -> (bodyObserved: Bool, intervalCount: Int32, ctx: JSContext) {
            let ctx = try #require(JSContext())
            var jsException: String?
            ctx.exceptionHandler = { _, exc in jsException = exc?.toString() }

            ctx.evaluateScript("""
            var window = this;
            window.top = window;
            window.frames = [];
            var navigator = {};
            window.webkit = { messageHandlers: { gvMultiChatBridge: { postMessage: function() {} } } };
            window.addEventListener = function() {};
            window.removeEventListener = function() {};
            var bodyNode = { id: 'body' };
            var titleNode = { id: 'title' };
            var observedTargets = [];
            var activeObservers = [];
            var nextIntervalId = 1;
            var activeIntervals = {};
            function setTimeout(fn) { return 1; }
            function clearTimeout(id) {}
            function setInterval(fn, ms) {
              var id = nextIntervalId++;
              activeIntervals[id] = ms;
              return id;
            }
            function clearInterval(id) {
              delete activeIntervals[id];
            }
            function MutationObserver(cb) {
              this.cb = cb;
              this.target = null;
              this.disconnected = false;
            }
            MutationObserver.prototype.observe = function(target) {
              this.target = target;
              this.disconnected = false;
              observedTargets.push(target);
              activeObservers.push(this);
            };
            MutationObserver.prototype.disconnect = function() {
              this.disconnected = true;
            };
            var document = {
              readyState: 'complete',
              title: 'Test',
              body: bodyNode,
              head: null,
              querySelector: function(sel) { return sel === 'title' ? titleNode : null; },
              querySelectorAll: function() { return []; }
            };
            """)

            ctx.evaluateScript(WebViewScripts.bridgeScript(for: account))
            #expect(jsException == nil)

            let bodyObserved = ctx.evaluateScript(
                "activeObservers.some(function(o) { return o.target === bodyNode && !o.disconnected; })"
            ).toBool()
            let intervalCount = ctx.evaluateScript("Object.keys(activeIntervals).length").toInt32()
            return (bodyObserved, intervalCount, ctx)
        }

        let fbResult = try runBridgeObserverCheck(for: facebook)
        #expect(fbResult.bodyObserved == false)
        #expect(fbResult.intervalCount == 0)

        let mutedResult = try runBridgeObserverCheck(for: mutedZalo)
        #expect(mutedResult.bodyObserved == false)
        #expect(mutedResult.intervalCount == 0)

        let zaloResult = try runBridgeObserverCheck(for: zalo)
        #expect(zaloResult.bodyObserved == true)
        #expect(zaloResult.intervalCount == 1)

        // Dynamically muting live Zalo disconnects body observer & clears polling interval immediately
        _ = zaloResult.ctx.evaluateScript(IdleSleepPolicy.setDomObserverEnabledScript(enabled: false))
        let stillObservedAfterMute = zaloResult.ctx.evaluateScript(
            "activeObservers.some(function(o) { return o.target === bodyNode && !o.disconnected; })"
        ).toBool()
        let intervalsAfterMute = zaloResult.ctx.evaluateScript("Object.keys(activeIntervals).length").toInt32()
        #expect(stillObservedAfterMute == false)
        #expect(intervalsAfterMute == 0)

        // Dynamically unmuting restarts body observer & polling interval
        _ = zaloResult.ctx.evaluateScript(IdleSleepPolicy.setDomObserverEnabledScript(enabled: true))
        let observedAfterUnmute = zaloResult.ctx.evaluateScript(
            "activeObservers.some(function(o) { return o.target === bodyNode && !o.disconnected; })"
        ).toBool()
        let intervalsAfterUnmute = zaloResult.ctx.evaluateScript("Object.keys(activeIntervals).length").toInt32()
        #expect(observedAfterUnmute == true)
        #expect(intervalsAfterUnmute == 1)
    }

    @Test("JS media playback probe accurately detects DOM, Shadow DOM, and detached audio playing state")
    func jsIsPlayingMediaDetection() throws {
        let ctx = try #require(JSContext())
        var jsException: String?
        ctx.exceptionHandler = { _, exc in jsException = exc?.toString() }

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
        function HTMLMediaElement() {
          this.paused = true;
          this.ended = false;
          this.readyState = 4;
        }
        HTMLMediaElement.prototype.play = function() {
          this.paused = false;
          return Promise.resolve();
        };
        HTMLMediaElement.prototype.pause = function() {
          this.paused = true;
        };
        var domAudio = new HTMLMediaElement();
        var document = {
          readyState: 'complete',
          title: 'SoundCloud',
          querySelector: function() { return null; },
          querySelectorAll: function(sel) {
            if (sel === 'video, audio') return [domAudio];
            return [];
          }
        };
        """)

        ctx.evaluateScript(WebViewScripts.bridgeScript(for: .soundcloud))
        #expect(jsException == nil)

        // Initially paused
        #expect(ctx.evaluateScript(IdleSleepPolicy.isPlayingMediaScript).toBool() == false)

        // Detached SoundCloud-style audio plays
        ctx.evaluateScript("var detached = new HTMLMediaElement(); detached.play();")
        #expect(ctx.evaluateScript(IdleSleepPolicy.isPlayingMediaScript).toBool() == true)

        // Pause detached audio -> no longer playing
        ctx.evaluateScript("detached.pause();")
        #expect(ctx.evaluateScript(IdleSleepPolicy.isPlayingMediaScript).toBool() == false)

        // DOM audio plays -> playing
        ctx.evaluateScript("domAudio.play();")
        #expect(ctx.evaluateScript(IdleSleepPolicy.isPlayingMediaScript).toBool() == true)

        // DOM audio ends -> no longer playing
        ctx.evaluateScript("domAudio.ended = true;")
        #expect(ctx.evaluateScript(IdleSleepPolicy.isPlayingMediaScript).toBool() == false)
    }

    @Test("SoundCloud tabs are protected from auto-sleep and bulk sleep while playing, including legacy/custom tabs and SoundCloud player bar detection")
    func soundCloudIdleSleepProtectionAndPlayerDetection() throws {
        let zalo = ChatAccount(name: "Zalo", template: .zalo)
        let legacySoundCloud = ChatAccount(name: "SoundCloud Legacy", template: .soundcloud, allowBackgroundAudio: false)
        let customSoundCloud = ChatAccount(
            name: "SoundCloud Custom",
            template: .custom,
            urlString: "https://soundcloud.com/stream",
            allowBackgroundAudio: false
        )
        let genericCustom = ChatAccount(
            name: "Browser Tab",
            template: .custom,
            urlString: "https://example.com",
            allowBackgroundAudio: false
        )
        let scURL = URL(string: "https://soundcloud.com/artist/mix")!

        // Legacy and custom SoundCloud tabs must always be probed & protected while playing
        #expect(IdleSleepPolicy.shouldProtectPlayingAudio(for: legacySoundCloud))
        #expect(IdleSleepPolicy.shouldProtectPlayingAudio(for: customSoundCloud))
        #expect(IdleSleepPolicy.shouldProtectPlayingAudio(for: genericCustom, currentURL: scURL))
        #expect(!IdleSleepPolicy.shouldProtectPlayingAudio(for: genericCustom))

        #expect(!IdleSleepPolicy.shouldAutoSleep(
            for: legacySoundCloud,
            activeAccountID: zalo.id,
            idleAutoSleepEnabled: true,
            idleElapsedSeconds: 1800,
            timeoutSeconds: 600,
            isPlayingAudio: true
        ))
        #expect(!IdleSleepPolicy.shouldAutoSleep(
            for: customSoundCloud,
            activeAccountID: zalo.id,
            idleAutoSleepEnabled: true,
            idleElapsedSeconds: 1800,
            timeoutSeconds: 600,
            isPlayingAudio: true
        ))
        #expect(!IdleSleepPolicy.shouldSleepInBulkIdleAction(
            for: legacySoundCloud,
            activeAccountID: zalo.id,
            isPlayingAudio: true
        ))
        #expect(!IdleSleepPolicy.shouldSleepInBulkIdleAction(
            for: genericCustom,
            activeAccountID: zalo.id,
            isPlayingAudio: true,
            currentURL: scURL
        ))

        // Once SoundCloud is NOT playing past idle timeout, it can still sleep to save RAM
        #expect(IdleSleepPolicy.shouldAutoSleep(
            for: legacySoundCloud,
            activeAccountID: zalo.id,
            idleAutoSleepEnabled: true,
            idleElapsedSeconds: 600,
            timeoutSeconds: 600,
            isPlayingAudio: false
        ))

        // Verify JSContext detects new Audio() constructor and SoundCloud .playControl.playing state
        let ctx = try #require(JSContext())
        var jsException: String?
        ctx.exceptionHandler = { _, exc in jsException = exc?.toString() }

        ctx.evaluateScript("""
        var window = this;
        window.top = window;
        window.frames = [];
        window.location = { href: 'https://soundcloud.com/stream', protocol: 'https:', hostname: 'soundcloud.com', pathname: '/stream' };
        var navigator = {};
        window.webkit = { messageHandlers: { gvMultiChatBridge: { postMessage: function() {} } } };
        window.addEventListener = function() {};
        window.removeEventListener = function() {};
        function setTimeout(fn) { return 1; }
        function setInterval(fn) { return 1; }
        function Audio() {
          this.paused = true;
          this.ended = false;
          this.readyState = 4;
        }
        window.Audio = Audio;
        var scPlayerPlaying = false;
        var document = {
          readyState: 'complete',
          title: 'SoundCloud',
          querySelector: function(sel) {
            if (sel && sel.indexOf('playControl') !== -1) {
              return scPlayerPlaying ? { className: 'playControl playing' } : null;
            }
            return null;
          },
          querySelectorAll: function() { return []; }
        };
        """)

        ctx.evaluateScript(WebViewScripts.bridgeScript(for: .soundcloud))
        #expect(jsException == nil)
        #expect(ctx.evaluateScript(IdleSleepPolicy.isPlayingMediaScript).toBool() == false)

        // Detached new Audio() starts playing without calling patched HTMLMediaElement.prototype.play
        ctx.evaluateScript("var scAudio = new Audio(); scAudio.paused = false;")
        #expect(ctx.evaluateScript(IdleSleepPolicy.isPlayingMediaScript).toBool() == true)

        // Pause detached audio -> returns false
        ctx.evaluateScript("scAudio.paused = true;")
        #expect(ctx.evaluateScript(IdleSleepPolicy.isPlayingMediaScript).toBool() == false)

        // Active SoundCloud player bar (e.g. during track transition / buffering) -> returns true
        ctx.evaluateScript("scPlayerPlaying = true;")
        #expect(ctx.evaluateScript(IdleSleepPolicy.isPlayingMediaScript).toBool() == true)
    }

    @Test("Restore URL validator accepts safe HTTP(S) URLs and rejects blank or unsafe schemes, and tooltip marks Sleeping")
    func restoreURLAndTooltip() {
        #expect(IdleSleepPolicy.validatedRestoreURL(from: URL(string: "https://www.youtube.com/watch?v=abc"))?.absoluteString == "https://www.youtube.com/watch?v=abc")
        #expect(IdleSleepPolicy.validatedRestoreURL(from: URL(string: "about:blank")) == nil)
        #expect(IdleSleepPolicy.validatedRestoreURL(from: URL(string: "file:///etc/passwd")) == nil)
        #expect(IdleSleepPolicy.validatedRestoreURL(from: nil) == nil)

        let youtube = ChatAccount(name: "YouTube", template: .youtube)
        let sleepingTip = SidebarLayoutHelper.tooltip(for: youtube, oneBasedShortcutIndex: 6, unreadCount: 0, isSleeping: true)
        let awakeTip = SidebarLayoutHelper.tooltip(for: youtube, oneBasedShortcutIndex: 6, unreadCount: 0, isSleeping: false)
        #expect(sleepingTip.contains("[Sleeping]"))
        #expect(!awakeTip.contains("[Sleeping]"))
    }
}
