# SWAVO for Linux

SWAVO 2.1 adds a first-class Linux desktop app. It is a real Avalonia 11 app that reuses the same
C# `Swavo.Core` node as the Windows client, so it speaks the same SWAVO v1 protocol, uses the same
mutual-TLS pairing, state store and transfer engine, and interoperates with Android, Windows, macOS,
iPhone and iPad.

Source: [`linux/Swavo.Linux`](../linux/Swavo.Linux). Packaging: [`linux/packaging`](../linux/packaging).

## Supported systems and packages

Targets Ubuntu, Debian, Linux Mint, Fedora and Arch Linux on x86_64 and ARM64 (ARM64 artifacts are
built by the packaging scripts with `arm64`/`aarch64`; CI publishes x86_64).

| Package | Script | Notes |
|---|---|---|
| Debian / Ubuntu / Mint `.deb` | `linux/packaging/deb/build_deb.sh amd64` | Installs to `/opt/swavo`, desktop entry, icons, AppStream metadata, `swavo://` handler |
| AppImage | `linux/packaging/appimage/build_appimage.sh x86_64` | Single portable file; no install needed |
| Fedora / RHEL `.rpm` | `linux/packaging/rpm/build_rpm.sh` | Spec in `linux/packaging/rpm/swavo.spec` |
| Flatpak | `flatpak-builder --repo=repo build linux/packaging/flatpak/app.swavo.Swavo.yml` | Manifest in `linux/packaging/flatpak/`; runtime `org.freedesktop.Platform//23.08` |

All packages install the same desktop entry (`app.swavo.Swavo.desktop`), the `app.swavo.Swavo`
icons and `app.swavo.Swavo.metainfo.xml`. The desktop entry registers `x-scheme-handler/swavo` so
`swavo://pair?...` links and notification deep links open the app.

### Flatpak permissions

The manifest asks only for what SWAVO uses:

- `--share=network` (UDP discovery 47821, mutual-TLS 47822)
- `--socket=wayland`, `--socket=fallback-x11`, `--device=dri`
- `--talk-name=org.freedesktop.Notifications` and `--talk-name=org.freedesktop.portal.Desktop`
- `xdg-download/SWAVO:create` for received files, read-only access to Pictures, Downloads, Documents,
  Videos, Music and Desktop for Gallery/MOVE.

It does **not** request unrestricted home access.

## Features

The Linux app has the full 2.1 feature set in the new Liquid Interface design:

- **Devices** — this device, nearby devices, pairing mode with a six-digit code and a copyable
  `swavo://pair?` link, paired devices with connect/revoke, manual pairing (Ctrl+P).
- **Transfers** — incoming offers, active transfers with progress, retry/cancel, history.
- **Gallery** — browse and pull photos from a paired phone or Mac.
- **SWAVO MOVE** — categories and items from another device, pull what you pick.
- **Clipboard** — send text, receive text, history (secrets stay on the device that copied them).
- **Settings** — name, folders, clipboard and notification preferences, test notification.

Design: a floating glass sidebar and top bar over a warm ambient gradient; content cards stay on the
regular surface for readability. Light and dark themes follow `SWAVO_THEME=light|dark` or the GNOME
`color-scheme` setting. Animations are skipped when `SWAVO_REDUCE_MOTION=1` (and the app follows the
GNOME `enable-animations` setting where available).

## Notifications

SWAVO talks to the Freedesktop notification service directly over the session D-Bus
(`windows/src/Swavo.Core/FreedesktopDBus.cs`), with no external D-Bus library. It sends the title,
body, actions, urgency, `desktop-entry`, `x-swavo-key`, `x-swavo-group`, `x-swavo-deeplink`,
`x-swavo-kind`, `x-swavo-silent` and `x-swavo-progress` hints. Notification actions (Take it /
No thanks) are handled from the `ActionInvoked` signal.

If no notification service is running, the app still shows its in-app toast card; the failure is
silent. Rules and privacy guarantees are in [notifications.md](notifications.md).

## Build from source

Needs the .NET 8 SDK and (for headless screenshots) fontconfig/freetype and a sans font.

```bash
dotnet build linux/Swavo.Linux/Swavo.Linux.csproj -c Release -r linux-x64
dotnet run   --project linux/Swavo.Linux/Swavo.Linux.csproj -c Release -r linux-x64
```

Command line: `swavo [files...]`, `swavo --send <file>`, `swavo --pair swavo://pair?...`.
Drag files onto the window to send them to the connected device.

## Screenshots

15 frames (Devices, Transfers, Gallery, SWAVO MOVE, Clipboard and Settings in light and dark, pairing
mode, and the manual pairing dialog) are rendered by `linux/Swavo.Linux.Screenshots` from the real
Avalonia views with seeded state ("Aurora", two paired devices, three transfers, clipboard history).
CI renders them on every run and the release publishes them as `linux-*.png` assets (for example
`linux-devices-light.png`, `linux-devices-dark.png`). They are **headless Avalonia/Skia renders**, not
captures of a physical desktop session. See [limitations.md](limitations.md).

## What is verified and what is not

Verified in the build environment (Linux x86_64, no desktop session):

- `dotnet test windows/tests/Swavo.Core.Tests` — 27 tests, including notification policy, pairing
  links and a real D-Bus client exchange against a mock Freedesktop notification server.
- `dotnet build linux/Swavo.Linux` and the screenshot renderer run.
- `linux/packaging/deb/build_deb.sh amd64` builds a valid `.deb` (32 MB) containing the binary,
  desktop entry, icons and metadata.

Not verified here: launching the app on a real GNOME/KDE desktop, real D-Bus notification delivery
to a desktop daemon, Flatpak/AppImage/RPM build output (their toolchains are not installed in this
environment; CI builds them), ARM64 packages, and real two-device transfers over Linux Wi-Fi.
