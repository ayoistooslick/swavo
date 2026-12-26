# Google account continuity — what's real, what isn't

## The goal

Setting up a new PC shouldn't mean re-typing your digital life from scratch. Google is the biggest chunk of
that: Chrome, Drive, Photos, Gmail, the account itself. SWAVO's job is to get you to the point where Google
takes over, with as few taps as possible, using only what Google actually allows.

## What SWAVO does (and it works)

1. **Account names, with permission.** On Android, `AccountManager.getAccountsByType("com.google")` lists the
   Google accounts on the device. Android gates this behind the `GET_ACCOUNTS` permission. SWAVO only asks
   for it when you flip **"share google account names with my pc"** on the phone's You tab, and only sends
   names when that setting is on. Names (the email address) and a display name derived from it. Nothing
   else.
2. **The PC shows them.** The Windows app asks its paired phone for account names (`ACCOUNTS_REQ` →
   `ACCOUNTS`) and lists them on the You tab under *Google continuity*.
3. **Real Google sign-in, one tap away per account.** For each account, **sign in** opens Google's own page:
   ```
   https://accounts.google.com/ServiceLogin?Email=<account address>&continue=https://myaccount.google.com/
   ```
   Google pre-fills the account, you type your password into Google's page (never into SWAVO), and your
   browser gets its own session. This is exactly what "device-based approval" degrades to on a PC with no
   Google session — Google's own sign-in and 2-step prompts, which you approve on your phone.
4. **Straight to the services.** After signing in: **open drive**, **open photos**, **chrome sync help**.
   Drive and Photos open signed in because the browser session now exists; turning on Chrome sync is a
   sign-in in Chrome with the same account.
5. **OAuth 2.0 device flow, when you bring a client id.** Google's device authorisation
   (`https://oauth2.googleapis.com/device/code`) is the only OAuth flow that fits a desktop app without a
   loopback listener or a client secret. It requires an OAuth client id registered by a developer. SWAVO
   doesn't ship one, so it uses `SWAVO_GOOGLE_CLIENT_ID` from your environment if you set one:

   ```powershell
   setx SWAVO_GOOGLE_CLIENT_ID "1234567890-xxxxxxxx.apps.googleusercontent.com"
   ```

   With that set, **use google device sign-in** shows Google's verification URL and a user code, opens the
   page, and polls for the token (scope `openid email https://www.googleapis.com/auth/drive.file`). The
   token stays in memory, is never sent to the phone, and 1.0 doesn't upload anything with it yet — it
   exists to prove the device-authorisation path end to end and as the base for Drive/Photos features.

## What SWAVO will never do

- Read, extract or guess a Google password from Android.
- Copy Chrome or Play Services cookies / `AccountManager` auth tokens, or transplant an Android account
  token into Windows. (Not possible without root, and not legitimate anyway.)
- Use an embedded WebView to capture credentials. Sign-in always happens in your real browser on Google's
  real page.
- Ship a client secret, or ask you for one.
- Bypass 2-Step Verification, device checks or any Google security prompt.

## Why there's no magic "move my Google login"

A Google session on Android is an auth token bound to that device's Android account and Play Services
install. Google does not offer a supported way to hand a session to a Windows machine — the supported paths
are sign-in on the new device (browser or app) and device-authorisation flows. On Windows, Chrome can pick
up the account once the browser is signed in; Drive File Stream and Photos work from that session. SWAVO
gets you to that sign-in with the right account pre-filled and the services one click away.

## Limits to keep in mind

- Google's sign-in page may still ask for the full address or show an account picker depending on your
  Google settings and whether `login_hint` is honoured; the `Email=` parameter is the long-standing hint in
  the ServiceLogin URL.
- `GET_ACCOUNTS` can be refused; everything else in SWAVO still works.
- Work/school Google Workspace accounts can be blocked from device authorisation by the admin.
- Device flow needs network access to Google; the rest of SWAVO doesn't need the internet at all.
- Account avatars and full profile names are not fetched (that would need a token); display names are just
  the part of the address before `@`.

See `docs/limitations.md` for the rest, and `windows/src/Swavo.App/GoogleSignIn.cs` for the implementation.
