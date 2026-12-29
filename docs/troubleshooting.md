# Troubleshooting

Start with the basics: both devices on the same non-isolated Wi-Fi, SWAVO open (or its service running) on
both, and the pairing still listed under Devices. Anything sent while a device is offline is queued and goes
out when the link returns.

## Discovery and pairing

| Symptom | Cause | Fix |
|---|---|---|
| No nearby devices on either side | Different networks, guest Wi-Fi with AP/client isolation, VPN, or a firewall | Use the same SSID or a phone hotspot. Disable VPNs for SWAVO. Allow UDP 47821 and TCP 47822: Windows Defender Firewall → Allow an app (private networks); macOS System Settings › Network › Firewall; router/guest isolation off. |
| iPhone/iPad or macOS never sees anything | Local Network permission denied | iOS: Settings › Privacy & Security › Local Network › SWAVO on. macOS: System Settings › Privacy & Security › Local Network › SWAVO on. Relaunch SWAVO. |
| Devices find each other but pairing says wrong code | Code expired (2 minutes, one use) or typed on the wrong device | Tap **Show pairing code** again on the device that starts pairing and re-enter the new code. |
| Pairing rejected repeatedly | Too many wrong attempts ended the session | Start a new pairing session. |
| Device shows paired but offline | Link dropped; reconnect runs on a timer and on discovery announces | Tap **Connect** / **Try now**; check Wi-Fi and battery saving. The device with the smaller device id dials, so both sides must be reachable. |
| A revoked device still tries to connect | It cannot get back in | Revoked peers are refused at the TLS identity check and stay refused after restarts. Pair again with a fresh code if you want it back. |

## Transfers

| Symptom | Cause | Fix |
|---|---|---|
| Transfer offers never appear | `autoAcceptFiles` off on the receiver → an offer card + notification should appear | Check the Transfers tab and notifications. If nothing arrives, see discovery above. |
| Big file stalls or fails | Wi-Fi drops, device sleeps | Both sides keep the partial file under `.swavo-partial/`. It resumes automatically after reconnect, or use **Retry** in Transfers. |
| "all yours." never comes and file is missing | Receiver out of disk space or write permission | Free space, check the destination folder is writable. The receiver reports the failure back to the sender. |
| Same file sent twice, nothing written | Duplicates (same size, mtime and SHA-256) are skipped on purpose | Delete the copy on the receiver if you want it sent again. |
| Two files with the same name | Different content | Saved side by side as `photo.jpg` and `photo (2).jpg`. |
| Transfer stops when Android screen turns off | OEM battery optimisation | Allow SWAVO to run without battery optimisation; keep the ongoing notification. |
| iPhone transfer stops when you switch apps | iOS suspends local servers after the background grace period | Keep SWAVO in the foreground for long transfers, or reopen it — the transfer resumes from the partial file. |
| Windows transfer stops | "Pause" / metered connection / sleep | Set the network to private, disable sleep during transfers. |

## Clipboard

| Symptom | Cause | Fix |
|---|---|---|
| Clipboard only goes one way | Settings differ per device | Enable **Clipboard sync** on both devices. |
| Passwords / one-time codes are never shared | By design — the sensitive-text filter keeps OTPs, passwords, keys and card numbers local | Nothing to fix. |
| iPhone doesn't pick up clipboard copies | iOS blocks background clipboard reads | On iPhone use **Clipboard › Send current clipboard** (iOS shows the paste prompt) or type and tap **Send typed text**. Incoming text from another device is written to the iOS clipboard. |
| macOS copy not sent | SWAVO not running, or text looks sensitive | Keep SWAVO running (menu bar). The filter runs before sending; see `ClipboardFilter` in the core. |

## Gallery, screenshots and SWAVO MOVE

