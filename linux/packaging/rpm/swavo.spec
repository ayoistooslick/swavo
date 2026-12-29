# The app is a published .NET bundle with no system libraries to analyze.
# Skip debuginfo extraction (rpm 6 on Ubuntu 26.04 calls find-debuginfo, which needs eu-strip).
%global debug_package %{nil}
%global _enable_debug_packages 0

Name:           swavo
Version:        2.1.0
Release:        1%{?dist}
Summary:        Local-first continuity between your phone, PC and Mac
License:        MIT
URL:            https://github.com/ayoistooslick/swavo
Source0:        %{name}-%{version}.tar.gz
BuildArch:      x86_64
Requires:       fontconfig freetype libX11 libICE libSM openssl-libs
Recommends:     xdg-desktop-portal

%description
SWAVO pairs two devices on the same Wi-Fi with a six-digit code, then sends
files both ways, shares clipboard text, browses photos, grabs screenshots and
brings your things over with SWAVO MOVE. No account, no cloud.

%prep
%setup -q

%install
mkdir -p %{buildroot}/opt/swavo %{buildroot}/usr/bin \
         %{buildroot}/usr/share/applications %{buildroot}/usr/share/metainfo \
         %{buildroot}/usr/share/icons/hicolor/scalable/apps \
         %{buildroot}/usr/share/icons/hicolor/256x256/apps
cp -a publish/. %{buildroot}/opt/swavo/
ln -s /opt/swavo/swavo %{buildroot}/usr/bin/swavo
install -m644 linux/packaging/app.swavo.Swavo.desktop %{buildroot}/usr/share/applications/
install -m644 linux/packaging/app.swavo.Swavo.metainfo.xml %{buildroot}/usr/share/metainfo/
install -m644 linux/packaging/app.swavo.Swavo.svg %{buildroot}/usr/share/icons/hicolor/scalable/apps/
install -m644 brand/png/swavo-app-icon.png %{buildroot}/usr/share/icons/hicolor/256x256/apps/app.swavo.Swavo.png

%files
/opt/swavo
/usr/bin/swavo
/usr/share/applications/app.swavo.Swavo.desktop
/usr/share/metainfo/app.swavo.Swavo.metainfo.xml
/usr/share/icons/hicolor/scalable/apps/app.swavo.Swavo.svg
/usr/share/icons/hicolor/256x256/apps/app.swavo.Swavo.png

%changelog
* Mon Dec 28 2026 ayoistooslick <ayoistooslick@users.noreply.github.com> - 2.1.0-1
- Liquid Interface design, Freedesktop notifications, manual pairing links, new packages.
