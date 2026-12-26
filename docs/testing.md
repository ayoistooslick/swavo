# Testing — what runs, what it proves, what hasn't been run

## Test suites

| Suite | Where | Count | What it covers |
|---|---|---|---|
| Kotlin core tests | `android/core/src/test/.../CoreTest.kt` | 23 | crypto/HKDF/ECDH, identity + store round-trips, path safety, clipboard filter, pairing (right/wrong code, expiry), link auth, transfers, resume, duplicates/conflicts, gallery, MOVE, revoke, settings, both directions |
| .NET core tests | `windows/tests/Swavo.Core.Tests/CoreTests.cs` | 19 | same protocol behaviours on the C# implementation |
| Cross-language interop | `tests/interop/interop_test.py` | 77 checks | a real Kotlin node (JVM CLI) against a real .NET node (.NET CLI), over real UDP discovery and mutual-TLS TCP |
| CI builds | `.github/workflows/ci.yml`, `release.yml` | — | core tests both platforms, APK build + `apksigner verify`, WPF publish, NSIS installer, interop job, artifact checksums |

Run them:

```bash
cd android && ./gradlew :core:test
cd windows && dotnet test tests/Swavo.Core.Tests -c Release
python3 tests/interop/interop_test.py        # needs both CLIs built (see README)
```

## What the interop suite actually does (77 checks, 13 sections)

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
9. **Screenshot sharing** — notice delivered; with auto-accept on, the PC pulls it and it lands in the
   screenshots folder intact.
10. **Interrupted transfer resume** — a 12 MB transfer is throttled, the PC is frozen (SIGSTOP) then killed
    (SIGKILL) mid-transfer: phone sees the disconnect, transfer is paused; the PC restarts and reconnects;
    the transfer resumes automatically, completes, the file is intact, partial files are cleaned, sender
    reports done.
11. **Settings persist across restart** — phone keeps device name, identity and paired device across a
    restart, PC drops and sees the phone reconnect using the stored link, PC keeps auto-accept and clipboard
    settings.
12. **Revoke** — PC drops the link, phone notices, peer list empty, a transfer queued by the revoked phone
    never arrives, phone cannot reconnect, still rejected after the PC restarts, and pairing again only works
    through a fresh code.
13. **Manual offer handling** — with auto-accept off: PC is asked before accepting, accept delivers, reject
    leaves nothing on disk, sender is told it was declined; cancelling a throttled transfer stops the sender
    and leaves no finished file on the receiver.

The suite caught three real problems before release (all fixed): the screenshot auto-pull deadlock, the
revoke/handshake race, and a listener-thread blocking bug. It also found its own harness bugs (wrong
assertion precedence, relay process not killed between restarts).

## What has NOT been run

This release was built on a Linux cloud machine with:

- no Android device and no emulator, so the Android **UI**, runtime permission dialogs, foreground service
  behaviour, share-sheet entry, screenshot `ContentObserver`, MediaStore/Contacts queries and clipboard-on-
  foreground behaviour were compiled but not executed;
- no Windows desktop, so the WPF **window**, tray icon, power-shell notification balloons, clipboard watch,
  drag-and-drop, Explorer context menu, installer/uninstaller run, and Google browser/device flows were
  compiled and packaged but not clicked through;
- the Windows core (the exact code the WPF app calls) was exercised through the .NET CLI node in the interop
  suite, and the Android core through the JVM CLI node; the Android providers in `Providers.kt` were compiled
  but not executed against a real MediaStore.

So: what's proven here is the discovery, pairing, authentication, reconnection, transfer, resume, integrity,
clipboard, gallery, MOVE, screenshot-pull, revoke, persistence and Google-flow logic at the core/protocol
level, cross-language, plus that both apps compile, the APK is signed and readable, and the installer builds.
Screen-level behaviour needs a run on real hardware. Please open an issue with your device and Android
version if something misbehaves.

## Hardware test checklist (for the next release)

1. Install the APK on a phone (Android 13/14 and an Android 8–10 device if possible) and the installer on
   Windows 10/11.
2. Pair with the PC's code and with the phone's code. Check paired list, offline/online dot, try now, forget.
3. Phone → PC: share sheet, in-app picker, folder via drag-drop on PC, large file (1 GB+), cancel and retry.
4. Interrupt Wi-Fi mid-transfer: both sides pause, reconnect on Wi-Fi back, resume completes with intact hash.
5. MOVE: each category, single items, conflicts (same name), duplicate (same file twice), contacts (`.vcf`).
6. Gallery: permission prompt, thumbnails, search, selected pull, auto-grab new photo toggle.
7. Screenshot on the phone: auto-off → card + notification → bring it over; auto-on → lands by itself.
8. Clipboard both ways, with a password/OTP to confirm nothing is sent while "sync the clipboard" is on.
9. Google: account sharing toggle, PC list, browser sign-in prefill, drive/photos links, device flow with a
   real client id.
10. Settings and pairing survive restarting both apps and rebooting both devices.
11. Revoke on both sides; confirm blocked after restart.
12. Uninstall on Windows: app removed, shortcuts and context menu gone, state kept.
