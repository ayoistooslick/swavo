# Architecture

## Shape

```
      Android phone                 Windows PC                   Mac (menu bar)              iPhone / iPad
┌───────────────────────┐   ┌───────────────────────────┐   ┌──────────────────────┐   ┌───────────────────────────┐
│ Swavo.App (Kotlin,    │   │ Swavo.App (C# / WPF+tray) │   │ SwavoMac (SwiftUI +  │   │ SwavoIOS (SwiftUI +       │
│ plain Views)          │   │ MainWindow, AppState,     │   │ MenuBarExtra) +      │   │ SwavoShare extension)     │
│ SwavoService,         │   │ GoogleSignIn, Ui.cs       │   │ MacRuntime           │   │ IOSRuntime, Photos…       │
│ Providers.kt          │   │ Win32 clipboard drag-drop │   │ clipboard, Desktop   │   │ PhotoKit gallery + MOVE,  │
│ MediaStore/Contacts   │   │ Explorer "--send"         │   │ watcher, MacMove     │   │ ShareInbox (App Group)    │
├───────────────────────┤   ├───────────────────────────┤   ├──────────────────────┤   ├───────────────────────────┤
│ Swavo.Core (Kotlin)   │◄─►│ Swavo.Core (C#, net8.0)   │◄─►│ SwavoCore (Swift)    │◄─►│ SwavoCore (Swift)         │
│ Node, Model, Crypto,  │TLS│ SwavoNode, Model, Crypto, │TLS│ Node, Model, Crypto, │TLS│ Node, Model, Crypto,      │
│ Tls (JCA), Frames,    │UDP│ Tls (SslStream), Frames,  │UDP│ NetworkTlsProvider,  │UDP│ NetworkTlsProvider,       │
│ Store, Sources, Fs…   │   │ Store, Sources, Fs…       │   │ Pkcs12, Store, Frames│   │ Pkcs12, Store, Frames     │
├───────────────────────┤   ├───────────────────────────┤   ├──────────────────────┤   ├───────────────────────────┤
│ android/cli (JVM)     │   │ windows/src/Swavo.Cli     │   │ SwavoUI (shared      │   │ (same Swift core + UI     │
│                       │   │                           │   │ SwiftUI views)       │   │  from SwavoApple package) │
└───────────────────────┘   └───────────────────────────┘   ├──────────────────────┤   └───────────────────────────┘
              ▲                         ▲                   │ apple/Sources/       │              ▲
              │                         │                   │ swavo-node (Linux,   │              │
              └──── tests/interop/interop_test.py ──────────┤ OpenSSL transport)   ├──────────────┘
                     (kotlin-dotnet, swift-dotnet,           └──────────────────────┘
                      kotlin-swift, swift-swift)
```

There are **three independent implementations of protocol v1** — Kotlin (`android/core`), C#
(`windows/src/Swavo.Core`) and Swift (`apple/Sources/SwavoCore`) — and no shared code between them. The
protocol is fully specified in `docs/protocol.md`, and the interop suite drives the CLI nodes of all three
against each other over real UDP discovery and mutual-TLS TCP. The Swift node runs on Linux over OpenSSL, so
the interop job covers every pair (kotlin↔dotnet, swift↔dotnet, kotlin↔swift, swift↔swift); on Apple
platforms the same core uses Network.framework instead.

Why separate implementations: Android wants Kotlin with no runtime beyond `org.json`; Windows wants .NET with
native WPF/Win32; Apple wants Swift with SwiftUI, Network.framework and PhotoKit. Forcing one runtime onto all
of them costs size, battery, startup time or platform integration. Independent cores that must agree on the
wire keep accidental coupling and spec gaps visible, and the interop suite is not optional.

## Protocol core (one design, three languages)

Each core is one long-lived node object (`SwavoNode` / `Node.kt`) that owns:

- **Identity & settings** — loaded from `StateStore`, private to the app: ECDSA P-256 key + self-signed X.509
  certificate, device id, name, platform, settings.
- **Discovery** — UDP broadcast announce + probe/reply loop (`47821`); nearby device map; pairing sessions
  advertised. Discovery only advertises — everything used for a connection is authenticated by TLS + pairing.
- **Listener + dialer** — TLS server socket on the listen port (`47822`), mutual TLS with pinned fingerprints,
  `HELLO`/`AUTH_PROOF` link authentication, auto-reconnect for paired peers, only the smaller device id dials.
- **Pairing** — 6-digit code session, ephemeral ECDH + HKDF-SHA256 link key, persistent `PeerRecord`;
  revoke deletes the key under the same lock a handshake uses to register a link.
- **Transfers** — outbound queue with per-peer serialisation, 128 KB chunks, backpressure, cancel, retry,
  resume from partial files; inbound state per transfer: partial files, hashing, duplicate/manifest checks,
  accept/reject, auto-accept rules, conflict naming.
