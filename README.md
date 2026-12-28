# SWAVO

![SWAVO — move in. stay in sync.](brand/png/swavo-banner-dark.png)

**Your phone, your PC and your Mac — together on your own Wi-Fi.** SWAVO is a local-first continuity app for
Android, Windows, macOS, iPhone and iPad. Pair two devices once with a six-digit code, then send files both
ways, share clipboard text, browse photos, grab screenshots and bring your things to a new device with
SWAVO MOVE. No account. No server. No cloud.

<p>
  <a href="https://github.com/ayoistooslick/swavo/releases/tag/v2.0.0"><strong>Download SWAVO 2.0.0</strong></a>
  &nbsp;·&nbsp;
  <a href="docs/architecture.md">Architecture</a>
  &nbsp;·&nbsp;
  <a href="docs/protocol.md">Protocol</a>
  &nbsp;·&nbsp;
  <a href="docs/limitations.md">Limitations</a>
  &nbsp;·&nbsp;
  <a href="docs/testing.md">Testing</a>
</p>

---

## What SWAVO does

| | |
|---|---|
| **Pair once, stay connected** | Show a six-digit code on one device and type it on the other. Keys are pinned. Paired devices reconnect by themselves after restarts and dropped Wi-Fi. |
| **Send files both ways** | Any direction, any pair of platforms. Multi-file, folders keep their shape, drag-and-drop on desktop, share sheet on phones. Files stream in 128 KB chunks with full SHA-256 verification and resume from the partial file. |
| **SWAVO MOVE** | See what another device is carrying — photos, videos, documents, downloads, audio, music, contacts on Android — with counts and sizes. Pick categories or single items and bring them over. Originals stay where they are. |
| **No mess** | Identical files are skipped. Different files with the same name get ` (2)`. Originals are never changed or deleted. |
| **Shared clipboard** | Text both ways, only when you switch it on. Passwords, one-time codes and anything that looks like a secret stay on the device that copied them. |
| **Screenshots** | A new screenshot on Android, iPhone/iPad or macOS is announced to your other device. Request it with one tap or enable automatic pull. |
| **Gallery browsing** | Browse a paired device's photos and videos, search by name, view thumbnails and pull only the items you choose. |
| **Google continuity** | An Android phone can share its Google account names (opt-in). The PC opens Google's real sign-in with the address filled in. Passwords, cookies and tokens are never touched. |
| **Works offline** | All traffic stays on your local network. UDP discovery on `47821`, mutual-TLS TCP on `47822`. No telemetry, no analytics, no relay. |

## Download SWAVO 2.0.0

