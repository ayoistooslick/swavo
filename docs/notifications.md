# Notifications

SWAVO 2.1 has one notification policy with three independent implementations that follow the same
rules: C# (`windows/src/Swavo.Core/Notifications.cs`), Swift
(`apple/Sources/SwavoCore/NotificationPolicy.swift`) and Kotlin
(`android/core/src/main/kotlin/app/swavo/core/NotificationPolicy.kt`). Each platform app hands the
built notification to the **real operating-system notification service**. SWAVO never draws a fake
system notification and never claims one.

| Platform | Delivery | Actions | Deep links |
|---|---|---|---|
| Linux | Freedesktop notification service over D-Bus (`org.freedesktop.Notifications`) | `ActionInvoked` signal | `swavo://open/...` handled by the app |
| Windows | Native Windows toasts (WinRT, via `Microsoft.Toolkit.Uwp.Notifications`) + tray balloon fallback | Toast buttons (Take it / No thanks), activation while running or on next launch | `swavo://open/...`, `swavo://` registered by the installer |
| macOS / iOS / iPadOS | `UNUserNotificationCenter` banners and Notification Center, grouped by `threadIdentifier` | Notification categories: Take it / No thanks | Notification response opens the right page; `swavo://` URL scheme registered |
| Android / ChromeOS | `NotificationManager` channels, groups and actions; Android 13+ runtime permission | Service `PendingIntent` for offers; tap opens the page | `swavo://open/...` intent filter |

## Privacy rules

These are enforced in the policy, not in the UI:

- **No clipboard text.** A clipboard notification says "Text from <device> is on your clipboard."
  The clipboard content is never passed to the policy at all.
- **No file names.** Transfers describe counts, sizes and kind ("2 items (3.4 MB)", "1 screenshot").
  Peer device names are shown after control-character cleanup.
- **No paths, no IDs.** Only the receiving folder category ("Saved to your received folder") is used.
- The notification key, tag and thread never contain the peer's IP address.
- Turning a category off stops the notification at the policy; nothing is posted and no sound plays.

## Preferences

Stored per device as `notifications.json` in the state folder (Linux/Windows/macOS) or
`swavo-notifications` shared preferences (Android). Defaults:

| Preference | Default | Controls |
|---|---|---|
| `devices` | on | Device nearby / connected / disconnected |
| `pairingRequests` | on | Pairing request |
| `transfers` | on | Offer, transfer started, completed, failed |
| `transferProgress` | **off** | Quiet progress updates, at most one every 3 s per transfer |
| `clipboard` | on | Clipboard synced (silent, no text) |
| `errors` | on | Connection problems, transfer failures |
| `showDetails` | on | Item counts and sizes in text |
| `sound` | on | Sound hint / default notification sound |

A "Send a test notification" button exists in every settings screen. It goes through the same
delivery path and never contains private data.

## Grouping, replacement and rate limits

- Keys are stable per subject: `transfer-<id>-offer|start|progress|done|failed`, `device-<id>-connected`,
  `clip-<id>-clip`, `error-<id>-conn`, `pair-<id>-request`.
- A finished or failed transfer replaces the earlier offer/progress notification for the same transfer.
- Progress notifications are coalesced to one every 3 s and are silent.
- Device connect duplicates within 5 s are suppressed.
- Silent notifications: device nearby, device connected/disconnected, clipboard synced, transfer started/progress,
  and everything when "play a sound" is off.

## Actions and deep links

- Offers carry **Take it** (`accept`) and **No thanks** (`decline`). On Android and Windows the
  action calls `respondToOffer(id, accept)`; on Apple the category action does the same.
- Every notification carries a deep link: `devices`, `transfers`, `gallery`, `move`, `clipboard`,
  `pairing` or `settings`.
- Manual pairing links use `swavo://pair?h=<host>&p=<port>&s=<session>&c=<code>` (see
  `PairingLink` in C#, Swift and Kotlin). All three implementations reject missing fields, ports
  outside 1–65535, session ids shorter than 8 characters and codes that are not six digits.

## Verification

- C#: `tests/Swavo.Core.Tests/NotificationTests.cs` covers policy, privacy, prefs and the real D-Bus
  client against `tests/notifications/mock_dbus.py` (a mock Freedesktop notification server).
  Run: `dotnet test windows/tests/Swavo.Core.Tests/Swavo.Core.Tests.csproj -c Release`.
- Swift: `apple/Tests/SwavoCoreTests/NotificationPolicyTests.swift` (5 tests).
- Kotlin: `android/core/src/test/kotlin/app/swavo/core/NotificationPolicyTest.kt` (9 tests, runs on
  the JVM as part of `:core:test`).
- OS-level delivery (toast rendering, D-Bus daemon, Action Center, UNUserNotificationCenter) was
  **not** exercised on real desktops or devices in this build environment. See
  [limitations.md](limitations.md).
