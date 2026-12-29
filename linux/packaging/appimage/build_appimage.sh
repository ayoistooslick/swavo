#!/usr/bin/env bash
# Builds the SWAVO AppImage. Needs .NET 8 SDK and appimagetool (set APPIMAGETOOL or let the script
# download it). Usage: linux/packaging/appimage/build_appimage.sh [x86_64|aarch64]
set -euo pipefail

ARCH="${1:-x86_64}"
case "$ARCH" in
  x86_64) RID=linux-x64; AIT_ARCH=x86_64 ;;
  aarch64) RID=linux-arm64; AIT_ARCH=aarch64 ;;
  *) echo "unsupported arch: $ARCH" >&2; exit 2 ;;
esac

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
VERSION="2.1.0"
OUT="$ROOT/dist"
WORK="$ROOT/.appimage-work/$ARCH"
rm -rf "$WORK"
mkdir -p "$WORK/AppDir/usr/lib/swavo" "$WORK/AppDir/usr/share/applications" \
         "$WORK/AppDir/usr/share/metainfo" "$WORK/AppDir/usr/share/icons/hicolor/scalable/apps" "$OUT"

dotnet publish "$ROOT/linux/Swavo.Linux/Swavo.Linux.csproj" -c Release -r "$RID" --self-contained true -o "$WORK/publish"
cp -a "$WORK/publish/." "$WORK/AppDir/usr/lib/swavo/"
cat > "$WORK/AppDir/AppRun" <<'EOF'
#!/bin/sh
HERE="$(dirname "$(readlink -f "$0")")"
exec "$HERE/usr/lib/swavo/swavo" "$@"
EOF
chmod 755 "$WORK/AppDir/AppRun"
install -m644 "$ROOT/linux/packaging/app.swavo.Swavo.desktop" "$WORK/AppDir/swavo.desktop"
install -m644 "$ROOT/linux/packaging/app.swavo.Swavo.desktop" "$WORK/AppDir/usr/share/applications/"
install -m644 "$ROOT/linux/packaging/app.swavo.Swavo.metainfo.xml" "$WORK/AppDir/usr/share/metainfo/"
install -m644 "$ROOT/linux/packaging/app.swavo.Swavo.svg" "$WORK/AppDir/app.swavo.Swavo.svg"
install -m644 "$ROOT/linux/packaging/app.swavo.Swavo.svg" "$WORK/AppDir/usr/share/icons/hicolor/scalable/apps/"
install -m644 "$ROOT/linux/packaging/app.swavo.Swavo.svg" "$WORK/AppDir/.DirIcon"

TOOL="${APPIMAGETOOL:-$WORK/appimagetool}"
if [ ! -x "$TOOL" ]; then
  curl -fsSL -o "$TOOL" "https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-${AIT_ARCH}.AppImage"
  chmod +x "$TOOL"
fi
export APPIMAGE_EXTRACT_AND_RUN=1
export NO_APPSTREAM=1
"$TOOL" "$WORK/AppDir" "$OUT/SWAVO-${VERSION}-${ARCH}.AppImage"
echo "built $OUT/SWAVO-${VERSION}-${ARCH}.AppImage"
