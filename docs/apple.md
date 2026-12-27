# Apple platforms — macOS, iPhone and iPad

SWAVO on Apple platforms is one Swift package (`apple/`, package `SwavoApple`) that holds the protocol
core, the shared SwiftUI layer, the macOS app and the iOS/iPadOS app, plus a share extension for iOS.
It speaks the same protocol v1 as the Kotlin (Android) and C# (Windows) cores and keeps the same state
file names and fields.

```
apple/
  Package.swift                  SwiftPM manifest (SwavoCore, swavo-node, SwavoUI, SwavoMac, tests)
  Sources/
    SwavoCore/                   protocol core — identical wire format and state to Kotlin/C#
      Model.swift                message types, records, settings, paths, transfer states
      Crypto.swift               ECDSA P-256, ECDH, HKDF-SHA256, HMAC, SHA-256 (swift-crypto)
      Der.swift, Sha256Stream.swift   X.509/ASN.1 building, streaming hash with resume
      Store.swift                state files in the app's private folder
      Frames.swift, Transport.swift   length-prefixed frames, TlsProvider abstraction
      OpenSSLTransport.swift     Linux transport over OpenSSL (C shim in CSwavoOpenSSL)
      NetworkTransport.swift     Apple transport over Network.framework (NWConnection/NWListener)
      Pkcs12.swift               builds an in-memory PKCS#12 + SecPKCS12Import → SecIdentity
      Sources.swift              file/memory transfer sources
      Node.swift                 SwavoNode: discovery, links, pairing, transfers, MOVE, gallery, clipboard
    CSwavoOpenSSL/               tiny C shim (OpenSSL) — compiles empty on Apple platforms
    swavo-node/                  CLI node used by the interop suite and for debugging
    SwavoUI/                     shared SwiftUI views + AppModel (macOS and iOS)
    SwavoMac/                    macOS app (@main, menu bar extra, runtime services)
    SwavoIOS/                    iOS/iPadOS app (@main, PhotoKit, share inbox, runtime)
    SwavoShare/                  iOS share extension (ShareViewController)
  Tests/SwavoCoreTests/          27 XCTests (CoreTests + Pkcs12Tests)
  Resources/macOS/Info.plist      macOS bundle metadata + privacy strings
  Resources/iOS/                  Info.plists, entitlements, Assets.xcassets
  Scripts/make_macos_dmg.sh       universal build + .app assembly + codesign + DMG (+ optional notarisation)
  project.yml                     XcodeGen spec → SwavoIOS.xcodeproj (SwavoIOS + SwavoShare)
```

## Protocol core

`SwavoNode` is a direct port of the Kotlin and C# nodes:

- **Identity** — ECDSA P-256 key pair generated with swift-crypto; self-signed X.509 certificate built by
  `Der.swift`; stored as DER in `identity.json` (private app storage). The SHA-256 of the certificate DER is
  the fingerprint that peers pin at pairing.
- **Transport** — `TlsProvider` picks the platform backend:
  - **Apple** (`NetworkTransport.swift`, `Network.framework`): `NWListener`/`NWConnection` with TLS, a
    PKCS#12 `SecIdentity` imported into memory with `SecPKCS12Import` (no keychain write), peer certificates
    pulled with `sec_protocol_metadata_access_peer_certificate_chain`. The TLS verify block accepts the
    handshake and SWAVO verifies the pinned SHA-256 fingerprint itself, exactly like the Kotlin
    `TrustManager` and the C# `SslStream` callback.
  - **Linux** (`OpenSSLTransport.swift` + `CSwavoOpenSSL`): OpenSSL sockets with the same certificate
    checks. This is what `swavo-node` uses in the interop suite on Ubuntu.
- **Discovery** — UDP broadcast announce every 2 s plus probe/reply on port 47821, same JSON datagrams as
  the other cores.
- **Pairing** — 6-digit code, 2-minute session, single use; ECDH over P-256 → HKDF-SHA256 link key; link
  authentication by HMAC proof over `HELLO` nonces; smaller device id dials; revoke deletes the peer and
  link key under the state lock so a racing handshake cannot leave a link behind.
- **Transfers** — 128 KB `CHUNK` frames, partial files in `.swavo-partial/<transferId>/`, SHA-256 verify,
  duplicate skip, `name (2).ext` conflicts, resume after reconnect/restart, cancel/retry, throttling for
  tests.
- **Services** — gallery list/thumb/pull, MOVE categories/items/pull, screenshot notices, clipboard with
  the same secret filter as the other cores, Google account names (empty unless the provider returns some).

`swift test` covers the core on Linux (OpenSSL transport) and on macOS (Network.framework transport and
`SecPKCS12Import`) — see `docs/testing.md`.

## macOS app

`SwavoMac` is a SwiftUI `@main` application with:

