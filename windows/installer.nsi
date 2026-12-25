Unicode true
!include "MUI2.nsh"

Name "雪豹 SnowLeopard 1.2.1"
OutFile "${OUT_FILE}"
InstallDir "$LOCALAPPDATA\Programs\SnowLeopard"
InstallDirRegKey HKCU "Software\SnowLeopard" "InstallDir"
RequestExecutionLevel user
SetCompressor /SOLID lzma

!define MUI_ICON "assets\snowleopard.ico"
!define MUI_UNICON "assets\snowleopard.ico"

!insertmacro MUI_PAGE_WELCOME
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!define MUI_FINISHPAGE_RUN "$INSTDIR\SnowLeopard.exe"
!insertmacro MUI_PAGE_FINISH

!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES

!insertmacro MUI_LANGUAGE "SimpChinese"
!insertmacro MUI_LANGUAGE "English"

Section "雪豹" SecMain
  SetOutPath "$INSTDIR"
  File "build\SnowLeopard.exe"
  File "assets\snowleopard.ico"
  File "..\LICENSE"

  CreateDirectory "$SMPROGRAMS\雪豹"
  CreateShortcut "$SMPROGRAMS\雪豹\雪豹 SnowLeopard.lnk" "$INSTDIR\SnowLeopard.exe" "" "$INSTDIR\snowleopard.ico"
  CreateShortcut "$SMPROGRAMS\雪豹\卸载雪豹.lnk" "$INSTDIR\Uninstall.exe"
  CreateShortcut "$DESKTOP\雪豹 SnowLeopard.lnk" "$INSTDIR\SnowLeopard.exe" "" "$INSTDIR\snowleopard.ico"

  WriteRegStr HKCU "Software\SnowLeopard" "InstallDir" "$INSTDIR"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\SnowLeopard" "DisplayName" "雪豹 SnowLeopard 1.2.1"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\SnowLeopard" "UninstallString" "$INSTDIR\Uninstall.exe"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\SnowLeopard" "DisplayIcon" "$INSTDIR\snowleopard.ico"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\SnowLeopard" "DisplayVersion" "1.2.1"
  WriteUninstaller "$INSTDIR\Uninstall.exe"
SectionEnd

Section "Uninstall"
  Delete "$SMPROGRAMS\雪豹\雪豹 SnowLeopard.lnk"
  Delete "$SMPROGRAMS\雪豹\卸载雪豹.lnk"
  RMDir "$SMPROGRAMS\雪豹"
  Delete "$DESKTOP\雪豹 SnowLeopard.lnk"
  Delete "$INSTDIR\SnowLeopard.exe"
  Delete "$INSTDIR\snowleopard.ico"
  Delete "$INSTDIR\LICENSE"
  Delete "$INSTDIR\Uninstall.exe"
  RMDir "$INSTDIR"
  DeleteRegKey HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\SnowLeopard"
  DeleteRegKey HKCU "Software\SnowLeopard"
SectionEnd
