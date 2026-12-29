; SWAVO Windows installer (NSIS 3). Per-user install, no admin prompt.
; Build from the repo root:  makensis installer/swavo.nsi
; Expects dist/win/Swavo.exe from:
;   dotnet publish windows/src/Swavo.App/Swavo.App.csproj -c Release -r win-x64 --self-contained -o dist/win
; The release workflow optionally Authenticode-signs Swavo.exe and this installer when
; WINDOWS_SIGNING_PFX_BASE64 / WINDOWS_SIGNING_PFX_PASSWORD are set. See docs/windows-signing.md.

Unicode true

!define APP_NAME "SWAVO"
!define APP_VERSION "2.1.0"
!define APP_PUBLISHER "ayoistooslick"
!define APP_EXE "Swavo.exe"
!define APP_ID "app.swavo.windows"
!define UNINST_KEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\${APP_ID}"
!define ROOT ".."

Name "${APP_NAME} ${APP_VERSION}"
OutFile "${ROOT}\dist\SWAVO-Setup-${APP_VERSION}.exe"
InstallDir "$LOCALAPPDATA\Programs\SWAVO"
InstallDirRegKey HKCU "Software\SWAVO" "InstallDir"
RequestExecutionLevel user
SetCompressor /SOLID lzma
Icon "${ROOT}\brand\swavo.ico"
UninstallIcon "${ROOT}\brand\swavo.ico"
BrandingText "SWAVO ${APP_VERSION}"

; File metadata shown by Windows, Apps & Features and SmartScreen.
VIProductVersion "2.1.0.0"
VIAddVersionKey /LANG=1033 "ProductName" "SWAVO"
VIAddVersionKey /LANG=1033 "FileDescription" "SWAVO installer - local-first device continuity"
VIAddVersionKey /LANG=1033 "FileVersion" "2.1.0"
VIAddVersionKey /LANG=1033 "ProductVersion" "2.1.0"
VIAddVersionKey /LANG=1033 "CompanyName" "ayoistooslick"
VIAddVersionKey /LANG=1033 "LegalCopyright" "MIT licensed. Copyright 2026 Ayodele Ayokunle David."

!include "MUI2.nsh"
!define MUI_ICON "${ROOT}\brand\swavo.ico"
!define MUI_UNICON "${ROOT}\brand\swavo.ico"
!define MUI_ABORTWARNING
!define MUI_WELCOMEPAGE_TITLE "Install SWAVO ${APP_VERSION}"
!define MUI_WELCOMEPAGE_TEXT "SWAVO connects your phone and PC on your own Wi-Fi.\r\n\r\nThis installs per user, so no administrator prompt is needed. It adds Start menu and desktop shortcuts, a Send to phone with SWAVO right-click entry for files and folders, and an entry in Apps & Features.\r\n\r\nNo account. No cloud. Nothing to sign up for."
!define MUI_FINISHPAGE_RUN "$INSTDIR\${APP_EXE}"
!define MUI_FINISHPAGE_RUN_TEXT "Start SWAVO"
!define MUI_FINISHPAGE_LINK "SWAVO on GitHub"
!define MUI_FINISHPAGE_LINK_LOCATION "https://github.com/ayoistooslick/swavo"
!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "English"

