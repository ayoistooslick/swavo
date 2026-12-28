# Windows signing and SmartScreen

SWAVO's public Windows installer is currently **unsigned** unless a signing certificate is configured in the
repository. Windows therefore shows "Windows protected your PC" (Microsoft Defender SmartScreen) on first run
for a new download. Nothing in this repository pretends otherwise.

## What is already in place

- `Swavo.exe` has real metadata: ProductName `SWAVO`, CompanyName `ayoistooslick`, FileVersion `2.0.0.0`,
  product description and the SWAVO icon (`windows/src/Swavo.App/Swavo.App.csproj`).
- `installer/swavo.nsi` embeds matching installer metadata (`VIProductVersion`, `VIAddVersionKey`), the
  SWAVO icon, a clear welcome page, per-user install, Start menu and desktop shortcuts, the
  "Send to phone with SWAVO" context-menu entries, Apps & Features registration and a working uninstaller.
- `.github/workflows/release.yml` has optional Authenticode signing steps. When the secrets below are set,
  it signs `Swavo.exe` **before** NSIS packages it, then signs the installer, and fails the job unless
  `Get-AuthenticodeSignature` reports `Valid` for both files.

## How to enable signing

1. Get a real code-signing certificate for the publisher identity you control. Legitimate options:
   - **Microsoft Azure Trusted Signing** (recommended for new projects): a managed certificate and signing
     service from Microsoft. You create a Trusted Signing account and certificate profile in Azure, then
     either export a PFX for this workflow or call `TrustedSigning` in a dedicated step. See
     <https://learn.microsoft.com/azure/trusted-signing/>.
   - **Certificate Authority OV/EV code-signing certificate** (DigiCert, Sectigo, GlobalSign, SSL.com and
     others). Export the certificate and private key as a password-protected `.pfx`.
   - **SignPath.io** or a similar signing service if you prefer a hosted HSM.
2. Never commit a certificate, private key or password. Never use a self-signed certificate or a fake
   publisher name — it does not clear SmartScreen and breaks trust.
3. Add these repository secrets (Settings → Secrets and variables → Actions):
   - `WINDOWS_SIGNING_PFX_BASE64` — base64 of the password-protected `.pfx` that contains the code-signing
     certificate and its private key.
   - `WINDOWS_SIGNING_PFX_PASSWORD` — the `.pfx` password.
   - Optional repository variable `WINDOWS_SIGNING_TIMESTAMP_URL` — RFC 3161 timestamp server. Defaults to
     `http://timestamp.digicert.com`.
4. Run the `release` workflow. Check the log lines:
   - `app metadata: ProductName=SWAVO FileVersion=2.0.0.0 CompanyName=ayoistooslick`
   - `Swavo.exe signature: Valid — CN=...`
   - `installer signature: Valid — CN=...`
5. Verify the downloaded `SWAVO-Setup-2.0.0.exe` yourself on Windows:
   ```powershell
   Get-AuthenticodeSignature .\SWAVO-Setup-2.0.0.exe | Format-List Status, SignerCertificate
   (Get-Item .\SWAVO-Setup-2.0.0.exe).VersionInfo | Format-List ProductName, FileVersion, CompanyName
   ```

## Honest limits

- Signing stops the "unknown publisher" warning and lets Windows verify the file was not changed. It does
  **not** instantly remove SmartScreen reputation warnings for a brand-new certificate. Reputation builds as
  the signed installer is downloaded and installed over time. EV certificates and Microsoft Trusted Signing
  can build reputation faster, but no option guarantees zero warnings on day one.
- If Azure Trusted Signing is used through its own signing API instead of an exported PFX, the workflow needs
  a small extra step (the `TrustedSigning` dlib call). The current steps expect a PFX; do not put the
  certificate password or PFX in a commit.
- The Android APK is signed with the standard debug key (sideload build, not a Play Store upload). macOS uses
  ad-hoc signing unless the Apple secrets in `docs/apple.md` are configured. See `docs/limitations.md`.
