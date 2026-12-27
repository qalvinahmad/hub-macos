<p align="center">
  <img src="Resources/AppIcon.png" width="128" alt="Hub icon">
</p>

<h1 align="center">Hub for macOS</h1>

<p align="center">
  Pair an Android phone with your Mac over Wi-Fi by scanning a QR code: no cable, no copying ports.
</p>

<p align="center">
  <a href="https://github.com/qalvinahmad/hub-macos/releases/latest"><b>⬇︎ Download the latest .dmg</b></a>
</p>

<p align="center">
  <img src="https://raw.githubusercontent.com/qalvinahmad/hub-macos/main/.github/showcase/hub-macos-promo.gif" width="720" alt="Hub for macOS: QR pairing, pairing code, devices and logs">
</p>

---

## What it does

Android 11+ has **Wireless debugging**, but pairing from the command line means reading an IP, a port and a code off the phone and typing `adb pair …`. Hub does all of that for you:

1. Hub shows a QR code.
2. On the phone, open **Developer options → Wireless debugging → Pair device with QR code** and scan it.
3. Hub finds the phone on your network, runs `adb pair` and then `adb connect`. When it's done the phone shows up in `adb devices`, `flutter devices`, Android Studio, and so on.

It also supports:

- **Pairing code mode**: for phones that can't scan, pick the phone from the list and type the 6-digit code.
- **Devices tab**: see connected devices, reconnect to phones you've already paired, disconnect, and copy `flutter run -d <serial>` in one click.

