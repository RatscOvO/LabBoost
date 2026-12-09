@echo off
chcp 65001 >nul
title LabBoost v4.1
set "SCRIPT_DIR=%~dp0"
set "PS_SCRIPT=%SCRIPT_DIR%LabBoost.ps1"
if not exist "%PS_SCRIPT%" (echo [错误] 未找到 %PS_SCRIPT% & pause & exit /b 1)
if defined LABBOOST_PS_ARGS (set "PS_ARGS=%LABBOOST_PS_ARGS%" & goto check_admin)
set "PS_ARGS="
:parse_args
if "%~1"=="" goto check_admin
set "KNOWN="
if /i "%~1"=="--auto" (set "PS_ARGS=%PS_ARGS% -Auto" & set "KNOWN=1")
if /i "%~1"=="-Auto" (set "PS_ARGS=%PS_ARGS% -Auto" & set "KNOWN=1")
if /i "%~1"=="--self-destruct" (set "PS_ARGS=%PS_ARGS% -SelfDestruct" & set "KNOWN=1")
if /i "%~1"=="-SelfDestruct" (set "PS_ARGS=%PS_ARGS% -SelfDestruct" & set "KNOWN=1")
if /i "%~1"=="--ghost" (set "PS_ARGS=%PS_ARGS% -SelfDestruct" & set "KNOWN=1")
if /i "%~1"=="-SelfDestruct" (set "PS_ARGS=%PS_ARGS% -SelfDestruct" & set "KNOWN=1")
if /i "%~1"=="--purge" (set "PS_ARGS=%PS_ARGS% -PurgeBloatware" & set "KNOWN=1")
if /i "%~1"=="-PurgeBloatware" (set "PS_ARGS=%PS_ARGS% -PurgeBloatware" & set "KNOWN=1")
if /i "%~1"=="--dev" (set "PS_ARGS=%PS_ARGS% -DevProfile" & set "KNOWN=1")
if /i "%~1"=="-DevProfile" (set "PS_ARGS=%PS_ARGS% -DevProfile" & set "KNOWN=1")
if /i "%~1"=="--mirrors" (set "PS_ARGS=%PS_ARGS% -SwapMirrors" & set "KNOWN=1")
if /i "%~1"=="-SwapMirrors" (set "PS_ARGS=%PS_ARGS% -SwapMirrors" & set "KNOWN=1")
if /i "%~1"=="--usb-rescue" (set "PS_ARGS=%PS_ARGS% -UsbRescue" & set "KNOWN=1")
if /i "%~1"=="-UsbRescue" (set "PS_ARGS=%PS_ARGS% -UsbRescue" & set "KNOWN=1")
if /i "%~1"=="--export-lite" (set "PS_ARGS=%PS_ARGS% -ExportLiteZip" & set "KNOWN=1")
if /i "%~1"=="-ExportLiteZip" (set "PS_ARGS=%PS_ARGS% -ExportLiteZip" & set "KNOWN=1")
if /i "%~1"=="--download-only" (set "PS_ARGS=%PS_ARGS% -DownloadOnly" & set "KNOWN=1")
if /i "%~1"=="-DownloadOnly" (set "PS_ARGS=%PS_ARGS% -DownloadOnly" & set "KNOWN=1")
if /i "%~1"=="--refresh-cache" (set "PS_ARGS=%PS_ARGS% -RefreshCache" & set "KNOWN=1")
if /i "%~1"=="-RefreshCache" (set "PS_ARGS=%PS_ARGS% -RefreshCache" & set "KNOWN=1")
if /i "%~1"=="--restore-network" (set "PS_ARGS=%PS_ARGS% -RestoreNetwork" & set "KNOWN=1")
if /i "%~1"=="-RestoreNetwork" (set "PS_ARGS=%PS_ARGS% -RestoreNetwork" & set "KNOWN=1")
if /i "%~1"=="--yes" (set "PS_ARGS=%PS_ARGS% -Yes" & set "KNOWN=1")
if /i "%~1"=="-Yes" (set "PS_ARGS=%PS_ARGS% -Yes" & set "KNOWN=1")
if /i "%~1"=="--safe" (set "PS_ARGS=%PS_ARGS% -SafeMode" & set "KNOWN=1")
if /i "%~1"=="-SafeMode" (set "PS_ARGS=%PS_ARGS% -SafeMode" & set "KNOWN=1")
if /i "%~1"=="--dry-run" (set "PS_ARGS=%PS_ARGS% -DryRun" & set "KNOWN=1")
if /i "%~1"=="-DryRun" (set "PS_ARGS=%PS_ARGS% -DryRun" & set "KNOWN=1")
if /i "%~1"=="--preflight" (set "PS_ARGS=%PS_ARGS% -PreflightOnly" & set "KNOWN=1")
if /i "%~1"=="-PreflightOnly" (set "PS_ARGS=%PS_ARGS% -PreflightOnly" & set "KNOWN=1")
if /i "%~1"=="--export-report" (set "PS_ARGS=%PS_ARGS% -ExportReport" & set "KNOWN=1")
if /i "%~1"=="-ExportReport" (set "PS_ARGS=%PS_ARGS% -ExportReport" & set "KNOWN=1")
if /i "%~1"=="--retry-center" (set "PS_ARGS=%PS_ARGS% -RetryCenter" & set "KNOWN=1")
if /i "%~1"=="-RetryCenter" (set "PS_ARGS=%PS_ARGS% -RetryCenter" & set "KNOWN=1")
if /i "%~1"=="--check-cache" (set "PS_ARGS=%PS_ARGS% -CheckCache" & set "KNOWN=1")
if /i "%~1"=="-CheckCache" (set "PS_ARGS=%PS_ARGS% -CheckCache" & set "KNOWN=1")
if /i "%~1"=="--system-repair" (set "PS_ARGS=%PS_ARGS% -SystemRepair" & set "KNOWN=1")
if /i "%~1"=="-SystemRepair" (set "PS_ARGS=%PS_ARGS% -SystemRepair" & set "KNOWN=1")
if /i "%~1"=="--keep-log" (set "PS_ARGS=%PS_ARGS% -KeepLog" & set "KNOWN=1")
if /i "%~1"=="-KeepLog" (set "PS_ARGS=%PS_ARGS% -KeepLog" & set "KNOWN=1")
if /i "%~1"=="--no-keep-log" (set "PS_ARGS=%PS_ARGS% -NoKeepLog" & set "KNOWN=1")
if /i "%~1"=="-NoKeepLog" (set "PS_ARGS=%PS_ARGS% -NoKeepLog" & set "KNOWN=1")
if /i "%~1"=="--no-purge" (set "PS_ARGS=%PS_ARGS% -NoPurge" & set "KNOWN=1")
if /i "%~1"=="-NoPurge" (set "PS_ARGS=%PS_ARGS% -NoPurge" & set "KNOWN=1")
if /i "%~1"=="--include-medium" (set "PS_ARGS=%PS_ARGS% -IncludeMedium" & set "KNOWN=1")
if /i "%~1"=="-IncludeMedium" (set "PS_ARGS=%PS_ARGS% -IncludeMedium" & set "KNOWN=1")
if /i "%~1"=="--audit" (set "PS_ARGS=%PS_ARGS% -Audit" & set "KNOWN=1")
if /i "%~1"=="-Audit" (set "PS_ARGS=%PS_ARGS% -Audit" & set "KNOWN=1")
if /i "%~1"=="--check-sources" (set "PS_ARGS=%PS_ARGS% -CheckSources" & set "KNOWN=1")
if /i "%~1"=="-CheckSources" (set "PS_ARGS=%PS_ARGS% -CheckSources" & set "KNOWN=1")
if /i "%~1"=="--restore-registry" (set "PS_ARGS=%PS_ARGS% -RestoreRegistry" & set "KNOWN=1")
if /i "%~1"=="-RestoreRegistry" (set "PS_ARGS=%PS_ARGS% -RestoreRegistry" & set "KNOWN=1")
if /i "%~1"=="--export-config" (if "%~2"=="" (echo [错误] --export-config 需要路径参数 & exit /b 2) else (set "LABBOOST_EXPORT_CONFIG=%~2" & set "PS_ARGS=%PS_ARGS% -ExportConfig $env:LABBOOST_EXPORT_CONFIG" & set "KNOWN=1" & shift))
if /i "%~1"=="-ExportConfig" (if "%~2"=="" (echo [错误] -ExportConfig 需要路径参数 & exit /b 2) else (set "LABBOOST_EXPORT_CONFIG=%~2" & set "PS_ARGS=%PS_ARGS% -ExportConfig $env:LABBOOST_EXPORT_CONFIG" & set "KNOWN=1" & shift))
if /i "%~1"=="--import-config" (if "%~2"=="" (echo [错误] --import-config 需要路径参数 & exit /b 2) else (set "LABBOOST_IMPORT_CONFIG=%~2" & set "PS_ARGS=%PS_ARGS% -ImportConfig $env:LABBOOST_IMPORT_CONFIG" & set "KNOWN=1" & shift))
if /i "%~1"=="-ImportConfig" (if "%~2"=="" (echo [错误] -ImportConfig 需要路径参数 & exit /b 2) else (set "LABBOOST_IMPORT_CONFIG=%~2" & set "PS_ARGS=%PS_ARGS% -ImportConfig $env:LABBOOST_IMPORT_CONFIG" & set "KNOWN=1" & shift))
if /i "%~1"=="--restore-backup" (if "%~2"=="" (echo [错误] --restore-backup 需要路径参数 & exit /b 2) else (set "LABBOOST_RESTORE_BACKUP=%~2" & set "PS_ARGS=%PS_ARGS% -RestoreBackup $env:LABBOOST_RESTORE_BACKUP" & set "KNOWN=1" & shift))
if /i "%~1"=="-RestoreBackup" (if "%~2"=="" (echo [错误] -RestoreBackup 需要路径参数 & exit /b 2) else (set "LABBOOST_RESTORE_BACKUP=%~2" & set "PS_ARGS=%PS_ARGS% -RestoreBackup $env:LABBOOST_RESTORE_BACKUP" & set "KNOWN=1" & shift))
if not defined KNOWN (echo [错误] 未知参数: %~1 & echo 请查看 README.md & exit /b 2)
shift
goto parse_args

