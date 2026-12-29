# Testing — what runs, what it proves, what hasn't been run

## Test suites

| Suite | Where | Count | What it covers |
|---|---|---|---|
| Kotlin core tests | `android/core/src/test/.../CoreTest.kt` | 23 | crypto/HKDF/ECDH, identity + store round-trips, path safety, clipboard filter, pairing (right/wrong code, expiry), link auth, transfers, resume, duplicates/conflicts, gallery, MOVE, revoke, settings, both directions |
| .NET core tests | `windows/tests/Swavo.Core.Tests/CoreTests.cs` | 19 | same protocol behaviours on the C# implementation |
| Swift core tests | `apple/Tests/SwavoCoreTests/CoreTests.swift`, `Pkcs12Tests.swift` | 27 | RFC 5869 HKDF, streaming SHA-256, ECDSA/ECDH, X.509 build/verify, PKCS#12 KDF vectors + OpenSSL import, pairing, reconnect, revoke, transfers, large file, duplicates, conflicts, resumes, manual accept/reject/cancel, clipboard gating, gallery, MOVE, screenshot pull, accounts, settings, node snapshots (transfers/peers/clipboard) |
| Cross-language interop | `tests/interop/interop_test.py` | 77 checks × 4 pairs = 308 | real Kotlin, .NET and Swift nodes driven over real UDP discovery and mutual-TLS TCP: kotlin-dotnet, swift-dotnet, kotlin-swift, swift-swift |
| CI builds | `.github/workflows/ci.yml`, `release.yml`, `ios-testflight.yml` | — | core tests on all three cores, APK build + `apksigner verify`, WPF publish + NSIS installer, Swift interop node (OpenSSL) on Linux, `swift test` on macOS (Network.framework + `SecPKCS12Import`), SwavoMac build, universal DMG + `lipo`/`plutil`/`codesign --verify` + mount check, XcodeGen + iOS Simulator build of SwavoIOS + SwavoShare with appex/plist checks, release checksums |

Run them:

```bash
cd android && ./gradlew :core:test
cd windows && dotnet test tests/Swavo.Core.Tests -c Release
cd apple && swift test                         # on Linux: Swift 6 + OpenSSL headers; on macOS: Network.framework

# build the three CLI nodes, then run the whole interop matrix
cd android && ./gradlew :cli:fatJar
cd .. && dotnet build windows/src/Swavo.Cli/Swavo.Cli.csproj -c Release
(cd apple && swift build -c release --product swavo-node)
python3 tests/interop/interop_test.py
# pick pairs: SWAVO_PAIRS=kotlin-dotnet,swift-swift python3 tests/interop/interop_test.py
```

Interop environment overrides: `SWAVO_JAR`, `SWAVO_DOTNET_CLI`, `SWAVO_SWIFT_NODE`, `SWAVO_PAIRS`, `JAVA`,
`DOTNET`. On Linux without root, the OpenSSL headers for the Swift C shim can live in
`apple/Sources/CSwavoOpenSSL/.openssl-include/openssl/` (gitignored; `libssl3`/`libcrypto3` runtime).

## What the interop suite actually does (77 checks, 13 sections, per pair)

1. **Discovery** — both nodes see each other through UDP broadcast on the discovery port.
2. **Pairing** — wrong code rejected on both sides, no peer stored; right code pairs; both store the same link
   key; authenticated link comes up on both.
3. **Phone → PC transfers** — small file, folder (structure preserved), a 2 MB file: bytes, SHA-256, mtime,
   folder-relative paths; progress events; done status.
4. **PC → Phone transfer** — a 10 MB file: content intact end to end.
5. **Duplicates and conflicts** — identical file skipped (no duplicate written), same name with different
   content saved as `photo (2).jpg`, original untouched.
6. **Clipboard** — both directions delivered; one-time codes and passwords never sent; history keeps shared
   clips without secrets; history clears.
