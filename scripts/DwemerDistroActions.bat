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
set "SKIP_WSL_UPDATE=%~6"
if /I not "%DISTRO_NAME%"=="DwemerAI4Skyrim3" exit /b 1
call :init_log "%INSTALL_ROOT%"
call :log "Starting DwemerDistro install actions."
call :log "Install root: %INSTALL_ROOT%"
call :log "Target WSL distro: %DISTRO_NAME%"

if /I not "%INSTALL_WSL%"=="1" (
    call :log "WSL install was skipped by installer selection."
    exit /b 0
)

call :import_distro
if errorlevel 1 exit /b %errorlevel%

rem Cleanup is best effort: a kept tar never fails an otherwise verified install.
if /I "%CLEANUP_DISTRO%"=="1" call :cleanup_tar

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
if /I not "%~3"=="DwemerAI4Skyrim3" exit /b 1
if not exist "%INSTALL_ROOT%\Uninstall.exe" (
    echo The guarded uninstaller is missing. No distro was removed.
    exit /b 1
)
start "" /wait "%INSTALL_ROOT%\Uninstall.exe" --remove-distro
exit /b %ERRORLEVEL%

:import_distro
set "DISTRO_DIR=%INSTALL_ROOT%\Distro"
set "TAR_PATH=%DISTRO_DIR%\%DISTRO_NAME%.tar"
set "WSL_ROOT=%INSTALL_ROOT%\WSL"
set "DISTRO_ROOT=%WSL_ROOT%\%DISTRO_NAME%"

call :stage check
call :test_distro_exists "%DISTRO_NAME%"
if errorlevel 1 exit /b %ERRORLEVEL%
if "!DISTRO_EXISTS!"=="1" (
    call :log "%DISTRO_NAME% is already registered. Skipping WSL import."
    exit /b 0
)

if not exist "%TAR_PATH%" (
    call :log "ERROR: Missing WSL tar payload: %TAR_PATH%"
    exit /b 3
)

if not exist "%WSL_ROOT%" mkdir "%WSL_ROOT%" >nul 2>&1
if not exist "%DISTRO_ROOT%" mkdir "%DISTRO_ROOT%" >nul 2>&1
if /I "%SKIP_WSL_UPDATE%"=="1" (
    call :log "Skipping wsl --update because WSL preparation already ran it."
) else (
    call :stage update
    call :run_wsl_update
)
call :stage import
call :log "Importing %DISTRO_NAME% from %TAR_PATH%."
call :run_and_log wsl.exe --import "%DISTRO_NAME%" "%DISTRO_ROOT%" "%TAR_PATH%" --version 2
if errorlevel 1 (
    call :log "ERROR: wsl --import failed with exit code %ERRORLEVEL%."
    call :log "If Windows features were just enabled, restart Windows and rerun the installer."
    exit /b %ERRORLEVEL%
)

call :stage verify
call :test_distro_exists "%DISTRO_NAME%"
if errorlevel 1 exit /b %ERRORLEVEL%
if not "!DISTRO_EXISTS!"=="1" (
    call :log "ERROR: WSL import returned without registering %DISTRO_NAME%."
    exit /b 1
)
call :log "%DISTRO_NAME% imported successfully."
exit /b 0

rem Deletes only the imported tar. Tools, Misc and the rest of Distro are kept.
:cleanup_tar
set "TAR_PATH=%INSTALL_ROOT%\Distro\%DISTRO_NAME%.tar"
call :stage cleanup
call :test_distro_exists "%DISTRO_NAME%"
if errorlevel 1 (
    call :log "WARNING: Could not re-verify %DISTRO_NAME%. Kept %TAR_PATH%."
    exit /b 0
)
if not "!DISTRO_EXISTS!"=="1" (
    call :log "WARNING: %DISTRO_NAME% is not registered. Kept %TAR_PATH%."
    exit /b 0
)
if not exist "%TAR_PATH%" exit /b 0
del /f /q "%TAR_PATH%" >nul 2>&1
if exist "%TAR_PATH%" (
    call :log "WARNING: Could not delete %TAR_PATH%."
    exit /b 0
)
call :log "Deleted imported WSL image file: %TAR_PATH%"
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
if not exist "%~dp0DwemerDistroPrereq.exe" (
    call :log "ERROR: The WSL registration helper is missing. No import or cleanup will be attempted."
    exit /b 1
)
"%~dp0DwemerDistroPrereq.exe" check-distro "%INSTALL_ROOT%" "%~1"
set "CHECK_EXIT=%ERRORLEVEL%"
if "%CHECK_EXIT%"=="10" (
    set "DISTRO_EXISTS=1"
    exit /b 0
)
if not "%CHECK_EXIT%"=="0" (
    call :log "ERROR: Could not verify WSL registrations. No import or cleanup will be attempted."
    exit /b 1
)
exit /b 0

:init_log
set "INSTALL_ROOT=%~f1"
set "LOG_DIR=%INSTALL_ROOT%\Logs"
if not exist "%LOG_DIR%" mkdir "%LOG_DIR%" >nul 2>&1
set "LOG_PATH=%LOG_DIR%\install.log"
set "STAGE_PATH=%LOG_DIR%\install-stage.txt"
exit /b 0

rem The installer reads this one-word stage to show live status.
:stage
> "%STAGE_PATH%" echo %~1
exit /b 0

:log
setlocal DisableDelayedExpansion
set "TIMESTAMP=%DATE% %TIME%"
echo [%TIMESTAMP%] %~1
>> "%LOG_PATH%" echo [%TIMESTAMP%] %~1
endlocal
exit /b 0
