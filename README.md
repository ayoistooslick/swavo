# SWAVO

![SWAVO](brand/png/swavo-banner-light.png)

Your phone's stuff. On your PC. Finally.

SWAVO is two apps — one for Android, one for Windows — that find each other on your Wi-Fi, pair with a
six-digit code, and then stay out of your way. You pick what comes over from the phone. After that, the
two keep talking: files both ways, clipboard, screenshots, gallery, no cables and no cloud.

No account. Nothing to sign up for. No server in the middle. Everything runs on your own devices and
your own network.

## Download

### Android

**[SWAVO-Android-1.0.0.apk](https://github.com/ayoistooslick/swavo/releases/download/v1.0.0/SWAVO-Android-1.0.0.apk)** · 796 KB · Android 8.0+ (API 26) · every CPU architecture (no native code)

1. Open the APK on your phone (or download it straight onto the phone).
2. If Android asks, let your browser or file manager install unknown apps.
3. Install, open SWAVO, allow the permissions you're happy with.

The APK is signed with the standard Android debug key so it installs directly. It is not a Play Store upload.

### Windows

**[SWAVO-Setup-1.0.0.exe](https://github.com/ayoistooslick/swavo/releases/download/v1.0.0/SWAVO-Setup-1.0.0.exe)** · 46 MB · Windows 10 (1809+) / Windows 11, x64

1. Run the installer. It installs per-user, so no admin prompt.
2. It adds Start menu and desktop shortcuts, a "Send to phone with SWAVO" right-click entry for files and
   folders, and an entry in Apps & Features.
3. SWAVO starts in the tray. Closing the window keeps it running; quit from the tray or the You tab.

The app is self-contained: you don't need to install .NET.

### Checksums

**[SHA256SUMS.txt](https://github.com/ayoistooslick/swavo/releases/download/v1.0.0/SHA256SUMS.txt)** for both
artifacts. Every release is on the [releases page](https://github.com/ayoistooslick/swavo/releases).

## What SWAVO actually does

| | |
|---|---|
| **Pair once** | Six-digit code, one device shows it, the other types it. Keys are pinned after that. No account, ever. |
| **SWAVO MOVE** | Your phone shows what it's carrying — photos, videos, documents, downloads, audio recordings, music, contacts, other files — with counts and sizes. On the PC you pick categories or single items, choose where they land, and hit bring them over. Progress, speed, failures, retry. Nothing leaves the phone until you choose it there. |
| **Files both ways** | Android → Windows and Windows → Android. Multi-file, folders keep their shape, drag-and-drop on Windows, share sheet on Android. Big files stream in 128 KB chunks; nothing is loaded into memory whole. Resume picks up where an interrupted transfer stopped. |
| **No mess** | Full SHA-256 on every file. Identical files are skipped (size + mtime + content hash). Different files with the same name become `photo (2).jpg`. Originals are never deleted or changed. |
| **Shared clipboard** | Text both ways. Only when you switch it on. Passwords, one-time codes and anything that looks like a secret stay on the device that copied them. |
| **Screenshots** | Take a screenshot on Android. SWAVO spots it in MediaStore and hands it to your PC — automatically if you want, or as a "bring it over" card and notification if you'd rather approve each one. |
| **Phone gallery on the PC** | Browse the phone's photos and videos from Windows: thumbnails, search by name, pick a few, pull just those. Optional auto-grab for new photos. |
| **Google continuity** | The phone can share its Google account *names* (only if you turn it on). The PC opens Google's real sign-in with the address pre-filled, then Drive, Photos and Chrome sync are one click away. Google's OAuth device flow is there too when you bring your own client id. Passwords, cookies and tokens are never touched. |
| **Pairing that sticks** | Paired devices survive restarts and dropped Wi-Fi. They reconnect on their own when they can see each other. Forget a device and it's locked out for good, even after the other side restarts. Nothing gets sent while disconnected — it queues and goes when the link is back. |

## Supported connections

- **Local Wi-Fi / same LAN** — works today. UDP discovery on `47821`, mutual-TLS TCP on `47822`.
- **USB** — not in 1.0. Not faked.
- **Bluetooth** — discovery only was investigated; no transfer transport in 1.0. Not faked.

Both devices must be on the same network (some guest/AP-isolated Wi-Fi blocks device-to-device traffic).
No internet connection is needed at any point.

## Screenshots

There are no UI screenshots on this page yet, on purpose. The apps were built and their cores tested on a
Linux build machine with no Android device, emulator or Windows desktop, so the screens have not been
captured in a running state and I'm not going to draw fake ones. The logo and banner above are the real
assets from `brand/`. See [docs/testing.md](docs/testing.md) for exactly what has and hasn't been run.

## Getting started

1. Install SWAVO on the phone and on the PC.
2. Put both on the same Wi-Fi and open SWAVO on both.
3. On the PC: **home → show a pairing code**. Type the six digits on the phone, or on the phone tap **show a pairing code** and type that on the PC.
4. Both say paired and the dot goes orange. That's it — that's the whole setup.
5. New PC? Go to **move** on the PC. Pick what's coming with you. Pick the folder. Hit **bring them over**.
6. Everything else lives in the tabs: **send** (files, clipboard, history), **gallery** (phone photos), **you** (settings, folders, Google, startup).

## Requirements

- **Android:** 8.0 Oreo (API 26) or newer. Notification permission on Android 13+. Photos/videos/audio/contacts permissions only when you use features that need them.
- **Windows:** Windows 10 version 1809 or newer, or Windows 11, x64.
- **Network:** both devices on the same Wi-Fi/LAN with client isolation off.

## Build from source

You need JDK 17, Android SDK (platform 34, build-tools 34.0.0), .NET 8 SDK, Node.js (only to re-render brand PNGs), NSIS 3 (installer), Python 3.10+ (interop suite).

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
makensis installer/swavo.nsi          # -> dist/SWAVO-Setup-1.0.0.exe

# Cross-language interop suite (Kotlin phone node <-> .NET PC node)
python3 tests/interop/interop_test.py
```

Brand PNGs and icons are generated from the SVGs in `brand/`:

```bash
npm i sharp png-to-ico && node brand/render.mjs
```

CLI nodes (`android/cli`, `windows/src/Swavo.Cli`) speak the real protocol and are what the tests drive.
They're also handy for debugging: `java -jar swavo-link-cli.jar --help` and `dotnet swavo-link-cli.dll --help`.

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
tests/interop/           Python suite driving one Kotlin node against one .NET node
brand/                   logo SVG sources, rendered PNGs, icons, render script
installer/               NSIS script for the Windows installer
docs/                    protocol, architecture, Google continuity, limitations, testing
```

The idea is simple: **one protocol, two independent implementations, tested against each other.** The
phone app and the PC app never share code, only the wire format and the state file layout. If they
disagree, the interop suite fails.

- [docs/architecture.md](docs/architecture.md) — components, data flow, state on disk, extensibility.
- [docs/protocol.md](docs/protocol.md) — frames, message types, handshake, pairing, transfers, resume.
- [docs/google-continuity.md](docs/google-continuity.md) — what's legal to automate and what isn't.
- [docs/limitations.md](docs/limitations.md) — the honest list.
- [docs/testing.md](docs/testing.md) — every test, what it proves, and what has not been run on hardware.

## Security & privacy

- **Transport:** mutual TLS 1.3/1.2 with self-signed ECDSA P-256 certificates, pinned by SHA-256 fingerprint. Only paired devices complete the link handshake; unpaired ones are dropped before any data flows.
- **Pairing:** six-digit code, valid two minutes, single use. The link key is derived from an ephemeral ECDH exchange through HKDF-SHA256 and proven with HMAC on both sides. Revoking a device deletes the key and refuses its certificate — immediately, and after restarts.
- **On the wire:** every file carries its SHA-256; the receiver checks it and fails the item if it doesn't match. Paths from the peer are sanitised (no traversal, Windows-reserved names handled).
- **Clipboard:** off by default. Filtered before it leaves the device (codes, passwords, keys, card numbers). Only while the phone's SWAVO screen is open.
- **Google:** SWAVO never reads Google passwords, copies cookies or clones Android auth tokens. Account names are only listed when you turn sharing on. Sign-in is Google's own page in your browser.
- **Local data:** state lives in the app's private storage (`filesDir/state` on Android, `%LOCALAPPDATA%\SWAVO\state` on Windows). No telemetry, no analytics, no servers.
- **No secrets in the repo:** signing keys are generated at build time; CI uses GitHub's own token.

## Known limitations

Read [docs/limitations.md](docs/limitations.md) for the full list. The short version:

- Same LAN only. No USB transport, no Bluetooth transport, no relay over the internet.
- Android only allows clipboard reads while the app is on screen; background clipboard capture isn't possible without root.
- Google continuity is account-name sharing + Google's real browser sign-in + optional device flow. It cannot and does not move your Google session to the PC.
- iPhones, macOS and Linux desktop aren't supported.
- The GUIs compile and are packaged, but were not run during the build of this release (no device/Windows desktop on the build machine). The protocol, transfers and CLI nodes are tested end to end.

## Troubleshooting

| What you see | What to try |
|---|---|
| "nobody's in range yet" | Same Wi-Fi network? Guest Wi-Fi and many routers isolate clients — turn off AP isolation or use a hotspot from the phone. Allow SWAVO on UDP `47821` and TCP `47822` in Windows Firewall (the installer doesn't open ports for you). |
| Pairing code rejected | Codes last two minutes and work once. Show a fresh code on the device that starts pairing. |
| Connected, then drops | Some phones sleep aggressively. On Android: You tab → battery settings → allow SWAVO to ignore battery optimisation. |
| Transfers stall in the background | Same as above — the foreground service keeps running, but vendors differ. Keep SWAVO on screen while testing. |
| Phone gallery is empty on the PC | Grant photos/videos permission on the phone's first prompt, then reopen the gallery tab. |
| Google accounts don't show on the PC | Turn on "share google account names with my pc" on the phone's You tab and grant the accounts permission. |
| Installer didn't add the right-click entry | It's registered for files (`*`) and folders only, per-user. Re-run the installer if you removed it. |
| APK won't install | Android 8.0+? Allow "install unknown apps" for the app you're opening it from. |

## Roadmap

- Run and capture the GUIs on real hardware; add screenshots to this README.
- Bluetooth LE transport for pairing-adjacent small payloads (clipboard, notifications) when Wi-Fi isn't there.
- USB tethering detection as a first-class transport.
- Notification sync, browser bookmarks, calendar migration (the core is message-type based; new types are additive).
- Optional OAuth device-flow polish (Drive upload / Photos pull using the user's own client id).
- Android 15 foreground-service changes, and a Play-signed build for people who prefer that.

## Contributing

It's a small codebase with a clear split: Kotlin in `android/`, C# in `windows/`, one protocol in between.
Read [docs/protocol.md](docs/protocol.md) first. Rules: prove features with tests (the interop suite is the
source of truth for cross-device behaviour), never fake a feature, never weaken security, and keep both
implementations in step. Open an issue before a big change; small fixes and new tests are always welcome.

## License

MIT © 2026 Ayodele Ayokunle David ([@ayoistooslick](https://github.com/ayoistooslick)). See [LICENSE](LICENSE).
