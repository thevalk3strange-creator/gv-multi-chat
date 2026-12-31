import Foundation
import JavaScriptCore
import Testing
import WebKit
@testable import GVMultiChatCore

@Suite("YouTubeAdBlocker")
struct YouTubeAdBlockerTests {
    @Test("WKContentRuleList JSON compiles cleanly in real WebKit WKContentRuleListStore and scopes every rule to YouTube domains")
    @MainActor
    func contentRuleListCompilesInWebKit() async throws {
        // 1. Validate JSON schema and strict domain scoping
        let data = try #require(YouTubeAdBlocker.contentRuleListJSON.data(using: .utf8))
        let parsed = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        #expect(parsed.count >= 15)

        for rule in parsed {
            let trigger = try #require(rule["trigger"] as? [String: Any])
            let ifDomains = try #require(trigger["if-domain"] as? [String])
            #expect(ifDomains == ["*youtube.com", "*youtu.be"])
            let urlFilter = try #require(trigger["url-filter"] as? String)
            #expect(!urlFilter.contains("googlevideo"))
            #expect(!urlFilter.contains("accounts.google.com"))
        }

        // 2. Compile with official WebKit WKContentRuleListStore API
        let ruleList = try await YouTubeAdBlocker.compileContentRuleList()
        #expect(ruleList.identifier == YouTubeAdBlocker.ruleListIdentifier)
    }

    @Test("Network classifier blocks YouTube ad/tracking endpoints while preserving playback, search, OAuth, and non-YouTube channels")
    func networkRequestAllowAndBlockMatrix() {
        let blockedOnYouTube = [
            "https://googleads.g.doubleclick.net/pagead/id",
            "https://static.doubleclick.net/instream/ad_status.js",
            "https://pagead2.googlesyndication.com/pagead/js/adsbygoogle.js",
            "https://www.googleadservices.com/pagead/conversion.js",
            "https://www.googletagservices.com/tag/js/gpt.js",
            "https://s0.2mdn.net/ads/studio/Enabler.js",
            "https://adservice.google.com/adsid/integrator.js",
            "https://www.youtube.com/api/stats/ads?adformat=1",
            "https://music.youtube.com/api/stats/ads?adformat=2",
            "https://www.youtube.com/api/stats/atr?ns=yt",
            "https://www.youtube.com/pagead/interaction/?ai=1",
            "https://music.youtube.com/pagead/adview",
            "https://www.youtube.com/ptracking?video_id=123",
            "https://www.youtube.com/get_midroll_info?v=abc",
            "https://www.youtube.com/pcs/activeview?xai=1",
            "https://www.youtube.com/ad_data_204?v=1",
            "https://www.google.com/pagead/1p-user-list/123"
        ]

        for raw in blockedOnYouTube {
            let url = URL(string: raw)!
            #expect(YouTubeAdBlocker.shouldBlockNetworkRequest(url: url, documentHost: "www.youtube.com"), "Expected block on youtube.com: \(raw)")
            #expect(YouTubeAdBlocker.shouldBlockNetworkRequest(url: url, documentHost: "music.youtube.com"), "Expected block on music.youtube.com: \(raw)")
        }

        // Critical playback, API, media thumbnail, and Google OAuth endpoints MUST NEVER be blocked
        let allowedOnYouTube = [
            "https://rr1---sn-abc123.googlevideo.com/videoplayback?expire=999999&mime=audio%2Fwebm",
            "https://www.youtube.com/youtubei/v1/player?key=abc",
            "https://music.youtube.com/youtubei/v1/player?key=abc",
            "https://music.youtube.com/youtubei/v1/browse?key=abc",
            "https://www.youtube.com/youtubei/v1/search?key=abc",
            "https://www.youtube.com/youtubei/v1/next?key=abc",
            "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
            "https://music.youtube.com/watch?v=dQw4w9WgXcQ",
            "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg",
            "https://yt3.ggpht.com/ytc/avatar=s88",
            "https://accounts.google.com/o/oauth2/v2/auth?client_id=123",
            "https://accounts.youtube.com/accounts/CheckConnection",
            "https://consent.youtube.com/m?continue=https://music.youtube.com",
            "https://fonts.gstatic.com/s/roboto/v30/font.woff2"
        ]

        for raw in allowedOnYouTube {
            let url = URL(string: raw)!
            #expect(!YouTubeAdBlocker.shouldBlockNetworkRequest(url: url, documentHost: "www.youtube.com"), "Must NOT block on youtube.com: \(raw)")
            #expect(!YouTubeAdBlocker.shouldBlockNetworkRequest(url: url, documentHost: "music.youtube.com"), "Must NOT block on music.youtube.com: \(raw)")
        }

        // Non-YouTube channels must NEVER be affected
        let nonYouTubeHosts = [
            "chat.zalo.me",
            "www.messenger.com",
            "www.facebook.com",
            "www.tiktok.com",
            "soundcloud.com",
            "www.larksuite.com",
            "accounts.google.com"
        ]
        let adURL = URL(string: "https://googleads.g.doubleclick.net/pagead/id")!
        for docHost in nonYouTubeHosts {
            #expect(!YouTubeAdBlocker.shouldBlockNetworkRequest(url: adURL, documentHost: docHost))
        }
    }

