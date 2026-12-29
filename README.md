# SWAVO

![SWAVO — move in. stay in sync.](brand/png/swavo-banner-dark.png)

**Your phone, your PC and your Mac — together on your own Wi-Fi.** SWAVO is a local-first continuity app for
Linux, Android, Windows, macOS, iPhone and iPad. Pair two devices once with a six-digit code, then send files
both ways, share clipboard text, browse photos, grab screenshots and bring your things to a new device with
SWAVO MOVE. No account. No server. No cloud.

<p>
  <a href="https://github.com/ayoistooslick/swavo/releases/tag/v2.1.0"><strong>Download SWAVO 2.1.0</strong></a>
  &nbsp;·&nbsp;
  <a href="docs/architecture.md">Architecture</a>
  &nbsp;·&nbsp;
  <a href="docs/protocol.md">Protocol</a>
  &nbsp;·&nbsp;
  <a href="docs/notifications.md">Notifications</a>
  &nbsp;·&nbsp;
  <a href="docs/linux.md">Linux</a>
  &nbsp;·&nbsp;
  <a href="docs/chromebook.md">ChromeOS</a>
  &nbsp;·&nbsp;
  <a href="docs/limitations.md">Limitations</a>
</p>

---

## What SWAVO does

| | |
|---|---|
| **Pair once, stay connected** | Show a six-digit code on one device and type it on the other. Keys are pinned. Paired devices reconnect by themselves after restarts and dropped Wi-Fi. Where discovery is blocked, paste a `swavo://pair?` link instead. |
| **Send files both ways** | Any direction, any pair of platforms. Multi-file, folders keep their shape, drag-and-drop on desktop, share sheet on phones. Files stream in 128 KB chunks with full SHA-256 verification and resume from the partial file. |
| **SWAVO MOVE** | See what another device is carrying — photos, videos, documents, downloads, audio, music, contacts on Android — with counts and sizes. Pick categories or single items and bring them over. Originals stay where they are. |
| **No mess** | Identical files are skipped. Different files with the same name get ` (2)`. Originals are never changed or deleted. |
| **Shared clipboard** | Text both ways, only when you switch it on. Passwords, one-time codes and anything that looks like a secret stay on the device that copied them. |
| **Screenshots** | A new screenshot on Android, iPhone/iPad or macOS is announced to your other device. Request it with one tap or enable automatic pull. |
| **Gallery browsing** | Browse a paired device's photos and videos, search by name, view thumbnails and pull only the items you choose. |
| **Google continuity** | An Android phone can share its Google account names (opt-in). The PC opens Google's real sign-in with the address filled in. Passwords, cookies and tokens are never touched. |
| **Real notifications** | Native OS notifications with actions (Take it / No thanks), grouped by device/transfer, quiet progress, per-category preferences, and no clipboard text or file names in any notification. |
| **Works offline** | All traffic stays on your local network. UDP discovery on `47821`, mutual-TLS TCP on `47822`. No telemetry, no analytics, no relay. |

## New in 2.1.0

- **Liquid Interface** — glass navigation and toasts over a warm ambient gradient, on every client.
- **SWAVO for Linux** — a real Avalonia desktop app on the shared C# core, with `.deb`, AppImage,
  `.rpm` and Flatpak packaging ([docs/linux.md](docs/linux.md)).
- **ChromeOS** — resizeable Android app for Chromebooks with keyboard/mouse support, manual pairing
  for blocked discovery, and a Linux-container option ([docs/chromebook.md](docs/chromebook.md)).
- **Notifications** — one policy, native delivery on every platform ([docs/notifications.md](docs/notifications.md)).

## Download SWAVO 2.1.0

