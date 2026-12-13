@echo off
chcp 65001 >nul
setlocal DisableDelayedExpansion
title LabBoost - Nene OS 6.0
if /i "%~1"=="--studio" goto studio
if not "%~1"=="" goto windows
if not exist "%~dp0studio\server.js" goto windows
:home
echo.
echo     LabBoost   /   Nene OS 6.0
echo     ------------------------------------------
echo      [1]  Nene OS      Linux 联动、终端与文件
echo      [2]  Windows      应用中心、清理与同学互传
echo      [0]  退出
echo.
choice /c 120 /n /m "请选择 [1/2/0] "
if errorlevel 3 exit /b 0
if errorlevel 2 goto windows
if errorlevel 1 goto studio
exit /b 0

:studio
set "NODE_OPTIONS="
set "NODE_PATH="
pushd "%~dp0studio" || goto missing
if not exist server.js goto failed
where node.exe >nul 2>nul || goto neednode
node.exe -e "process.exit(process.versions.node.split('.')[0]==='24'?0:1)" || goto neednode
for %%D in (ssh2 ws @xterm\xterm @xterm\addon-fit) do if not exist "node_modules\%%D\package.json" goto install
goto launch
:install
where npm.cmd >nul 2>nul || goto neednode
echo 正在安装工作台依赖，首次启动需要联网...
call npm.cmd ci --omit=optional --ignore-scripts --no-audit --no-fund
if errorlevel 1 goto failed
:launch
echo 正在打开 Nene OS，请保留此窗口。
node.exe server.js
if errorlevel 1 goto failed
popd
exit /b 0
:neednode
echo 请安装 Node.js 24 和 npm 后重试。Windows 工具箱可独立使用。
goto back
:failed
echo 工作台启动失败，请检查上方提示和 README.md。
:back
popd
if not "%~1"=="" exit /b 1
goto home
:missing
echo 未找到 studio 目录，请完整解压源码。
exit /b 1