    @Test("shouldApplyAdBlock only activates for YouTube and YouTube Music accounts when enabled")
    func accountAdBlockGating() {
        let ytOn = ChatAccount(name: "YouTube", template: .youtube)
        let ytOff = ChatAccount(name: "YouTube Off", template: .youtube, adBlockEnabled: false)
        let ytmOn = ChatAccount(name: "YouTube Music", template: .youtubeMusic)
        let ytmOff = ChatAccount(name: "YouTube Music Off", template: .youtubeMusic, adBlockEnabled: false)
        let zalo = ChatAccount(name: "Zalo", template: .zalo, adBlockEnabled: true)
        let sc = ChatAccount(name: "SoundCloud", template: .soundcloud, adBlockEnabled: true)

        #expect(YouTubeAdBlocker.shouldApplyAdBlock(for: ytOn))
        #expect(!YouTubeAdBlocker.shouldApplyAdBlock(for: ytOff))
        #expect(YouTubeAdBlocker.shouldApplyAdBlock(for: ytmOn))
        #expect(!YouTubeAdBlocker.shouldApplyAdBlock(for: ytmOff))
        #expect(!YouTubeAdBlocker.shouldApplyAdBlock(for: zalo))
        #expect(!YouTubeAdBlocker.shouldApplyAdBlock(for: sc))
    }