- a main window (`RootView` in `SwavoUI`: Devices, Transfers, Gallery, SWAVO MOVE, Clipboard, Settings),
- a **menu bar extra** (status, open window, send from clipboard, quit) and a **Settings** scene,
- `MacRuntime`:
  - clipboard watcher: polls `NSPasteboard.general.changeCount` every 0.7 s while SWAVO runs, ignores its
    own writes and empty text, applies the core's sensitive-text filter before sending;
  - Desktop screenshot watcher: watches `~/Desktop` (DispatchSource on the directory + 2 s timer while
    running) for new `Screenshot*` files and announces them; a screenshot is only read and sent when a paired
    device requests it;
  - user notifications (offers, transfer finished/failed, clipboard, screenshot notices, pairing) when the
    app is running from a bundle;
- `MacMoveProvider` over `~/Pictures`, `~/Movies`, `~/Music`, `~/Documents`, `~/Downloads`; gallery browsing
  from `~/Pictures`; received files default to `~/Downloads/SWAVO`.
- drag-and-drop onto the window and a file/folder picker; "Reveal received folder".

State lives in `~/Library/Application Support/SWAVO`.

macOS privacy keys used: `NSDesktopFolderUsageDescription`, `NSDocumentsFolderUsageDescription`,
`NSDownloadsFolderUsageDescription`, `NSPhotoLibraryUsageDescription` (see `Resources/macOS/Info.plist`).

## iPhone and iPad app

`SwavoIOS` (bundle `com.swavo.app`) and `SwavoShare` (bundle `com.swavo.app.share`) are generated from
`apple/project.yml` with XcodeGen. Shared UI comes from `SwavoUI`; platform pieces live in `SwavoIOS`:

- **PhotoKit gallery** (`PhotosGallery`): photos and videos from the user's library, paged with search,
  thumbnails via `PHImageManager`, assets exported with `PHAssetResourceManager` only when a paired device
  pulls the selected items. Permission: system prompt (`NSPhotoLibraryUsageDescription`); works with Full
  or Limited access. PhotoKit does not expose original byte sizes synchronously, so list entries show the
  size as unknown (0) until exported.
- **SWAVO MOVE** (`PhotosMove`): Photos, Videos and Documents categories (Photos library + `Documents/SWAVO`
  in Files).
- **Share extension** (`SwavoShare`): appears in any share sheet for images, videos, files and text. It
  writes the items to the shared App Group container (`group.com.swavo.app`, `ShareInbox`) and returns; the
  main app drains the inbox and queues the transfer when it is next active.
- **"Open in SWAVO"**: `UIFileSharingEnabled` + `LSSupportsOpeningDocumentsInPlace` make `Documents/SWAVO`
  visible in the Files app; received files land there.
- **Clipboard**: incoming text is written to `UIPasteboard.general.string`. iOS has no background clipboard
  monitoring; outgoing text is explicit — "Send current clipboard" (iOS shows its paste prompt, expected) or
  typed text.
- **Runtime**: Local notifications via `UNUserNotificationCenter`; `UIApplication.beginBackgroundTask` keeps
  an active transfer going for the system grace period when the app leaves the foreground; screenshot
  announcements through the PhotoKit screenshot check (`PHAssetMediaSubtype.photoScreenshot`). A foreground
  `NWListener` cannot outlive iOS's suspension window.
- **Local network**: `NSLocalNetworkUsageDescription`; iOS asks once for Local Network access.

Entitlements (`Resources/iOS/*.entitlements`): App Groups (`group.com.swavo.app`) for the app and the share
extension. No other capabilities are required.

## Building

Requirements (macOS host): macOS 13+, Xcode 15+ (CI uses Xcode 16.4 / Swift 6.1.2), XcodeGen
(`brew install xcodegen`). The core also builds on Linux with Swift 6.0 (`libssl-dev` + OpenSSL headers for
the C shim; see `apple/Package.swift`).

```bash
cd apple
swift test                                 # core tests, Network.framework + PKCS#12 on macOS
swift build --product SwavoMac             # macOS app
swift build -c release --product swavo-node

./Scripts/make_macos_dmg.sh                # from the repo root: apple/Scripts/make_macos_dmg.sh
# -> dist/SWAVO-1.1.0-macOS-universal.dmg   (ad-hoc signed unless secrets are set)

brew install xcodegen
xcodegen generate                          # -> SwavoIOS.xcodeproj
xcodebuild -project SwavoIOS.xcodeproj -scheme SwavoIOS -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build/ios \
  CODE_SIGNING_ALLOWED=NO build
```

`make_macos_dmg.sh` builds `SwavoMac` for `arm64` and `x86_64`, assembles `SWAVO.app` (Info.plist, PkgInfo,
`AppIcon.icns` rendered from `brand/png/swavo-app-icon.png`, SwiftPM resource bundles), signs, creates a
compressed DMG with an `Applications` link, and prints the SHA-256.

## Signing and notarisation (macOS)