:windows
title LabBoost - Windows 5.4
set "SCRIPT_DIR=%~dp0"
set "PS_SCRIPT=%SCRIPT_DIR%app\LabBoost.ps1"
set "PS_EXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%PS_SCRIPT%" (echo [错误] 未找到 %PS_SCRIPT% & pause & exit /b 1)
if not exist "%PS_EXE%" (echo [错误] 未找到 Windows PowerShell 5.1: %PS_EXE% & pause & exit /b 1)
rem H12: never trust preset LABBOOST_PS_ARGS; rebuild args from whitelist.
rem Elevated child uses a one-time token; parent never reruns pipeline.
if /i "%~1"=="--labboost-elevated" goto elevated_entry
set "PS_ARGS="
:parse_args
if "%~1"=="" goto check_admin
set "KNOWN="
if /i "%~1"=="--cli" (set "PS_ARGS=%PS_ARGS% -Cli" & set "KNOWN=1")
if /i "%~1"=="-Cli" (set "PS_ARGS=%PS_ARGS% -Cli" & set "KNOWN=1")
if /i "%~1"=="--web" (set "PS_ARGS=%PS_ARGS% -WebUI" & set "KNOWN=1")
if /i "%~1"=="-WebUI" (set "PS_ARGS=%PS_ARGS% -WebUI" & set "KNOWN=1")
if /i "%~1"=="--auto" (set "PS_ARGS=%PS_ARGS% -Auto" & set "KNOWN=1")
if /i "%~1"=="-Auto" (set "PS_ARGS=%PS_ARGS% -Auto" & set "KNOWN=1")
if /i "%~1"=="--self-destruct" (set "PS_ARGS=%PS_ARGS% -SelfDestruct" & set "KNOWN=1" & set "LABBOOST_SELF_DESTRUCT=1")
if /i "%~1"=="-SelfDestruct" (set "PS_ARGS=%PS_ARGS% -SelfDestruct" & set "KNOWN=1" & set "LABBOOST_SELF_DESTRUCT=1")
if /i "%~1"=="--ghost" (set "PS_ARGS=%PS_ARGS% -SelfDestruct" & set "KNOWN=1" & set "LABBOOST_SELF_DESTRUCT=1")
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
if /i "%~1"=="--safe-optimize" (set "PS_ARGS=%PS_ARGS% -SafeOptimize" & set "KNOWN=1")
if /i "%~1"=="-SafeOptimize" (set "PS_ARGS=%PS_ARGS% -SafeOptimize" & set "KNOWN=1")
if /i "%~1"=="--appx-inventory" (set "PS_ARGS=%PS_ARGS% -AppxInventory" & set "KNOWN=1")
if /i "%~1"=="-AppxInventory" (set "PS_ARGS=%PS_ARGS% -AppxInventory" & set "KNOWN=1")
if /i "%~1"=="--junk-cleanup" (set "PS_ARGS=%PS_ARGS% -JunkCleanup" & set "KNOWN=1")
if /i "%~1"=="-JunkCleanup" (set "PS_ARGS=%PS_ARGS% -JunkCleanup" & set "KNOWN=1")
if /i "%~1"=="--service-plan" (set "PS_ARGS=%PS_ARGS% -ServicePlan" & set "KNOWN=1")
if /i "%~1"=="-ServicePlan" (set "PS_ARGS=%PS_ARGS% -ServicePlan" & set "KNOWN=1")
if /i "%~1"=="--activation-status" (set "PS_ARGS=%PS_ARGS% -ActivationStatus" & set "KNOWN=1")
if /i "%~1"=="-ActivationStatus" (set "PS_ARGS=%PS_ARGS% -ActivationStatus" & set "KNOWN=1")
if /i "%~1"=="--official-activation" (set "PS_ARGS=%PS_ARGS% -OfficialActivation" & set "KNOWN=1")
if /i "%~1"=="-OfficialActivation" (set "PS_ARGS=%PS_ARGS% -OfficialActivation" & set "KNOWN=1")
if /i "%~1"=="--allow-continue-without-backup" (set "PS_ARGS=%PS_ARGS% -AllowContinueWithoutBackup" & set "KNOWN=1")
if /i "%~1"=="-AllowContinueWithoutBackup" (set "PS_ARGS=%PS_ARGS% -AllowContinueWithoutBackup" & set "KNOWN=1")
if /i "%~1"=="--include-system-temp" (set "PS_ARGS=%PS_ARGS% -IncludeSystemTemp" & set "KNOWN=1")
if /i "%~1"=="-IncludeSystemTemp" (set "PS_ARGS=%PS_ARGS% -IncludeSystemTemp" & set "KNOWN=1")
if /i "%~1"=="--confirm-high-risk" (set "PS_ARGS=%PS_ARGS% -ConfirmHighRisk" & set "KNOWN=1")
if /i "%~1"=="-ConfirmHighRisk" (set "PS_ARGS=%PS_ARGS% -ConfirmHighRisk" & set "KNOWN=1")
if /i "%~1"=="--environment-clean" (set "PS_ARGS=%PS_ARGS% -EnvironmentClean" & set "KNOWN=1")
if /i "%~1"=="-EnvironmentClean" (set "PS_ARGS=%PS_ARGS% -EnvironmentClean" & set "KNOWN=1")
if /i "%~1"=="--export-config" (if "%~2"=="" (echo [错误] --export-config 需要路径参数 & exit /b 2) else (set "PS_ARGS=%PS_ARGS% -ExportConfig "%~2"" & set "KNOWN=1" & shift))
if /i "%~1"=="-ExportConfig" (if "%~2"=="" (echo [错误] -ExportConfig 需要路径参数 & exit /b 2) else (set "PS_ARGS=%PS_ARGS% -ExportConfig "%~2"" & set "KNOWN=1" & shift))
if /i "%~1"=="--import-config" (if "%~2"=="" (echo [错误] --import-config 需要路径参数 & exit /b 2) else (set "PS_ARGS=%PS_ARGS% -ImportConfig "%~2"" & set "KNOWN=1" & shift))
if /i "%~1"=="-ImportConfig" (if "%~2"=="" (echo [错误] -ImportConfig 需要路径参数 & exit /b 2) else (set "PS_ARGS=%PS_ARGS% -ImportConfig "%~2"" & set "KNOWN=1" & shift))
if /i "%~1"=="--restore-backup" (if "%~2"=="" (echo [错误] --restore-backup 需要路径参数 & exit /b 2) else (set "PS_ARGS=%PS_ARGS% -RestoreBackup "%~2"" & set "KNOWN=1" & shift))
if /i "%~1"=="-RestoreBackup" (if "%~2"=="" (echo [错误] -RestoreBackup 需要路径参数 & exit /b 2) else (set "PS_ARGS=%PS_ARGS% -RestoreBackup "%~2"" & set "KNOWN=1" & shift))
if /i "%~1"=="--export-opt-profile" (if "%~2"=="" (echo [错误] --export-opt-profile 需要路径参数 & exit /b 2) else (set "PS_ARGS=%PS_ARGS% -ExportOptProfile "%~2"" & set "KNOWN=1" & shift))
if /i "%~1"=="-ExportOptProfile" (if "%~2"=="" (echo [错误] -ExportOptProfile 需要路径参数 & exit /b 2) else (set "PS_ARGS=%PS_ARGS% -ExportOptProfile "%~2"" & set "KNOWN=1" & shift))
if /i "%~1"=="--import-opt-profile" (if "%~2"=="" (echo [错误] --import-opt-profile 需要路径参数 & exit /b 2) else (set "PS_ARGS=%PS_ARGS% -ImportOptProfile "%~2"" & set "KNOWN=1" & shift))
if /i "%~1"=="-ImportOptProfile" (if "%~2"=="" (echo [错误] -ImportOptProfile 需要路径参数 & exit /b 2) else (set "PS_ARGS=%PS_ARGS% -ImportOptProfile "%~2"" & set "KNOWN=1" & shift))
if /i "%~1"=="--restore-service-backup" (if "%~2"=="" (echo [错误] --restore-service-backup 需要路径参数 & exit /b 2) else (set "PS_ARGS=%PS_ARGS% -RestoreServiceBackup "%~2"" & set "KNOWN=1" & shift))
if /i "%~1"=="-RestoreServiceBackup" (if "%~2"=="" (echo [错误] -RestoreServiceBackup 需要路径参数 & exit /b 2) else (set "PS_ARGS=%PS_ARGS% -RestoreServiceBackup "%~2"" & set "KNOWN=1" & shift))
if /i "%~1"=="--restore-activation-backup" (if "%~2"=="" (echo [错误] --restore-activation-backup 需要路径参数 & exit /b 2) else (set "PS_ARGS=%PS_ARGS% -RestoreActivationBackup "%~2"" & set "KNOWN=1" & shift))
if /i "%~1"=="-RestoreActivationBackup" (if "%~2"=="" (echo [错误] -RestoreActivationBackup 需要路径参数 & exit /b 2) else (set "PS_ARGS=%PS_ARGS% -RestoreActivationBackup "%~2"" & set "KNOWN=1" & shift))
if /i "%~1"=="--course-preset" (if "%~2"=="" (echo [错误] --course-preset 需要 cpp/java/python/web/algo & exit /b 2) else (set "PS_ARGS=%PS_ARGS% -CoursePreset %~2" & set "KNOWN=1" & shift))
if /i "%~1"=="-CoursePreset" (if "%~2"=="" (echo [错误] -CoursePreset 需要 cpp/java/python/web/algo & exit /b 2) else (set "PS_ARGS=%PS_ARGS% -CoursePreset %~2" & set "KNOWN=1" & shift))
if not defined KNOWN (echo [错误] 未知参数: %~1 & echo 请查看 README.md & exit /b 2)
shift
goto parse_args