    @Test("Ad-skipper JS clicks Skip Ad, fast-forwards boundedly, restores user mute state, toggles cosmetic CSS, and keeps YouTube Music alive safely")
    func adSkipperAndKeepAliveJSLifecycle() throws {
        let ctx = try #require(JSContext())
        var jsException: String?
        ctx.exceptionHandler = { _, exception in
            jsException = exception?.toString()
        }

        ctx.evaluateScript("""
        var window = this;
        window.top = window;
        window.location = { hostname: 'music.youtube.com', href: 'https://music.youtube.com/watch?v=abc' };
        window.addEventListener = function() {};
        window.removeEventListener = function() {};
        window._lact = 1000;
        window.__gvMediaBackgroundPaused = false;

        var fakeNow = 10000;
        Date.now = function() { return fakeNow; };
        var intervals = [];
        function setTimeout(fn) { fn(); return 1; }
        function setInterval(fn, ms) { intervals.push({ fn: fn, ms: ms }); return intervals.length; }

        var styleNodes = {};
        var head = {
          appendChild: function(el) {
            el.parentNode = head;
            styleNodes[el.id] = el;
          },
          removeChild: function(el) {
            delete styleNodes[el.id];
            el.parentNode = null;
          }
        };

        var playerClasses = new Set(['html5-video-player', 'ad-showing']);
        var player = {
          classList: {
            contains: function(c) { return playerClasses.has(c); }
          }
        };
        var mainVideo = {
          muted: false,
          paused: false,
          duration: 15,
          currentTime: 0,
          currentSrc: 'https://rr1.googlevideo.com/ad1',
          playCalls: 0,
          play: function() { this.paused = false; this.playCalls += 1; return Promise.resolve(); }
        };

        var skipClicks = 0;
        var skipButtonVisible = true;
        var skipButton = {
          disabled: false,
          getAttribute: function() { return null; },
          getBoundingClientRect: function() { return skipButtonVisible ? { width: 80, height: 32 } : { width: 0, height: 0 }; },
          click: function() { skipClicks += 1; }
        };

        var keepAliveVisible = false;
        var keepAliveClicks = 0;
        var keepAliveConfirmBtn = {
          disabled: false,
          getAttribute: function() { return null; },
          getBoundingClientRect: function() { return { width: 60, height: 28 }; },
          click: function() { keepAliveClicks += 1; keepAliveVisible = false; }
        };
        var keepAlivePrompt = {
          getAttribute: function() { return null; },
          getBoundingClientRect: function() { return keepAliveVisible ? { width: 200, height: 80 } : { width: 0, height: 0 }; },
          querySelector: function() { return keepAliveConfirmBtn; }
        };

        var destructiveClicks = 0;
        var destructiveDialog = {
          textContent: 'Delete playlist permanently? This action cannot be undone.',
          getAttribute: function() { return null; },
          getBoundingClientRect: function() { return { width: 240, height: 100 }; },
          querySelector: function() {
            return {
              getAttribute: function() { return null; },
              getBoundingClientRect: function() { return { width: 60, height: 28 }; },
              click: function() { destructiveClicks += 1; }
            };
          }
        };

        var document = {
          readyState: 'complete',
          head: head,
          documentElement: head,
          createElement: function(tag) { return { tagName: tag.toUpperCase(), id: '', textContent: '' }; },
          getElementById: function(id) { return styleNodes[id] || null; },
          querySelector: function(sel) {
            if (sel === '.ytp-skip-ad-button') return skipButton;
            if (sel === 'video.html5-main-video') return mainVideo;
            if (sel === '.html5-video-player') return player;
            return null;
          },
          querySelectorAll: function(sel) {
            if (sel === 'ytmusic-you-there-renderer') return keepAliveVisible ? [keepAlivePrompt] : [];
            if (sel === 'yt-confirm-dialog-renderer') return [destructiveDialog];
            return [];
          }
        };
        """)

        // Inject enhancement script with Ad-Block enabled
        ctx.evaluateScript(YouTubeAdBlocker.enhancementScript(adBlockEnabled: true, template: .youtubeMusic))
        #expect(jsException == nil)

        // 1. Cosmetic style installed, Skip button clicked once, ad muted, fast-forwarded, _lact refreshed
        #expect(ctx.evaluateScript("Boolean(styleNodes['__gv-yt-adblock-style'])").toBool() == true)
        #expect(ctx.evaluateScript("skipClicks").toInt32() == 1)
        #expect(ctx.evaluateScript("mainVideo.muted").toBool() == true)
        #expect(ctx.evaluateScript("mainVideo.currentTime > 14").toBool() == true)
        #expect(ctx.evaluateScript("window._lact === 10000").toBool() == true)
        #expect(ctx.evaluateScript("destructiveClicks").toInt32() == 0)

        // 2. Bounded fast-forward check: even if ad refuses seeking and time advances repeatedly, cap at 3 attempts
        ctx.evaluateScript("""
        skipButtonVisible = false;
        for (var step = 0; step < 8; step++) {
          fakeNow += 1000;
          mainVideo.currentTime = 1;
          intervals[0].fn();
        }
        """)
        let ffCount = ctx.evaluateScript("window.__gvYouTubeAdBlockerDebugState().fastForwardsCount").toInt32()
        #expect(ffCount == 3)

        // 3. Ad finishes -> user's pre-ad mute state (false) is restored cleanly!
        ctx.evaluateScript("""
        playerClasses.delete('ad-showing');
        fakeNow += 1000;
        intervals[0].fn();
        """)
        #expect(ctx.evaluateScript("mainVideo.muted").toBool() == false)

        // 4. If user was ALREADY muted before an ad, mute stays true after the ad ends!
        ctx.evaluateScript("""
        mainVideo.muted = true;
        mainVideo.currentSrc = 'https://rr1.googlevideo.com/ad2';
        mainVideo.currentTime = 0;
        playerClasses.add('ad-showing');
        fakeNow += 1000;
        intervals[0].fn();
        playerClasses.delete('ad-showing');
        fakeNow += 1000;
        intervals[0].fn();
        """)
        #expect(ctx.evaluateScript("mainVideo.muted").toBool() == true)

        // 5. YouTube Music "Still listening?" prompt is confirmed when background audio is allowed,
        //    and NEVER confirmed when Auto-Pause Inactive Media paused the tab!
        ctx.evaluateScript("""
        mainVideo.paused = true;
        keepAliveVisible = true;
        window.__gvMediaBackgroundPaused = true;
        fakeNow += 5000;
        intervals[0].fn();
        """)
        #expect(ctx.evaluateScript("keepAliveClicks").toInt32() == 0)
        #expect(ctx.evaluateScript("mainVideo.paused").toBool() == true)

        ctx.evaluateScript("""
        window.__gvMediaBackgroundPaused = false;
        fakeNow += 5000;
        intervals[0].fn();
        """)
        #expect(ctx.evaluateScript("keepAliveClicks").toInt32() == 1)
        #expect(ctx.evaluateScript("mainVideo.paused").toBool() == false)
        #expect(ctx.evaluateScript("destructiveClicks").toInt32() == 0)

        // 6. Runtime toggle OFF removes cosmetic <style> and stops ad-skipping; toggle ON restores it!
        ctx.evaluateScript(YouTubeAdBlocker.setAdBlockEnabledScript(enabled: false))
        #expect(ctx.evaluateScript("Boolean(styleNodes['__gv-yt-adblock-style'])").toBool() == false)
        #expect(ctx.evaluateScript("window.__gvYouTubeAdBlockEnabled").toBool() == false)

        ctx.evaluateScript(YouTubeAdBlocker.setAdBlockEnabledScript(enabled: true))
        #expect(ctx.evaluateScript("Boolean(styleNodes['__gv-yt-adblock-style'])").toBool() == true)
        #expect(ctx.evaluateScript("window.__gvYouTubeAdBlockEnabled").toBool() == true)
    }