| Symptom | Cause | Fix |
|---|---|---|
| Gallery empty on the other device | Nothing in the source to list, or permission missing | Android: allow Photos/videos (or Limited access includes chosen items). iPhone/iPad: Settings › Privacy & Security › Photos › SWAVO → Full Access or pick items. macOS: photos/videos in `~/Pictures` (plus subfolders). |
| iPhone gallery sizes show "—" | PhotoKit does not give original byte sizes without exporting | Expected; sizes fill in after the item is pulled. |
| Thumbnails slow | Large libraries, thumbnails are generated on request | Narrow with search or scroll more. |
| Screenshot never announced | macOS Desktop access missing, Android media permission missing, or filename not `Screenshot*` | macOS: System Settings › Privacy & Security › Files & Folders (or Full Disk Access) for SWAVO. Android: allow Photos/videos and keep the service running. iPhone/iPad: allow Photos; screenshots are recognised in the photo library. |
| SWAVO MOVE lists nothing on Windows | Windows is a MOVE *client* in 2.0 | Use SWAVO MOVE on the Windows app to pull from an Android, macOS or iPhone/iPad device. |
| MOVE items land in wrong place | Categories come from the sending device | Look under `<destination>/Photos`, `/Videos`, `/Documents`, `/Downloads`, `/Audio recordings`, `/Music`, `/Contacts`. |

## macOS

| Symptom | Cause | Fix |
|---|---|---|
| "SWAVO can't be opened because it is from an unidentified developer" / "damaged" | The published DMG is ad-hoc signed (no Developer ID) | Right-click SWAVO.app › Open, or System Settings › Privacy & Security › Open Anyway. Verify the checksum. This step disappears for notarised Developer ID builds. |
| Desktop screenshots are not detected | Folder permission | System Settings › Privacy & Security › Files & Folders: enable Desktop for SWAVO (or Full Disk Access). |
| Menu bar icon missing | Menu bar full, or app not running | Quit with ⌘Q and reopen SWAVO.app; macOS hides extras when the menu bar is full. |
| Notifications don't appear | Running outside an app bundle (e.g. `swift run SwavoMac`) or Focus mode | Run the bundled `SWAVO.app`; check System Settings › Notifications › SWAVO. |
| Gives "unable to verify" after a cable copy | Quarantine on unsigned/ad-hoc app | Verify SHA-256 from the release, then right-click › Open. |

## iPhone and iPad

| Symptom | Cause | Fix |
|---|---|---|
| Share sheet doesn't show SWAVO | Extension not embedded/registered | Reinstall the build; the app embeds `SwavoShare.appex` (check in Xcode › target › General › Frameworks). |
| Shared items appear nowhere | The share extension writes to the App Group inbox and the app sends when it becomes active | Open SWAVO; the pending items are queued to the last paired device (or shown in Transfers). |
| "SWAVO would like to find and connect to devices on your local network" | Standard permission prompt | Allow. Without it SWAVO cannot discover or accept links. |
| Can't find received files | Received files live in `Documents/SWAVO` | Files app › On My iPhone/iPad › SWAVO. |
| TestFlight build fails in CI | Missing Apple secrets or a profile that does not match the bundle id | Check the job notice; see [apple.md](apple.md) for the exact secrets and App ID/App Group setup. |

## Installers and upgrades

| Symptom | Cause | Fix |
|---|---|---|
| APK will not install | Android < 8.0, or "install unknown apps" blocked for the browser/Files app | Allow installs from that source; check Android version. |
| Play Protect warns about the APK | Signed with the Android debug key | Expected for a GitHub sideload build; tap Install anyway. |
| Windows installer did not add the right-click entry | Only registered for files (`*`) and folders, per user | Re-run `SWAVO-Setup-2.1.0.exe`. |
| Upgrading keeps old pairings | By design — state is preserved across versions | Nothing to fix. To start clean, remove the state folder (`%LOCALAPPDATA%\SWAVO`, `~/Library/Application Support/SWAVO`, or clear app storage on Android/iOS). |

Still stuck? Open an issue with the platform, OS version, what the Transfers/Devices screens show, and — if
you can — the log lines from the CLI nodes (`swavo-node`, `swavo-link-cli`, `swavo-link-cli.dll`), which speak
the same protocol and show the handshake step that failed.
