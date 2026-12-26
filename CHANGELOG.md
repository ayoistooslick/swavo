# Changelog

## 1.0.0 — 2026-12-26

First release.

### Added

- **Protocol v1**: UDP discovery (`47821`), mutual-TLS TCP links (`47822`), 6-digit pairing with ephemeral
  ECDH → HKDF-SHA256 link keys, HMAC link authentication, pinned fingerprints, auto-reconnect, revoke.
- **Android app** (`app.swavo.android`, minSdk 26, targetSdk 34, versionName 1.0.0): pairing, SWAVO MOVE
  overview, send via picker and share sheet, shared clipboard (foreground), screenshot detection, gallery and
  contacts providers, Google account name sharing, foreground service, settings, battery settings shortcut.
- **Windows app** (WPF + tray, self-contained x64): home/pairing, MOVE with category and item selection,
  send (files, folders, drag-drop, context menu `--send`), clipboard sync + history, gallery browser with
  thumbnails/search/auto-grab, Google sign-in (browser prefill + optional OAuth device flow), settings,
  start-with-Windows, single instance, native notifications.
- **Shared core** in Kotlin (`android/core`) and C# (`windows/src/Swavo.Core`) with identical state files:
  chunked streaming transfers (128 KB), SHA-256 integrity, duplicate skipping, `name (2).ext` conflicts,
  partial-file resume across restarts/kills, transfer history, cancel/retry.
- **CLI nodes** (`android/cli`, `windows/src/Swavo.Cli`) used by the tests and for debugging.
- **Tests**: 23 Kotlin core tests, 19 .NET core tests, 77-check cross-language interop suite.
- **Brand**: original SVG logo (signature SW + drawn "avo" + orange stop), light/dark wordmark and banner,
  app icons (PNG, Windows `.ico`, Android adaptive + mipmaps, notification mark), `brand/render.mjs`.
- **Packaging & CI**: NSIS installer script, GitHub Actions for CI (tests, APK, installer, interop) and
  releases (build, checksum, publish), release notes, docs.

### Fixed during testing

- Screenshot auto-pull deadlock (listener callback ran on the link reader thread and called back into it).
- Revoke vs. handshake race could leave an orphan live link; peer removal and link registration now share a
  lock and late handshakes for removed peers are closed.
