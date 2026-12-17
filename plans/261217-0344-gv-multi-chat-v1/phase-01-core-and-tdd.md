---
title: "Phase 1: Core Package, Models, Persistence & TDD Suite"
status: todo
---

# Phase 1: Core Package, Models, Persistence & TDD Suite

## Overview

Initialize `Package.swift` targeting macOS 15.0+ with Swift 6.1 CLT (`GVMultiChatCore`, `GVMultiChat`, `GVMultiChatTests`), and implement the core domain types and pure utilities test-first using Swift Testing (`import Testing`).

## Requirements

- [x] `Package.swift` defines `GVMultiChatCore`, `GVMultiChat`, and `GVMultiChatTests` on macOS 15.0+.
- [x] `ChannelTemplate` supports only the 5 chat/sales presets (Zalo, Zalo OA, Messenger, Lark, Pancake) plus Custom URL — no AI channels.
- [x] `ChatAccount` stores `id`, `name`, `template`, `urlString`, `colorHex`, `isMuted`, `sortOrder`, and `createdAt`.
- [x] `AccountStore` performs atomic JSON read/write to `~/Library/Application Support/GVMultiChat/accounts.json` (and injectable path for tests), supports add/edit/remove/reorder/mute, and distinguishes first-launch missing file from saved empty array.
- [x] `SessionIdentity` deterministically maps each `ChatAccount.id` to an isolated `WKWebsiteDataStore` identifier UUID.
- [x] `UnreadTitleParser` extracts unread counts from `document.title` patterns while ignoring non-numeric parenthetical text.
- [x] `NavigationPolicyRouter` classifies in-channel/OAuth URLs vs external browser URLs vs unsafe/unsupported schemes.
- [x] `DownloadPathResolver` generates collision-free filenames in `~/Downloads` (or injectable directory).

## Implementation Steps

1. Create `Package.swift` and minimal target stubs.
2. Write failing `Testing` suites in `Tests/GVMultiChatTests/` for account store persistence, session isolation mapping, title unread parser, URL routing, and download path resolution.
3. Implement `GVMultiChatCore` modules until all tests pass under `swift test`.

## Todo

- [x] Create `Package.swift`
- [x] Write TDD test files in `Tests/GVMultiChatTests/`
- [x] Implement `GVMultiChatCore` models and utilities
- [x] Verify `swift test` passes

## Success Criteria

`swift test` executes and passes all unit tests for `GVMultiChatCore` under Swift 6.1 CLT.