:check_admin
net session >nul 2>&1
if %errorlevel% equ 0 goto run_ps
if defined LABBOOST_ELEVATION_TRIED goto run_ps
set "LABBOOST_ELEVATION_TRIED=1"
set "LABBOOST_PS_ARGS=%PS_ARGS%"
set "LABBOOST_BAT=%~f0"
echo 正在请求管理员权限；取消后将以标准用户继续，并明确报告受限项目...
powershell -NoProfile -Command "try { $p = Start-Process -FilePath $env:LABBOOST_BAT -Verb RunAs -Wait -PassThru -ErrorAction Stop; exit $p.ExitCode } catch { exit 1 }"
set "ELEVATED_RC=%errorlevel%"
if not "%ELEVATED_RC%"=="1" exit /b %ELEVATED_RC%
echo [提示] 未获得管理员权限，降级为标准用户模式。
timeout /t 2 >nul

:run_ps
cd /d "%TEMP%"
where pwsh >nul 2>&1
if %errorlevel% equ 0 (pwsh -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%" %PS_ARGS%) else (powershell -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%" %PS_ARGS%)
set "RC=%errorlevel%"
if not "%RC%"=="0" (echo. & echo [提示] LabBoost 返回代码 %RC%：2=部分失败/残留，1=致命错误 & pause)
exit /b %RC%
