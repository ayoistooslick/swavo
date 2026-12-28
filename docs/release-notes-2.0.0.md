# SWAVO 2.0.0 — a designed product

SWAVO 2.0 is a complete visual, identity and release-quality overhaul. The protocol, security model, state
files and cross-platform compatibility from 1.x are unchanged: 1.x devices can still pair and transfer with
2.0 devices. Every existing feature remains.

## Brand

- **Redrawn SW signature and wordmark.** The monogram is now built from clean geometric strokes at one
  consistent weight, with matched cap height and baseline across `SW` and `AVO`, tight optical spacing and a
  single orange full stop. The previous awkward gap and uneven letterforms are gone.
- **Coherent asset system.** Updated `brand/swavo-wordmark-{light,dark}.svg`,
  `brand/swavo-symbol-{light,dark}.svg`, app icon, round icon, monochrome status mark, light/dark GitHub
  banners and `brand/render.mjs`, which now renders and copies every platform asset (Android mipmaps and
  notification icons, Windows `.ico` and wordmark, iOS app icon, SwiftUI resource bundle).
- **Android adaptive icon and wordmark vectors** redrawn from the same paths; a paper-stroke wordmark drawable
  is used in Android's dark theme.

## Interface

- **Shared design language** documented in [docs/design.md](design.md): warm paper and ink with one orange
  signal colour, WCAG-AA text contrast, 4 px spacing grid, 14 px card radius, hairline borders, no gradients
  or decorative shadows, native typography and platform symbol sets.
- **macOS and iOS (SwiftUI):** new sidebar with brand header and live connection footer on macOS, adaptive
  dark mode tokens, page headers on every screen, a first-run onboarding card with three pairing steps,
  genuinely designed empty/loading/error states, consistent controls, transfer timeline and clipboard styling.
  The iOS app uses the same dynamic palette and tab navigation.
- **Windows (WPF):** new left sidebar layout with wordmark, grouped navigation, tip and status footer; system
  light/dark theme support at launch; revised buttons, inputs, cards and typography; first-run onboarding and
  clearer empty states. All existing Home, SWAVO MOVE, Send & clipboard, Gallery, Google continuity, tray,
  drag-and-drop and context-menu features remain.
- **Android (Kotlin/Views):** system dark theme support, redesigned tab bar and status pill, onboarding
  card, section labels, cards, buttons and inputs on the shared token set, and clearer state copy. All
  existing pairing, MOVE, send, clipboard, screenshot, gallery and Google continuity logic is unchanged.

## Windows installation and trust

- NSIS installer now carries full version metadata (ProductName, FileDescription, FileVersion, ProductVersion,
  CompanyName, copyright), a branded welcome page, `BrandingText`, per-user install, Start menu and desktop
  shortcuts, the "Send to phone with SWAVO" file and folder context entries, Apps & Features fields
  (including InstallLocation and QuietUninstallString) and an uninstaller that cleans shortcuts and registry
  entries while keeping pairing data.
- The release workflow checks executable metadata and supports Authenticode signing of both `Swavo.exe` and
  the installer through `WINDOWS_SIGNING_PFX_BASE64` / `WINDOWS_SIGNING_PFX_PASSWORD`, with
  `Get-AuthenticodeSignature` verification. No certificate or fake publisher identity is in the repository.
  See [docs/windows-signing.md](windows-signing.md). **Signing is not active yet**: the public 2.0.0 Windows
  installer is unsigned and SmartScreen will warn until real credentials are added.

## Documentation and release engineering

- README rebuilt around the new brand banner, a clear explanation of what SWAVO does, platform downloads,
  pairing and transfer walkthroughs, privacy/security, requirements, installation, developer setup,
  architecture, testing, limitations, roadmap and contributing.
- Version bumped to 2.0.0 across Android (versionCode 3), Windows assemblies `2.0.0.0`, macOS and iOS
  (`MARKETING_VERSION 2.0.0`, build 3), installer and release asset names.
- CI and release workflows updated to 2.0.0, with the same unit tests, cross-language interoperability suite
  and platform builds. Release notes path is now `docs/release-notes-2.0.0.md`.

## What was verified, and what was not

- Verified in CI on this release: Android core tests, Windows core tests, Kotlin/.NET/Swift interop suite,
  Swift core tests on macOS, macOS app build and DMG inspection, iOS simulator build, and production of the
  APK, Windows installer and universal DMG with checksums.
- Brand assets were rendered from the SVG sources with `brand/render.mjs` and checked visually.
- **Not verified:** the GUIs were not clicked through on physical Android, Windows or Apple hardware in this
  environment. Light/dark appearance, window resizing, text scaling and touch/keyboard interaction were
  implemented and compiled, but need a manual pass on real devices. Real application screenshots are
  therefore not included in the README; it uses the genuine brand artwork only.

## Signing still needed externally

- **Windows:** a real code-signing certificate (Azure Trusted Signing or an OV/EV certificate) stored as the
  repository secrets above.
- **macOS:** `APPLE_CERTIFICATE_P12`, `APPLE_CERTIFICATE_PASSWORD`, `APPLE_ID`, `APPLE_TEAM_ID`,
  `APPLE_APP_PASSWORD` for Developer ID signing, notarisation and stapling. Without them the DMG stays
  ad-hoc signed.
- **iPhone/iPad:** the Apple Developer secrets listed in [docs/apple.md](apple.md) for an IPA / TestFlight
  build; otherwise the app is simulator-buildable only.
