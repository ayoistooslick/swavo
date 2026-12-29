#!/usr/bin/env bash
# Builds the Debian package for SWAVO for Linux. Needs .NET 8 SDK and dpkg-deb.
# Usage: linux/packaging/deb/build_deb.sh [amd64|arm64] [publish-dir]
set -euo pipefail

ARCH="${1:-amd64}"
case "$ARCH" in
  amd64) RID=linux-x64 ;;
  arm64) RID=linux-arm64 ;;
  *) echo "unsupported arch: $ARCH" >&2; exit 2 ;;
esac

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
VERSION="2.1.0"
OUT="$ROOT/dist"
WORK="$ROOT/.deb-work/$ARCH"
rm -rf "$WORK"
mkdir -p "$WORK/DEBIAN" "$WORK/opt/swavo" "$WORK/usr/bin" \
         "$WORK/usr/share/applications" "$WORK/usr/share/metainfo" \
         "$WORK/usr/share/icons/hicolor/scalable/apps" "$WORK/usr/share/icons/hicolor/256x256/apps" \
         "$WORK/usr/share/doc/swavo" "$OUT"

if [ "${2:-}" != "" ]; then
  PUBLISH="$2"
else
  PUBLISH="$ROOT/.deb-work/publish-$ARCH"
  dotnet publish "$ROOT/linux/Swavo.Linux/Swavo.Linux.csproj" -c Release -r "$RID" --self-contained true -o "$PUBLISH"
fi

cp -a "$PUBLISH/." "$WORK/opt/swavo/"
ln -s /opt/swavo/swavo "$WORK/usr/bin/swavo"
install -m644 "$ROOT/linux/packaging/app.swavo.Swavo.desktop" "$WORK/usr/share/applications/"
install -m644 "$ROOT/linux/packaging/app.swavo.Swavo.metainfo.xml" "$WORK/usr/share/metainfo/"
install -m644 "$ROOT/linux/packaging/app.swavo.Swavo.svg" "$WORK/usr/share/icons/hicolor/scalable/apps/"
install -m644 "$ROOT/brand/png/swavo-app-icon.png" "$WORK/usr/share/icons/hicolor/256x256/apps/app.swavo.Swavo.png"
install -m644 "$ROOT/LICENSE" "$WORK/usr/share/doc/swavo/copyright"

SIZE="$(du -sk "$WORK" | cut -f1)"
cat > "$WORK/DEBIAN/control" <<EOF
Package: swavo
Version: $VERSION
Section: net
Priority: optional
Architecture: $ARCH
Installed-Size: $SIZE
Depends: libc6 (>= 2.35), libfontconfig1, libfreetype6, libx11-6, libice6, libsm6, libicu74 | libicu72 | libicu70, libssl3
Recommends: xdg-desktop-portal, notification-daemon | dunst | gnome-shell
Maintainer: ayoistooslick <ayoistooslick@users.noreply.github.com>
Homepage: https://github.com/ayoistooslick/swavo
Description: Local-first continuity between your phone, PC and Mac
 SWAVO pairs two devices on the same Wi-Fi with a six-digit code, then sends
 files both ways, shares clipboard text, browses photos, grabs screenshots and
 brings your things over with SWAVO MOVE. No account, no cloud.
EOF

cat > "$WORK/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then update-desktop-database -q /usr/share/applications || true; fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then gtk-update-icon-cache -q /usr/share/icons/hicolor || true; fi
exit 0
EOF
chmod 755 "$WORK/DEBIAN/postinst"

dpkg-deb --root-owner-group --build "$WORK" "$OUT/swavo_${VERSION}_${ARCH}.deb"
echo "built $OUT/swavo_${VERSION}_${ARCH}.deb"
