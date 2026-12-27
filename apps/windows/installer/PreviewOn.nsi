Unicode True
RequestExecutionLevel user
!include "MUI2.nsh"
!include "LogicLib.nsh"
Name "PreviewOn"
!getdllversion "${SOURCE}" VER_
!define APPVERSION "${VER_1}.${VER_2}.${VER_3}"
VIProductVersion "${APPVERSION}.${VER_4}"
VIAddVersionKey "ProductName" "PreviewOn"
VIAddVersionKey "FileDescription" "PreviewOn Setup (${ARCH})"
VIAddVersionKey "LegalCopyright" "PreviewOn contributors"
VIAddVersionKey "FileVersion" "${APPVERSION}"
VIAddVersionKey "ProductVersion" "${APPVERSION}"
OutFile "${OUTPUT}"
InstallDir "$LOCALAPPDATA\Programs\PreviewOn"
Icon "..\PreviewOn\PreviewOn.ico"
UninstallIcon "..\PreviewOn\PreviewOn.ico"
SetCompressor /SOLID lzma
!define APPKEY "Software\Classes\Applications\PreviewOn.exe"
!define UNKEY "Software\Microsoft\Windows\CurrentVersion\Uninstall\PreviewOn"
!insertmacro MUI_PAGE_INSTFILES
!define MUI_FINISHPAGE_RUN "$INSTDIR\PreviewOn.exe"
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!insertmacro MUI_LANGUAGE "SimpChinese"

Section
  SetShellVarContext current
  SetOutPath "$INSTDIR"
  File /oname=PreviewOn.exe "${SOURCE}"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
  CreateShortcut "$SMPROGRAMS\PreviewOn.lnk" "$INSTDIR\PreviewOn.exe"
  ; Older releases exposed the same executable twice in Windows Search.
  Delete "$SMPROGRAMS\PreviewOn 空格预览.lnk"
  WriteRegStr HKCU "${APPKEY}" "FriendlyAppName" "PreviewOn"
  WriteRegStr HKCU "${APPKEY}\shell\open\command" "" '"$INSTDIR\PreviewOn.exe" "%1"'
  WriteRegStr HKCU "${APPKEY}\SupportedTypes" ".pdf" ""
  WriteRegStr HKCU "${APPKEY}\SupportedTypes" ".png" ""
  WriteRegStr HKCU "${APPKEY}\SupportedTypes" ".jpg" ""
  WriteRegStr HKCU "${APPKEY}\SupportedTypes" ".jpeg" ""
  WriteRegStr HKCU "${APPKEY}\SupportedTypes" ".tif" ""
  WriteRegStr HKCU "${APPKEY}\SupportedTypes" ".tiff" ""
  WriteRegStr HKCU "${APPKEY}\SupportedTypes" ".bmp" ""
  WriteRegStr HKCU "${APPKEY}\SupportedTypes" ".webp" ""
  WriteRegStr HKCU "${APPKEY}\SupportedTypes" ".gif" ""
  WriteRegStr HKCU "${APPKEY}\SupportedTypes" ".heic" ""
  WriteRegStr HKCU "${APPKEY}\SupportedTypes" ".avif" ""
  WriteRegStr HKCU "${UNKEY}" "DisplayName" "PreviewOn (${ARCH})"
  WriteRegStr HKCU "${UNKEY}" "DisplayIcon" "$INSTDIR\PreviewOn.exe"
  WriteRegStr HKCU "${UNKEY}" "DisplayVersion" "${APPVERSION}"
  WriteRegStr HKCU "${UNKEY}" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegDWORD HKCU "${UNKEY}" "NoModify" 1
  WriteRegDWORD HKCU "${UNKEY}" "NoRepair" 1
  System::Call 'shell32::SHChangeNotify(i 0x08000000, i 0, p 0, p 0)'
SectionEnd

Section "Uninstall"
  SetShellVarContext current
  Delete "$SMPROGRAMS\PreviewOn.lnk"
  Delete "$SMPROGRAMS\PreviewOn 空格预览.lnk"
  Delete "$INSTDIR\PreviewOn.exe"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
  DeleteRegKey HKCU "${APPKEY}"
  DeleteRegKey HKCU "${UNKEY}"
  System::Call 'shell32::SHChangeNotify(i 0x08000000, i 0, p 0, p 0)'
SectionEnd
