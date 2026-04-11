@echo off
setlocal EnableExtensions EnableDelayedExpansion

set "MODE=%~1"
if /I "%MODE%"=="install" goto :install
if /I "%MODE%"=="create-shortcut" goto :create_shortcut
if /I "%MODE%"=="hide-inno" goto :hide_inno
if /I "%MODE%"=="uninstall" goto :uninstall

echo Unknown mode: %MODE%
exit /b 1

:install
set "INSTALL_ROOT=%~f2"
set "DISTRO_NAME=%~3"
set "INSTALL_WSL=%~4"
set "CLEANUP_DISTRO=%~5"
call :init_log "%INSTALL_ROOT%"
call :log "Starting DwemerDistro install actions."
call :log "Install root: %INSTALL_ROOT%"
call :log "Target WSL distro: %DISTRO_NAME%"

if /I not "%INSTALL_WSL%"=="1" (
    call :log "WSL install was skipped by installer selection."
    exit /b 0
)

call :ensure_features
call :run_wsl_update
call :import_distro
if errorlevel 1 exit /b %errorlevel%

if /I "%CLEANUP_DISTRO%"=="1" (
    call :cleanup_distro
)

call :log "Install actions complete."
exit /b 0

:create_shortcut
set "TARGET_PATH=%~f2"
set "WORKING_DIRECTORY=%~f3"
set "SHORTCUT_PATH=%~f4"
set "ICON_PATH=%~f5"

if not exist "%TARGET_PATH%" exit /b 1
for %%I in ("%SHORTCUT_PATH%") do if not exist "%%~dpI" mkdir "%%~dpI" >nul 2>&1

set "VBS_FILE=%TEMP%\DwemerDistroShortcut-%RANDOM%-%RANDOM%.vbs"
> "%VBS_FILE%" echo Set shell = CreateObject("WScript.Shell")
>> "%VBS_FILE%" echo Set shortcut = shell.CreateShortcut(WScript.Arguments(0))
>> "%VBS_FILE%" echo shortcut.TargetPath = WScript.Arguments(1)
>> "%VBS_FILE%" echo shortcut.WorkingDirectory = WScript.Arguments(2)
>> "%VBS_FILE%" echo If WScript.Arguments.Count ^> 3 Then
>> "%VBS_FILE%" echo   If WScript.Arguments(3) ^<^> "" Then shortcut.IconLocation = WScript.Arguments(3)
>> "%VBS_FILE%" echo End If
>> "%VBS_FILE%" echo shortcut.Save

cscript //nologo "%VBS_FILE%" "%SHORTCUT_PATH%" "%TARGET_PATH%" "%WORKING_DIRECTORY%" "%ICON_PATH%" >nul 2>&1
set "SHORTCUT_EXIT=%ERRORLEVEL%"
del /f /q "%VBS_FILE%" >nul 2>&1
exit /b %SHORTCUT_EXIT%

:hide_inno
set "INSTALLER_DIR=%~f2"
if not exist "%INSTALLER_DIR%" exit /b 0
attrib +h "%INSTALLER_DIR%\unins*.exe" >nul 2>&1
attrib +h "%INSTALLER_DIR%\unins*.dat" >nul 2>&1
attrib +h "%INSTALLER_DIR%\unins*.msg" >nul 2>&1
exit /b 0

:uninstall
set "INSTALL_ROOT=%~f2"
set "DISTRO_NAME=%~3"
call :init_log "%INSTALL_ROOT%"
call :log "Starting DwemerDistro uninstall cleanup."
call :log "Install root: %INSTALL_ROOT%"
call :log "Target WSL distro: %DISTRO_NAME%"

where wsl.exe >nul 2>&1
if errorlevel 1 (
    call :log "wsl.exe was not found. Skipping WSL unregister."
    exit /b 0
)

call :test_distro_exists "%DISTRO_NAME%"
if not "!DISTRO_EXISTS!"=="1" (
    call :log "%DISTRO_NAME% is not registered for this Windows user/context. Nothing to unregister."
    call :log "If the distro was installed under a different Windows account, unregister it from that account with: wsl --unregister %DISTRO_NAME%"
    exit /b 0
)

call :log "Terminating %DISTRO_NAME% before unregister."
call :run_and_log wsl.exe --terminate "%DISTRO_NAME%"

call :log "Unregistering %DISTRO_NAME%. This deletes the distro data."
call :run_and_log wsl.exe --unregister "%DISTRO_NAME%"
if errorlevel 1 (
    call :log "ERROR: wsl --unregister failed with exit code %ERRORLEVEL%."
    exit /b %ERRORLEVEL%
)

call :log "%DISTRO_NAME% unregistered successfully."
exit /b 0