- **Allow the phone app**: click the phone icon next to a device, and [hub for Android](https://github.com/qalvinahmad/hub-android) can turn on Wireless debugging by itself when you scan. While Hub is open, that app also shows its scanner by itself.

## Mirror and agents

The **Agents** tab shows your phones' screens on the Mac and lets an agent such as Claude Code use them. It works through the [hub](https://github.com/qalvinahmad/hub) command line tool, version 0.2.0 or later:

```sh
dart install hub_flutter
```

1. Tick the phones that may be shown and controlled.
2. Click **Mirror** next to a phone. It opens in its own window, shaped like the phone, where you can click, scroll and type. **Open all in browser** shows every phone side by side. The window needs macOS 13.3 or later.
   - Drop an `.apk` on the window to install it. Photos, videos and other files are copied to the phone's Download folder.
   - **Private** opens a second screen that only the Mac shows. Pick an app there, or let an agent work in it, while the phone stays free to use (Android 10 or later).
   - Choose the frame rate at the bottom right. **Auto** follows what the phone, the Wi-Fi and the Mac can handle.
3. Choose what the agent may do, click **Copy Claude Code command** and run it in Terminal. **Copy JSON for other apps** is for clients such as Claude Desktop and Cursor.

Then ask, for example: "Open the camera on my phone, record a short video of the screen and copy my newest photo to the Mac." Files are saved in **Downloads/hub**.

An agent only gets the app of your Flutter project unless you turn on every app or files. **Stop agents** blocks all of them at once. The ticks are the same approvals as `hub allow` and `hub revoke`.

## Logs: errors, warnings, crashes and routes

Click **Logs** (⌘L) to open a live log viewer for any connected device (built on `adb logcat`):

- **Grouped by route.** The sidebar lists every screen the app visited, with counts of info, warnings, errors and crashes. A trail like `Home → Preview ⚠︎ → Profile 🔥` shows where problems happened.
- **Smart grouping.** Flutter exception boxes, Dart `Unhandled Exception`s, Java/Kotlin `FATAL EXCEPTION`s and native crashes are collapsed into one entry each, with the full stack trace on the right. Flutter `RenderFlex overflowed` messages are shown as **Layout overflow** warnings.
- **Filters.** Filter by app (or pick the app that's on screen with the scope button), by level, or by search text. You can also pause, clear and copy.

**Route tracking.** Routes are detected automatically from `go_router` (`debugLogDiagnostics: true`) and from native Android activities. For `Navigator` routes and bottom-navigation tabs, add a tiny observer to your Flutter app. The code is in the Logs sidebar under **Track Flutter routes**:

```dart
void hubRoute(String name) => debugPrint('[hub:route] $name');

class HubRouteObserver extends NavigatorObserver {
  void _log(Route<dynamic>? r) { final n = r?.settings.name; if (n != null) hubRoute(n); }
  @override void didPush(Route route, Route? previousRoute) => _log(route);
  @override void didPop(Route route, Route? previousRoute) => _log(previousRoute);
  @override void didReplace({Route? newRoute, Route? oldRoute}) => _log(newRoute);
}

// MaterialApp(navigatorObservers: [HubRouteObserver()])
// NavigationBar(onDestinationSelected: (i) { hubRoute(['/home', '/preview', '/profile'][i]); ... })
```

## Screenshots

> These images are UI illustrations recreated from the app's SwiftUI layout (same text, controls and states), not captures from a running Mac.

<p align="center"><img src="https://raw.githubusercontent.com/qalvinahmad/hub-macos/main/.github/showcase/screenshots/logs-light.png" width="860" alt="Logs window"></p>

<table align="center"><tr><td><img src="https://raw.githubusercontent.com/qalvinahmad/hub-macos/main/.github/showcase/screenshots/qr-light.png" width="260" alt="QR pairing"><br><sub>QR pairing</sub></td><td><img src="https://raw.githubusercontent.com/qalvinahmad/hub-macos/main/.github/showcase/screenshots/busy-dark.png" width="260" alt="Paired, connecting (dark)"><br><sub>Paired, connecting (dark)</sub></td><td><img src="https://raw.githubusercontent.com/qalvinahmad/hub-macos/main/.github/showcase/screenshots/code-light.png" width="260" alt="Pairing code mode"><br><sub>Pairing code mode</sub></td></tr><tr><td><img src="https://raw.githubusercontent.com/qalvinahmad/hub-macos/main/.github/showcase/screenshots/dev-light.png" width="260" alt="Devices tab"><br><sub>Devices tab</sub></td><td><img src="https://raw.githubusercontent.com/qalvinahmad/hub-macos/main/.github/showcase/screenshots/missing-light.png" width="260" alt="adb not found"><br><sub>adb not found</sub></td><td><img src="https://raw.githubusercontent.com/qalvinahmad/hub-macos/main/.github/showcase/screenshots/code-dark.png" width="260" alt="Pairing code (dark)"><br><sub>Pairing code (dark)</sub></td></tr></table>

## Requirements

- macOS 13 Ventura or newer (Apple silicon or Intel)
- `adb` from Android platform-tools. Hub finds it automatically if it was installed by Android Studio or Homebrew:
  ```sh
  brew install --cask android-platform-tools
  ```
  You can also pick a custom `adb` binary from inside the app.
- The phone and the Mac on the **same Wi-Fi network**.

## Install

1. Download `Hub-x.y.z.dmg` from [Releases](https://github.com/qalvinahmad/hub-macos/releases/latest).
2. Open it and drag **Hub** into **Applications**.
3. The first time you open it, macOS may say the app "can't be verified" because it isn't notarized yet. To open it anyway:
   - **macOS 15+:** try to open Hub once, then go to **System Settings → Privacy & Security** and click **Open Anyway**.
   - **macOS 13–14:** right-click Hub → **Open** → **Open**.
   - Or run this in Terminal:
     ```sh
     xattr -dr com.apple.quarantine /Applications/Hub.app
     ```
4. When macOS asks whether Hub may find devices on your local network, click **Allow**. Without it Hub can't see the phone.

## Build from source

```sh
git clone https://github.com/qalvinahmad/hub-macos
cd hub-macos
swift run                         # run in development
./scripts/build-dmg.sh 0.1.0      # build/Hub-0.1.0.dmg (universal)
```

Releases are built by GitHub Actions on a macOS runner. Every push to `main` publishes the DMG to the release for the version in `VERSION`. To ship a new version, bump that file.

## How it works

The QR code contains `WIFI:T:ADB;S:<service-name>;P:<password>;;`. When the phone scans it, the phone advertises a `_adb-tls-pairing._tcp` service with that name over mDNS. Hub watches for it, using both Bonjour and `adb mdns services`. As soon as the service appears, Hub runs `adb pair <ip>:<port> <password>`. Then it looks for the phone's `_adb-tls-connect._tcp` service and runs `adb connect`.

While it is open, Hub announces itself every two seconds on UDP port 8788 for hub for Android. The announcement holds the name of the Mac, never the pairing password.

## Troubleshooting

| Problem | Fix |
| --- | --- |
| Nothing happens after scanning | Check that the Mac and the phone are on the same Wi-Fi, that local network access is allowed for Hub (System Settings → Privacy & Security → Local Network), and that the network doesn't block device-to-device traffic (guest or public Wi-Fi often does). |
| `protocol fault (couldn't read status message)` / `No route to host` | The running adb server was started by an app without Local Network permission. Hub now restarts the server and retries automatically. You can also click **Restart adb server** in the Devices tab. |
| "adb wasn't found" | Install platform-tools (see above) or click **Choose adb…**. |
| Paired but not connected | Keep the Wireless debugging screen open and use **Connect** in the Devices tab with the IP:port shown on the phone. |

## Related

- [hub](https://github.com/qalvinahmad/hub): run Flutter apps on your phone by scanning a QR code, mirror phones and connect agents.
- [hub for Android](https://github.com/qalvinahmad/hub-android): the phone app for both.
