# Known limitations (2.1.0)

The honest list. If something here is a deal-breaker for you, say so in an issue — it's a roadmap input, not
an excuse.

## Connectivity

- **Same LAN only.** Devices discover each other by UDP broadcast and connect over TCP on the local network.
  Different networks, VPNs, guest Wi-Fi with client isolation and many public hotspots will block it. A phone
  hotspot usually works.
- **USB transport is not implemented.** No ADB or iPhone USB path in 1.1.
- **Bluetooth transport is not implemented.** Discovery over Bluetooth is not used; the link protocol is
  TLS over TCP and there is no BLE transport in 1.1.
- **No relay/cloud fallback.** By design; devices must be reachable directly.
- **Firewalls:** the Windows installer does not add firewall rules (that would need admin). Windows may ask
  when SWAVO first listens; allow it on private networks, or add rules for UDP 47821 and TCP 47822 yourself.
  macOS may ask to allow incoming connections; allow SWAVO on local networks.
- **Discovery vs direct join:** broadcast can be disabled on some routers. The pairing code path still works
  when the other device can reach the listening device; the GUIs do not offer manual IP entry — the CLI
  `pair-join` does. macOS and iOS additionally need the **Local Network** permission to broadcast and listen.

## Android

- **Clipboard is foreground-only.** Android 10+ blocks clipboard reads for apps without focus. SWAVO reads
  the clipboard only while its screen is open. Incoming clips from other devices can still be written while
  the service runs and are applied when the app is in the foreground.
- **Screenshots** are detected through a `MediaStore` content observer while the foreground service runs and
  media permission is granted. Some OEM gallery apps write screenshots late or with different names; anything
  not named `Screenshot*` is not picked up.
- **Background execution varies by OEM.** A foreground service and a shortcut to battery optimisation
  settings are provided; aggressive OEM task killers may still stop transfers with the screen off.
- **Contacts** transfer as a single generated `.vcf` (name + phone numbers). No contact photos, emails,
  notes or groups. Only when `READ_CONTACTS` is granted and the contacts category is picked.
- **Documents / Downloads / "other"** come from MediaStore's index. Files not indexed by MediaStore are not
  visible to SWAVO and cannot be — scoped storage.
- **Google account names** need `GET_ACCOUNTS` and the sharing switch; work profiles / some OEM account
  managers may hide accounts.
- The release APK on GitHub is signed with the Android debug key. It installs by sideloading, but Play
  Protect may warn about an unknown developer, and it cannot be published to Play as-is.
- Built against compileSdk 34 / targetSdk 34 / minSdk 26; not run on physical devices as part of this
  release. See `docs/testing.md`.

## Windows

- **Windows 10 1809+ / 11 x64 only.** No ARM64 build, no 32-bit build.
- **Not run during this release's build.** The WPF app compiles and publishes and the core is fully tested,
  but no Windows desktop was available to click through the UI. First-run quirks are possible.
- **MOVE and gallery are client-side on Windows.** The Windows app pulls from Android, macOS or iPhone/iPad
  devices; it does not serve a MOVE list or gallery to other devices.
- **New screenshot notifications** show as a tray balloon plus a "screenshot waiting" card on Home; with
  "take screenshots automatically" on, they're pulled immediately. Windows Focus Assist can suppress balloons.
- **Drag-and-drop** works on the main window; dropping onto the tray icon isn't supported.
- **Explorer context-menu entry** is per-user and only for files (`*`) and folders, not drives or the desktop.
- **Start with Windows** is a per-user `HKCU\...\Run` entry controlled by the You tab toggle.
- **Installer is unsigned in 2.0.0**, so SmartScreen warns on first run. Authenticode signing (including
  signing `Swavo.exe` before packaging) is wired into the release workflow and activates when
  `WINDOWS_SIGNING_PFX_BASE64` / `WINDOWS_SIGNING_PFX_PASSWORD` are configured — see
  [windows-signing.md](windows-signing.md). A new certificate does not instantly clear SmartScreen
  reputation.
- **Uninstall keeps your data** in `%LOCALAPPDATA%\SWAVO` so a reinstall keeps your devices paired. Delete
  the folder to wipe it.

## macOS

- **macOS 13 Ventura or newer**, universal (arm64 + x86_64). No build for older macOS.
- **Ad-hoc signed public DMG.** No Developer ID certificate is available to this project, so the GitHub
  release is ad-hoc signed and not notarised: Gatekeeper requires right-click › Open on first launch. The
  release workflow signs with hardened runtime and notarises + staples automatically once
  `APPLE_CERTIFICATE_P12`, `APPLE_CERTIFICATE_PASSWORD`, `APPLE_ID`, `APPLE_TEAM_ID` and
  `APPLE_APP_PASSWORD` are configured (see `docs/apple.md`).
