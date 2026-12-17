# GV MultiChat

Clean-room native macOS (15.0+) multi-account chat & sales channel wrapper built with Swift, SwiftUI, AppKit, WebKit (`WKWebView`), and `UserNotifications`.

## Features

- **Built-in chat & sales presets:**
  - **Zalo** (`https://chat.zalo.me`)
  - **Zalo OA** (`https://oa.zalo.me/manage/oa`)
  - **Messenger** (`https://www.messenger.com`)
  - **Lark** (`https://hjpfp47tqaja.jp.larksuite.com/next/messenger`)
  - **Pancake** (`https://pancake.vn`)
  - **Custom Channel** (any `http://` or `https://` URL)
- **Multi-account session isolation:** Add multiple accounts for the same service (e.g., 2 Zalo accounts, 2 Messenger accounts). Each account uses an isolated persistent `WKWebsiteDataStore(forIdentifier: account.id)` so cookies and logins never collide.
- **Instant switching:** Cached `WKWebView` pool keeps active channels loaded in memory.
- **Desktop WebKit integration:**
  - Desktop Safari/macOS User-Agent
  - Controlled OAuth/channel popup sheet sharing the account's session vs. external links opened in default browser
  - File upload picker (`NSOpenPanel`) and non-overwriting downloads saved to `~/Downloads`
  - Camera & microphone permission support for voice/video calls
  - Unread badge extraction (page title + DOM selectors), Dock tile badge sum, and muted/inactive-aware `UNUserNotificationCenter` desktop notifications
- **Persistence:** Atomic JSON storage at `~/Library/Application Support/GVMultiChat/accounts.json`.

## Keyboard Shortcuts

| Shortcut | Action |
|---|---|
| `Cmd+1` .. `Cmd+9` | Switch to channel 1–9 |
| `Cmd+R` | Reload active channel (`Cmd+Shift+R` hard reload) |
| `Cmd+N` | Add new account |
| `Cmd+\` | Toggle sidebar |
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

# Launch the app
open dist/GVMultiChat.app
```
