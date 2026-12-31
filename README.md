# GV MultiChat

Clean-room native macOS (15.0+) multi-account chat & sales channel wrapper built with Swift, SwiftUI, AppKit, WebKit (`WKWebView`), and `UserNotifications`.

## Features

- **Built-in messaging, work, social & seller presets (with bundled official brand logos):**
  - **Messaging & Work (default 5 seeded on first launch + addable presets):** Zalo, Zalo OA, Messenger, Lark, Pancake, Telegram, WhatsApp, Discord, Slack, Microsoft Teams, Gmail, Muse
  - **Popular Socials & Seller Hubs:** Facebook, Instagram, TikTok, TikTok Shop, Threads, X, YouTube, Meta Business, Shopee Seller, Lazada Seller
  - **Custom Website:** any `http://` or `https://` URL (automatically fetches site favicon with colored monogram fallback)
- **Multi-account session isolation:** Add multiple accounts for the same service (e.g., 2 Zalo accounts, 2 Messenger accounts). Each account uses an isolated persistent `WKWebsiteDataStore(forIdentifier: account.id)` so cookies and logins never collide.
- **Instant switching:** Cached `WKWebView` pool keeps active channels loaded in memory.
- **Desktop WebKit integration:**
  - Desktop Safari/macOS User-Agent
  - Controlled OAuth/channel popup sheet sharing the account's session vs. external links opened in default browser
  - File upload picker (`NSOpenPanel`) and non-overwriting downloads saved to `~/Downloads`
  - Camera & microphone permission support for voice/video calls
  - Unread badge extraction (page title + DOM selectors), Dock tile badge sum, and smart `UNUserNotificationCenter` desktop notifications (delivers for background/non-selected tabs even while GV MultiChat is active)
- **Compact Icon-Only Sidebar Rail:** Toggle between Expanded Sidebar (`224pt`) and Compact Icon Rail (`60pt`) via `Cmd+\` or the toolbar sidebar button; keeps brand logos, selection highlights, unread badge overlays, tooltips, context menus, and `+` Add Account visible and persisted across launches.
- **Notification Quick Reply (with Conversation-Match Safety):** Reply inline directly from macOS notification banners (`Reply` / `Mute Account` actions). Before submitting, GV MultiChat verifies the active conversation header matches the notification sender; if uncertain or mismatched, it safely focuses the channel and shows a non-blocking copy-ready banner instead of risking sending to the wrong conversation.
- **Persistence:** Atomic JSON storage at `~/Library/Application Support/GVMultiChat/accounts.json`.

## Keyboard Shortcuts

| Shortcut | Action |
|---|---|
| `Cmd+1` .. `Cmd+9` | Switch to channel 1–9 |
| `Cmd+R` | Reload active channel (`Cmd+Shift+R` hard reload) |
| `Cmd+N` | Add new account |
| `Cmd+\` | Toggle Expanded / Compact Icon Rail sidebar |
| `Cmd+[` / `Cmd+]` | Back / Forward in active channel |
| `Cmd+Shift+M` | Mute / unmute active channel |

## Requirements

- macOS 15.0+
- Apple Swift 6.1 Command Line Tools (no full Xcode IDE required)

## Build, Test & Package

```bash
# Run unit tests
swift test

# Build release binary
swift build -c release

# Package signed dist/GVMultiChat.app (with generated icon and Info.plist)
./scripts/build-app.sh

# Install to /Applications (optional)
cp -R dist/GVMultiChat.app /Applications/

# Launch the app (avoid launching multiple simultaneous instances with -n)
open dist/GVMultiChat.app
```

## Multi-Account Setup

1. Click **Add Account** (or press `Cmd+N`) in the sidebar footer or toolbar.
2. Search or select from **Messaging & Work**, **Popular Socials & Seller Hubs** (each shown with its brand logo), or **Custom Website**, give it a distinct name and badge color, and save.
3. Right-click any channel row in the sidebar to **Reload**, **Mute/Unmute Notifications**, **Edit**, **Move Up/Down**, or **Remove Account** (clearing its isolated WebKit cookies and storage).

## Troubleshooting

- **Notifications when running unbundled (`swift run`):** `UNUserNotificationCenter` requires a bundled `.app` with a `CFBundleIdentifier` (`com.gv.multichat`). Build and launch `dist/GVMultiChat.app` via `./scripts/build-app.sh` for desktop notifications.
- **Notifications not appearing:** Check **System Settings → Notifications → GV MultiChat** and confirm the channel is not muted (`bell.slash` icon in the sidebar). Use **Channels → Send Test Notification** (or right-click a channel → **Send Test Notification**) to verify banner delivery in one click. Notifications are suppressed only for the currently focused active tab when the GV MultiChat window is in the foreground; background tabs still notify.
- **Camera / microphone calls:** When a trusted channel requests camera or microphone access, confirm the in-app prompt and grant macOS permissions under **System Settings → Privacy & Security → Camera / Microphone**.
- **Single instance & session storage:** Always launch a single instance (`open dist/GVMultiChat.app`) rather than `open -n`, so concurrent processes do not race on `~/Library/Application Support/GVMultiChat/accounts.json` or `WKWebsiteDataStore` directories.
- **Corrupted `accounts.json`:** If `accounts.json` cannot be decoded, GV MultiChat automatically backs it up as `accounts.corrupt-<timestamp>-<id>.json` in `~/Library/Application Support/GVMultiChat/` and restores default channels.