| Platform | Requirements | Download |
|---|---|---|
| **Android** | Android 8.0+ (API 26), any CPU; ChromeOS with Android apps | [SWAVO-Android-2.1.0.apk](https://github.com/ayoistooslick/swavo/releases/download/v2.1.0/SWAVO-Android-2.1.0.apk) |
| **Windows** | Windows 10 (1809+) / 11, x64 | [SWAVO-Setup-2.1.0.exe](https://github.com/ayoistooslick/swavo/releases/download/v2.1.0/SWAVO-Setup-2.1.0.exe) |
| **macOS** | macOS 13 Ventura+, Apple silicon + Intel | [SWAVO-2.1.0-macOS-universal.dmg](https://github.com/ayoistooslick/swavo/releases/download/v2.1.0/SWAVO-2.1.0-macOS-universal.dmg) |
| **Linux** | Ubuntu/Debian/Mint/Fedora/Arch, x86_64 | [Debian `.deb`](https://github.com/ayoistooslick/swavo/releases/download/v2.1.0/swavo_2.1.0_amd64.deb) · [AppImage](https://github.com/ayoistooslick/swavo/releases/download/v2.1.0/SWAVO-2.1.0-x86_64.AppImage) · [RPM](https://github.com/ayoistooslick/swavo/releases/download/v2.1.0/swavo-2.1.0-1.x86_64.rpm) · [Flatpak](https://github.com/ayoistooslick/swavo/releases/download/v2.1.0/SWAVO-2.1.0-x86_64.flatpak) |
| **iPhone / iPad** | iOS / iPadOS 16+ | Build with Xcode or TestFlight — see [docs/apple.md](docs/apple.md) |

**Checksums:** [SHA256SUMS.txt](https://github.com/ayoistooslick/swavo/releases/download/v2.1.0/SHA256SUMS.txt)
covers every release asset. Full install notes: [docs/installation.md](docs/installation.md).

> **Signing status, honestly.** The Windows installer is **unsigned** in 2.1.0, so SmartScreen shows
> "Windows protected your PC" on first run; choose **More info → Run anyway** and verify the SHA-256 checksum.
> Signing is wired into the release workflow and activates when real code-signing secrets are added — see
> [docs/windows-signing.md](docs/windows-signing.md). The macOS DMG is ad-hoc signed unless Apple Developer
> secrets are configured; right-click **SWAVO › Open** on first launch. The Android APK uses the standard
> debug key for direct sideloading and is not a Play Store upload.

## Screenshots

The brand artwork is rendered from the vector sources in [`brand/`](brand/). The Linux application
screens are **headless Avalonia/Skia renders** of the real Linux app views with seeded state, generated
on every CI run and published with the release:

![SWAVO for Linux — Devices](https://github.com/ayoistooslick/swavo/releases/download/v2.1.0/linux-devices-light.png)
![SWAVO for Linux — Transfers (dark)](https://github.com/ayoistooslick/swavo/releases/download/v2.1.0/linux-transfers-dark.png)

The set covers `devices`, `transfers`, `gallery`, `move`, `clipboard` and `settings` in light and dark,
plus pairing mode and the manual pairing dialog. They show the real layout and tokens, but they are not
captures of a live desktop session. Windows, macOS, iOS and Android UI is built in CI and follows the
same specification in [docs/design.md](docs/design.md); real device screenshots still need a hardware pass.

## How pairing works

1. Put both devices on the same Wi-Fi network.
2. On one device open SWAVO and choose **Show pairing code**. A six-digit code appears and is valid for two
   minutes, single use. On the Linux, Windows and Android apps you can also copy the pairing link
   `swavo://pair?h=…&p=…&s=…&c=…`.
3. On the other device open SWAVO, choose the nearby device and type the code — or use **Pair manually**
   and paste the link when discovery is blocked.

Both devices derive a link key with ephemeral ECDH P-256 + HKDF-SHA256 and prove it with HMAC on both sides.
The certificate fingerprint is pinned. From then on the devices reconnect automatically. Revoking a device
deletes its key and refuses its certificate immediately and after restarts.

## Platforms

| Platform | Stack | Source |
|---|---|---|
| Linux | Avalonia 11 + shared C# core (`Swavo.Core`) | [`linux/Swavo.Linux`](linux/Swavo.Linux) |
| Windows | WPF + shared C# core, WinRT toasts | [`windows/`](windows) |
| macOS | SwiftUI + Swift core (`SwavoCore`), UserNotifications | [`apple/`](apple) |
| iPhone / iPad | SwiftUI + Swift core + Share extension | [`apple/`](apple) |
| Android / ChromeOS | Kotlin + Kotlin core (`:core`) | [`android/`](android) |

## Repository

| Path | Contents |
|---|---|
| `linux/` | Linux Avalonia app, screenshot renderer, packaging (deb, rpm, AppImage, Flatpak) |
| `windows/` | C# core, CLI, WPF app, tests |
| `android/` | Kotlin core, CLI, Android app, tests |
| `apple/` | Swift core, SwiftUI views, macOS app, iOS app + share extension, tests |
| `tests/` | Interop suite and the mock Freedesktop notification server |
| `docs/` | Design, architecture, protocol, notifications, install, testing, limitations, platform notes |
| `.github/workflows/` | CI and release pipelines |
| `brand/` | Vector sources and rendered brand assets |

## Build and test

```bash
# C# core + notification/D-Bus tests (works on Linux, macOS, Windows)
dotnet test windows/tests/Swavo.Core.Tests/Swavo.Core.Tests.csproj -c Release

# Linux app
dotnet build linux/Swavo.Linux/Swavo.Linux.csproj -c Release -r linux-x64

# Android core tests and APK (needs JDK 17 and Android SDK 34)
cd android && ./gradlew :core:test :app:assembleRelease
```

CI (`.github/workflows/ci.yml`) runs Android, Windows, Linux, interop, macOS and iOS simulator jobs.
See [docs/testing.md](docs/testing.md).

## Security and privacy

- All traffic stays on the local network: mutual TLS with pinned certificates, no cloud, no telemetry.
- Clipboard sync is off until you turn it on; secrets are filtered by the core on the sending side.
- Notifications never contain clipboard text or file names.
- State and keys live in the per-user app data folder with user-only permissions.

## License

MIT. See [LICENSE](LICENSE).
