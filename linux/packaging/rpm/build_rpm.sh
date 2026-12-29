#!/usr/bin/env bash
# Builds an RPM package for SWAVO. Needs rpm-build and .NET 8 SDK.
# Usage: linux/packaging/rpm/build_rpm.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
VERSION="2.1.0"
OUT="$ROOT/dist"
TOP="$ROOT/.rpm-work/rpmbuild"
rm -rf "$ROOT/.rpm-work"
mkdir -p "$TOP"/{BUILD,RPMS,SOURCES,SPECS,SRPMS} "$OUT"

STAGE="$ROOT/.rpm-work/stage/swavo-$VERSION"
mkdir -p "$STAGE"
cd "$ROOT"
tar --exclude=.git --exclude='*/bin' --exclude='*/obj' --exclude='.rpm-work' --exclude='.deb-work' --exclude='.appimage-work' \
    --exclude='android/app/build' --exclude='android/core/build' --exclude='android/cli/build' --exclude='apple/.build' \
    --exclude='dist' -cf - . | tar -xf - -C "$STAGE"
dotnet publish "$ROOT/linux/Swavo.Linux/Swavo.Linux.csproj" -c Release -r linux-x64 --self-contained true -o "$STAGE/publish"
tar -C "$STAGE/.." -czf "$TOP/SOURCES/swavo-$VERSION.tar.gz" "swavo-$VERSION"
RPMBUILD_LOG="$ROOT/.rpm-work/rpmbuild.log"
if ! rpmbuild --define "_topdir $TOP" --define "dist %{nil}" -bb "$ROOT/linux/packaging/rpm/swavo.spec" > "$RPMBUILD_LOG" 2>&1; then
    tail -40 "$RPMBUILD_LOG"
    exit 1
fi
cp "$TOP"/RPMS/x86_64/swavo-*.rpm "$OUT/"
echo "built $(ls "$OUT"/swavo-*.rpm | tail -1)"