    @Test("setAdBlockEnabledScript(false) does not leak window.__gvYouTubeAdBlockEnabled on uninitialized non-YouTube pages")
    func disableScriptDoesNotLeakOnNonYouTubePage() throws {
        let ctx = try #require(JSContext())
        var jsException: String?
        ctx.exceptionHandler = { _, exc in jsException = exc?.toString() }
        ctx.evaluateScript("var window = this;")
        _ = ctx.evaluateScript(YouTubeAdBlocker.setAdBlockEnabledScript(enabled: false))
        #expect(jsException == nil)
        #expect(ctx.evaluateScript("'__gvYouTubeAdBlockEnabled' in window").toBool() == false)
    }

    @Test("Ad-skipper stays completely inert on non-YouTube domains such as accounts.google.com")
    func adSkipperInertOnGoogleOAuthHost() throws {
        let ctx = try #require(JSContext())
        var jsException: String?
        ctx.exceptionHandler = { _, exception in
            jsException = exception?.toString()
        }

        ctx.evaluateScript("""
        var window = this;
        window.top = window;
        window.location = { hostname: 'accounts.google.com', href: 'https://accounts.google.com/signin' };
        window.addEventListener = function() {};
        var appended = 0;
        function setTimeout(fn) { fn(); return 1; }
        function setInterval() { return 1; }
        var document = {
          readyState: 'complete',
          head: { appendChild: function() { appended += 1; } },
          documentElement: { appendChild: function() { appended += 1; } },
          createElement: function() { return {}; },
          getElementById: function() { return null; },
          querySelector: function() { return null; },
          querySelectorAll: function() { return []; }
        };
        """)

        ctx.evaluateScript(YouTubeAdBlocker.enhancementScript(adBlockEnabled: true, template: .youtubeMusic))
        #expect(jsException == nil)
        #expect(ctx.evaluateScript("appended").toInt32() == 0)
        #expect(ctx.evaluateScript("window.__gvYouTubeAdBlockerDebugState().isYouTubeDomain").toBool() == false)
    }