Nothing is fabricated. `make_macos_dmg.sh` signs with a Developer ID Application identity only when
`APPLE_SIGNING_IDENTITY` is set; otherwise it ad-hoc signs (`codesign --sign -`) and prints that Gatekeeper
will warn on other Macs. Notarisation runs only when the identity **and** `APPLE_ID`, `APPLE_TEAM_ID` and
`APPLE_APP_PASSWORD` (an app-specific password) are set: `xcrun notarytool submit --wait` then
`xcrun stapler staple`.

The `release` workflow wires repository secrets into these variables:

| Secret | Meaning |
|---|---|
| `APPLE_CERTIFICATE_P12` | base64 of a `.p12` containing your **Developer ID Application** certificate and private key |
| `APPLE_CERTIFICATE_PASSWORD` | password of that `.p12` |
| `APPLE_ID` | Apple ID used for notarisation |
| `APPLE_TEAM_ID` | 10-character team id |
| `APPLE_APP_PASSWORD` | app-specific password for `APPLE_ID` |

When `APPLE_CERTIFICATE_P12` is present the workflow imports it into a temporary keychain, reads the
identity name into `APPLE_SIGNING_IDENTITY`, and the DMG step signs with hardened runtime and notarises.
Without those secrets the same workflow still builds a universal, ad-hoc signed DMG and records that
signing/notarisation was skipped. Export the `.p12` from Keychain Access (Developer ID Application
certificate → Export) and base64 it: `base64 -i cert.p12 | pbcopy`.

## TestFlight / App Store (iPhone and iPad)

Shipping to iPhone/iPad requires an Apple Developer Program team. Everything in the repo is ready for it;
`.github/workflows/ios-testflight.yml` always runs the XcodeGen generation and the Simulator build, then
archives and uploads when these repository secrets exist:

| Secret | Meaning |
|---|---|
| `APPLE_TEAM_ID` | 10-character team id |
| `IOS_DIST_CERT_P12` | base64 of an **Apple Distribution** `.p12` (certificate + private key) |
| `IOS_DIST_CERT_PASSWORD` | password of that `.p12` |
| `IOS_PROVISIONING_PROFILE` | base64 of an App Store `.mobileprovision` for `com.swavo.app` |
| `IOS_SHARE_PROFILE` | base64 of an App Store `.mobileprovision` for `com.swavo.app.share` |
| `APP_STORE_CONNECT_API_KEY_ID`, `APP_STORE_CONNECT_ISSUER_ID`, `APP_STORE_CONNECT_API_KEY_P8` | optional App Store Connect API key (base64 `.p8`) for `xcrun altool --upload-app` |

One-time setup in the Apple Developer portal and App Store Connect:

1. Register App IDs `com.swavo.app` and `com.swavo.app.share` (or let Xcode manage them) and enable the
   **App Groups** capability with group `group.com.swavo.app` on both.
2. Create the app record in App Store Connect (bundle `com.swavo.app`, platform iOS/iPadOS, SKU of your
   choice).
3. Create an App Store distribution certificate and App Store provisioning profiles for both bundle ids.
   Download them, base64 them into the secrets above.
4. Create an App Store Connect API key (Users and Access › Integrations) if you want automatic uploads.
5. Run **ios-testflight** from the Actions tab (or push to `main` touching `apple/**`). Without the
   certificate/profile secrets the job passes after the Simulator build and posts a notice that the archive
   was skipped.

The archive uses `-destination 'generic/platform=iOS'`, `-allowProvisioningUpdates`, and an
`ExportOptions.plist` with `method = app-store-connect`, `signingStyle = automatic` and your team id. The IPA
is uploaded as an artifact (and to TestFlight when the API key secrets are present).

## What is verified and what is not

Verified in CI (GitHub-hosted macOS 15 arm64 runners, Xcode 16.4):

- `swift test` — Swift core tests including the Network.framework transport and PKCS#12 identity import.
- `swift build --product SwavoMac`, the universal `.app` assembly, `lipo` check, `plutil -lint`,
  `codesign --verify --deep --strict` on the built app, DMG creation and mount.
- `xcodegen generate` and `xcodebuild` of `SwavoIOS` + `SwavoShare` for the iOS Simulator, checking that the
  extension is embedded (`PlugIns/SwavoShare.appex`) and the plists are valid.

Not verified (needs hardware/credentials that this project does not have):

- The macOS window, menu bar extra, notifications, drag-and-drop and clipboard watcher were not clicked
  through on a real Mac desktop session.
- The iPhone/iPad app and the share extension were not run on a device or simulator — the Simulator build
  only proves compilation and packaging. PhotoKit behaviour, the share sheet, background grace periods and
  the Local Network prompt still need a run on hardware.
- No Developer ID certificate or notarisation credentials are configured, so the published macOS DMG is
  ad-hoc signed. No Apple Distribution certificate/profiles are configured, so there is no TestFlight build
  or public iOS download.
- Interop with a real Mac or iPhone on a LAN was not run; Swift↔Kotlin and Swift↔.NET interop was run on
  Linux with the OpenSSL transport (`swavo-node`), 308 checks.
