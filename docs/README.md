# Hub for macOS documentation

Native macOS app that pairs an Android phone with your Mac over Wi-Fi: scan a QR code and Hub runs adb pair and adb connect for you, with no cable and no typing IPs or ports. It also has a pairing-code mode, a Devices tab, and a live Logs window that groups logcat errors, warnings and crashes by the screen (route) where they happened.

## Contents

- [Try it](#try-it)
- [Features](#features)
- [Platforms and technology](#platforms-and-technology)
- [Source code](#source-code)

## Try it

- To install it yourself, follow the steps in the [README](../README.md).
- Watch the [promo video](https://drive.google.com/file/d/1A1xJy14tbL5_zsLo3SAH7rCE-cVAnuda/view).
- See the screenshots in the [README](../README.md).

## Features

- QR code pairing for Android Wireless debugging (adb pair + adb connect automatically)
- Pairing-code mode with phones discovered over Bonjour and adb mdns
- Devices tab: reconnect, disconnect, copy "flutter run -d <serial>"
- Restarts the adb server automatically when Local Network access blocks pairing
- Live Logs window (adb logcat) grouped by route with a route trail
- Collapses Flutter exceptions, Dart unhandled exceptions, Java/Kotlin and native crashes into single entries with stack traces
- Filters by app, level and text; pause, clear and copy
- Finds adb from Android Studio or Homebrew, or a custom path
- Universal DMG (Apple silicon + Intel) built by GitHub Actions
- Coming in 0.3.0: mirror a phone in its own window and control it with mouse and keyboard
- Coming in 0.3.0: Agents tab connects AI agents (MCP) to approved phones, with a stop button

## Platforms and technology

| | |
|---|---|
| Version | 0.2.0 |
| Category | Developer Tools |
| Platforms | macOS |
| Built with | Swift, SwiftUI, AppKit, Bonjour (mDNS), adb, Core Image, GitHub Actions |

## Source code

The source code is in this repository. [How it works](../README.md#how-it-works) explains the main steps.

Changes are listed in the [changelog](../CHANGELOG.md).
