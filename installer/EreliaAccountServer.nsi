; Erelia Windows account-server installer (NSIS 3). Built by tools/build_installer.py.
Unicode true

!ifndef VERSION
  !define VERSION "0.0.0"
!endif
!ifndef SOURCE_DIR
  !define SOURCE_DIR "build/installer-account"
!endif
!ifndef OUT_FILE
  !define OUT_FILE "build/dist/EreliaAccountServerSetup-Windows-x64.exe"
!endif

Name "Erelia Account Server ${VERSION}"
OutFile "${OUT_FILE}"
InstallDir "$LOCALAPPDATA\Programs\Erelia Account Server"
InstallDirRegKey HKCU "Software\EreliaAccountServer" "InstallDir"
RequestExecutionLevel user
SetCompressor /SOLID lzma
BrandingText "Erelia Account Server ${VERSION}"
ShowInstDetails show
ShowUninstDetails show

Page directory
Page instfiles
UninstPage uninstConfirm
UninstPage instfiles

Section "Erelia Account Server" SecAccountServer
  SetOutPath "$INSTDIR"
  CreateDirectory "$SMPROGRAMS\Erelia Account Server"

  SetOutPath "$INSTDIR\AccountServer"
  File /r "${SOURCE_DIR}/account/*"
  CreateShortCut "$SMPROGRAMS\Erelia Account Server\Erelia Account Server.lnk" "$INSTDIR\AccountServer\EreliaAccountServer.exe" "" "$INSTDIR\AccountServer\EreliaAccountServer.exe" 0

  WriteUninstaller "$INSTDIR\Uninstall.exe"
  CreateShortCut "$SMPROGRAMS\Erelia Account Server\Uninstall Erelia Account Server.lnk" "$INSTDIR\Uninstall.exe"

  WriteRegStr HKCU "Software\EreliaAccountServer" "InstallDir" "$INSTDIR"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\EreliaAccountServer" "DisplayName" "Erelia Account Server"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\EreliaAccountServer" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\EreliaAccountServer" "Publisher" "Erelia Studio"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\EreliaAccountServer" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\EreliaAccountServer" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\EreliaAccountServer" "DisplayIcon" "$INSTDIR\AccountServer\EreliaAccountServer.exe"
  WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\EreliaAccountServer" "NoModify" 1
  WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\EreliaAccountServer" "NoRepair" 1
SectionEnd

Section "Uninstall"
  Delete "$SMPROGRAMS\Erelia Account Server\Erelia Account Server.lnk"
  Delete "$SMPROGRAMS\Erelia Account Server\Uninstall Erelia Account Server.lnk"
  RMDir "$SMPROGRAMS\Erelia Account Server"

  RMDir /r "$INSTDIR"

  DeleteRegKey HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\EreliaAccountServer"
  DeleteRegKey HKCU "Software\EreliaAccountServer"
SectionEnd
