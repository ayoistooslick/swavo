; SWAVO Windows installer (NSIS 3). Per-user install, no admin prompt.
; Build from the repo root:  makensis installer/swavo.nsi
; Expects dist/win/Swavo.exe from:
;   dotnet publish windows/src/Swavo.App/Swavo.App.csproj -c Release -r win-x64 --self-contained -o dist/win

Unicode true

!define APP_NAME "SWAVO"
!define APP_VERSION "1.0.0"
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

!include "MUI2.nsh"
!define MUI_ICON "${ROOT}\brand\swavo.ico"
!define MUI_UNICON "${ROOT}\brand\swavo.ico"
!define MUI_ABORTWARNING
!define MUI_FINISHPAGE_RUN "$INSTDIR\${APP_EXE}"
!define MUI_FINISHPAGE_RUN_TEXT "start swavo"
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
  SetOutPath "$INSTDIR"
  File "${ROOT}\dist\win\Swavo.exe"
  WriteRegStr HKCU "Software\SWAVO" "InstallDir" "$INSTDIR"
  WriteUninstaller "$INSTDIR\uninstall.exe"

  ; Start menu + desktop shortcuts
  CreateDirectory "$SMPROGRAMS\SWAVO"
  CreateShortcut "$SMPROGRAMS\SWAVO\SWAVO.lnk" "$INSTDIR\${APP_EXE}" "" "$INSTDIR\${APP_EXE}" 0
  CreateShortcut "$SMPROGRAMS\SWAVO\Uninstall SWAVO.lnk" "$INSTDIR\uninstall.exe"
  CreateShortcut "$DESKTOP\SWAVO.lnk" "$INSTDIR\${APP_EXE}" "" "$INSTDIR\${APP_EXE}" 0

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
  WriteRegStr HKCU "${UNINST_KEY}" "UninstallString" '"$INSTDIR\uninstall.exe"'
  WriteRegDWORD HKCU "${UNINST_KEY}" "NoModify" 1
  WriteRegDWORD HKCU "${UNINST_KEY}" "NoRepair" 1
  WriteRegDWORD HKCU "${UNINST_KEY}" "EstimatedSize" 146000
SectionEnd

Section "Uninstall"
  Delete "$INSTDIR\${APP_EXE}"
  Delete "$INSTDIR\uninstall.exe"
  RMDir "$INSTDIR"
  Delete "$SMPROGRAMS\SWAVO\SWAVO.lnk"
  Delete "$SMPROGRAMS\SWAVO\Uninstall SWAVO.lnk"
  RMDir "$SMPROGRAMS\SWAVO"
  Delete "$DESKTOP\SWAVO.lnk"
  DeleteRegKey HKCU "Software\Classes\*\shell\SWAVO"
  DeleteRegKey HKCU "Software\Classes\Directory\shell\SWAVO"
  DeleteRegKey HKCU "${UNINST_KEY}"
  DeleteRegKey HKCU "Software\SWAVO"
  ; Paired devices, transfer history and settings in %LOCALAPPDATA%\SWAVO stay on purpose:
  ; uninstalling should not throw away your pairing. Delete the folder yourself if you want it gone.
SectionEnd
