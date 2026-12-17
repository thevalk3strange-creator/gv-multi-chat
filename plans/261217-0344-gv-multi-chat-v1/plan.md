---
title: "GV MultiChat v1 (Native macOS Multi-Account Chat Wrapper)"
description: "Clean-room macOS 15.0+ Swift + SwiftUI + AppKit + WebKit multi-account chat wrapper for Zalo, Zalo OA, Messenger, Lark, and Pancake."
status: completed
priority: P1
effort: "1d"
tags: [macos, swift, swiftui, webkit, tdd]
created: 2026-12-17
---

# GV MultiChat v1

## Overview

Build `GVMultiChat`, a clean-room native macOS 15.0+ desktop application using Swift Package Manager (`Package.swift`), SwiftUI, AppKit, WebKit (`WKWebView`), and `UserNotifications`, compiling cleanly under Apple Swift 6.1 Command Line Tools (`swift build`, `swift test`) without requiring Xcode IDE.

Core focus: multi-account chat & sales channels only (Zalo, Zalo OA, Messenger, Lark, Pancake, plus custom URLs — no AI channels), each isolated in its own persistent `WKWebsiteDataStore(forIdentifier:)` session, with cached WebViews, OAuth/popup routing, file upload/download handling, unread badge extraction, desktop notifications, keyboard shortcuts, atomic JSON persistence, and a reproducible `.app` bundle script (`scripts/build-app.sh`).

## Goals

| # | Goal | Priority |
|---|---|---|
| 1 | SPM package (`GVMultiChatCore` + `GVMultiChat` + `GVMultiChatTests`) building & testing cleanly on Swift 6.1 CLT | P1 |
| 2 | Multi-account CRUD, ordering, mute, custom URLs, and atomic JSON persistence under Application Support | P1 |
| 3 | Isolated `WKWebsiteDataStore(forIdentifier:)` per account + cached `WKWebView` pool + desktop Safari UA | P1 |
| 4 | WebView delegates: popup/OAuth sheet vs external browser routing, upload open panel, non-overwriting downloads, media permissions | P1 |
| 5 | Unread badge parsing (title + DOM script), Dock badge sum, muted-aware `UNUserNotificationCenter` bridge, keyboard shortcuts | P1 |
| 6 | Reproducible `scripts/build-app.sh` producing signed `dist/GVMultiChat.app` with generated custom `.icns` and `Info.plist` | P1 |

## Architecture

- `Sources/GVMultiChatCore/`: Pure Swift + WebKit core logic (`ChannelTemplate`, `ChatAccount`, `AccountStore`, `SessionIdentity`, `UnreadTitleParser`, `NavigationPolicyRouter`, `DownloadPathResolver`, `DesktopUserAgent`, `WebViewScripts`). Fully unit-tested via Swift Testing (`import Testing`) in `Tests/GVMultiChatTests/`.
- `Sources/GVMultiChat/`: macOS SwiftUI + AppKit layer (`GVMultiChatApp`, `AppDelegate`, `MainWindowView`, `SidebarView`, `AccountRowView`, `AccountEditorSheet`, `WebViewContainerView`, `WebViewPool`, `WebViewCoordinator`, `PopupWebSheet`, `NotificationBridge`).
- `scripts/generate_icon.swift` + `scripts/build-app.sh`: Clean-room CoreGraphics icon generator (`iconutil` -> `AppIcon.icns`), release build (`swift build -c release`), `.app` bundle assembly, `Info.plist`, and ad-hoc `codesign`.

## Phases

| # | Phase | Status |
|---|---|---|
| 1 | [Phase 1: Core Package, Models, Persistence & TDD Suite](./phase-01-core-and-tdd.md) | Completed |
| 2 | [Phase 2: WebKit Pool, Delegates, Notifications & SwiftUI Shell](./phase-02-webkit-and-ui.md) | Completed |
| 3 | [Phase 3: App Icon, Bundle Script, Verification & Ship](./phase-03-packaging-and-verification.md) | Completed |

## Success Criteria

- [x] `swift test` passes all unit tests covering `AccountStore`, session isolation mapping, `UnreadTitleParser`, `NavigationPolicyRouter`, and `DownloadPathResolver`.
- [x] `swift build -c release` succeeds with zero errors and zero warnings on our package code.
- [x] `./scripts/build-app.sh` creates `dist/GVMultiChat.app` with valid `Contents/Info.plist`, `Contents/Resources/AppIcon.icns`, `Contents/MacOS/GVMultiChat`, and passes `codesign --verify --deep --strict`.
- [x] Clean-room implementation with zero references to `/Applications/MChat.app` or AI chat providers.
- [x] Tracking GitHub issue and PR against `main` created, reviewed, and verified.

<!-- slug: gv-multi-chat-v1 -->
