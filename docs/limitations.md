# Known limitations (1.0.0)

The honest list. If something here is a deal-breaker for you, say so in an issue — it's a roadmap input, not
an excuse.

## Connectivity

- **Same LAN only.** Devices discover each other by UDP broadcast and connect over TCP on the local network.
  Different networks, VPNs, guest Wi-Fi with client isolation, and many public Wi-Fi hotspots will block it.
  Phone hotspot usually works (phone and laptop on the hotspot subnet).
- **USB transport is not implemented.** No ADB-based transfer path in 1.0.
- **Bluetooth transport is not implemented.** Discovery over Bluetooth was investigated; the link protocol
  is TLS over TCP and there is no BLE transport in 1.0.
- **No relay/cloud fallback.** That's by design; it also means devices must be reachable directly.
- **Firewall:** the Windows installer does not add firewall rules (that would need admin). Windows may ask
  when SWAVO first listens; allow it on private networks, or add rules for UDP 47821 and TCP 47822 yourself.
- Multicast/broadcast can be disabled on some routers; discovery then needs the other device to announce or
  a direct join-by-code handshake (the PC's "join with code" accepts the phone's broadcast announce or any
  discovered session; there is no manual IP entry in the GUI yet — use the CLI `pair-join` in that case).

## Android

- **Clipboard is foreground-only.** Android 10+ blocks clipboard reads for apps without focus. SWAVO reads
  the clipboard only while its screen is open. Incoming PC clips can still be written while the service runs
  and are applied when the app is in the foreground.
- **Screenshots** are detected through a `MediaStore` content observer while the foreground service runs and
  media permission is granted. Some OEM gallery apps write screenshots late or with different names; anything
  not named `Screenshot*` is not picked up.
- **Background execution varies by OEM.** A foreground service and a shortcut to battery optimisation
  settings are provided; aggressive OEM task killers may still stop transfers when the screen is off.
- **Contacts** transfer as a single generated `.vcf` (name + phone numbers). No contact photos, emails,
  notes, or groups. Only when `READ_CONTACTS` is granted and the contacts category is picked.
- **Documents / Downloads / "other"** come from MediaStore's index. Files not indexed by MediaStore (e.g. in
  app-private folders) are not visible to SWAVO and cannot be — scoped storage.
- **Google account names** need `GET_ACCOUNTS` and the sharing switch; work profiles / some OEM account
  managers may hide accounts.
- The release APK on GitHub is signed with the Android debug key. It installs fine by sideloading, but Play
  Protect may warn about an unknown developer, and it cannot be published to Play as-is.
- Tested against Android 14 APIs (compileSdk 34, targetSdk 34, minSdk 26), built with the SDK on a Linux
  machine; not yet run on physical devices as part of this release. See `docs/testing.md`.

## Windows

- **Windows 10 1809+ / 11 x64 only.** No ARM64 build, no 32-bit build.
- **Not run during this release's build.** The WPF app compiles and publishes cleanly and the core is fully
  tested, but no Windows desktop was available to click through the UI. First-run quirks are possible.
- **MOVE and gallery are client-side on Windows.** The Windows app pulls from the phone; it does not serve a
  MOVE list or gallery to the phone.
- **New screenshot notifications** show as a tray balloon plus a "screenshot waiting" card on Home; with
  "take screenshots automatically" on, they're pulled immediately. Windows Focus Assist / notification
  settings can suppress balloons.
- **Drag-and-drop** works on the main window; dropping onto the tray icon isn't supported.
- **Explorer context-menu entry** is per-user and only for files (`*`) and folders, not drives or the
  desktop background.
- **Start with Windows** is a per-user `HKCU\...\Run` entry controlled by the You tab toggle.
- **Uninstall keeps your data** in `%LOCALAPPDATA%\SWAVO` (pairing, history, settings) so a reinstall keeps
  your devices paired. Delete the folder to wipe it.

## Features deliberately absent

- Notification sync, browser bookmark migration, calendar sync, media controls, remote device control: the
  protocol leaves room for them (new message types), 1.0 has none of them and fakes none.
- iOS, macOS, Linux desktop: not supported.
- End-to-end encryption beyond the link: the transport is TLS 1.2/1.3 with pinned self-signed certificates,
  and the link key is derived at pairing. Files are not additionally encrypted at rest on either device.
- Multi-user or shared-PC profiles: state is per Windows user.

## Google continuity

- Account names + browser sign-in + optional OAuth device flow only. No password, cookie or token copying —
  see `docs/google-continuity.md`.
- The device flow needs your own OAuth client id via `SWAVO_GOOGLE_CLIENT_ID`; nothing is uploaded with the
  token yet.

## Fixed after testing caught it

For the record, these were real bugs found by the cross-language suite and fixed before release:

- A deadlock when a listener called back into the node from the reader thread on `SCREEN_NOTIFY` (screenshot
  auto-pull hung until timeout).
- A revoke/handshake race that could leave a live link for a device that had just been forgotten. Now peer
  removal and link registration share one lock, and a handshake for a peer that's gone is closed on arrival.