:import_distro
set "DISTRO_DIR=%INSTALL_ROOT%\Distro"
set "TAR_PATH=%DISTRO_DIR%\%DISTRO_NAME%.tar"
set "WSL_ROOT=%INSTALL_ROOT%\WSL"
set "DISTRO_ROOT=%WSL_ROOT%\%DISTRO_NAME%"

if not exist "%DISTRO_DIR%" mkdir "%DISTRO_DIR%" >nul 2>&1
if not exist "%WSL_ROOT%" mkdir "%WSL_ROOT%" >nul 2>&1
if not exist "%DISTRO_ROOT%" mkdir "%DISTRO_ROOT%" >nul 2>&1

call :test_distro_exists "%DISTRO_NAME%"
if "!DISTRO_EXISTS!"=="1" (
    call :log "%DISTRO_NAME% is already registered. Skipping WSL import."
    exit /b 0
)

if not exist "%TAR_PATH%" (
    call :log "ERROR: Missing WSL tar payload: %TAR_PATH%"
    exit /b 3
)

call :log "Importing %DISTRO_NAME% from %TAR_PATH%."
call :run_and_log wsl.exe --import "%DISTRO_NAME%" "%DISTRO_ROOT%" "%TAR_PATH%" --version 2
if errorlevel 1 (
    call :log "ERROR: wsl --import failed with exit code %ERRORLEVEL%."
    call :log "If Windows features were just enabled, restart Windows and rerun the installer."
    exit /b %ERRORLEVEL%
)

call :log "%DISTRO_NAME% imported successfully."
exit /b 0

:cleanup_distro
set "DISTRO_DIR=%INSTALL_ROOT%\Distro"
call :test_distro_exists "%DISTRO_NAME%"
if not "!DISTRO_EXISTS!"=="1" exit /b 0
if not exist "%DISTRO_DIR%" exit /b 0
if /I not "%DISTRO_DIR%"=="%INSTALL_ROOT%\Distro" (
    call :log "ERROR: Refusing to remove unexpected Distro path: %DISTRO_DIR%"
    exit /b 1
)

rmdir /s /q "%DISTRO_DIR%"
if errorlevel 1 (
    call :log "WARNING: Could not remove Distro folder: %DISTRO_DIR%"
    exit /b 1
)

call :log "Deleted Distro folder after install: %DISTRO_DIR%"
exit /b 0

:ensure_features
net session >nul 2>&1
if errorlevel 1 (
    call :log "Not running as Administrator. Skipping optional feature enablement."
    exit /b 0
)

call :ensure_feature Microsoft-Windows-Subsystem-Linux
call :ensure_feature VirtualMachinePlatform
call :ensure_feature HypervisorPlatform
call :log "Windows feature enablement check complete. A restart may be required before WSL import succeeds."
exit /b 0

:ensure_feature
set "FEATURE_NAME=%~1"
call :log "Ensuring Windows feature is enabled: %FEATURE_NAME%"
dism.exe /Online /Enable-Feature /FeatureName:%FEATURE_NAME% /All /NoRestart >> "%LOG_PATH%" 2>&1
if errorlevel 1 (
    call :log "Could not check or enable %FEATURE_NAME%."
    exit /b 0
)
call :log "%FEATURE_NAME% enable command completed."
exit /b 0

:run_wsl_update
call :log "Running wsl --update."
call :run_and_log wsl.exe --update
if errorlevel 1 (
    call :log "wsl --update did not complete successfully."
    exit /b 0
)
exit /b 0

:run_and_log
set "TEMP_OUTPUT=%TEMP%\DwemerDistroActions-%RANDOM%-%RANDOM%.log"
"%~1" %2 %3 %4 %5 %6 %7 %8 %9 > "%TEMP_OUTPUT%" 2>&1
set "RUN_EXIT=%ERRORLEVEL%"
for /f "usebackq delims=" %%L in ("%TEMP_OUTPUT%") do call :log "%%L"
del /f /q "%TEMP_OUTPUT%" >nul 2>&1
exit /b %RUN_EXIT%

:test_distro_exists
set "DISTRO_EXISTS=0"
for /f "usebackq delims=" %%D in (`wsl.exe -l -q 2^>nul`) do (
    set "CURRENT_DISTRO=%%D"
    if /I "!CURRENT_DISTRO!"=="%~1" set "DISTRO_EXISTS=1"
)
exit /b 0

:init_log
set "INSTALL_ROOT=%~f1"
set "LOG_DIR=%INSTALL_ROOT%\Logs"
if not exist "%LOG_DIR%" mkdir "%LOG_DIR%" >nul 2>&1
set "LOG_PATH=%LOG_DIR%\install.log"
exit /b 0

:log
setlocal DisableDelayedExpansion
set "TIMESTAMP=%DATE% %TIME%"
echo [%TIMESTAMP%] %~1
>> "%LOG_PATH%" echo [%TIMESTAMP%] %~1
endlocal
exit /b 0
