@echo off
setlocal EnableExtensions

set "INSTALL_ROOT=%~dp0"
if "%INSTALL_ROOT:~-1%"=="\" set "INSTALL_ROOT=%INSTALL_ROOT:~0,-1%"
set "UPDATE_SCRIPT=%INSTALL_ROOT%\Installer\UpdateLauncher.ps1"

if not exist "%UPDATE_SCRIPT%" (
    echo DwemerDistro launcher recovery updater was not found:
    echo %UPDATE_SCRIPT%
    echo.
    pause
    exit /b 2
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%UPDATE_SCRIPT%" -InstallRoot "%INSTALL_ROOT%"
set "UPDATE_EXIT=%ERRORLEVEL%"

echo.
if "%UPDATE_EXIT%"=="0" (
    echo Launcher update completed.
) else (
    echo Launcher update failed with exit code %UPDATE_EXIT%.
    echo Check Logs\launcher-recovery-update.log for details.
)
echo.
pause
exit /b %UPDATE_EXIT%
