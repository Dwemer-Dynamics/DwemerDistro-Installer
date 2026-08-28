@echo off
setlocal
if not exist "%~dp0Uninstall.exe" (
    echo The guarded uninstaller is missing. No distro was removed.
    echo Restore Uninstall.exe from the installer before trying again.
    pause
    exit /b 1
)
start "" /wait "%~dp0Uninstall.exe" --remove-distro
set "RESULT=%ERRORLEVEL%"
if not "%RESULT%"=="0" echo Distro removal did not complete. Your remaining files were kept.
pause
exit /b %RESULT%
