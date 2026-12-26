# Architecture

## Shape

```
                 Android phone                                Windows PC
┌──────────────────────────────────────┐      ┌──────────────────────────────────────┐
│  Swavo.App (Kotlin, plain Views)     │      │  Swavo.App (C# / WPF + tray)         │
│  MainActivity, SwavoService,         │      │  MainWindow, AppState, GoogleSignIn  │
│  Swavo.kt (node holder), Ui.kt       │      │  Ui.cs (view builders)               │
│  Providers.kt: MediaStore gallery,   │      │  Win32 clipboard watch, drag-drop,   │
│  MOVE categories, contacts vCard,    │      │  Explorer "--send" + single instance │
│  AccountManager names                │      │                                      │
├──────────────────────────────────────┤      ├──────────────────────────────────────┤
│  Swavo.Core (Kotlin, pure JVM)       │◄────►│  Swavo.Core (C#, net8.0)             │
│  Node.kt, Model.kt, Crypto.kt,       │ TLS  │  SwavoNode.cs, Model.cs, Crypto.cs,  │
│  Tls.kt, Frames.kt, Store.kt,        │ UDP  │  Tls.cs, Frames.cs, Store.cs,        │
│  Sources.kt, FsProviders.kt          │      │  Sources.cs                          │
├──────────────────────────────────────┤      ├──────────────────────────────────────┤
│  android/cli  (JVM node for tests)   │      │  windows/src/Swavo.Cli (.NET node)   │
└──────────────────────────────────────┘      └──────────────────────────────────────┘
             ▲                                              ▲
             └──────────── tests/interop/interop_test.py ──┘
                   (drives both CLIs against each other)
```

Why two implementations of one protocol rather than shared code:

- Android wants Kotlin with no runtime dependencies beyond `org.json`; Windows wants .NET with native WPF
  and Win32 access. Forcing one runtime onto both (Kotlin/Native, .NET for Android, React Native, a local
  web server) costs size, battery, startup or platform integration.
- The protocol is small and fully specified in `docs/protocol.md`. Two implementations that are tested
  against each other catch accidental coupling and spec gaps. The interop suite is not optional.

## Core node (`SwavoNode` / `Node.kt`)

One class that owns everything:

- **Identity & settings** — loaded from `StateStore`, private to the app.
- **Discovery** — UDP broadcast announce + probe/reply loop; nearby devices map; pairing sessions advertised.
- **Listener + dialer** — TLS server socket on the listen port, mutual TLS handshake, fingerprint + link
  auth; auto-reconnect loop for paired peers; only the smaller device id dials.
- **Pairing** — session state, code check, ephemeral ECDH + HKDF link key, persistent `PeerRecord`.
- **Transfers** — outbound queue with per-peer serialisation, chunking, backpressure, cancel, pause/resume,
  retry, throttle hook (tests). Inbound state per transfer: partial files, hashing, duplicate/manifest logic,
  accept/reject, auto-accept rules, conflict naming.
- **Services for the peer** — gallery list/thumbnail/resolve, MOVE categories/items/resolve, Google account
  names, screenshot notices. On Android these are backed by MediaStore/ContactsContract/AccountManager
  (`Providers.kt`); on Windows the test CLI can back them with folders (`FsGallery`/`FsMove`).
- **Clipboard** — send with sensitive-content filter, receive, bounded history, clear.
- **Events** — `NodeListener` / `INodeListener` callbacks; both apps marshal them onto their UI thread.

`Node.start()` is idempotent and binds synchronously; `stop()` closes sockets and threads.

### Platform providers

- **Android** (`Providers.kt`): `ContentSource` streams `content://` URIs via `ParcelFileDescriptor` with
  seek to resume offsets; `MediaGallery` queries MediaStore images+videos, builds thumbnails with
  `loadThumbnail` (API 29+) or a decoded fallback; `MediaMove` builds categories from MediaStore
  (images, videos, audio split by IS_MUSIC, Downloads, Files by extension for documents/other) and exports
  contacts to a temporary `.vcf`; `AndroidAccounts` lists `com.google` accounts only when the setting is on.
- **Windows**: the app sends local files and folders (`FileExpansion`), receives into the destination,
  watches the clipboard through `GetClipboardSequenceNumber` + WPF `Clipboard`, and is the client for MOVE,
  gallery and accounts. It does not serve a gallery or MOVE list to the phone in 1.0.

