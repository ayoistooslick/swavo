# Installing SWAVO

SWAVO 2.0.0 ships for Android, Windows and macOS as downloads on the
[releases page](https://github.com/ayoistooslick/swavo/releases). The iPhone/iPad app is built in Xcode or
through TestFlight with your own Apple Developer team — see [apple.md](apple.md).

Every release includes `SHA256SUMS.txt`. Verify a download before installing:

```bash
# macOS / Linux
sha256sum -c SHA256SUMS.txt            # or: shasum -a 256 -c SHA256SUMS.txt
# Windows PowerShell
Get-FileHash .\SWAVO-Setup-2.0.0.exe -Algorithm SHA256
```

## Android (Android 8.0+, API 26)

Asset: `SWAVO-Android-2.0.0.apk` (signed with the standard Android debug key — installs by sideloading, not
a Play Store build).

1. Download the APK onto the phone or copy it over.
2. Open it. Android asks to allow installs from this source (browser / Files) — allow it for that app.
3. Install and open SWAVO. Grant what you want to use:
   - **Notifications** (Android 13+): transfer offers, finished/failed transfers, clipboard, screenshots.
   - **Photos and videos / Music and audio / Files**: for gallery, MOVE and sending from the picker. With
     Android 14's partial media access, choose the items you want SWAVO to see.
   - **Contacts**: only for the SWAVO MOVE contacts category.
   - **Accounts**: only if you enable Google account sharing in Settings.
4. Battery: allow SWAVO to run without optimisation (the app has a shortcut to the system setting) so the
   foreground service keeps transfers and screenshot detection alive with the screen off.

## Windows (Windows 10 1809+ / 11, x64)

Asset: `SWAVO-Setup-2.0.0.exe` (self-contained WPF app packaged by NSIS; no .NET install needed).

1. Run the installer. It installs per-user (`%LOCALAPPDATA%\Programs\SWAVO`), so there is no admin prompt.
2. It adds Start menu and desktop shortcuts, a "Send to phone with SWAVO" right-click entry for files and
   folders, and an Apps & Features entry.
3. SWAVO starts in the tray. Closing the window keeps it running; quit from the tray.
4. Allow SWAVO through Windows Firewall on **private networks** when asked (or add inbound rules for UDP
   47821 and TCP 47822).
5. Uninstalling keeps your state in `%LOCALAPPDATA%\SWAVO` so a reinstall stays paired; delete that folder to
   wipe pairing, keys and history.

## macOS (macOS 13+, Apple silicon + Intel)

Asset: `SWAVO-2.0.0-macOS-universal.dmg` (universal binary).

1. Open the DMG, drag **SWAVO** to Applications, eject the disk image.
2. First launch: the public 2.0.0 DMG is ad-hoc signed (no Developer ID certificate is available to the project), so
   Gatekeeper will block a double-click from Finder. **Right-click SWAVO › Open**, or open System Settings ›
   Privacy & Security and use **Open Anyway**. A notarised Developer ID build, when configured with Apple
   secrets in the release workflow, launches without this step.
3. Allow **Local Network** access if macOS asks (System Settings › Privacy & Security › Local Network).
4. Grant Files & Folders access as prompted: Desktop (screenshot announcements), Documents, Downloads.
   Received files go to `~/Downloads/SWAVO`.
5. SWAVO stays in the menu bar when the window is closed. Quit from the menu bar or with ⌘Q.

State: `~/Library/Application Support/SWAVO`.

## iPhone and iPad (iOS / iPadOS 16+)

There is no public download. To install it:

- **Simulator (no Apple Developer account needed for the Simulator build):**
  ```bash
  brew install xcodegen
  cd apple && xcodegen generate
  open SwavoIOS.xcodeproj     # choose an iPhone/iPad simulator and Run
  ```
  Note that the Simulator cannot be paired with a real phone over Wi-Fi in all setups and has no real Photo
  library; use it to look at the UI, not to test transfers.
- **On a device / TestFlight:** you need an Apple Developer Program team. Follow
  [apple.md](apple.md) — register `com.swavo.app` and `com.swavo.app.share` with App Group
  `group.com.swavo.app`, create distribution certificate and profiles, save the secrets listed there, and
  run the `ios-testflight` workflow.
- Permissions: **Local Network** (all discovery/transfers), **Photo Library** (gallery, screenshots, MOVE),
  **Notifications** (offers, transfers). The share extension appears in any share sheet after install.
- Keep SWAVO in the foreground for long transfers; iOS suspends local servers shortly after you leave.

## Pairing two devices

1. Put both devices on the same Wi-Fi (not a guest network with client isolation).
2. On one device open SWAVO and tap **Show pairing code**. On the other open SWAVO, pick the device or enter
   the code. Codes are 6 digits, valid for 2 minutes, single use.
3. The pair is stored on both; they reconnect automatically when they see each other.

## Upgrading from 1.x

The protocol and state formats are unchanged. Install 2.0.0 over 1.0.0 or 1.1.0 (same signing key on Android,
same state folder on Windows and macOS); existing pairings, history and settings are kept. 1.x and 2.0
devices remain compatible on protocol v1.

Windows note: 2.0.0 is still unsigned, so SmartScreen warns on first run. See
[windows-signing.md](windows-signing.md).

## Uninstall

- **Android:** uninstall from the launcher or Settings › Apps; SWAVO has no shared storage writes besides the
  destination folder you choose.
- **Windows:** Apps & Features › SWAVO. State stays in `%LOCALAPPDATA%\SWAVO` unless you delete it.
- **macOS:** drag SWAVO.app out of Applications; remove `~/Library/Application Support/SWAVO` and
  `~/Downloads/SWAVO` to wipe data.
- **iOS/iPadOS:** delete the app (the share extension goes with it); the App Group inbox is removed by iOS.
