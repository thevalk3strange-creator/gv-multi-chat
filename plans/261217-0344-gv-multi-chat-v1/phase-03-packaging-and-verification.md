---
title: "Phase 3: App Icon, Bundle Script, Verification & Ship"
status: todo
---

# Phase 3: App Icon, Bundle Script, Verification & Ship

## Overview

Create a clean-room custom icon generator and `scripts/build-app.sh` to assemble and ad-hoc sign `dist/GVMultiChat.app`, verify bundle integrity and runtime behavior, run code review, and ship the PR against `main`.

## Requirements

- [x] Clean-room icon generator (`scripts/generate_icon.swift`) draws a crisp macOS squircle multi-chat icon and produces `AppIcon.icns` via `iconutil`.
- [x] `scripts/build-app.sh` builds `swift build -c release`, assembles `dist/GVMultiChat.app` (`Contents/MacOS/GVMultiChat`, `Contents/Info.plist`, `Contents/Resources/AppIcon.icns`), and signs with `codesign --force --deep --sign -`.
- [x] `Info.plist` includes bundle identifiers, macOS 15.0 minimum version, `NSCameraUsageDescription`, and `NSMicrophoneUsageDescription`.
- [x] Verification passes: `swift test`, `swift build -c release`, `./scripts/build-app.sh`, and `codesign --verify --deep --strict dist/GVMultiChat.app`.
- [x] Code review catches and fixes any Critical/Important findings; PR opened and verified against `main`.

## Implementation Steps

1. Write `scripts/generate_icon.swift` and `scripts/build-app.sh`.
2. Run `swift test`, `swift build -c release`, `./scripts/build-app.sh`, and `codesign --verify --deep --strict dist/GVMultiChat.app`.
3. Perform thorough code review of all source files and fix any issues found.
4. Update `README.md` with build/run instructions, commit on feature branch, push, and open PR against `main`.

## Todo

- [x] Implement `scripts/generate_icon.swift` and `scripts/build-app.sh`
- [x] Verify release build, `.app` bundle, and codesign
- [x] Perform code review and resolve findings
- [x] Update `README.md`, push branch, and open PR

## Success Criteria

All tests and release builds pass, `dist/GVMultiChat.app` verifies cleanly with `codesign`, and PR against `main` is open and ready to merge.
