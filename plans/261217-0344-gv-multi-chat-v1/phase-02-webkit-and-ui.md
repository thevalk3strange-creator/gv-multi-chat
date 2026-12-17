---
title: "Phase 2: WebKit Pool, Delegates, Notifications & SwiftUI Shell"
status: todo
---

# Phase 2: WebKit Pool, Delegates, Notifications & SwiftUI Shell

## Overview

Build the macOS SwiftUI + AppKit UI, persistent `WKWebView` pool per account, WebKit UI/navigation/download delegates, injected unread + `Notification` bridge, `UNUserNotificationCenter` integration, and keyboard shortcuts.

## Requirements

- [x] `WebViewPool` lazily creates and caches one `WKWebView` per account using `WKWebsiteDataStore(forIdentifier: account.id)` and desktop Safari User-Agent.
- [x] Instant tab switching without reloading existing WebViews; clean teardown on account removal (stopping loads and removing weak-wrapped script handlers).
- [x] `WKUIDelegate` handles `createWebViewWith` (OAuth/same-family popup sheet sharing the account's data store vs external browser via `NSWorkspace.shared.open`), `runOpenPanelWith` (`NSOpenPanel`), and `requestMediaCapturePermissionFor` (camera/microphone).
- [x] `WKDownloadDelegate` handles `WKNavigationResponse` / `WKNavigationAction` downloads and saves to `~/Downloads` via `DownloadPathResolver` without overwriting existing files, surfacing download status cleanly.
- [x] Injected user script extracts unread counts (title + DOM badge selectors) and hooks `window.Notification`, posting to `WKScriptMessageHandler`.
- [x] Dock badge (`NSApp.dockTile.badgeLabel`) shows summed unread count; `UNUserNotificationCenter` posts desktop notifications only when app window is inactive and account is unmuted (guarded safely when running unbundled).
- [x] SwiftUI `NavigationSplitView` (collapsible sidebar with `Cmd+\`), account switcher (`Cmd+1..9`), reload (`Cmd+R`), add/edit account sheet (`Cmd+N`), reorder, mute toggle, and delete confirmation.

## Implementation Steps

1. Implement `WebViewScripts`, `WebViewPool`, `WebViewCoordinator`, and `PopupWebSheet`.
2. Implement `NotificationBridge` and `AppDelegate` (dock badge + notification click routing + bundle safety guard).
3. Implement `AppViewModel` bridging `AccountStore`, `WebViewPool`, and `NotificationBridge`.
4. Implement SwiftUI views (`MainWindowView`, `SidebarView`, `AccountRowView`, `AccountEditorSheet`, `WebViewContainerView`) and keyboard shortcut commands (`GVMultiChatApp`).

## Todo

- [x] Implement WebKit pool and delegates
- [x] Implement NotificationBridge and Dock badge updates
- [x] Implement SwiftUI sidebar, editor sheet, and commands
- [x] Verify `swift build` and `swift test` pass

## Success Criteria

`swift build` compiles cleanly with zero errors and `swift test` remains green.
