# SWAVO design language

SWAVO is a local tool that sits next to your phone and your computer. The interface should feel calm,
fast and deliberate: warm paper surfaces, near-black ink, one orange signal colour, strong typography and
almost no decoration. This document is the shared specification for Android, Windows, macOS and iOS.

## Principles

1. **One clear next step.** Every screen has a title, one sentence that explains its purpose, and one
   primary action. First-time users see the three pairing steps before anything else.
2. **Quiet surfaces.** Hairline borders and flat fills, not shadows or gradients. Cards are used to group
   related controls, not to wrap every row.
3. **Text does the work.** Hierarchy comes from size, weight and spacing. Icons are platform-native symbols
   and never replace a label when the action is not obvious.
4. **Warm, plain language.** Short sentences. Say what happens and what leaves the device. No emoji as
   application icons, no fake status, no invented features.
5. **State is always visible.** Online / offline, waiting / moving / done, secrets blocked, permission
   needed. Errors explain how to recover.

## Palette

| Token | Light | Dark | Use |
|---|---|---|---|
| Paper / background | `#F4EFE6` | `#121212` | Window and page background |
| Surface / card | `#FBF8F2` | `#1B1A18` | Cards, grouped settings |
| Raised / input | `#FFFFFF` | `#25231F` | Text fields, code wells |
| Ink / text | `#121212` | `#F5F0E6` | Primary text, primary buttons |
| Muted | `#6B655C` | `#ADA59A` | Secondary text, labels |
| Hairline | `#E0D8C8` | `#353228` | 1 px borders, dividers, progress tracks |
| Orange (fill) | `#E8471A` | `#FF6A3D` | Progress, live dots, selection, brand full stop |
| Accent text | `#B83A12` | `#FF8C69` | Links, accent labels, small accent text |
| Success | `#1F7A4D` | `#59CC8C` | Connected, done |
| Warning | `#9A6400` | `#F2B047` | Pending answer, partial, careful notes |
| Danger | `#B3261E` | `#FA786B` | Failed, destructive |

Rules:

- Orange is a signal, not a background wash. Never use the bright orange for small text on paper; use
  **Accent text** instead.
- Text contrast meets WCAG AA (4.5:1) in both themes. Do not lower text opacity below the muted token.
- No purple/blue defaults, no gradients, no glass effects.

## Typography

Use each platform's native UI family: Segoe UI Variable (Windows), SF Pro (macOS/iOS), Roboto (Android).
Monospace is reserved for codes, device IDs, fingerprints and paths (Cascadia Mono / Consolas, SF Mono,
Android `monospace`).

| Role | Size | Weight | Notes |
|---|---|---|---|
| Page title | 26–28 | Bold / Black | One per page, sentence case |
| Card title | 16–17 | Semibold | Sentence case |
| Body | 14–15 | Regular | Line height 1.35–1.45 |
| Secondary | 12.5–13.5 | Regular | Muted colour |
| Section label | 11–11.5 | Semibold | UPPERCASE, 0.8 px tracking |
| Pairing code | 40–44 | Bold mono | Grouped as `123 456` |

## Spacing and geometry

- 4 px base grid: 4, 8, 12, 16, 20, 24, 32.
- Page padding: 20 (mobile) / 32 (Windows detail) / 20 (SwiftUI). Card padding: 16–18. Gap between cards: 12.
- Card corner radius 14 (SwiftUI/WPF), 14 dp (Android). Buttons and inputs 8. Pills and chips fully round.
- Hairline borders are 1 px. No drop shadows on cards. One elevation level only for sheets/dialogs.

## Motion

- Hover, press and selection changes: 120–180 ms ease-out. Progress bars animate width, not position.
- Respect reduced motion. Never loop decorative animation. No confetti, no bouncing, no typewriter effects.

## Iconography and brand

- Platform symbol sets only: SF Symbols (Apple), Segoe Fluent / MDL2 Assets (Windows), built-in Android
  vector drawables. No emoji in tabs, buttons or menus.
- The SW signature is the standalone mark. The wordmark is `SW` (one continuous stroke) followed by drawn
  `AVO` at the same 16-unit stroke weight and a single orange full stop. Sources live in `brand/`; every
  raster and platform icon is produced by `cd brand && npm install && node render.mjs`.