- **Services** — gallery list/thumb/resolve, MOVE categories/items/resolve, Google account names, screenshot
  notices — backed by a small provider interface per platform.
- **Clipboard** — send with the sensitive-content filter, receive, bounded history, clear.
- **Events** — listener callbacks; each app marshals them onto its UI thread.

### Transport backends

| Platform | Backend | Identity for TLS | Pinning |
|---|---|---|---|
| Android / JVM | JCA `SSLContext` + `KeyManager`/`TrustManager` | `KeyStore` built in memory from the stored key + certificate | TrustManager checks the peer certificate SHA-256 against the paired record |
| Windows / .NET | `SslStream`/`SslStreamCertificateContext` | ephemeral in-memory `X509Certificate2` with the private key | remote certificate callback checks the SHA-256 against the paired record |
| macOS / iOS | `Network.framework` (`NWListener`/`NWConnection`) | PKCS#12 built in memory → `SecPKCS12Import` → `SecIdentity` | `sec_protocol_metadata_access_peer_certificate_chain` + SHA-256 check before `HELLO` |
| Linux (CLI/tests) | OpenSSL via a small C shim | in-memory `SSL_CTX` with the key/cert PEM | `SSL_get_peer_certificate` + SHA-256 check |

The PKCS#12 writer in Swift (`Pkcs12.swift`) is PBE-SHA1-3DES + SHA-1 MAC (the classic
`1.2.840.113549.1.12.1.3` scheme) with the OpenSSL-compatible KDF; the test suite checks its output against
`openssl pkcs12` and feeds it to `SecPKCS12Import` in the macOS CI job.

### Platform providers

- **Android** (`app/.../Providers.kt`): `ContentSource` streams `content://` URIs via `ParcelFileDescriptor`
  with seek for resume; `MediaGallery` queries MediaStore images+videos and builds thumbnails
  (`loadThumbnail` on API 29+, decoded fallback); `MediaMove` builds categories from MediaStore (photos,
  videos, audio by IS_MUSIC, downloads, documents, other) and exports contacts to a temporary `.vcf`;
  `AndroidAccounts` lists `com.google` accounts only when the setting is on.
- **Windows**: the app sends local files and folders (`FileExpansion`), receives into the destination,
  watches the clipboard (`GetClipboardSequenceNumber` + WPF `Clipboard`), and is the MOVE/gallery/accounts
  *client*. It does not serve a MOVE list or gallery to other devices.
- **macOS** (`SwavoMac/MacRuntime.swift`): `MacMoveProvider` over `~/Pictures`, `~/Movies`, `~/Music`,
  `~/Documents`, `~/Downloads`; gallery served from `~/Pictures` via `FsGallery`; clipboard via
  `NSPasteboard` change count; screenshots by watching `~/Desktop` for new `Screenshot*` files.
- **iOS/iPadOS** (`SwavoIOS/IOSPlatform.swift`): `PhotosGallery` lists photos/videos with PhotoKit,
  thumbnails with `PHImageManager`, assets exported with `PHAssetResourceManager` only on pull;
  `PhotosMove` serves Photos/Videos categories and `Documents/SWAVO`; clipboard outgoing is user-initiated
  (`UIPasteboard`), incoming is written to the general pasteboard; screenshots are recognised through the
  PhotoKit screenshot subtype. `FsGallery`/`FsMove` from the core remain the CLI/test providers on all
  platforms.

## Apps

### Android (`android/app`)

- `SwavoApp` + `Swavo` object: process-wide node on `filesDir/state`; `Hub` fans the listener to the
  activity (when visible) and the service (always).
- `SwavoService`: foreground service (`dataSync`), ongoing notification, incoming-offer notifications with
  accept/reject actions, finished/failed notifications, `ScreenshotWatcher` (MediaStore `ContentObserver`
  for new `Screenshot%` entries).
- `MainActivity`: single activity, four tabs built with `Ui.kt` helpers (home/pairing, MOVE, send, you).
  Share intents queue transfers or send shared text as clipboard; clipboard reads only while resumed;
  runtime permissions requested up front (notifications, media, contacts) and GET_ACCOUNTS only when the
  user enables account sharing. Plain views, no Compose/AppCompat, APK under 1 MB.

### Windows (`windows/src/Swavo.App`)

- `AppState`: owns the node (`%LOCALAPPDATA%\SWAVO\state`), forwards events, holds `extras.json`.
- `App.xaml.cs`: single instance via named mutex + pipe (`--send <paths>` forwarded to the first instance),
  tray icon with menu and balloon notifications.
- `MainWindow`: XAML shell with code-behind page builders for home, move, send, gallery, you; drag-and-drop,
  Explorer context-menu `--send "%1"`, folder pickers, 700 ms clipboard watch, 90 s auto-grab photo poll.
- `GoogleSignIn`: browser sign-in URL with prefilled account; optional OAuth 2.0 device flow with
  `SWAVO_GOOGLE_CLIENT_ID`.
