; Erelia Windows installer (NSIS 3). Built by tools/build_installer.py.
Unicode true

!ifndef VERSION
  !define VERSION "0.0.0"
!endif
!ifndef SOURCE_DIR
  !define SOURCE_DIR "build/installer-stage"
!endif
!ifndef OUT_FILE
  !define OUT_FILE "build/dist/EreliaSetup-Windows-x64.exe"
!endif

Name "Erelia ${VERSION}"
OutFile "${OUT_FILE}"
InstallDir "$LOCALAPPDATA\Programs\Erelia"
InstallDirRegKey HKCU "Software\Erelia" "InstallDir"
RequestExecutionLevel user
SetCompressor /SOLID lzma
BrandingText "Erelia ${VERSION}"
ShowInstDetails show
ShowUninstDetails show

Page directory
Page instfiles
UninstPage uninstConfirm
UninstPage instfiles

Section "Erelia" SecErelia
  SetOutPath "$INSTDIR"

  CreateDirectory "$SMPROGRAMS\Erelia"

  ; --- Erelia client and its bundled local server ---
  SetOutPath "$INSTDIR\Client"
  File /r "${SOURCE_DIR}/client/*"
  CreateShortCut "$SMPROGRAMS\Erelia\Erelia.lnk" "$INSTDIR\Client\EreliaClient.exe" "" "$INSTDIR\Client\EreliaClient.exe" 0
  CreateShortCut "$DESKTOP\Erelia.lnk" "$INSTDIR\Client\EreliaClient.exe" "" "$INSTDIR\Client\EreliaClient.exe" 0

  ; --- Dedicated game server ---
  SetOutPath "$INSTDIR\Server"
  File /r "${SOURCE_DIR}/server/*"
  CreateShortCut "$SMPROGRAMS\Erelia\Erelia Server.lnk" "$INSTDIR\Server\EreliaServer.exe" "--headless -- --port=8765 --bind=127.0.0.1" "$INSTDIR\Server\EreliaServer.exe" 0

  ; --- Direct account server used by the in-game username/password flow ---
  SetOutPath "$INSTDIR\AccountServer"
  File /r "${SOURCE_DIR}/account/*"
  CreateShortCut "$SMPROGRAMS\Erelia\Erelia Account Server.lnk" "$INSTDIR\AccountServer\EreliaAccountServer.exe" "" "$INSTDIR\AccountServer\EreliaAccountServer.exe" 0

  WriteUninstaller "$INSTDIR\Uninstall.exe"
  CreateShortCut "$SMPROGRAMS\Erelia\Uninstall Erelia.lnk" "$INSTDIR\Uninstall.exe"

  WriteRegStr HKCU "Software\Erelia" "InstallDir" "$INSTDIR"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\Erelia" "DisplayName" "Erelia"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\Erelia" "DisplayVersion" "${VERSION}"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\Erelia" "Publisher" "Erelia Studio"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\Erelia" "InstallLocation" "$INSTDIR"
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\Erelia" "UninstallString" '"$INSTDIR\Uninstall.exe"'
  WriteRegStr HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\Erelia" "DisplayIcon" "$INSTDIR\Client\EreliaClient.exe"
  WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\Erelia" "NoModify" 1
  WriteRegDWORD HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\Erelia" "NoRepair" 1

  WriteUninstaller "$INSTDIR\Uninstall.exe"
SectionEnd

Section "Uninstall"
  Delete "$DESKTOP\Erelia.lnk"
  Delete "$SMPROGRAMS\Erelia\Erelia.lnk"
  Delete "$SMPROGRAMS\Erelia\Erelia Server.lnk"
  Delete "$SMPROGRAMS\Erelia\Erelia Account Server.lnk"
  Delete "$SMPROGRAMS\Erelia\Uninstall Erelia.lnk"
  RMDir "$SMPROGRAMS\Erelia"

  RMDir /r "$INSTDIR"

  DeleteRegKey HKCU "Software\Microsoft\Windows\CurrentVersion\Uninstall\Erelia"
  DeleteRegKey HKCU "Software\Erelia"
SectionEnd