| Platform | Requirements | Download |
|---|---|---|
| **Android** | Android 8.0+ (API 26), any CPU | [SWAVO-Android-2.0.0.apk](https://github.com/ayoistooslick/swavo/releases/download/v2.0.0/SWAVO-Android-2.0.0.apk) |
| **Windows** | Windows 10 (1809+) / 11, x64 | [SWAVO-Setup-2.0.0.exe](https://github.com/ayoistooslick/swavo/releases/download/v2.0.0/SWAVO-Setup-2.0.0.exe) |
| **macOS** | macOS 13 Ventura+, Apple silicon + Intel | [SWAVO-2.0.0-macOS-universal.dmg](https://github.com/ayoistooslick/swavo/releases/download/v2.0.0/SWAVO-2.0.0-macOS-universal.dmg) |
| **iPhone / iPad** | iOS / iPadOS 16+ | Build with Xcode or TestFlight — see [docs/apple.md](docs/apple.md) |

**Checksums:** [SHA256SUMS.txt](https://github.com/ayoistooslick/swavo/releases/download/v2.0.0/SHA256SUMS.txt)
covers every release asset. Full install notes: [docs/installation.md](docs/installation.md).

> **Signing status, honestly.** The Windows installer is **unsigned** in 2.0.0, so SmartScreen shows
> "Windows protected your PC" on first run; choose **More info → Run anyway** and verify the SHA-256 checksum.
> Signing is wired into the release workflow and activates when real code-signing secrets are added — see
> [docs/windows-signing.md](docs/windows-signing.md). The macOS DMG is ad-hoc signed unless Apple Developer
> secrets are configured; right-click **SWAVO › Open** on first launch. The Android APK uses the standard
> debug key for direct sideloading and is not a Play Store upload.

## Screenshots

The brand artwork below is real, rendered from the vector sources in [`brand/`](brand/). The application
screens have **not** been captured as screenshots in this release: the build environment had no physical
Android, Windows or Apple device or emulator, and drawing fake screenshots would misrepresent the product.
The UI code for all five platforms is in this repository, builds in CI, and its layout and themes follow the
shared specification in [docs/design.md](docs/design.md). Real screenshots will be added after a hardware
pass — that is tracked in the roadmap.

<p align="center">
  <img src="brand/png/swavo-wordmark-light.png" width="360" alt="SWAVO wordmark" />
</p>

## How pairing works

1. Put both devices on the same Wi-Fi network.
2. On one device open SWAVO and choose **Show pairing code**. A six-digit code appears and is valid for two
   minutes, single use.
3. On the other device open SWAVO, choose the nearby device and type the code.

Both devices derive a link key with ephemeral ECDH P-256 + HKDF-SHA256 and prove it with HMAC on both sides.
The certificate fingerprint is pinned. From then on the devices reconnect automatically. Revoking a device
deletes its key and refuses its certificate immediately and after restarts.

## How transfers work

- **Send:** pick files or folders, drag them onto the desktop window, or share from another app. The sender
  streams each file in 128 KB chunks; the receiver writes to a partial file, verifies SHA-256, then moves it
  into place.
- **Receive:** with manual accept on, an offer card appears on the other device. With auto-accept on, files
  are saved straight to the received folder.
- **Resume and retry:** interrupted transfers continue from the partial file. Failed items can be retried.
- **No overwrite surprises:** the same name with different content becomes `photo (2).jpg`; identical content
  is skipped.

## Privacy and security

- **Local only.** Devices talk directly over TLS 1.2/1.3 with self-signed ECDSA P-256 certificates, pinned by
  SHA-256. Unpaired devices are rejected before any data flows.
- **No account, no cloud.** There is no registration, no telemetry and no server to trust.
- **Clipboard is opt-in and filtered.** Passwords, one-time codes, recovery phrases and similar secrets never
  leave the device.
- **Paths are sanitised.** Traversal and Windows-reserved names are handled before anything is written.
- **Data stays in app-private storage.** Android app data, `%LOCALAPPDATA%\SWAVO` on Windows,
  `~/Library/Application Support/SWAVO` on macOS, `Documents/SWAVO` on iOS.
- **No secrets in git.** Signing keys are generated at build time or supplied as GitHub secrets. See
  [docs/protocol.md](docs/protocol.md) and [docs/architecture.md](docs/architecture.md).

## Requirements

| | |
|---|---|
| Android | 8.0 Oreo (API 26)+. Notification permission on Android 13+. Media, contacts and accounts permissions only when you use those features. |
| Windows | Windows 10 version 1809+ or Windows 11, x64. Self-contained app — no .NET install needed. |
| macOS | 13 Ventura+ (Apple silicon and Intel). Local Network and folder permissions when prompted. |
| iPhone / iPad | iOS / iPadOS 16+. Local Network, Photo Library and notification permissions. |
| Network | Same Wi-Fi/LAN with client isolation off. No internet connection required. |

## Installation

- **Android:** open the APK, allow installs from that source, open SWAVO and grant the permissions you want.
- **Windows:** run the installer. It installs per user with no admin prompt and adds Start menu, desktop and
  "Send to phone with SWAVO" right-click shortcuts. SWAVO lives in the tray when the window closes.
- **macOS:** open the DMG, drag SWAVO to Applications. On first launch use right-click › Open. SWAVO lives in
  the menu bar.
- **iPhone / iPad:** there is no public download; iOS needs Apple signing. Build for the Simulator with
  XcodeGen or run the TestFlight workflow with Apple Developer secrets (see [docs/apple.md](docs/apple.md)).

More detail, upgrade notes and uninstall steps: [docs/installation.md](docs/installation.md).

## Developer setup

You need JDK 17, Android SDK (platform 34, build-tools 34.0.0), .NET 8 SDK, Xcode 15+ / Swift 5.9+ (macOS
only for the SwiftUI apps; the Swift core also builds with Swift 6 on Linux), XcodeGen, Node.js (only to
re-render brand assets), NSIS 3 (Windows installer) and Python 3.10+ (interop suite).

```bash
# Android: core tests, CLI jar, release APK
cd android && ./gradlew :core:test :cli:fatJar :app:assembleRelease
# APK -> android/app/build/outputs/apk/release/app-release.apk

# .NET: core tests, CLI, WPF app, installer
cd windows
dotnet test tests/Swavo.Core.Tests -c Release
dotnet publish src/Swavo.App/Swavo.App.csproj -c Release -r win-x64 --self-contained -o ../dist/win
cd .. && makensis installer/swavo.nsi          # -> dist/SWAVO-Setup-2.0.0.exe

# Swift core: unit tests (Linux uses OpenSSL, macOS uses Network.framework)
cd apple && swift test
swift build -c release --product swavo-node

# macOS app + universal DMG
./apple/Scripts/make_macos_dmg.sh              # -> dist/SWAVO-2.0.0-macOS-universal.dmg

# iOS/iPadOS Simulator build
cd apple && xcodegen generate
xcodebuild -project SwavoIOS.xcodeproj -scheme SwavoIOS -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build/ios \
  CODE_SIGNING_ALLOWED=NO build

# Cross-language interop suite
cd .. && python3 tests/interop/interop_test.py

# Brand assets (SVG -> PNG, icons and app resource copies)
cd brand && npm install && node render.mjs
```

## Architecture

```
android/                 Kotlin
  core/                  protocol, crypto, discovery, pairing, links, transfers, MOVE/gallery/clipboard
  app/                   Android app: native Views, foreground service, MediaStore/Contacts providers
  cli/                   JVM node used by the interop suite
windows/                 C# / .NET 8
  src/Swavo.Core/        protocol core, same wire format and state layout as Kotlin
  src/Swavo.App/         WPF app: sidebar UI, tray, clipboard, drag-drop, gallery, MOVE, Google sign-in
  src/Swavo.Cli/         .NET node for interop
  tests/Swavo.Core.Tests xUnit tests
apple/                   Swift (SwiftPM package + XcodeGen project for iOS)
  Sources/SwavoCore/     protocol core, OpenSSL transport (Linux), Network.framework + PKCS#12 (Apple)
  Sources/SwavoUI/       shared SwiftUI design system, views and AppModel
  Sources/SwavoMac/      macOS app: menu bar extra, desktop screenshot watcher, notifications, MOVE
  Sources/SwavoIOS/      iOS/iPadOS app: PhotoKit gallery and MOVE, share inbox, background grace period
  Sources/SwavoShare/    share extension
tests/interop/           Python suite: Kotlin <-> .NET <-> Swift
brand/                   SVG sources, render script, generated PNG/icons
installer/               NSIS installer script
docs/                    design, architecture, protocol, Apple guide, signing, installation, testing, limitations
```

**One protocol, three independent cores, tested against each other.** The apps share no code — only the
wire format and state files. If they disagree, the interop suite fails.

- [docs/design.md](docs/design.md) — shared visual language and per-platform UI rules.
- [docs/architecture.md](docs/architecture.md) — components, data flow, state on disk.
- [docs/protocol.md](docs/protocol.md) — frames, handshake, pairing, transfers, resume.
- [docs/apple.md](docs/apple.md) — macOS/iOS builds, signing, notarisation, TestFlight.
- [docs/windows-signing.md](docs/windows-signing.md) — Authenticode signing and SmartScreen.
- [docs/troubleshooting.md](docs/troubleshooting.md) — symptom → fix table.

## Testing

CI runs on every change: Android core tests and release APK, Windows core tests and installer build,
Kotlin/.NET/Swift interop (all four pairs, 300+ checks), Swift core tests over Network.framework, macOS app
build and universal DMG inspection, and the iOS app + share extension Simulator build. Locally:

```bash
cd android && ./gradlew :core:test
cd windows && dotnet test tests/Swavo.Core.Tests -c Release
cd apple && swift test
python3 tests/interop/interop_test.py
```

See [docs/testing.md](docs/testing.md) for every test, what it proves, and what has not been run on physical
hardware. The GUIs compile and package; interactive light/dark, resize, text-scale and touch checks still need
a manual hardware pass.

## Known limitations

- **Same LAN only.** No USB transport, no Bluetooth transport, no relay over the internet.
- **Windows installer is unsigned** in 2.0.0 (SmartScreen warns). Signing activates when real credentials are
  added to the repository; a new certificate still needs time to build SmartScreen reputation.
- **macOS DMG is ad-hoc signed** without Apple Developer credentials; Gatekeeper needs right-click › Open.
- **iPhone/iPad has no public download** without Apple Developer signing.
- **iOS background limits:** clipboard monitoring and long-running local servers are not allowed; transfers
  pause when SWAVO leaves the foreground and resume from the partial file.
- **No physical-device UI pass or screenshots in this release** (see above).
- **Google continuity** shares account names and opens Google's real sign-in only; it never moves a session.
- Full list: [docs/limitations.md](docs/limitations.md).

## Roadmap

- Run and capture every GUI on physical hardware; add real screenshots to this README.
- Configure Windows code signing (Azure Trusted Signing or OV/EV) and verify the release artifacts.
- Configure Apple Developer secrets for Developer ID notarisation, TestFlight and an App Store build.
- Bluetooth LE transport for small payloads when Wi-Fi is unavailable; USB tethering transport.
- Notification sync and browser bookmark migration (the protocol supports additive message types).
- Android 15 foreground-service updates and a Play-signed build.

## Contributing

Read [docs/protocol.md](docs/protocol.md) first. The rules are simple: prove features with tests, keep the
three cores in step, never fake a feature, and never weaken security. Small fixes and new tests are always
welcome; open an issue before a large change. Update `brand/` sources and run `node brand/render.mjs` when
changing brand assets, and keep the shared tokens in [docs/design.md](docs/design.md) in sync across platforms.

## License

MIT © 2026 Ayodele Ayokunle David ([@ayoistooslick](https://github.com/ayoistooslick)). See [LICENSE](LICENSE).