## Apps

### Android (`android/app`)

- `SwavoApp` + `Swavo` object: process-wide `SwavoNode` on a `StateStore` in `filesDir/state`; `Hub` fans the
  `NodeListener` out to the activity (when visible) and the service (always).
- `SwavoService`: foreground service (`dataSync`). Starts the node, keeps the ongoing notification, posts
  incoming-offer notifications with accept/reject actions (which call back into the node), posts "all
  yours." / failed notifications, and runs `ScreenshotWatcher` (a `ContentObserver` on MediaStore images
  looking for new `Screenshot%` entries).
- `MainActivity`: single activity, four tabs built programmatically with `Ui.kt` helpers:
  home (pairing, nearby, paired), move (what the phone can offer), send (picker, clipboard, history),
  you (settings, Google, battery). Share intents (`ACTION_SEND` / `SEND_MULTIPLE`) queue transfers or send
  shared text as clipboard. Clipboard reads only while resumed. Runtime permissions are requested up front
  (notifications, media, contacts) and GET_ACCOUNTS only when the user enables account sharing.
- UI is plain Android views — no Compose, no AppCompat, no third-party UI library. The APK is under 1 MB.

### Windows (`windows/src/Swavo.App`)

- `AppState`: owns the node (`%LOCALAPPDATA%\SWAVO\state`), forwards events to the window/tray, holds
  PC-only extras (`extras.json`: auto-grab photos).
- `App.xaml.cs`: single instance via named mutex + named pipe (second instance forwards `--send <paths>` or
  "show" to the first), tray icon with menu (open, send files, quit) and balloon notifications.
- `MainWindow`: XAML shell (header wordmark, tab strip, page host, footer) with code-behind page builders
  for home, move, send, gallery, you. Drag-and-drop anywhere on the window, Explorer context-menu entry
  `Swavo.exe --send "%1"`, folder pickers via WinForms dialogs, clipboard watch timer (700 ms) and
  auto-grab photo poll (90 s).
- `GoogleSignIn`: browser sign-in URL with `login_hint`-style `Email=` parameter; optional OAuth 2.0 device
  flow when `SWAVO_GOOGLE_CLIENT_ID` is set.
- Self-contained single-file publish (`Swavo.exe`), NSIS installer registers shortcuts, context menu and
  Apps & Features entry per user; uninstall keeps the state folder on purpose.

## Design system

Both apps use the same tokens and shapes:

| Token | Value | Use |
|---|---|---|
| ink | `#121212` | text, primary buttons, icon background |
| paper | `#F4EFE6` | window background |
| card | `#FBF8F2` + hairline `#E0D8C8` | rounded 18–20 px cards |
| muted | `#6B655C` | secondary copy, labels |
| orange | `#FF4D1C` (dark surfaces `#FF5A28`) | the dot in the logo, connected state, progress |

Type: system sans (Roboto on Android, Segoe UI on Windows), heavy weight for headlines, monospace for codes
and fingerprints. Copy is short and human: "let's get these two talking.", "what's coming with you?",
"all yours.", "nobody's connected rn." — while error and security messages stay plain and precise.

The logo (`brand/`): one continuous signature stroke for **SW**, drawn geometric **avo**, an orange full
stop. SVG sources for light/dark wordmark, standalone symbol, app icon (rounded and circular), banner and a
monochrome notification mark; rendered by `brand/render.mjs` to PNGs, the Windows `.ico`, and Android
mipmaps + vector drawables.

## Extensibility

- Protocol: add a message type number, a JSON shape, handlers on both cores, and interop checks. Unknown
  types are ignored, so older peers stay compatible.
- Node services: gallery, MOVE and accounts are interfaces (`GalleryProvider`, `MoveProvider`,
  `AccountProvider`) on Android and the app side; new capabilities (notifications, bookmarks, calendar) can
  follow the same request/response or pull-then-OFFER pattern.
- Screenshot flow is a template for "something happened on the phone, offer it to the PC": notify, pull on
  approval, land in a configured folder.
- Apps build pages from lists of records, so new record kinds show up as new tabs/sections without
  touching the connection layer.