:elevated_entry
rem UAC child does not inherit env vars; pass args via a temp file:
rem Line 1 is the token, line 2 rebuilt args; delete right after read.
if "%~2"=="" (echo [错误] 提权标记缺少令牌 & exit /b 3)
if "%~3"=="" (echo [错误] 提权标记缺少参数文件 & exit /b 3)
if not exist "%~3" (echo [错误] 提权参数文件不存在 & exit /b 3)
set "FILE_TOKEN="
set "PS_ARGS="
< "%~3" (set /p FILE_TOKEN=& set /p PS_ARGS=)
del /q "%~3" >nul 2>&1
if not "%~2"=="%FILE_TOKEN%" (echo [错误] 提权令牌不匹配，拒绝使用参数文件 & exit /b 3)
if "%PS_ARGS%"=="LABBOOST_NO_ARGS" set "PS_ARGS="
if not "%PS_ARGS%"=="" echo %PS_ARGS%| findstr /r /c:"^-SelfDestruct" /c:" -SelfDestruct" >nul && set "LABBOOST_SELF_DESTRUCT=1"
net session >nul 2>&1
if %errorlevel% equ 0 goto run_ps
echo [错误] 提权后仍非管理员，已停止，不会降级重跑。
exit /b 3

:check_admin
net session >nul 2>&1
if %errorlevel% equ 0 goto run_ps
set "LABBOOST_ELEVATION_TOKEN=%RANDOM%%RANDOM%%RANDOM%"
set "LABBOOST_ARG_FILE=%TEMP%\labboost_args_%RANDOM%%RANDOM%.txt"
> "%LABBOOST_ARG_FILE%" echo %LABBOOST_ELEVATION_TOKEN%
if defined PS_ARGS (>> "%LABBOOST_ARG_FILE%" echo %PS_ARGS%) else (>> "%LABBOOST_ARG_FILE%" echo LABBOOST_NO_ARGS)
set "LABBOOST_BAT=%~f0"
echo 正在请求管理员权限...
"%PS_EXE%" -NoProfile -Command "try { $p = Start-Process -FilePath $env:LABBOOST_BAT -ArgumentList @('--labboost-elevated', $env:LABBOOST_ELEVATION_TOKEN, ('"' + $env:LABBOOST_ARG_FILE + '"')) -Verb RunAs -Wait -PassThru -ErrorAction Stop; exit $p.ExitCode } catch { exit 1223 }"
set "ELEVATED_RC=%errorlevel%"
del /q "%LABBOOST_ARG_FILE%" >nul 2>&1
rem 1223 = UAC cancelled; return other exit codes as-is, never rerun.
if "%ELEVATED_RC%"=="1223" goto uac_cancelled
exit /b %ELEVATED_RC%

:uac_cancelled
echo [提示] 已取消管理员权限。
set /p "RUN_STANDARD=是否以标准用户运行一次？输入 Y 运行，直接回车退出: "
if /i not "%RUN_STANDARD%"=="Y" exit /b 1223
echo [提示] 降级为标准用户模式，机器级项目可能失败或跳过。
goto run_ps

:run_ps
rem Paths are relative to script dir; pin Windows PowerShell 5.1.
rem Ghost mode: cd to TEMP, no pause, avoid locking the script dir.
if defined LABBOOST_SELF_DESTRUCT (cd /d "%TEMP%") else (cd /d "%SCRIPT_DIR%")
"%PS_EXE%" -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%" %PS_ARGS%
set "RC=%errorlevel%"
if defined LABBOOST_SELF_DESTRUCT goto run_done
if not "%RC%"=="0" (echo. & echo [提示] LabBoost 返回代码 %RC%：2=部分失败/残留/未执行，1=致命错误 & pause)
:run_done
exit /b %RC%