- Self-contained single-file publish (`Swavo.exe`) + NSIS per-user installer; uninstall keeps state.

### macOS (`apple/Sources/SwavoMac` + `SwavoUI`)

- `SwavoMacApp`: `@main` SwiftUI app — `WindowGroup` main window, `MenuBarExtra`, `Settings` scene.
- `MacRuntime` (in `MacAppDelegate`/app state): app lifecycle, clipboard poll, Desktop screenshot watcher,
  user notifications, "open received items", default destination `~/Downloads/SWAVO`.
- `SwavoUI` is shared with the iOS app: `AppModel` (an `ObservableObject` wrapping the node for SwiftUI),
  `Brand` (wordmark/symbol assets from the SwiftPM resource bundle, palette matching the other apps),
  `DevicesView`, `TransfersView`, `GalleryView`, `MoveView`, `ClipboardView`, `SettingsView`, `RootView`, and
  `Components` (cards, pills, progress rows, image loader with UIKit/AppKit fallback).

### iPhone / iPad (`apple/Sources/SwavoIOS`, `SwavoShare`)

- `SwavoIOSApp`: `@main` SwiftUI app with tabs over the shared views.
- `IOSRuntime`: PhotoKit permission requests, notification permission, share-inbox draining,
  `beginBackgroundTask` while transfers are active, pasteboard bridging, notification posting.
- `ShareInbox`: App Group (`group.com.swavo.app`) inbox shared with the share extension.
- `ShareViewController`: receives images, videos, files and text from the share sheet and writes them to the
  inbox; the app picks them up when active.

## Design system

All four apps use the same tokens and shapes:

| Token | Value | Use |
|---|---|---|
| ink | `#121212` | text, primary buttons, icon background |
| paper | `#F4EFE6` | window background |
| card | `#FBF8F2` + hairline `#E0D8C8` | rounded 18–20 px cards |
| muted | `#6B655C` | secondary copy, labels |
| orange | `#FF4D1C` (dark surfaces `#FF5A28`) | the dot in the logo, connected state, progress |

Type: system sans (Roboto, Segoe UI, SF Pro), heavy weight for headlines, monospace for codes and
fingerprints. Copy is short and human: "let's get these two talking.", "what's coming with you?",
"all yours.", "nobody's connected rn." — error and security messages stay plain and precise.

Brand (`brand/`): one continuous signature stroke for **SW**, drawn geometric **avo**, an orange full stop.
SVG sources for light/dark wordmark, symbol, app icon, banner and notification mark, rendered by
`brand/render.mjs` to PNGs, the Windows `.ico`, Android mipmaps/vector drawables, and the Apple app icon +
the copies bundled in `SwavoUI/Resources`.

## Extensibility

- Protocol: add a message type number, a JSON shape, handlers in all three cores, and interop checks.
  Unknown types are ignored, so older peers stay compatible.
- Node services: gallery, MOVE and accounts are interfaces (`GalleryProvider`, `MoveProvider`,
  `AccountProvider` on Android; `IGalleryProvider`/`IMoveProvider`/`IAccountProvider` in C#; protocols in
  Swift) implemented per platform. New capabilities (notifications, bookmarks, calendar) follow the same
  request/response or pull-then-OFFER pattern.
- Screenshot flow is the template for "something happened on one device, offer it to another": notify,
  pull on approval, land in a configured folder.
- Apps build screens from lists of records, so new record kinds show up as new sections without touching
  the connection layer.


## SWAVO 2.1 — Linux client and notifications

- **Linux client:** `linux/Swavo.Linux` is an Avalonia 11 desktop app on .NET 8 that references the
  existing `windows/src/Swavo.Core` project directly. It does not fork the protocol or state format;
  it embeds the same `SwavoNode`, `StateStore`, pairing and transfer code as the Windows app and adds
  a Linux UI layer (`MainWindow`, `Controls`, `Theme`, `AppState`). Transport-level operations are
  identical to Windows; platform differences are limited to paths (`$XDG_CONFIG_HOME/swavo` or
  `~/.config/swavo`), notifications (Freedesktop D-Bus) and UI.
- **Notification layer:** `NotificationPolicy` (C#/Swift/Kotlin) is a pure function from facts
  (`NotificationInput`) and preferences to a display-ready `SwavoNotification` (key, group, title,
  body, actions, deep link, priority, dedupe window). `NotificationCenter` (C#) adds dedupe, progress
  coalescing, replacement and history; Android and Apple apply the same dedupe rules in their
  platform bridge. Each platform has a small sink (`FreedesktopNotificationSink`,
  `WindowsToastSink`, `NotificationBridge`, `AndroidNotifications`) that only talks to the OS
  notification service. No feature code builds OS notifications directly.
- **Deep links:** `swavo://pair?h=…&p=…&s=…&c=…` (manual pairing) and `swavo://open/<section>`
  (notification taps) are parsed by `PairingLink` and by each app's URL handler.
