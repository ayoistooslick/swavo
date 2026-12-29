# Changelog

## 2.1.0 — 2026-12-28

Liquid Interface Evolution & Universal Platform Expansion. Protocol v1, security, state formats and
existing features are preserved. Full notes: `docs/release-notes-2.1.0.md`.

### Added

- **Liquid Interface design** on Windows, macOS, iOS/iPadOS, Android and the new Linux app: glass
  surfaces only on functional layers (sidebar/navigation, dialogs, toasts) over ambient gradients,
  light/dark tokens, reduced-motion support.
- **Shared notification system** with C#, Swift and Kotlin policy implementations: privacy-safe
  text, grouping/threads, offers with Take it / No thanks actions, transfer progress coalescing,
  dedupe, deep links, per-category preferences and a test notification. Platform delivery:
  Freedesktop D-Bus (Linux), WinRT toasts with tray fallback (Windows), UNUserNotificationCenter
  (macOS/iOS/iPadOS), NotificationManager channels (Android/ChromeOS). Docs: `docs/notifications.md`.
- **SWAVO for Linux** (Avalonia/.NET 8, shared C# core): Devices, Transfers, Gallery, SWAVO MOVE,
  Clipboard, Settings; Freedesktop notifications; drag-and-drop; manual pairing. Packaging:
  `.deb`, AppImage, `.rpm`, Flatpak manifest, desktop entry, AppStream metadata, icons. Docs:
  `docs/linux.md`.
- **ChromeOS support**: resizeable Android app without required touchscreen, wide-screen layout,
  `swavo://` intent filter, manual pairing fallback, and Linux/Crostini option. Docs:
  `docs/chromebook.md`.
- **Manual pairing links** `swavo://pair?h=…&p=…&s=…&c=…` in C#, Swift and Kotlin; URL schemes for
  Windows, macOS, iOS and Android.
- **Tests**: notification policy and D-Bus client tests (C#), Swift policy tests, Kotlin policy
  tests, and a mock Freedesktop notification server (`tests/notifications/mock_dbus.py`).
- **Screenshots**: 15 headless Avalonia renders of the Linux app in `docs/screenshots/`.
- CI Linux job: build, tests, screenshot rendering, package builds; release workflow publishes
  Linux packages.

### Changed

- Windows installer/App now register the `swavo://` protocol and the `SWAVO.Desktop`
  AppUserModelID; Windows app targets `net8.0-windows10.0.19041.0`.
- Android versionCode 4; macOS build 4; all clients report 2.1.0.
- Apple clipboard notifications no longer include clipboard text (privacy fix).

## 2.0.0 — 2026-12-28

A complete product design, UX, brand and release-engineering overhaul. Protocol v1, security, state formats
and every existing feature are preserved; 1.x and 2.0 devices stay compatible. Full notes:
`docs/release-notes-2.0.0.md`.

### Added

- **Redrawn SW signature and wordmark**: one consistent 16-unit stroke weight, matched cap height and
  baseline across SW and AVO, tight optical spacing, standalone SW symbol and app icon. Updated light/dark
  wordmarks, symbols, banners, app icon, round icon and monochrome status mark in `brand/`; `render.mjs` now
  also copies every generated asset into the Android, Windows, iOS and SwiftUI resources.
- **Shared design language** (`docs/design.md`): warm paper/ink palette with one orange signal colour,
  adaptive light/dark tokens, 4 px spacing grid, 14 px cards, hairline borders, native typography and
  platform icon sets.
- **SwiftUI redesign** (macOS + iOS): sidebar with brand header and connection footer, adaptive themes, page
  headers, first-run onboarding with three pairing steps, redesigned devices, transfers, gallery, MOVE,
  clipboard and settings screens, consistent empty/loading/error states.
- **WPF redesign** (Windows): left sidebar layout with wordmark, grouped navigation, tip and live status
  footer; system light/dark theme support at launch; new button, input, card and typography tokens; first-run
  onboarding; clearer empty states and error colours.
- **Android redesign**: system dark theme support, redesigned tab bar and status pill, onboarding hero,
  section labels and updated controls/typography on the shared tokens, plus a dark wordmark drawable.
- **Windows installer metadata and signing support**: NSIS product/file metadata, branded welcome page,
  InstallLocation/QuietUninstallString, metadata checks in CI and release, and optional Authenticode signing
  of both `Swavo.exe` and the installer through repository secrets, verified with
  `Get-AuthenticodeSignature`. Documented in `docs/windows-signing.md`; no certificate is committed.
- **README rebuilt** around the new banner, download table, pairing/transfer walkthroughs, privacy,
  requirements, installation, developer setup, architecture, testing, limitations, roadmap and contributing.
- New `docs/release-notes-2.0.0.md`.

### Changed

- Version 2.0.0 everywhere: Android versionName 2.0.0 / versionCode 3, Windows assemblies 2.0.0.0, macOS/iOS
  marketing version 2.0.0 build 3, installer `SWAVO-Setup-2.0.0.exe`, APK `SWAVO-Android-2.0.0.apk`, DMG
  `SWAVO-2.0.0-macOS-universal.dmg`, release tag `v2.0.0`.
- `brand/render.mjs` requires its dependencies via `brand/package.json` (`cd brand && npm install && node render.mjs`).

### Not verified

- GUIs were compiled and packaged in CI but not clicked through on physical Android, Windows, macOS, iPhone
  or iPad hardware; theme switching, resize, text scaling and touch/keyboard interaction need a manual pass.
- No genuine application screenshots were produced; the README uses real brand artwork only.
- Windows installer is unsigned until real signing credentials are configured; SmartScreen will warn on
  2.0.0. macOS remains ad-hoc signed and iOS has no public build without Apple Developer credentials.

## 1.1.0 — 2026-12-27

Adds macOS, iPhone and iPad to the ecosystem. Protocol v1 is unchanged; Android 1.0↔1.1 and Windows
1.0↔1.1 stay compatible. Full notes: `docs/release-notes-1.1.0.md`.

### Added

- **Swift protocol core** (`apple/`, SwiftPM package `SwavoApple`): full v1 node — ECDSA P-256 identity +
  self-signed X.509, UDP discovery, mutual TLS links, 6-digit pairing with ECDH → HKDF-SHA256 link keys, HMAC
  link auth, pinned fingerprints, auto-reconnect, revoke, 128 KB chunked streaming transfers, SHA-256
  integrity, duplicate skip, `name (2).ext` conflicts, partial-file resume, cancel/retry, clipboard with
  secret filter, gallery, MOVE, screenshot notices, Google account names.
- **Transport backends**: Network.framework on macOS/iOS (in-memory PKCS#12 `SecIdentity`, peer chain from
  TLS metadata) and OpenSSL on Linux via a C shim; `swavo-node` CLI node for the interop suite.
- **Swift tests**: 27 XCTests including RFC 5869 HKDF, PKCS#12 KDF vectors, `openssl pkcs12` import, pairing,
  reconnect, revoke, transfers, large files, duplicates, conflicts, resume, manual accept/reject/cancel,
  clipboard gating, gallery, MOVE, screenshots, accounts, settings.
- **macOS app** (`SwavoMac` + shared `SwavoUI`): SwiftUI window (Devices, Transfers, Gallery, SWAVO MOVE,
  Clipboard, Settings), menu bar extra, Settings scene, drag-and-drop and file picker sending, clipboard
  watcher, Desktop screenshot watcher, notifications, `MacMoveProvider` over Pictures/Movies/Music/Documents/
  Downloads, gallery from `~/Pictures`, default destination `~/Downloads/SWAVO`.
- **iPhone/iPad app** (`SwavoIOS` + `SwavoShare`): SwiftUI tabs over the shared UI, PhotoKit gallery and MOVE
  (Photos/Videos/Documents), thumbnails and user-authorised pulls, share extension feeding an App Group inbox,
  "Open in SWAVO" via Files, explicit clipboard send / incoming write, Local notifications, background
  grace-period task, screenshot recognition via PhotoKit.
- **Packaging**: `apple/Scripts/make_macos_dmg.sh` builds a universal (arm64 + x86_64) `SWAVO.app` with the
  shared brand icon and packages `SWAVO-1.1.0-macOS-universal.dmg`; optional Developer ID signing (hardened
  runtime) + notarisation/stapling when Apple secrets are configured, ad-hoc otherwise (stated in logs).
- **XcodeGen project** (`apple/project.yml`): `SwavoIOS` (`com.swavo.app`) and `SwavoShare`
  (`com.swavo.app.share`) with App Group `group.com.swavo.app`, Info.plists, entitlements, App Icon set.
- **CI / release**: `ci.yml` gains an interop job including the Swift node (308 checks across kotlin-dotnet,
  swift-dotnet, kotlin-swift, swift-swift), an `apple` job (`swift test` on macOS, SwavoMac build, universal
  DMG build + lipo/plutil/codesign/mount checks) and an `ios` job (XcodeGen + Simulator build, appex checks);
  `release.yml` builds and publishes the macOS DMG with the APK and installer; new `ios-testflight.yml`
  archives/exports/uploads when Apple Developer secrets exist and otherwise verifies the simulator build only.
- **Docs**: new `docs/apple.md`, `docs/installation.md`, `docs/troubleshooting.md`, release notes; updated
  README, architecture, protocol, limitations and testing docs for all platforms and three cores.

### Changed

- Version 1.1.0 everywhere (Android versionName 1.1.0 / versionCode 2, Windows assemblies 1.1.0.0, macOS/iOS
  1.1.0 build 2, installer output `SWAVO-Setup-1.1.0.exe`, APK asset `SWAVO-Android-1.1.0.apk`).
- `SwavoUI` exported as a SwiftPM library product and linked (with `SwavoCore`) by the iOS project.
- `swavo-node` snapshot accessors for transfers/peers/clipboard in the interop CLI protocol.
- Transfer-cancel tests (Kotlin and .NET) now cancel a manually-accepted offer so they cannot race a fast
  loopback transfer; the Android MOVE test reports the returned categories on failure.

### Not verified (honest notes)

- Apple GUIs were compiled and packaged on GitHub macOS runners but not run on physical Macs, iPhones or
  iPads; the share extension was not run in a real share sheet. See `docs/testing.md`.
- No Apple Developer credentials are configured: the public macOS DMG is ad-hoc signed and there is no public
  iOS download / TestFlight build. Signing, notarisation and TestFlight steps are documented in
  `docs/apple.md` and wired to repository secrets.

## 1.0.0 — 2026-12-26

First release.

### Added

- **Protocol v1**: UDP discovery (`47821`), mutual-TLS TCP links (`47822`), 6-digit pairing with ephemeral
  ECDH → HKDF-SHA256 link keys, HMAC link authentication, pinned fingerprints, auto-reconnect, revoke.
- **Android app** (`app.swavo.android`, minSdk 26, targetSdk 34, versionName 1.0.0): pairing, SWAVO MOVE
  overview, send via picker and share sheet, shared clipboard (foreground), screenshot detection, gallery and
  contacts providers, Google account name sharing, foreground service, settings, battery settings shortcut.
- **Windows app** (WPF + tray, self-contained x64): home/pairing, MOVE with category and item selection,
  send (files, folders, drag-drop, context menu `--send`), clipboard sync + history, gallery browser with
  thumbnails/search/auto-grab, Google sign-in (browser prefill + optional OAuth device flow), settings,
  start-with-Windows, single instance, native notifications.
- **Shared core** in Kotlin (`android/core`) and C# (`windows/src/Swavo.Core`) with identical state files:
  chunked streaming transfers (128 KB), SHA-256 integrity, duplicate skipping, `name (2).ext` conflicts,
  partial-file resume across restarts/kills, transfer history, cancel/retry.
- **CLI nodes** (`android/cli`, `windows/src/Swavo.Cli`) used by the tests and for debugging.
- **Tests**: 23 Kotlin core tests, 19 .NET core tests, 77-check cross-language interop suite.
- **Brand**: original SVG logo (signature SW + drawn "avo" + orange stop), light/dark wordmark and banner,
  app icons (PNG, Windows `.ico`, Android adaptive + mipmaps, notification mark), `brand/render.mjs`.
- **Packaging & CI**: NSIS installer script, GitHub Actions for CI (tests, APK, installer, interop) and
  releases (build, checksum, publish), release notes, docs.

### Fixed during testing

- Screenshot auto-pull deadlock (listener callback ran on the link reader thread and called back into it).
- Revoke vs. handshake race could leave an orphan live link; peer removal and link registration now share a
  lock and late handshakes for removed peers are closed.