Section "SWAVO" SEC_MAIN
  SetShellVarContext current
  SetOutPath "$INSTDIR"
  File "${ROOT}\dist\win\Swavo.exe"
  WriteRegStr HKCU "Software\SWAVO" "InstallDir" "$INSTDIR"
  WriteUninstaller "$INSTDIR\uninstall.exe"

  ; Start menu + desktop shortcuts. The AppUserModelID links the native Windows toasts to SWAVO.
  CreateDirectory "$SMPROGRAMS\SWAVO"
  CreateShortcut "$SMPROGRAMS\SWAVO\SWAVO.lnk" "$INSTDIR\${APP_EXE}" "" "$INSTDIR\${APP_EXE}" 0
  CreateShortcut "$SMPROGRAMS\SWAVO\Uninstall SWAVO.lnk" "$INSTDIR\uninstall.exe"
  CreateShortcut "$DESKTOP\SWAVO.lnk" "$INSTDIR\${APP_EXE}" "" "$INSTDIR\${APP_EXE}" 0
  WriteRegStr HKCU "Software\Classes\AppUserModelId\SWAVO.Desktop" "DisplayName" "SWAVO"
  WriteRegStr HKCU "Software\Classes\AppUserModelId\SWAVO.Desktop" "IconUri" "$INSTDIR\${APP_EXE}"
  WriteRegStr HKCU "Software\Classes\AppUserModelId\SWAVO.Desktop" "IconBackgroundColor" "E8471A"

  ; swavo:// links: pairing links and notification deep links open SWAVO.
  WriteRegStr HKCU "Software\Classes\swavo" "" "URL:SWAVO link"
  WriteRegStr HKCU "Software\Classes\swavo" "URL Protocol" ""
  WriteRegStr HKCU "Software\Classes\swavo\DefaultIcon" "" "$INSTDIR\${APP_EXE},0"
  WriteRegStr HKCU "Software\Classes\swavo\shell\open\command" "" '"$INSTDIR\${APP_EXE}" "%1"'

  ; Explorer context menu: "Send to phone with SWAVO" for files and folders
  WriteRegStr HKCU "Software\Classes\*\shell\SWAVO" "" "Send to phone with SWAVO"
  WriteRegStr HKCU "Software\Classes\*\shell\SWAVO" "Icon" "$INSTDIR\${APP_EXE},0"
  WriteRegStr HKCU "Software\Classes\*\shell\SWAVO\command" "" '"$INSTDIR\${APP_EXE}" --send "%1"'
  WriteRegStr HKCU "Software\Classes\Directory\shell\SWAVO" "" "Send folder to phone with SWAVO"
  WriteRegStr HKCU "Software\Classes\Directory\shell\SWAVO" "Icon" "$INSTDIR\${APP_EXE},0"
  WriteRegStr HKCU "Software\Classes\Directory\shell\SWAVO\command" "" '"$INSTDIR\${APP_EXE}" --send "%1"'

  ; Apps & Features entry
  WriteRegStr HKCU "${UNINST_KEY}" "DisplayName" "${APP_NAME}"
  WriteRegStr HKCU "${UNINST_KEY}" "DisplayVersion" "${APP_VERSION}"
  WriteRegStr HKCU "${UNINST_KEY}" "Publisher" "${APP_PUBLISHER}"
  WriteRegStr HKCU "${UNINST_KEY}" "DisplayIcon" "$INSTDIR\${APP_EXE},0"
  WriteRegStr HKCU "${UNINST_KEY}" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "${UNINST_KEY}" "UninstallString" '"$INSTDIR\uninstall.exe"'
  WriteRegStr HKCU "${UNINST_KEY}" "QuietUninstallString" '"$INSTDIR\uninstall.exe" /S'
  WriteRegDWORD HKCU "${UNINST_KEY}" "NoModify" 1
  WriteRegDWORD HKCU "${UNINST_KEY}" "NoRepair" 1
  WriteRegDWORD HKCU "${UNINST_KEY}" "EstimatedSize" 147000
SectionEnd

Section "Uninstall"
  SetShellVarContext current
  Delete "$INSTDIR\${APP_EXE}"
  Delete "$INSTDIR\uninstall.exe"
  RMDir "$INSTDIR"
  Delete "$SMPROGRAMS\SWAVO\SWAVO.lnk"
  Delete "$SMPROGRAMS\SWAVO\Uninstall SWAVO.lnk"
  RMDir "$SMPROGRAMS\SWAVO"
  Delete "$DESKTOP\SWAVO.lnk"
  DeleteRegKey HKCU "Software\Classes\swavo"
  DeleteRegKey HKCU "Software\Classes\AppUserModelId\SWAVO.Desktop"
  DeleteRegKey HKCU "Software\Classes\*\shell\SWAVO"
  DeleteRegKey HKCU "Software\Classes\Directory\shell\SWAVO"
  DeleteRegKey HKCU "${UNINST_KEY}"
  DeleteRegKey HKCU "Software\SWAVO"
  ; Paired devices, transfer history and settings in %LOCALAPPDATA%\SWAVO stay on purpose:
  ; uninstalling should not throw away your pairing. Delete the folder yourself if you want it gone.
SectionEnd