- **Not clicked through on a Mac desktop** as part of this release. `swift test` (Network.framework transport
  and PKCS#12 import) ran on GitHub's macOS runners, and the packaged app was verified with `lipo`,
  `plutil` and `codesign --verify` there, but windows, menu bar extra, notifications, drag-and-drop and the
  clipboard/Desktop watchers were not exercised interactively.
- **Gallery and MOVE use folders, not Photos.app.** Gallery lists photos/videos under `~/Pictures`; MOVE
  covers `~/Pictures`, `~/Movies`, `~/Music`, `~/Documents`, `~/Downloads`. Items only in the Photos library
  (not exported to disk) are not offered. Folder permissions (Desktop/Documents/Downloads) are prompted by
  macOS.
- **Screenshots** are recognised by watching `~/Desktop` for new `Screenshot*` files; screenshots saved
  elsewhere are not noticed. A screenshot is sent only when a paired device requests it.
- **Clipboard** syncs only while SWAVO is running (it stays in the menu bar after the window closes).
- **Google account names** are Android-only; the macOS app does not list or share Google accounts.
- **Received files** go to `~/Downloads/SWAVO`; state lives in `~/Library/Application Support/SWAVO`.

## iPhone and iPad

- **No public download.** iOS/iPadOS apps require an Apple Developer Program team. The source, XcodeGen
  project, entitlements, simulator build and TestFlight workflow are complete, but no IPA is published here.
- **Not run on a device or simulator.** CI only compiles the app and extension for the Simulator and checks
  the embedded appex and plists. PhotoKit prompts, the share sheet, App Group hand-off and background
  behaviour still need a hardware run.
- **Background limits.** iOS suspends local servers shortly after the app leaves the foreground. SWAVO uses
  the standard background grace period (`beginBackgroundTask`) to finish an active transfer; long transfers
  need SWAVO in the foreground, otherwise they pause and resume from the partial file when reopened.
- **No background clipboard monitoring.** Outgoing clipboard text is explicit ("Send current clipboard", with
  the iOS paste prompt, or typed text). Incoming text is written to the iOS clipboard.
- **PhotoKit gallery sizes are unknown (shown as "—")** until an item is exported, because PhotoKit does not
  expose original byte sizes synchronously. Limited Photo access exposes only the selected photos.
- **Share extension** hands items to the app through the App Group inbox; they are queued to the last paired
  device when the app next becomes active (it cannot run a long-lived transfer inside the extension).
- **SWAVO MOVE** on iPhone/iPad uses the Photos library (Photos, Videos) and `Documents/SWAVO` in Files, not
  Music.app, Mail attachments or other apps' containers.
- **No Google account sharing** on iOS (accounts are Android-only by design).
- **Received files** live in `Documents/SWAVO`, visible in the Files app ("On My iPhone/iPad › SWAVO").

## Features deliberately absent

- Notification sync, browser bookmark migration, calendar sync, media control, remote device control: the
  protocol leaves room for new message types; 1.1 has none of them and fakes none.
- **Linux desktop app**: not implemented. The Linux Swift core, OpenSSL transport and `swavo-node` CLI exist
  and are tested, but there is no Linux GUI.
- End-to-end encryption beyond the link: the transport is TLS 1.2/1.3 with pinned self-signed certificates,
  and the link key is derived at pairing. Files are not additionally encrypted at rest on any device.
- Multi-user or shared profiles: state is per app/user (Android app data, Windows user profile, macOS user,
  iOS app container).

## Google continuity

- Account names + browser sign-in + optional OAuth device flow only (Android accounts, Windows app). No
  password, cookie or token copying — see `docs/google-continuity.md`. Not available on macOS or iOS.
- The device flow needs your own OAuth client id via `SWAVO_GOOGLE_CLIENT_ID`.

## Fixed after testing caught it

- 1.0: screenshot auto-pull deadlock (listener called back from the reader thread); revoke/handshake race
  leaving a live link for a forgotten device.
- 1.1: two timing-sensitive transfer-cancel tests could race a fast loopback transfer and were rewritten to
  cancel a manually-accepted offer deterministically (protocol logic itself was correct); the Apple TLS peer
  certificate extraction was fixed for the non-optional `sec_certificate_copy_ref` API; `SwavoUI` is now
  exported as a SwiftPM library product so the iOS Xcode project links it.

## 2.0 notes

- The 2.0 visual overhaul (shared design language, dark themes, first-run onboarding) compiles in CI on all
  platforms, but was not exercised interactively on physical hardware in the build environment. Light/dark
  appearance, window resizing, text scaling and touch/keyboard behaviour need a manual hardware pass.
- Real application screenshots are not included in the README yet for the same reason.
- Windows code signing is prepared in CI but no certificate is stored in the repository; the public 2.0.0
  installer remains unsigned until external signing credentials are provided.


## 2.1.0 additions

- **Linux desktop is new.** The Avalonia app builds, its core tests and packaging scripts run, and
  its screenshots are headless Avalonia/Skia renders of the real views with seeded state. It was
  **not** launched on a physical GNOME/KDE desktop; real D-Bus notification display, tray-less
  background behaviour, Flatpak/AppImage/RPM outputs and ARM64 packages were not verified locally
  (CI builds the packages).
- **ChromeOS is untested.** No Chromebook or ChromeOS emulator was available. Resizeable windows,
  keyboard/mouse use, notification forwarding and pairing over ChromeOS Wi-Fi are documented
  capabilities, not verified behaviour. UDP discovery may be blocked; manual pairing is the fallback.
- **OS notifications were not observed on a physical device.** The policy, actions, privacy rules
  and D-Bus wire format are covered by unit tests and a mock Freedesktop notification server.
  Windows toast rendering, Action Center behaviour, UNUserNotificationCenter delivery and Android
  channel UI need a hardware pass.
- **QR codes are not generated.** Manual pairing links are text; the docs explain how to paste them.
- **Linux screenshots are headless renders**, not screenshots of a live desktop session.
- Windows remains unsigned (SmartScreen warning); macOS DMG is ad-hoc signed unless secrets exist;
  Android APK uses the debug key for sideloading.
