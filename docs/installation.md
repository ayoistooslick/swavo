# Installing SWAVO 2.1.0

SWAVO 2.1.0 ships for Android, Windows, macOS and Linux as downloads on the
[GitHub release page](https://github.com/ayoistooslick/swavo/releases/tag/v2.1.0). iPhone and iPad
are built with Xcode or TestFlight — see [apple.md](apple.md). Verify downloads with
`SHA256SUMS.txt` from the same release.

## Android (and ChromeOS)

Asset: `SWAVO-Android-2.1.0.apk` (versionCode 4, signed with the standard Android debug key —
installs by sideloading, not a Play Store upload).

1. Copy the APK to the device and open it; allow "Install unknown apps" for your file manager
   when asked.
2. On Android 13+ allow notifications when SWAVO asks, so transfers and offers can reach you.
3. On a Chromebook with Google Play, install the same APK — see [chromebook.md](chromebook.md).

## Windows

Asset: `SWAVO-Setup-2.1.0.exe` (self-contained WPF app packaged by NSIS; no .NET install needed).

1. Run the installer (per-user, no admin prompt). It creates Start menu and desktop shortcuts,
   registers the `swavo://` link handler and the "Send to phone with SWAVO" context menu entries.
2. SmartScreen warns because the installer is unsigned; choose **More info → Run anyway** and check
   the SHA-256 checksum.
3. SWAVO keeps running in the tray. Notifications use native Windows toasts; if Windows blocks
   toasts, SWAVO falls back to the tray balloon.

## macOS

Asset: `SWAVO-2.1.0-macOS-universal.dmg` (universal binary, macOS 13+).

1. Open the DMG and drag SWAVO to Applications.
2. First launch: the public DMG is ad-hoc signed (no Developer ID certificate is available to the
   project), so right-click **SWAVO › Open** and confirm.
3. Allow notifications when asked. Run from the installed app bundle so the system notification
   centre can register SWAVO.

## Linux

Assets: `swavo_2.1.0_amd64.deb`, `SWAVO-2.1.0-x86_64.AppImage`, `swavo-2.1.0-1.x86_64.rpm` and
`SWAVO-2.1.0-x86_64.flatpak`. Full notes, Flatpak permissions and ARM64 builds: [linux.md](linux.md).

```bash
# Debian / Ubuntu / Mint
sudo apt install ./swavo_2.1.0_amd64.deb
swavo

# AppImage
chmod +x SWAVO-2.1.0-x86_64.AppImage
./SWAVO-2.1.0-x86_64.AppImage

# Fedora / RHEL
sudo dnf install ./swavo-2.1.0-1.x86_64.rpm

# Flatpak bundle
flatpak install ./SWAVO-2.1.0-x86_64.flatpak
```

Requirements: a desktop session (Wayland or X11), fontconfig/freetype, and a Freedesktop
notification service for notifications (the app still works without one). On Chromebooks use the
Linux container option in [chromebook.md](chromebook.md).

## Upgrading

The protocol and state formats are unchanged. Install 2.1.0 over 2.0.0 or 1.x (same signing key on
Android, same app IDs elsewhere). Pairings, transfer history and settings are kept. Existing
notification preferences default to on for devices/transfers/clipboard/errors and off for progress
updates.

Windows note: 2.1.0 is still unsigned, so SmartScreen warns on first run. See
[windows-signing.md](windows-signing.md).

## After installing

1. Put both devices on the same Wi-Fi.
2. Open SWAVO on one device and choose **Show pairing code**.
3. On the other device pick the nearby device and enter the six-digit code. If discovery is blocked
   (containers, some Chromebook networks), choose **Pair manually** and paste the `swavo://pair?` link.

## Uninstalling

- Android: uninstall the app; app data is removed with it.
- Windows: Apps & Features → SWAVO. Pairings and history in `%LOCALAPPDATA%\SWAVO` stay on purpose.
- macOS: move SWAVO.app to Trash; application support data stays in `~/Library/Application Support/SWAVO`.
- Linux: remove the package (`sudo apt remove swavo`, `sudo dnf remove swavo`, or uninstall the
  Flatpak); state stays in `~/.config/swavo`.
