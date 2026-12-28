#!/usr/bin/env bash
# Builds the universal (arm64 + x86_64) SWAVO.app from the Swift package and packages it into a
# DMG. Runs on macOS with Xcode command line tools (swift, sips, iconutil, codesign, hdiutil).
#
# Signing / notarisation are gated on the environment, never faked:
#   APPLE_SIGNING_IDENTITY   e.g. "Developer ID Application: Name (TEAMID)"   -> Developer ID signature + hardened runtime
#   APPLE_ID, APPLE_TEAM_ID, APPLE_APP_PASSWORD                               -> notarytool submit + stapler
# Without APPLE_SIGNING_IDENTITY the app is ad-hoc signed ("-") so it runs locally, and the
# script says so.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APPLE="$ROOT/apple"
VERSION="${SWAVO_VERSION:-2.0.0}"
OUT="${SWAVO_DIST:-$ROOT/dist}"
APP="$OUT/SWAVO.app"
DMG="$OUT/SWAVO-${VERSION}-macOS-universal.dmg"

echo "==> Building universal SwavoMac $VERSION (arm64 + x86_64)"
cd "$APPLE"
swift build -c release --product SwavoMac --arch arm64 --arch x86_64
PRODUCTS="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
BIN=""
for candidate in "$PRODUCTS/SwavoMac" "$APPLE/.build/release/SwavoMac" "$APPLE/.build/apple/Products/Release/SwavoMac"; do
  if [ -x "$candidate" ]; then BIN="$candidate"; break; fi
done
if [ -z "$BIN" ]; then
  echo "SwavoMac binary not found" >&2
  exit 1
fi
echo "==> Binary: $BIN"
lipo -archs "$BIN"

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/SwavoMac"
cp "$APPLE/Resources/macOS/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist" >/dev/null

# App icon from the shared brand asset.
ICON_PNG="$ROOT/brand/png/swavo-app-icon.png"
if [ -f "$ICON_PNG" ]; then
  ICONSET="$(mktemp -d)/AppIcon.iconset"
  mkdir -p "$ICONSET"
  for s in 16 32 128 256 512; do
    sips -z "$s" "$s" "$ICON_PNG" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    d=$((s * 2))
    sips -z "$d" "$d" "$ICON_PNG" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
fi

# SwiftPM resource bundles (SWAVO wordmark images used by SwavoUI).
for b in "$(dirname "$BIN")"/*.bundle; do
  if [ -d "$b" ]; then cp -R "$b" "$APP/Contents/Resources/"; fi
done

echo "==> Signing"
if [ -n "${APPLE_SIGNING_IDENTITY:-}" ]; then
  echo "Developer ID signing with: $APPLE_SIGNING_IDENTITY"
  codesign --force --deep --options runtime --timestamp --sign "$APPLE_SIGNING_IDENTITY" "$APP"
else
  echo "APPLE_SIGNING_IDENTITY is not set: ad-hoc signing (runs locally; Gatekeeper will warn on other Macs)."
  codesign --force --deep --sign - "$APP"
fi
codesign --verify --deep --strict --verbose=2 "$APP"

echo "==> Creating $DMG"
STAGE="$(mktemp -d)"
cp -R "$APP" "$STAGE/SWAVO.app"
ln -s /Applications "$STAGE/Applications"
mkdir -p "$OUT"
rm -f "$DMG"
hdiutil create -volname "SWAVO $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
rm -rf "$STAGE"

if [ -n "${APPLE_SIGNING_IDENTITY:-}" ] && [ -n "${APPLE_ID:-}" ] && [ -n "${APPLE_TEAM_ID:-}" ] && [ -n "${APPLE_APP_PASSWORD:-}" ]; then
  echo "==> Notarising (notarytool)"
  xcrun notarytool submit "$DMG" --apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" --password "$APPLE_APP_PASSWORD" --wait
  xcrun stapler staple "$DMG"
  spctl -a -t open --context context:primary-signature -v "$DMG" || true
else
  echo "Notarisation skipped: APPLE_SIGNING_IDENTITY / APPLE_ID / APPLE_TEAM_ID / APPLE_APP_PASSWORD not all set."
fi

echo "==> Done: $DMG"
shasum -a 256 "$DMG"