7. **Gallery** — list without downloading, search filter, thumbnail fetched separately, selected item
   transfers and is intact, unselected items are not downloaded.
8. **SWAVO MOVE** — categories with counts and sizes; items listed; selected photo pulled and landed in its
   category folder intact; only the chosen photo came over.
9. **Screenshot sharing** — notice delivered; with auto-accept on, the peer pulls it and it lands in the
   screenshots folder intact.
10. **Interrupted transfer resume** — a 12 MB transfer is throttled, the receiver is frozen (SIGSTOP) then
    killed (SIGKILL) mid-transfer: the sender sees the disconnect, transfer is paused; the receiver restarts
    and reconnects; the transfer resumes automatically, completes, the file is intact, partial files are
    cleaned, sender reports done.
11. **Settings persist across restart** — node keeps device name, identity and paired device across a
    restart; the peer drops and sees it reconnect using the stored link; settings are kept.
12. **Revoke** — drops the link, the other side notices, peer list empty, a transfer queued by the revoked
    node never arrives, it cannot reconnect, still rejected after the revoker restarts, and pairing again
    only works through a fresh code.
13. **Manual offer handling** — with auto-accept off: asked before accepting, accept delivers, reject leaves
    nothing on disk, sender is told it was declined; cancelling a throttled transfer stops the sender and
    leaves no finished file on the receiver.

The roles ("phone"/"PC") are just the two sides of each pair; the Swift node takes either role.

The suite caught real problems before 1.0 (screenshot auto-pull deadlock, revoke/handshake race,
listener-thread blocking). In 1.1 two timing-sensitive tests were made deterministic: cancelling a transfer
now happens on a manually-accepted offer (so a fast loopback cannot finish the 6 MB file before the cancel
lands), and the Android MOVE test prints the returned categories if a category is missing.

## What has NOT been run

This release was built on a Linux cloud machine plus GitHub-hosted runners:

- **No Apple hardware in this workspace.** The Swift core's platform code (Network.framework transport,
  `SecPKCS12Import`, `NetworkTlsProvider`) was compiled and `swift test` was run on GitHub's `macos-15` arm64
  runners; the macOS app was compiled and packaged into a universal DMG there, and the iOS app + share
  extension were compiled for the iOS Simulator. The macOS window, menu bar extra, notifications, clipboard
  watcher, Desktop watcher and drag-and-drop were **not clicked through**; the iPhone/iPad app and the share
  extension were **not run** on a device or simulator; PhotoKit prompts, background grace periods, App Group
  sharing and Local Network prompts still need hardware testing.
- **No Android device or emulator**: Android UI, runtime permission dialogs, foreground service, share sheet,
  screenshot `ContentObserver`, MediaStore/Contacts queries and clipboard-on-foreground are compiled and the
  core is exercised via the JVM CLI node, but not executed on a phone.
- **No Windows desktop**: the WPF window, tray, balloons, clipboard watch, drag-and-drop, Explorer context
  menu, installer/uninstaller run and Google flows are compiled and packaged but not clicked through. The
  Windows core is exercised through the .NET CLI node in interop.
- **No Apple Developer credentials**: the macOS DMG is ad-hoc signed (not Developer ID, not notarised), and
  there is no TestFlight/App Store IPA. The `ios-testflight` workflow verifies the simulator build only,
  then skips archiving and prints a notice. Nothing is claimed to be signed that isn't.
- **No physical LAN test with a Mac/iPad/iPhone**; Swift↔Kotlin and Swift↔.NET interop ran on Linux with the
  OpenSSL transport.

So: what's proven is the discovery, pairing, authentication, reconnection, transfer, resume, integrity,
clipboard, gallery, MOVE, screenshot-pull, revoke, persistence and Google-flow logic at the core/protocol
level across three languages and all four pairs, plus that every app compiles, the APK is signed and readable,
the installer builds, the macOS app is a valid universal bundle in a DMG that mounts, and the iOS project
generates, builds for the Simulator and embeds the share extension. Screen-level behaviour needs a run on
real hardware. Please open an issue with the device and OS version if something misbehaves.

