import { describe, expect, it } from 'vitest';
import {
  isAuthUrl,
  isSafeExternalUrl,
  isStorageAccessAllowedOrigin,
  isTrustedChannelOrigin,
  routeInPopup,
  routeNavigation,
  shouldReloadParentAfterPopupDismiss
} from '../src/shared/navigationPolicy';
import type { ChatAccount } from '../src/shared/types';

function makeAccount(overrides: Partial<ChatAccount> = {}): ChatAccount {
  return {
    id: 'acc-1',
    name: 'Test Account',
    template: 'tiktok',
    urlString: 'https://www.tiktok.com',
    colorHex: '#0F0F0F',
    isMuted: false,
    allowBackgroundAudio: false,
    adBlockEnabled: false,
    keepAliveInBackground: false,
    sortOrder: 0,
    createdAt: '2026-01-01T00:00:00.000Z',
    ...overrides
  };
}

describe('NavigationPolicyRouter', () => {
  it('opens OAuth popups in-app for Google, TikTok Passport, Facebook, Zalo, and Lark', () => {
    const tiktok = makeAccount({ template: 'tiktok', urlString: 'https://www.tiktok.com' });
    expect(
      routeNavigation('https://accounts.google.com/o/oauth2/v2/auth', tiktok, { isNewWindow: true })
    ).toBe('openPopup');
    expect(
      routeNavigation('https://www.tiktok.com/passport/web/login/', tiktok, { isNewWindow: true })
    ).toBe('openPopup');
    expect(
      routeNavigation('https://passport.tiktok.com/account/login', tiktok, { isNewWindow: true })
    ).toBe('openPopup');

    const messenger = makeAccount({ template: 'messenger', urlString: 'https://www.messenger.com' });
    expect(
      routeNavigation('https://www.facebook.com/login.php', messenger, { isNewWindow: true })
    ).toBe('openPopup');
    expect(
      routeNavigation('https://www.facebook.com/v18.0/dialog/oauth', messenger, { isNewWindow: true })
    ).toBe('openPopup');
    expect(
      routeNavigation('https://id.zalo.me/account', makeAccount({ template: 'zalo', urlString: 'https://chat.zalo.me' }), {
        isNewWindow: true
      })
    ).toBe('openPopup');
    expect(
      routeNavigation(
        'https://passport.larksuite.com/accounts/page/login',
        makeAccount({ template: 'lark', urlString: 'https://www.larksuite.com/messenger' }),
        { isNewWindow: true }
      )
    ).toBe('openPopup');
  });

  it('opens unrelated new-window links in external browser and blocks dangerous schemes', () => {
    const zalo = makeAccount({ template: 'zalo', urlString: 'https://chat.zalo.me' });
    expect(
      routeNavigation('https://news.example.com/article', zalo, { isNewWindow: true })
    ).toBe('openExternalBrowser');
    expect(routeNavigation('mailto:hi@example.com', zalo, { isNewWindow: true })).toBe(
      'openExternalBrowser'
    );
    expect(routeNavigation('javascript:alert(1)', zalo, { isNewWindow: false })).toBe('block');
    expect(routeNavigation('file:///C:/Windows/win.ini', zalo, { isNewWindow: false })).toBe('block');
    expect(routeNavigation('about:blank', zalo, { isNewWindow: true })).toBe('openPopup');
  });

  it('keeps popup navigations constrained to auth or channel-family origins', () => {
    const tiktok = makeAccount({ template: 'tiktok', urlString: 'https://www.tiktok.com' });
    expect(routeInPopup('https://accounts.google.com/signin/v2', tiktok, true)).toBe('allowInApp');
    expect(routeInPopup('https://www.tiktok.com/foryou', tiktok, true)).toBe('allowInApp');
    expect(routeInPopup('https://terms.thirdparty.example/privacy', tiktok, true)).toBe(
      'openExternalBrowser'
    );
  });

  it('validates trusted channel origins and safe external URLs', () => {
    const lark = makeAccount({ template: 'lark', urlString: 'https://www.larksuite.com/messenger' });
    expect(isTrustedChannelOrigin('https://open.larksuite.com/app', lark)).toBe(true);
    expect(isTrustedChannelOrigin('https://evil-larksuite.com/phish', lark)).toBe(false);
    expect(isSafeExternalUrl('https://example.com')).toBe(true);
    expect(isSafeExternalUrl('mailto:user@example.com')).toBe(true);
    expect(isSafeExternalUrl('file:///etc/passwd')).toBe(false);
    expect(isSafeExternalUrl('javascript:alert(1)')).toBe(false);
  });

  it('routes SoundCloud native, Google, Apple, and Facebook OAuth popups in-app while escaping external links', () => {
    const soundcloud = makeAccount({
      template: 'soundcloud',
      urlString: 'https://soundcloud.com',
      colorHex: '#FF5500'
    });
    const oauthUrls = [
      'https://secure.soundcloud.com/connect',
      'https://soundcloud.com/signin',
      'https://accounts.google.com/o/oauth2/v2/auth',
      'https://appleid.apple.com/auth/authorize',
      'https://idmsa.apple.com/appleauth/auth/signin',
      'https://www.facebook.com/v18.0/dialog/oauth'
    ];

    for (const url of oauthUrls) {
      expect(routeNavigation(url, soundcloud, { isNewWindow: true })).toBe('openPopup');
      expect(routeInPopup(url, soundcloud, true)).toBe('allowInApp');
    }

    expect(
      routeNavigation('https://bandcamp.example.com/merch', soundcloud, { isNewWindow: true })
    ).toBe('openExternalBrowser');
    expect(routeInPopup('https://bandcamp.example.com/merch', soundcloud, true)).toBe(
      'openExternalBrowser'
    );
  });

  it('routes YouTube Music Google OAuth and media family in-app while sending unrelated links externally', () => {
    const ytm = makeAccount({
      template: 'youtubeMusic',
      urlString: 'https://music.youtube.com',
      colorHex: '#FF0000',
      allowBackgroundAudio: true,
      adBlockEnabled: true
    });
    const inFamilyUrls = [
      'https://music.youtube.com/watch?v=abc',
      'https://www.youtube.com/watch?v=abc',
      'https://youtu.be/abc',
      'https://rr1---sn-abc.googlevideo.com/videoplayback',
      'https://accounts.google.com/o/oauth2/v2/auth?client_id=ytm',
      'https://accounts.youtube.com/accounts/SetSID',
      'https://consent.youtube.com/m?continue=https://music.youtube.com',
      'https://www.google.com/accounts/Logout'
    ];
    for (const url of inFamilyUrls) {
      expect(routeNavigation(url, ytm, { isNewWindow: false })).toBe('allowInApp');
      expect(routeNavigation(url, ytm, { isNewWindow: true })).toBe('openPopup');
      expect(routeInPopup(url, ytm, true)).toBe('allowInApp');
    }

    expect(
      routeNavigation('https://open.spotify.com/track/123', ytm, { isNewWindow: true })
    ).toBe('openExternalBrowser');
    expect(routeInPopup('https://open.spotify.com/track/123', ytm, true)).toBe(
      'openExternalBrowser'
    );
  });

  it('keeps Instagram direct login and Facebook OIDC / Meta Accounts Center flows in-app and in popups while opening marketing links externally', () => {
    const accounts = [
      makeAccount({ template: 'instagram', urlString: 'https://www.instagram.com' }),
      makeAccount({ template: 'threads', urlString: 'https://www.threads.net' }),
      makeAccount({ template: 'metaBusiness', urlString: 'https://business.facebook.com' }),
      makeAccount({ template: 'custom', urlString: 'https://www.instagram.com' })
    ];
    const metaAuthUrls = [
      'https://www.instagram.com/accounts/login/',
      'https://www.instagram.com/accounts/login/two_factor?next=%2F',
      'https://www.instagram.com/accounts/login/two_step_verification?flow=two_factor_login',
      'https://www.instagram.com/accounts/send_two_factor_login_sms/',
      'https://www.instagram.com/accounts/confirm_phone/',
      'https://www.instagram.com/accounts/signupviafb/?code=abc&state=xyz',
      'https://www.instagram.com/fxcal/disclosure/?next=%2F',
      'https://www.instagram.com/challenge/123/',
      'https://www.instagram.com/checkpoint/123/',
      'https://www.instagram.com/auth_platform/codeentry/',
      'https://www.instagram.com/accounts/suspended/',
      'https://www.instagram.com/verify/',
      'https://www.instagram.com/security_code/',
      'https://www.instagram.com/consent/',
      'https://www.facebook.com/oidc/?app_id=124024574287414&redirect_uri=https%3A%2F%2Fwww.instagram.com%2Faccounts%2Fsignupviafb%2F',
      'https://www.facebook.com/login.php?next=https%3A%2F%2Fwww.facebook.com%2Foidc%2F',
      'https://www.facebook.com/two_step_verification/authentication/',
      'https://www.facebook.com/checkpoint/?next',
      'https://auth.meta.com/login/',
      'https://accountscenter.meta.com/profiles/',
      'https://www.meta.com/login/',
      'https://www.fbsbx.com/captcha/recaptcha/iframe/'
    ];

    for (const account of accounts) {
      for (const url of metaAuthUrls) {
        expect(routeNavigation(url, account, { isNewWindow: false })).toBe('allowInApp');
        expect(routeNavigation(url, account, { isNewWindow: true })).toBe('openPopup');
        expect(routeInPopup(url, account, true)).toBe('allowInApp');
      }
      expect(routeNavigation('https://about.meta.com/', account, { isNewWindow: true })).toBe(
        'openExternalBrowser'
      );
      expect(routeInPopup('https://about.meta.com/', account, true)).toBe('openExternalBrowser');
      expect(routeNavigation('https://store.meta.com/', account, { isNewWindow: true })).toBe(
        'openExternalBrowser'
      );
      expect(isTrustedChannelOrigin('https://about.meta.com/', account)).toBe(false);
    }

    const instagram = accounts[0];
    expect(isTrustedChannelOrigin('https://auth.meta.com/', instagram)).toBe(true);
    expect(isTrustedChannelOrigin('https://accountscenter.meta.com/', instagram)).toBe(true);
    expect(isAuthUrl('https://www.instagram.com/auth_platform/codeentry/')).toBe(true);
    expect(isAuthUrl('https://www.instagram.com/security_code/')).toBe(true);
    expect(isAuthUrl('https://www.meta.com/login/')).toBe(true);
    expect(isAuthUrl('https://about.meta.com/login/')).toBe(false);
  });

  it('allows Storage Access API for Meta/channel/auth origins and denies third-party trackers', () => {
    const instagram = makeAccount({ template: 'instagram', urlString: 'https://www.instagram.com' });
    expect(isStorageAccessAllowedOrigin('https://www.instagram.com/', instagram)).toBe(true);
    expect(isStorageAccessAllowedOrigin('https://www.facebook.com/', instagram)).toBe(true);
    expect(isStorageAccessAllowedOrigin('https://www.fbsbx.com/', instagram)).toBe(true);
    expect(isStorageAccessAllowedOrigin('https://auth.meta.com/', instagram)).toBe(true);
    expect(isStorageAccessAllowedOrigin('https://accountscenter.meta.com/', instagram)).toBe(true);
    expect(isStorageAccessAllowedOrigin('https://accounts.google.com/', instagram)).toBe(true);

    expect(isStorageAccessAllowedOrigin('https://about.meta.com/', instagram)).toBe(false);
    expect(isStorageAccessAllowedOrigin('https://doubleclick.net/', instagram)).toBe(false);
    expect(isStorageAccessAllowedOrigin('https://evil.example.com/', instagram)).toBe(false);
    expect(isStorageAccessAllowedOrigin(null, instagram)).toBe(false);
  });

  it('reloads stuck Instagram login/OIDC parent view after auth popup closes without disturbing DM inbox', () => {
    const instagram = makeAccount({ template: 'instagram', urlString: 'https://www.instagram.com' });
    expect(
      shouldReloadParentAfterPopupDismiss({
        parentUrl: 'https://www.instagram.com/accounts/login/',
        popupVisitedAuthFlow: true,
        popupLastUrl: 'https://www.instagram.com/',
        account: instagram
      })
    ).toBe(true);
    expect(
      shouldReloadParentAfterPopupDismiss({
        parentUrl: 'https://www.instagram.com/direct/inbox/',
        popupVisitedAuthFlow: true,
        popupLastUrl: 'https://www.instagram.com/',
        account: instagram
      })
    ).toBe(false);
    expect(
      shouldReloadParentAfterPopupDismiss({
        parentUrl: 'https://www.instagram.com/',
        popupVisitedAuthFlow: false,
        popupLastUrl: 'https://www.instagram.com/p/abc/',
        account: instagram
      })
    ).toBe(false);
  });

  it('routes Muse AYMH and Meta OAuth flows in-app while isolating external and preview origins', () => {
    const muse = makeAccount({
      template: 'muse',
      urlString: 'https://muse.ai',
      colorHex: '#0081FB',
      keepAliveInBackground: true
    });
    const inFamilyAndAuthUrls = [
      'https://muse.ai/',
      'https://muse.ai/chat',
      'https://agent.meta.ai/',
      'https://auth.muse.ai/aymh/?origin=https%3A%2F%2Fmuse.ai',
      'https://www.facebook.com/aymh/redirect-cycle/?t=6',
      'https://www.instagram.com/aymh/redirect-cycle/?t=6',
      'https://auth.meta.com/aymh/redirect-cycle/?t=6',
      'https://accountscenter.meta.com/profiles/',
      'https://muse.ai/login'
    ];
    for (const url of inFamilyAndAuthUrls) {
      expect(routeNavigation(url, muse, { isNewWindow: false })).toBe('allowInApp');
      expect(routeNavigation(url, muse, { isNewWindow: true })).toBe('openPopup');
      expect(routeInPopup(url, muse, true)).toBe('allowInApp');
    }

    expect(isAuthUrl('https://auth.muse.ai/aymh/?origin=https%3A%2F%2Fmuse.ai')).toBe(true);
    expect(isAuthUrl('https://www.facebook.com/aymh/redirect-cycle/?t=6')).toBe(true);
    expect(isAuthUrl('https://www.instagram.com/aymh/redirect-cycle/?t=6')).toBe(true);
    expect(isAuthUrl('https://auth.meta.com/aymh/redirect-cycle/?t=6')).toBe(true);
    expect(isAuthUrl('https://muse.ai/login')).toBe(true);
    expect(isAuthUrl('https://muse.ai/chat')).toBe(false);

    expect(isStorageAccessAllowedOrigin('https://muse.ai/', muse)).toBe(true);
    expect(isStorageAccessAllowedOrigin('https://auth.muse.ai/', muse)).toBe(true);
    expect(isStorageAccessAllowedOrigin('https://sandbox.s.metaaiusercontent.com/', muse)).toBe(false);

    expect(
      shouldReloadParentAfterPopupDismiss({
        parentUrl: 'https://muse.ai/',
        popupVisitedAuthFlow: true,
        popupLastUrl: 'https://muse.ai/chat',
        account: muse
      })
    ).toBe(true);
    expect(
      shouldReloadParentAfterPopupDismiss({
        parentUrl: 'https://muse.ai/chat',
        popupVisitedAuthFlow: true,
        popupLastUrl: 'https://muse.ai/chat',
        account: muse
      })
    ).toBe(false);

    for (const external of [
      'https://about.meta.com/',
      'https://store.meta.com/',
      'https://evil.example.com/phish',
      'https://sandbox.s.metaaiusercontent.com/preview'
    ]) {
      expect(routeNavigation(external, muse, { isNewWindow: true })).toBe('openExternalBrowser');
      expect(routeInPopup(external, muse, true)).toBe('openExternalBrowser');
      expect(isTrustedChannelOrigin(external, muse)).toBe(false);
    }
  });
});
