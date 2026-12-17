# GV MultiChat for Windows

Clean-room Windows desktop client for **GV MultiChat** built with Electron, TypeScript, and `WebContentsView` session isolation.

## Features

- **21 Built-in Non-AI Channels + Custom Website:**
  - **Messaging & Work (default 5 seeded on first launch):** Zalo, Zalo OA, Messenger, Lark (`https://www.larksuite.com/messenger`), Pancake, Telegram, WhatsApp, Discord, Slack, Microsoft Teams, Gmail
  - **Popular Socials & Seller Hubs:** Facebook, Instagram, TikTok, TikTok Shop, Threads, X, YouTube, Meta Business, Shopee Seller, Lazada Seller
  - **Custom Website:** Any `http://` or `https://` URL with automatic favicon fetch and colored monogram fallback
- **True Session Isolation per Account:** Each account runs in an isolated persistent `WebContentsView` (`session.fromPartition('persist:gvmc-' + account.id)`) so multiple Zalo, Messenger, TikTok, or Pancake accounts stay signed in independently. Views remain cached in memory for instant tab switching.
- **OAuth & Popup Support:** `setWindowOpenHandler` opens auth popups (`accounts.google.com`, `tiktok.com/passport`, `facebook.com`, `messenger.com`, `larksuite.com`, `zalo.me`, etc.) in a controlled child `BrowserWindow` sharing the same partition so `window.opener.postMessage` works seamlessly. Unrelated external links open in the default OS browser.
- **Expanded & Compact Icon-Only Rail (`Ctrl+\`):** Collapse the 240px sidebar into a 60px Icon-Only Rail with brand logos, unread badges, and the `+` Add Account button. Sidebar mode persists across restarts in `config.json`.
- **Unread Badges & Taskbar Overlay:** Parses page title counters (`(N)`) and visible DOM badge counters (`99+` cap, muted accounts excluded) across sidebar rows, footer total, and Windows taskbar overlay icon (`setOverlayIcon`).
- **Desktop Notifications & Safe Quick Reply:** Bridges web notifications to OS toast notifications with inline Quick Reply and a conversation-match safety guard so replies cannot be dispatched to a switched thread.
- **Downloads & Persistence:** Saves downloads to the user's Downloads folder without silent overwrite (`file (1).ext`) and stores account state atomically under `%APPDATA%\gv-multichat-windows\accounts.json` with corrupt-file backup recovery.

## Keyboard Shortcuts

| Shortcut | Action |
|---|---|
| `Ctrl+1` .. `Ctrl+9` | Switch to channel 1–9 |
| `Ctrl+\` | Toggle Expanded / Compact Icon-Only Sidebar |
| `Ctrl+N` | Add Account |
| `Ctrl+R` | Reload active channel (`Ctrl+Shift+R` hard reload) |
| `Ctrl+[` / `Ctrl+]` | Back / Forward in active channel |
| `Ctrl+Shift+M` | Mute / unmute active channel |

## Development & Packaging

```bash
cd windows
npm ci
npm run typecheck
npm test
npm run build
npm start
```

### Build Windows Installer & Portable `.exe`

```bash
cd windows
npm run dist:win
```

Outputs under `windows/release/`:
- `GVMultiChat-Setup-<version>.exe` (NSIS installer)
- `GVMultiChat-Portable-<version>.exe` (Standalone portable executable)

## Note for Root README

After merging the Windows PR, consider adding release download links/badges for Windows (`GVMultiChat-Setup-<version>.exe`, `GVMultiChat-Portable-<version>.exe`) and macOS (`GVMultiChat-macOS-arm64.zip`, `GVMultiChat-macOS-arm64.dmg`) to the root `README.md`.
