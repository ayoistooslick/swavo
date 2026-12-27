# SWAVO

![SWAVO](brand/png/swavo-banner-light.png)

Your phone's stuff. On your PC. Finally. And your Mac. And your iPad.

SWAVO is one continuity ecosystem for **Android, Windows, macOS, iPhone and iPad**: the apps find each
other on your Wi-Fi, pair with a six-digit code, and then stay out of your way. You pick what comes over.
After that they keep talking: files both ways, clipboard, screenshots, gallery, SWAVO MOVE, no cables and
no cloud.

No account. Nothing to sign up for. No server in the middle. Everything runs on your own devices and
your own network. One protocol (v1), three independent cores — Kotlin, C# and Swift — tested against
each other on every change.

## Download

### Android

**[SWAVO-Android-1.1.0.apk](https://github.com/ayoistooslick/swavo/releases/download/v1.1.0/SWAVO-Android-1.1.0.apk)** · Android 8.0+ (API 26) · every CPU architecture (no native code)

1. Open the APK on your phone (or download it straight onto the phone).
2. If Android asks, let your browser or file manager install unknown apps.
3. Install, open SWAVO, allow the permissions you're happy with.

The APK is signed with the standard Android debug key so it installs directly. It is not a Play Store upload.

### Windows

**[SWAVO-Setup-1.1.0.exe](https://github.com/ayoistooslick/swavo/releases/download/v1.1.0/SWAVO-Setup-1.1.0.exe)** · Windows 10 (1809+) / Windows 11, x64

1. Run the installer. It installs per-user, so no admin prompt.
2. It adds Start menu and desktop shortcuts, a "Send to phone with SWAVO" right-click entry for files and
   folders, and an entry in Apps & Features.
3. SWAVO starts in the tray. Closing the window keeps it running; quit from the tray or the You tab.

The app is self-contained: you don't need to install .NET.

### macOS

**[SWAVO-1.1.0-macOS-universal.dmg](https://github.com/ayoistooslick/swavo/releases/download/v1.1.0/SWAVO-1.1.0-macOS-universal.dmg)** · 18 MB · macOS 13 Ventura or newer · universal (Apple silicon + Intel)

1. Open the DMG and drag **SWAVO** to Applications.
2. First launch: the public build is ad-hoc signed (no paid Apple Developer certificate), so right-click
   the app and choose **Open**, or allow it under System Settings › Privacy & Security.
3. SWAVO lives in the menu bar and in the Dock. Closing the window keeps it running in the menu bar;
   quit from the menu bar or with ⌘Q.

macOS features: native SwiftUI window + menu bar extra + notifications, drag-and-drop and file picker
sending, clipboard sync while running, Desktop screenshot announcements, gallery browsing from
`~/Pictures`, SWAVO MOVE over Pictures / Movies / Music / Documents / Downloads.

### iPhone and iPad

The iOS/iPadOS app (`apple/`, SwiftUI + PhotoKit + Share extension) is a complete, buildable Xcode
project, but **there is no public download**: iOS apps can only be installed through Apple signing
(TestFlight / App Store / Ad Hoc), which needs an Apple Developer Program team. Nothing is faked:

- Build it for the Simulator yourself (`brew install xcodegen && cd apple && xcodegen generate`), or
- run the **ios-testflight** GitHub workflow with Apple Developer secrets to get a TestFlight build, or
- see [docs/apple.md](docs/apple.md) for signing, App Store Connect setup and the exact secrets required.

### Checksums

**[SHA256SUMS.txt](https://github.com/ayoistooslick/swavo/releases/download/v1.1.0/SHA256SUMS.txt)** covers the
APK, the Windows installer and the macOS DMG. Every release is on the
[releases page](https://github.com/ayoistooslick/swavo/releases).

## What SWAVO actually does

| | |
|---|---|
| **Pair once** | Six-digit code, one device shows it, the other types it. Keys are pinned after that. No account, ever. Works between any two of Android, Windows, macOS, iPhone and iPad. |
| **SWAVO MOVE** | Your phone, Mac, iPad or PC shows what it's carrying — photos, videos, documents, downloads, audio, music, contacts (Android), other files — with counts and sizes. On the other device pick categories or single items and bring them over. Originals stay where they are. |
| **Files both ways** | Any direction, any pair of platforms. Multi-file, folders keep their shape, drag-and-drop and file picker on macOS and Windows, share sheet and "Open in SWAVO" on Android, iPhone and iPad. Big files stream in 128 KB chunks; nothing is loaded into memory whole. Resume picks up where an interrupted transfer stopped. |
| **No mess** | Full SHA-256 on every file. Identical files are skipped (size + mtime + content hash). Different files with the same name become `photo (2).jpg`. Originals are never deleted or changed. |
| **Shared clipboard** | Text both ways. Only when you switch it on. Passwords, one-time codes and anything that looks like a secret stay on the device that copied them. |
| **Screenshots** | Take a screenshot on Android, iPhone/iPad or macOS. The device announces it (MediaStore observer, PhotoKit observer, Desktop watcher) and the other device gets a "request" card + notification, or auto-pulls if you enabled that. |
| **Gallery browsing** | Browse a paired device's photos and videos from the other device: thumbnails, search by name, pick a few, pull just those. On iPhone/iPad backed by PhotoKit with the system photo permission prompt; on Android by MediaStore; on macOS by `~/Pictures`. |
| **Google continuity** | The Android phone can share its Google account *names* (only if you turn it on). The PC opens Google's real sign-in with the address pre-filled, then Drive, Photos and Chrome sync are one click away. Google's OAuth device flow is there too when you bring your own client id. Passwords, cookies and tokens are never touched. |
| **Pairing that sticks** | Paired devices survive restarts and dropped Wi-Fi. They reconnect on their own when they can see each other. Forget a device and it's locked out for good, even after the other side restarts. Nothing gets sent while disconnected — it queues and goes when the link is back. |

## Supported connections

- **Local Wi-Fi / same LAN** — works today. UDP discovery on `47821`, mutual-TLS TCP on `47822`.
- **USB** — not in 1.1. Not faked.
- **Bluetooth** — discovery only was investigated; no transfer transport in 1.1. Not faked.

All devices must be on the same network (some guest/AP-isolated Wi-Fi blocks device-to-device traffic).
No internet connection is needed at any point. iPhone/iPad asks once for **Local Network** access —
allow it, or SWAVO cannot see your other devices.

## Screenshots

There are still no UI screenshots on this page, on purpose. The apps were built and their cores tested on a
Linux build machine and on GitHub's macOS runners with no physical Android device, iPhone, iPad or Windows
desktop attached, so the screens have not been captured in a running state and I'm not going to draw fake
ones. 1.1 adds a macOS runner that compiles the SwiftUI views, runs the Swift core tests over
Network.framework, builds and inspects the universal DMG, and builds the iOS app + share extension for the
Simulator — see [docs/testing.md](docs/testing.md) for exactly what has and hasn't been run.

## Getting started

1. Install SWAVO on two or more devices (Android APK, Windows installer, macOS DMG, and iPhone/iPad via
   TestFlight or a local Xcode build).
2. Put them on the same Wi-Fi and open SWAVO on both.
3. On one device tap **show a pairing code**. Type the six digits on the other. Both say paired.
4. New device? Open **SWAVO MOVE** on it, pick what's coming with you, and bring it over.
5. Everything else lives in the tabs/sidebar: **Devices**, **Transfers**, **Gallery**, **SWAVO MOVE**,
   **Clipboard**, **Settings**.

## Requirements

- **Android:** 8.0 Oreo (API 26) or newer. Notification permission on Android 13+. Photos/videos/audio/contacts permissions only when you use features that need them.
- **Windows:** Windows 10 version 1809 or newer, or Windows 11, x64.
- **macOS:** 13 Ventura or newer, Apple silicon or Intel.
- **iPhone / iPad:** iOS / iPadOS 16 or newer. Photo Library permission for gallery, screenshots and MOVE; Local Network permission for everything.
- **Network:** all devices on the same Wi-Fi/LAN with client isolation off.

## Build from source

You need JDK 17, Android SDK (platform 34, build-tools 34.0.0), .NET 8 SDK, Xcode 15+ / Swift 5.9+ (macOS
only for the Apple apps; the Swift core also builds with Swift 6.0 on Linux), XcodeGen (`brew install
xcodegen`), Node.js (only to re-render brand PNGs), NSIS 3 (Windows installer), Python 3.10+ (interop suite).

```bash
# Android: core tests, CLI jar, release APK
cd android
./gradlew :core:test :cli:fatJar :app:assembleRelease
# APK -> android/app/build/outputs/apk/release/app-release.apk

# .NET: core tests, CLI, WPF app, installer
cd windows
dotnet test tests/Swavo.Core.Tests -c Release
dotnet publish src/Swavo.App/Swavo.App.csproj -c Release -r win-x64 --self-contained -o ../dist/win
cd ..
makensis installer/swavo.nsi          # -> dist/SWAVO-Setup-1.1.0.exe

# Swift core: unit tests (Linux uses OpenSSL, macOS uses Network.framework)
cd apple
swift test                             # 27 tests: crypto, PKCS#12, pairing, transfers, MOVE, gallery, revoke
swift build -c release --product swavo-node

# macOS app: SwiftUI views + menu bar app + universal DMG (ad-hoc signed unless secrets are set)
./apple/Scripts/make_macos_dmg.sh      # -> dist/SWAVO-1.1.0-macOS-universal.dmg

# iOS/iPadOS app + share extension (Simulator build; device/TestFlight needs Apple Developer signing)
cd apple && xcodegen generate
xcodebuild -project SwavoIOS.xcodeproj -scheme SwavoIOS -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath build/ios CODE_SIGNING_ALLOWED=NO build

# Cross-language interop suite: Kotlin, .NET and Swift nodes against each other
cd ..
python3 tests/interop/interop_test.py  # kotlin-dotnet, swift-dotnet, kotlin-swift, swift-swift
```

Brand PNGs and icons are generated from the SVGs in `brand/`:

```bash
npm i sharp png-to-ico && node brand/render.mjs
```

CLI nodes (`android/cli`, `windows/src/Swavo.Cli`, `apple/Sources/swavo-node`) speak the real protocol and
are what the tests drive. They're also handy for debugging:
`java -jar swavo-link-cli.jar --help`, `dotnet swavo-link-cli.dll --help`, `swavo-node --help`.

## How it's put together

```
android/                 Kotlin
  core/                  protocol, crypto, discovery, pairing, links, transfers, MOVE/gallery/clipboard logic (pure JVM)
  app/                   Android app: plain Views, foreground service, MediaStore/Contacts/AccountManager providers
  cli/                   JVM node with a line-command interface — used by the interop suite
windows/                 C# / .NET 8
  src/Swavo.Core/        mirror of the Kotlin core: same protocol, same on-disk state format
  src/Swavo.App/         WPF app (tray icon, clipboard watch, drag-drop, gallery, MOVE, Google sign-in)
  src/Swavo.Cli/         .NET node for the interop suite
  tests/Swavo.Core.Tests xUnit tests
apple/                   Swift (SwiftPM package SwavoApple + XcodeGen project for iOS)
  Sources/SwavoCore/     protocol core: Model, Crypto, Der, Sha256Stream, Store, Frames, Transport,
                         OpenSSLTransport (Linux), NetworkTransport + Pkcs12 (Apple), Sources, Node
  Sources/CSwavoOpenSSL/ Linux TLS + 3DES shim over OpenSSL (empty on Apple)
  Sources/swavo-node/    Swift node CLI — driven by the interop suite
  Sources/SwavoUI/       shared SwiftUI views + AppModel (Devices, Transfers, Gallery, MOVE, Clipboard, Settings)
  Sources/SwavoMac/      macOS app: @main SwiftUI app, menu bar extra, clipboard watch, Desktop screenshot
                         watcher, notifications, MacMoveProvider
  Sources/SwavoIOS/      iOS/iPadOS app: @main SwiftUI app, PhotoKit gallery + MOVE, ShareInbox, runtime
  Sources/SwavoShare/    share extension (ShareViewController)
  Tests/SwavoCoreTests/  XCTest suite (mirrors CoreTest.kt + PKCS#12 tests)
  Resources/, Scripts/   Info.plists, entitlements, iOS assets, DMG script
  project.yml            XcodeGen spec for SwavoIOS + SwavoShare
tests/interop/           Python suite driving Kotlin, .NET and Swift nodes against each other
brand/                   logo SVG sources, rendered PNGs, icons, render script
installer/               NSIS script for the Windows installer
docs/                    protocol, architecture, Apple guide, installation, troubleshooting, limitations, testing
```

The idea is simple: **one protocol, three independent implementations, tested against each other.** The
apps never share code, only the wire format and the state file layout. If they disagree, the interop suite
fails.

- [docs/architecture.md](docs/architecture.md) — components, data flow, state on disk, extensibility.
- [docs/protocol.md](docs/protocol.md) — frames, message types, handshake, pairing, transfers, resume.
- [docs/apple.md](docs/apple.md) — macOS and iOS/iPadOS builds, signing, notarisation, TestFlight, entitlements.
- [docs/installation.md](docs/installation.md) — installing on all five platforms.
- [docs/troubleshooting.md](docs/troubleshooting.md) — symptom → fix table for every platform.
- [docs/google-continuity.md](docs/google-continuity.md) — what's legal to automate and what isn't.
- [docs/limitations.md](docs/limitations.md) — the honest list.
- [docs/testing.md](docs/testing.md) — every test, what it proves, and what has not been run on hardware.

## Security & privacy

- **Transport:** mutual TLS 1.3/1.2 with self-signed ECDSA P-256 certificates, pinned by SHA-256 fingerprint.
  Only paired devices complete the link handshake; unpaired ones are dropped before any data flows.
  Same identity and certificate format on all three cores (OpenSSL, JCA, SslStream, Network.framework).
- **Pairing:** six-digit code, valid two minutes, single use. The link key is derived from an ephemeral ECDH
  exchange through HKDF-SHA256 and proven with HMAC on both sides. Revoking a device deletes the key and
  refuses its certificate — immediately, and after restarts.
- **On the wire:** every file carries its SHA-256; the receiver checks it and fails the item if it doesn't
  match. Paths from the peer are sanitised (no traversal, Windows-reserved names handled).
- **Apple identity:** the device key never leaves the app's private storage; macOS asks the user before
  SWAVO reads Desktop/Documents/Downloads/Pictures, and iOS asks for Photo Library and Local Network access.
- **Clipboard:** off by default. Filtered before it leaves the device (codes, passwords, keys, card numbers).
- **Local data:** state lives in the app's private storage (`filesDir/state` on Android,
  `%LOCALAPPDATA%\SWAVO\state` on Windows, `~/Library/Application Support/SWAVO` on macOS,
  `Documents/SWAVO` on iOS — visible in the Files app). No telemetry, no analytics, no servers.
- **No secrets in the repo:** signing keys are generated at build time or supplied as GitHub secrets; CI uses
  GitHub's own token. The public macOS DMG is ad-hoc signed, never mislabelled as Developer ID.

## Known limitations

Read [docs/limitations.md](docs/limitations.md) for the full list. The short version:

- Same LAN only. No USB transport, no Bluetooth transport, no relay over the internet.
- macOS DMG from GitHub is ad-hoc signed: Gatekeeper requires right-click › Open on first launch. Developer ID
  signing + notarisation are wired into the release workflow and run when Apple secrets are configured.
- iPhone/iPad has no public download: iOS needs Apple Developer signing. The project, TestFlight workflow and
  Apple guide are in the repo; nothing is claimed to be signed that isn't.
- iOS does not allow background clipboard monitoring or long-running background servers; SWAVO asks iOS for
  the standard grace period to finish an active transfer when you leave the app.
- Google continuity is Android account-name sharing + Google's real browser sign-in + optional device flow. It
  cannot and does not move your Google session to another device.
- The GUIs compile and are packaged (and the iOS app builds for the Simulator on CI), but were not clicked
  through on physical hardware during this release. The protocol, transfers and CLI nodes are tested end to
  end, including Swift↔Kotlin and Swift↔.NET.

## Troubleshooting

| What you see | What to try |
|---|---|
| "nobody's in range yet" / no nearby devices | Same Wi-Fi network? Guest Wi-Fi and many routers isolate clients — turn off AP isolation or use a hotspot. Allow SWAVO on UDP `47821` and TCP `47822` in the firewall. On iPhone/iPad and macOS allow **Local Network** in System Settings / Settings › Privacy. |
| Pairing code rejected | Codes last two minutes and work once. Show a fresh code on the device that starts pairing. |
| Connected, then drops | Aggressive battery savers: on Android allow SWAVO to ignore battery optimisation; on iOS keep SWAVO open during long transfers (iOS suspends local servers in the background); on Windows turn off "pause" on the network. |
| macOS says the app is damaged or from an unidentified developer | The public DMG is ad-hoc signed. Right-click SWAVO.app › Open (or System Settings › Privacy & Security › Open Anyway). Developer-signed builds notarised with Developer ID do not need this. |
| macOS cannot see Desktop screenshots | System Settings › Privacy & Security › Files & Folders / Screen Recording, allow SWAVO access to the Desktop folder. |
| iPhone gallery is empty on the other device | Settings › Privacy & Security › Photos: allow SWAVO "Full Access" or "Limited Access" (with Limited, pick photos in the picker). Then reopen the Gallery tab. |
| Transfers stall when iPhone goes to the background | iOS suspends local network servers shortly after the app leaves the foreground. Keep SWAVO open, or reopen it — resumes continue from the partial file. |
| Clipboard not syncing on iPhone | iOS blocks background clipboard reads. Use **Clipboard › Send current clipboard** (iOS shows its paste prompt, that's expected) or type text and tap **Send typed text**. |
| Windows Installer didn't add the right-click entry | It's registered for files (`*`) and folders only, per-user. Re-run the installer if you removed it. |
| APK won't install | Android 8.0+? Allow "install unknown apps" for the app you're opening it from. |

More in [docs/troubleshooting.md](docs/troubleshooting.md).

## Roadmap

- Run and capture the GUIs on real hardware (Android, Windows, macOS, iPhone, iPad); add screenshots to this README.
- Notarised Developer ID macOS builds and a TestFlight build once Apple Developer credentials are configured (workflows are ready).
- Run the interop suite with a physical iPhone/iPad and Mac on the same LAN.
- Bluetooth LE transport for pairing-adjacent small payloads (clipboard, notifications) when Wi-Fi isn't there.
- USB tethering / USB transport.
- Notification sync, browser bookmarks, calendar migration (the core is message-type based; new types are additive).
- Android 15 foreground-service changes, and a Play-signed build for people who prefer that.

## Contributing

It's a small codebase with a clear split: Kotlin in `android/`, C# in `windows/`, Swift in `apple/`, one
protocol in between. Read [docs/protocol.md](docs/protocol.md) first. Rules: prove features with tests (the
interop suite is the source of truth for cross-device behaviour), never fake a feature, never weaken security,
and keep all three implementations in step. Open an issue before a big change; small fixes and new tests are
always welcome.

## License

MIT © 2026 Ayodele Ayokunle David ([@ayoistooslick](https://github.com/ayoistooslick)). See [LICENSE](LICENSE).
