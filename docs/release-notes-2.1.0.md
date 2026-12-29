# SWAVO 2.1.0 — Liquid Interface Evolution & Universal Platform Expansion

Released 2026-12-29. Protocol v1, pairing keys, state formats and security are unchanged; 2.0 and
1.x devices stay compatible.

## Highlights

- **Liquid Interface** across every client. Glass surfaces are used only on functional layers
  (sidebar, navigation bar, toast, dialogs) over a warm ambient gradient; text-heavy pages stay on
  regular surfaces for contrast. Light and dark themes, WCAG AA text contrast, and reduced-motion
  handling are kept.
- **A real notification system** on every platform, driven by one shared policy (C#, Swift, Kotlin):
  grouped threads, offers with **Take it / No thanks** actions, transfer progress coalescing,
  per-category preferences, deep links, and strict privacy rules — never clipboard text, never file
  names, never fake OS notifications.
  See [notifications.md](notifications.md).
- **SWAVO for Linux**: a new Avalonia desktop app built on the shared C# core, with Devices,
  Transfers, Gallery, SWAVO MOVE, Clipboard and Settings pages, native Freedesktop notifications over
  D-Bus, tray-free desktop integration, drag-and-drop and manual pairing. Packages: `.deb`, `.rpm`,
  AppImage and Flatpak bundle. See [linux.md](linux.md).
- **ChromeOS**: the Android app now declares resizeable windows, keyboard/mouse support without a
  required touchscreen, and space for desktop-sized layouts; the Linux app can be installed in the
  Linux container. Manual pairing with `swavo://pair?` links works where UDP discovery is blocked.
  See [chromebook.md](chromebook.md).
- **Manual pairing links** (`swavo://pair?h=…&p=…&s=…&c=…`) in C#, Swift and Kotlin, handled by
  every client, including the Windows and Android apps and the macOS/iOS URL schemes.
- **Windows**: native Windows toast notifications with action buttons and grouping, redesigned
  glass sidebar and top chrome, in-app toast card, keyboard shortcuts (Ctrl+1…5, Ctrl+P), manual
  pairing dialog, notification preferences in Settings.
- **Android**: notification channels for devices, transfers, clipboard and errors, actions from
  notifications, notification preferences and a test button, manual pairing dialog, `swavo://`
  intent filter, glass navigation bar and ambient background, wide-screen layout.
- **macOS / iOS / iPadOS**: `UNUserNotificationCenter` delivery with categories, threads and deep
  links; clipboard notifications no longer contain clipboard text; notification preferences; manual
  pairing sheet; glass tokens and ambient background.

## Platforms and artifacts

| Platform | Artifact |
|---|---|
| Android 8.0+ (phones, tablets, ChromeOS) | `SWAVO-Android-2.1.0.apk` (versionCode 4, debug-key signed for sideloading) |
| Windows 10/11 x64 | `SWAVO-Setup-2.1.0.exe` (2.1.0.0, unsigned unless signing secrets are set; tray toasts via WinRT) |
| macOS 13+ (universal) | `SWAVO-2.1.0-macOS-universal.dmg` (2.1.0 build 4, ad-hoc signed unless Apple secrets are set) |
| Linux x86_64 | `swavo_2.1.0_amd64.deb`, `SWAVO-2.1.0-x86_64.AppImage`, `swavo-2.1.0-1.x86_64.rpm`, `SWAVO-2.1.0-x86_64.flatpak` |
| iPhone / iPad | Build with Xcode or TestFlight — see [apple.md](apple.md) |

`SHA256SUMS.txt` covers every package and installer. The 15 Linux screenshots (`linux-*.png`) are
separate release assets, not part of `SHA256SUMS.txt`.

## Verification and limits

Checked in CI on 2026-12-29 (all jobs passed): C# core tests (27, including notification policy and
a real D-Bus exchange against a mock Freedesktop notification server), Kotlin core tests and
debug-key signed release APK, kotlin/dotnet/swift interop suite, WPF app and NSIS installer with
verified metadata, Linux Avalonia app build, 15 headless screenshot renders, desktop entry and
AppStream validation, `.deb`/AppImage/RPM/Flatpak builds, Swift core tests (including 5 notification
policy tests), SwiftUI SwavoMac app and universal DMG, and the iOS simulator app with its share
extension.

Not verified: real OS notification display on physical devices, real two-device transfers involving
a Linux desktop or Chromebook, Chromebook window management, ARM64 Linux packages, and code signing.
The Linux screenshots are headless Avalonia/Skia renders of the real app with seeded state, not
photos of a desktop session. Full detail: [limitations.md](limitations.md).