- Light and dark artwork: `swavo-wordmark-light` / `-dark`, `swavo-symbol-light` / `-dark`, banners and
  app icons. On dark surfaces use the `-dark` artwork; on light surfaces use `-light`.

## Navigation

- **macOS:** sidebar with the wordmark, six sections (Devices, Transfers, Gallery, SWAVO MOVE, Clipboard,
  Settings) and a live connection footer. Window minimum 940 × 620.
- **iOS/iPadOS:** tab bar over the same six sections; Move is shortened to "Move".
- **Windows:** left sidebar with wordmark, Home, SWAVO MOVE, Send & clipboard, Gallery, Settings, a tip and a
  live status footer. The content column is capped at 820 px for readable measure. Minimum 860 × 560.
- **Android:** top wordmark bar with a status pill, then four segments: Home, Move, Send, You. Minimum touch
  target 48 dp, 20 dp page padding.

## Required states

Every list and page defines:

- **First run:** what SWAVO does, the three pairing steps, one primary action.
- **Empty:** a short title and one sentence that says how to fill it.
- **Loading:** a small spinner and present-tense text ("Reading categories…"), never a blank screen.
- **Success:** inline confirmation with what happened and where the file went.
- **Error:** the cause and the next step, in the danger colour, dismissible when it is not blocking.

## Per-platform notes

- **Windows:** follows the system light/dark app theme at launch via `Ui.ApplyTheme`. Keyboard tab order is
  native; all actions are also reachable from the sidebar or tray menu. Dialog titles are sentence case.
- **macOS/iOS:** colours are dynamic (`UIColor` / `NSColor` providers) and switch with the system appearance.
  The onboarding card appears on Devices until the first pair exists.
- **Android:** `adoptTheme()` reads the system night mode; the wordmark switches to the paper-stroke
  drawable on dark. Clipboard and screenshot behaviour remain foreground/service bound as documented.

## Accessibility

- Body text is at least 12.5 sp/pt at default scale; layouts use wrap and scroll rather than fixed heights.
- Focus rings follow the platform default; custom buttons keep a visible focus/hover state.
- Colour is never the only signal: statuses always include a word ("Connected", "Failed", "Done").
- Destructive actions are labelled ("Revoke access"), not icon-only, and ask for confirmation where data
  is removed.

## SWAVO native materials — re-engineering

The previous 2.1 layer used translucent colour fills and gradients. Those are not equivalent to
Liquid Glass and must not be described as such.

### Apple platforms

- Prefer standard SwiftUI navigation, tab bars, toolbars, sheets and popovers. On supported OS releases,
  standard controls automatically adopt Apple's system Liquid Glass treatment.
- Custom Liquid Glass is limited to high-value functional controls. The shared
  `SWAVOGlassSurface` component uses `glassEffect(_:in:)` on iOS 26 / macOS 26 and later,
  with a regular-material fallback on older supported systems.
- Use `GlassEffectContainer` when multiple custom glass shapes need to blend or morph together.
- Keep text-heavy content cards on standard content surfaces. Do not put glass behind every card.
- Respect Reduce Transparency, Increase Contrast and Reduce Motion settings. Prefer system components
  because they adapt to these settings automatically.

### Android, Windows and Linux

Apple's Liquid Glass API is Apple-platform technology. Do not claim that a tinted translucent
rectangle on another platform reproduces it.

Each platform needs its own implementation of equivalent interaction quality:
- Android: genuine backdrop sampling/blur, interactive material response, proper edge-to-edge
  system-bar integration, and graceful fallback on unsupported hardware/OS versions.
- Windows: native system backdrop/composition APIs where available.
- Linux: compositor-backed blur only where the compositor supports it; otherwise use a deliberate
  opaque/material fallback.

A platform is not considered visually complete merely because it has a translucent fill, border,
gradient or shadow. Verify the effect over moving, high-contrast content and profile its rendering cost.

### Verification status

The Apple shared component and root navigation have begun adopting native system materials.
This is source-level implementation only until Apple CI and real-device visual QA pass.
Android, Windows and Linux still require their own implementation and must not be represented as
having native Liquid Glass parity.