    @Test("YouTube Music enhancer uses targeted player/popup observers instead of documentElement style observation and avoids reflows during normal playback")
    func targetedObserversAndZeroIdleReflows() throws {
        let ctx = try #require(JSContext())
        var jsException: String?
        ctx.exceptionHandler = { _, exception in
            jsException = exception?.toString()
        }

        ctx.evaluateScript("""
        var window = this;
        window.top = window;
        window.location = { hostname: 'music.youtube.com', href: 'https://music.youtube.com/watch?v=song1' };
        window.addEventListener = function() {};
        window.removeEventListener = function() {};
        window.__gvMediaBackgroundPaused = false;

        var fakeNow = 10000;
        Date.now = function() { return fakeNow; };
        var intervals = [];
        var clearedIntervals = [];
        function setTimeout(fn) { fn(); return 1; }
        function setInterval(fn, ms) {
          intervals.push({ id: intervals.length + 1, fn: fn, ms: ms });
          return intervals.length;
        }
        function clearInterval(id) { clearedIntervals.push(id); }

        var observedRegistrations = [];
        function MutationObserver(cb) { this.cb = cb; }
        MutationObserver.prototype.observe = function(target, opts) {
          observedRegistrations.push({ target: target, opts: opts, cb: this.cb });
        };
        MutationObserver.prototype.disconnect = function() {};

        var reflowCalls = 0;
        window.getComputedStyle = function() {
          reflowCalls += 1;
          return { display: 'none', visibility: 'hidden', opacity: '0' };
        };

        var playerClasses = new Set(['html5-video-player']);
        var player = {
          id: 'movie_player',
          isConnected: true,
          classList: { contains: function(c) { return playerClasses.has(c); } },
          querySelector: function() { return null; }
        };
        var popupContainer = { id: 'ytmusic-popup-container', isConnected: true };
        var hiddenDialog = {
          hidden: true,
          style: { display: 'none' },
          getAttribute: function(name) { return name === 'hidden' ? '' : null; },
          getBoundingClientRect: function() { reflowCalls += 1; return { width: 0, height: 0 }; }
        };
        var mainVideo = { isConnected: true, muted: false, paused: false, duration: 180, currentTime: 20 };
        var head = { id: 'head', appendChild: function(el) { el.parentNode = head; }, removeChild: function() {} };
        var docEl = { id: 'html', isConnected: true };
        var querySelectorCalls = 0;

        var document = {
          readyState: 'complete',
          head: head,
          documentElement: docEl,
          createElement: function() { return { id: '', textContent: '' }; },
          getElementById: function() { return null; },
          querySelector: function(sel) {
            querySelectorCalls += 1;
            if (sel === '.html5-video-player') return player;
            if (sel === 'video.html5-main-video') return mainVideo;
            if (sel === 'ytmusic-popup-container') return popupContainer;
            return null;
          },
          querySelectorAll: function(sel) {
            if (sel === 'yt-confirm-dialog-renderer') return [hiddenDialog];
            return [];
          }
        };
        """)

        ctx.evaluateScript(YouTubeAdBlocker.enhancementScript(adBlockEnabled: true, template: .youtubeMusic))
        #expect(jsException == nil)

        // 1. Must NEVER observe documentElement or style attributes globally!
        let observesDocumentElement = ctx.evaluateScript(
            "observedRegistrations.some(function(r) { return r.target === docEl; })"
        ).toBool()
        let observesStyleAttr = ctx.evaluateScript(
            "observedRegistrations.some(function(r) { return r.opts && r.opts.attributeFilter && r.opts.attributeFilter.indexOf('style') !== -1; })"
        ).toBool()
        let observesPlayerClass = ctx.evaluateScript(
            "observedRegistrations.some(function(r) { return r.target === player && r.opts && r.opts.attributes === true && !r.opts.subtree; })"
        ).toBool()
        let observesPopupShallow = ctx.evaluateScript(
            "observedRegistrations.some(function(r) { return r.target === popupContainer && r.opts && r.opts.childList === true && r.opts.subtree === false; })"
        ).toBool()

        #expect(observesDocumentElement == false)
        #expect(observesStyleAttr == false)
        #expect(observesPlayerClass == true)
        #expect(observesPopupShallow == true)

        // 2. Safety interval must be >= 3000ms (4000ms) instead of 900ms, and zero forced reflows on hidden dialogs
        let mainIntervalMs = ctx.evaluateScript("intervals[0].ms").toInt32()
        #expect(mainIntervalMs >= 3000)
        #expect(ctx.evaluateScript("reflowCalls").toInt32() == 0)

        // 3. Normal playback sweep uses cached player & skips all 6 skip-button queries (very low DOM query count)
        ctx.evaluateScript("""
        querySelectorCalls = 0;
        fakeNow += 4000;
        intervals[0].fn();
        """)
        let normalSweepQueries = ctx.evaluateScript("querySelectorCalls").toInt32()
        #expect(normalSweepQueries <= 2)
        #expect(ctx.evaluateScript("reflowCalls").toInt32() == 0)
        #expect(ctx.evaluateScript("window.__gvYouTubeAdBlockerDebugState().observerScope").toString() == "targeted-player-and-popup")

        // 4. When ad-showing activates via player class mutation, burst timer starts; when ad ends, burst timer stops!
        ctx.evaluateScript("""
        playerClasses.add('ad-showing');
        var playerObs = observedRegistrations.filter(function(r) { return r.target === player; })[0];
        playerObs.cb();
        """)
        let intervalsDuringAd = ctx.evaluateScript("intervals.length").toInt32()
        #expect(intervalsDuringAd == 3)

        ctx.evaluateScript("""
        playerClasses.delete('ad-showing');
        playerObs.cb();
        """)
        let clearedCount = ctx.evaluateScript("clearedIntervals.length").toInt32()
        #expect(clearedCount >= 1)
    }
}
