# SWAVO 1.1.0 — macOS, iPhone and iPad join Android and Windows

SWAVO is now one continuity ecosystem across **Android, Windows, macOS, iPhone and iPad**. Same protocol
(v1), same pairing, same transfers, same SWAVO MOVE, same clipboard filter — three independent cores
(Kotlin, C#, Swift) tested against each other.

## Downloads

| Platform | Asset | Notes |
|---|---|---|
| Android 8.0+ | `SWAVO-Android-1.1.0.apk` | Signed with the Android debug key (same as 1.0.0), installs by sideloading. |
| Windows 10 (1809+) / 11 x64 | `SWAVO-Setup-1.1.0.exe` | Self-contained, per-user installer, no admin prompt. |
| macOS 13+ (Apple silicon + Intel) | `SWAVO-1.1.0-macOS-universal.dmg` | Universal build, ad-hoc signed (see below). |
| iPhone / iPad (iOS 16+) | — | No public download: iOS needs an Apple Developer team. Build in Xcode or run the `ios-testflight` workflow (see `docs/apple.md`). |

Verify with `SHA256SUMS.txt`.

## New in 1.1.0

### Swift protocol core (`apple/`, package `SwavoApple`)

- Full port of the SWAVO v1 protocol node: identity (ECDSA P-256 + self-signed X.509), UDP discovery,
  mutual-TLS links, 6-digit pairing with ephemeral ECDH → HKDF-SHA256 link keys, HMAC link authentication,
  pinned fingerprints, auto-reconnect, revoke, chunked streaming transfers (128 KB), SHA-256 integrity,
  duplicate skipping, conflict naming, partial-file resume, cancel/retry, clipboard with secret filter,
  gallery list/thumbnail/pull, SWAVO MOVE, screenshot notices, Google account names.
- Two TLS backends behind one `TlsProvider` interface: **Network.framework** on macOS/iOS (via an in-memory
  PKCS#12 `SecIdentity`) and **OpenSSL** on Linux (small C shim, used by the CLI node in interop tests).
- Swift CLI node `swavo-node` speaks the same line-command and JSON-event protocol as the Kotlin and .NET
  CLIs.
- 27 XCTests: crypto vectors (HKDF RFC 5869, streaming SHA-256), X.509 build/verify, PKCS#12 KDF vectors
  from OpenSSL, `openssl pkcs12` import of the generated identity, pairing, reconnect, revoke, transfers,
  large file, duplicates, conflicts, resumes, manual accept/reject/cancel, clipboard gating, gallery,
  MOVE, screenshot pull, accounts, settings persistence.

### macOS app (`apple/Sources/SwavoMac` + shared `SwavoUI`)

- Native SwiftUI window with sidebar navigation (Devices, Transfers, Gallery, SWAVO MOVE, Clipboard,
  Settings), a **menu bar extra** with quick status/actions, and a **Settings** scene.
- Devices: this-device card (ID, fingerprint, port), nearby devices, pairing code display and code entry,
  paired devices with connect / send files / reveal received folder / revoke.
- Transfers: pending incoming offers with Accept/Decline, progress bars, per-item status, cancel, retry.
- Drag-and-drop and file/folder picker sending; received files default to `~/Downloads/SWAVO`.
- Clipboard sync while SWAVO runs (pasteboard change watching, echo suppression, secret filter in the core).
- Desktop screenshot watcher: announces new `Screenshot …` files from `~/Desktop`; a screenshot is only sent
  when a paired device requests it.
- Gallery browsing from `~/Pictures`, SWAVO MOVE across Pictures / Movies / Music / Documents / Downloads.
- Native notifications for offers, completed/failed transfers, clipboard, screenshot announcements, pairing.
- Universal build (arm64 + x86_64) packaged into `SWAVO-1.1.0-macOS-universal.dmg` with the shared brand icon.

### iPhone and iPad app (`apple/Sources/SwavoIOS`, `SwavoShare`, `apple/project.yml`)

- SwiftUI app with tabs: Devices, Transfers, Gallery, SWAVO MOVE, Clipboard, Settings.
- **PhotoKit** gallery and SWAVO MOVE providers (Photos / Videos / Documents) with the system photo
  permission prompt; thumbnails via PhotoKit; original assets exported only when a paired device asks and
  you selected them.
- **Share extension** (`SwavoShare`): receive photos, videos, files and text from any share sheet into the
  shared App Group inbox; the app sends them to a paired device when it becomes active.
- "Open in SWAVO" from the Files app; received files live in `Documents/SWAVO` visible in Files.
- Clipboard: incoming text is written to the iOS clipboard; outgoing is user-initiated ("Send current
  clipboard" or typed text) because iOS has no background clipboard monitoring.
- Local notifications; standard iOS background grace period to finish active transfers; screenshot
  announcements through the PhotoKit screenshot check.
- XcodeGen spec (`apple/project.yml`), Info.plists, App Group entitlements, App Icon asset catalog.

### CI, release and distribution

- `ci.yml`: new **interop** job builds `swavo-node` on Linux and runs all four core pairs
  (kotlin-dotnet, swift-dotnet, kotlin-swift, swift-swift — 308 checks); new **apple** job runs
  `swift test` on macOS, builds `SwavoMac`, builds the universal DMG and inspects it (lipo, plist,
  codesign verify); new **ios** job generates the Xcode project with XcodeGen and builds `SwavoIOS` +
  `SwavoShare` for the iOS Simulator.
- `release.yml`: builds the macOS DMG alongside the APK and installer; optional Developer ID signing
  (hardened runtime) and notarisation + stapling when Apple secrets are configured; everything else is
  ad-hoc signed and says so.
- New `ios-testflight.yml`: validates the simulator build always; archives, exports and (optionally)
  uploads to App Store Connect when the Apple Developer secrets exist.

### Documentation

- New [docs/apple.md](docs/apple.md) (macOS/iOS builds, identity and TLS design, signing, notarisation,
  TestFlight secrets, entitlements, what is and isn't verified), [docs/installation.md](docs/installation.md),
  [docs/troubleshooting.md](docs/troubleshooting.md).
- Updated README, architecture, protocol (three cores), limitations, testing and changelog.

## Compatibility

- Protocol v1 is unchanged. Android 1.0↔1.1 and Windows 1.0↔1.1 remain compatible, and all five platforms
  interoperate.
- State files (`identity.json`, `settings.json`, `peers.json`, `transfers.json`, `clipboard.json`,
  `manifest.json`) keep the same names and fields across Kotlin, C# and Swift.
- Version bumped to 1.1.0 (Android versionCode 2, Windows assembly 1.1.0.0, macOS/iOS 1.1.0 build 2).

## Honest notes

- **Not run on physical Apple hardware in this build.** The Swift core is tested on Linux (OpenSSL) and its
  tests run on the macOS runner (Network.framework + `SecPKCS12Import`) in CI; the macOS app bundle and the
  iOS simulator build are produced by CI. The macOS UI and the iPhone/iPad UI were not clicked through on a
  device, and the share extension was not run in a real share sheet.
- **macOS Gatekeeper.** The published DMG is ad-hoc signed because no Developer ID certificate is available
  to this project. Right-click › Open on first launch. The release workflow upgrades to Developer ID +
  notarisation automatically once `APPLE_CERTIFICATE_P12`, `APPLE_CERTIFICATE_PASSWORD`, `APPLE_ID`,
  `APPLE_TEAM_ID` and `APPLE_APP_PASSWORD` are saved as repository secrets.
- **No iOS download.** Shipping an iPhone/iPad app requires Apple Developer Program membership. The app,
  share extension, entitlements, XcodeGen project and TestFlight workflow are complete; `docs/apple.md`
  lists what to generate with your team.
- **iOS limitations:** no background clipboard monitoring, no long-running background server (iOS suspends
  local sockets after the app leaves the foreground; SWAVO uses the standard grace period), gallery sizes
  show as "—" until exported because PhotoKit does not expose original byte sizes synchronously, Google
  account names are Android-only, macOS gallery/MOVE use the user's folders rather than the Photos library.
- **Windows installer is still unsigned** and the Android APK is still debug-signed.
