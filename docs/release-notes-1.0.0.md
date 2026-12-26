# SWAVO 1.0.0

The first real release. One Android app, one Windows app, no account, no cloud, nothing to sign up for.

## Android — `SWAVO-Android-1.0.0.apk`

- Package `app.swavo.android`, version 1.0.0 (versionCode 1).
- Runs on Android 8.0 (API 26) and up. No native code, so one APK covers every CPU architecture.
- Signed with the standard Android debug key so it sideloads directly. It is **not** a Play Store upload build.
- Install: allow "install unknown apps" for your file manager or browser, open the APK, tap install.

What it does:

- Pair with a PC using a six-digit code (no account, nothing to register).
- **SWAVO MOVE**: shows what is on the phone — photos, videos, documents, downloads, audio recordings, music, contacts (as `.vcf`) and other files — with counts and sizes. The PC picks from that list.
- Send files to the PC through the Android share sheet or the in-app picker, with progress, cancel, retry and resume.
- Shared clipboard (text only, blocked for passwords and one-time codes; Android only lets apps read the clipboard while SWAVO is on screen).
- Screenshot detection through `MediaStore`: new screenshots are offered to the paired PC.
- Gallery and contacts served to the PC through `MediaStore` and `ContactsContract`, with permission prompts.
- Google account names shared only when you switch it on (names only — never passwords, cookies or tokens).
- Foreground service so transfers keep going in the background, plus a shortcut to battery optimisation settings.

## Windows — `SWAVO-Setup-1.0.0.exe`

- Per-user installer (no admin prompt). Installs to `%LOCALAPPDATA%\Programs\SWAVO`.
- Windows 10 (1809+) and Windows 11, x64. The app is self-contained: no .NET install needed.
- Adds Start menu and desktop shortcuts, a "Send to phone with SWAVO" right-click entry for files and folders, and an entry in Apps & Features.
- The uninstaller removes the app and shortcuts but keeps `%LOCALAPPDATA%\SWAVO` (your pairing and history) unless you delete that folder yourself.

What it does:

- Home tab: show a pairing code or join the phone's code; paired devices with live connection state, try-now and forget.
- **Move** tab: pick categories or individual items from the phone, choose the destination folder, watch progress, retry failures.
- **Send** tab: send files, folders, drag-and-drop and Explorer context-menu sends; accept or decline incoming offers; clipboard sync with history; full transfer history with cancel and retry.
- **Gallery** tab: search the phone's photos and videos, see thumbnails, pick what to pull, and optionally auto-grab new photos.
- **You** tab: device name, auto-accept preferences, destination and screenshot folders, start-with-Windows, and Google continuity: open Google's real sign-in with the account name filled in (browser sign-in), plus Google's OAuth device flow when you supply your own client id.
- Lives in the tray, native Windows notifications, drag-and-drop.

## Verified in CI for this release

- Kotlin core tests (23) and .NET core tests (19).
- The cross-language interop suite: 77 checks covering discovery, pairing, wrong-code rejection, transfers both ways, multi-file and folder transfers, a 10 MB file, duplicate skipping and name conflicts, clipboard filtering, gallery, MOVE categories, screenshot auto-pull, interrupted-transfer resume after a killed process, settings persistence across restarts, revoke (including after a PC restart) and manual offer accept/reject/cancel.
- APK built, signed, `apksigner verify` passed; installer built with NSIS and checksummed.

## Not verified yet

- The GUIs were compiled but not run during the build: the build machine had no Android device/emulator and no Windows desktop. The core protocol, the CLI nodes and the file logic are tested end to end; screen-level behaviour needs a run on real hardware. See `docs/testing.md` for the exact list.
- USB and Bluetooth transport are not in 1.0. Local Wi-Fi (same network) is the transport.

SHA-256 checksums for both artifacts are in `SHA256SUMS.txt` on this release.