## Hardware test checklist (for the next release)

1. Install the APK on a phone (Android 13/14 and an Android 8–10 device if possible), the installer on
   Windows 10/11, the DMG on a Mac (Apple silicon and Intel), and the iOS build via TestFlight or Xcode on an
   iPhone and an iPad.
2. Pair every combination: Android↔Windows, Android↔macOS, Windows↔macOS, iPhone↔macOS, iPhone↔Windows.
   Check paired list, offline/online state, connect, revoke.
3. Phone → PC/Mac, Mac → PC, PC → Mac, iPhone → Mac: share sheet, in-app picker, drag-drop, folder send,
   large file (1 GB+), cancel and retry.
4. Interrupt Wi-Fi mid-transfer on each pair: both sides pause, reconnect on Wi-Fi back, resume completes
   with intact hash.
5. MOVE from Android, macOS and iPhone/iPad: each category, single items, conflicts, duplicates, contacts.
6. Gallery: permission prompts (Android media, iOS Photos, macOS Pictures), thumbnails, search, selected
   pull, auto-grab toggle (Windows).
7. Screenshots: Android `MediaStore`, iOS PhotoKit, macOS Desktop watcher → notify, manual pull and
   auto-pull.
8. Clipboard on all four: Android foreground, macOS `NSPasteboard` watch, iOS explicit send + incoming
   write, Windows watch; confirm secrets never leave the device.
9. Google: account-name sharing on Android → PC list, browser prefill, device flow.
10. iOS share extension from Photos, Files and Safari; "Open in SWAVO" from Files; background transfer
    grace period; Local Network and Photos prompts.
11. macOS menu bar extra, notifications, Settings scene, Gatekeeper first launch, ⌘Q, Reveal received folder.
12. Settings and pairing survive restarts/reboots on all platforms; revoke is permanent on all; uninstall
    behaviour (Windows keeps state, macOS state folder, iOS deletes App Group).


## 2.1.0 additions

| Area | Where | What it checks |
|---|---|---|
| Notification policy (C#) | `windows/tests/Swavo.Core.Tests/NotificationTests.cs` | build per kind, privacy (no clipboard text/file names), grouping, actions, dedupe, progress keys, prefs, pairing links |
| Freedesktop D-Bus delivery | `NotificationTests.cs` + `tests/notifications/mock_dbus.py` | real D-Bus auth, Hello, GetCapabilities, Notify with hints/actions, CloseNotification, ActionInvoked |
| Notification policy (Swift) | `apple/Tests/SwavoCoreTests/NotificationPolicyTests.swift` | same rules on the Swift copy (5 tests) |
| Notification policy (Kotlin) | `android/core/src/test/.../NotificationPolicyTest.kt` | same rules on the Kotlin copy (9 tests, JVM) |
| Linux build and render | CI `linux` job | Avalonia app builds, screenshot renderer produces 15 frames, desktop entry and AppStream metadata validate |
| Linux packages | CI `linux` job | `.deb`, AppImage, `.rpm`, Flatpak bundle build and are uploaded as artifacts |
| Interop | CI `interop` job | unchanged protocol v1 suite across Kotlin, .NET and Swift |

Local commands (Linux x86_64, .NET 8 SDK):

```bash
dotnet test windows/tests/Swavo.Core.Tests/Swavo.Core.Tests.csproj -c Release
dotnet build linux/Swavo.Linux/Swavo.Linux.csproj -c Release -r linux-x64
dotnet run --project linux/Swavo.Linux.Screenshots/Swavo.Linux.Screenshots.csproj -c Release -r linux-x64 -- docs/screenshots
linux/packaging/deb/build_deb.sh amd64
```

Hardware still needed: real notifications on each OS, two-device transfers with the Linux app, a
Chromebook pass, ARM64 Linux packages, and signing/notarisation checks.
