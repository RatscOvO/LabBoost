# LabBoost v4.1 主控：先检查、克制清理、逐步隔离、安装后复查、失败可定位、可备份恢复。
# -DryRun 只检查；-Auto 安全全自动（默认仅 HIGH）；-Auto -Yes 已确认 MEDIUM/高风险修复。
# 退出码：0 成功；2 部分失败/残留/只检查发现问题；1 致命错误。
[CmdletBinding()]
param(
    [switch]$Auto,[switch]$SelfDestruct,[switch]$PurgeBloatware,[switch]$DevProfile,
    [switch]$SwapMirrors,[switch]$UsbRescue,[switch]$ExportLiteZip,[switch]$DownloadOnly,
    [switch]$RefreshCache,[switch]$Audit,[switch]$CheckSources,[switch]$RestoreNetwork,
    [switch]$Yes,[switch]$SafeMode,[switch]$DryRun,[switch]$PreflightOnly,
    [switch]$ExportReport,[switch]$RetryCenter,[switch]$CheckCache,[switch]$SystemRepair,
    [switch]$KeepLog,[switch]$NoKeepLog,[switch]$NoPurge,[switch]$IncludeMedium,
    [string]$ExportConfig="",[string]$ImportConfig="",[string]$RestoreBackup="",
    [switch]$RestoreRegistry
)
$ErrorActionPreference="Continue"
try{[Console]::InputEncoding=[Text.Encoding]::UTF8;[Console]::OutputEncoding=[Text.Encoding]::UTF8;$OutputEncoding=[Text.Encoding]::UTF8}catch{}
$RootDir=Split-Path -Parent $MyInvocation.MyCommand.Path
if([string]::IsNullOrWhiteSpace($RootDir)){$RootDir=(Get-Location).Path}
$ModulesDir=Join-Path $RootDir "modules";$ConfigPath=Join-Path $RootDir "config.json"
# === LABBOOST_MODULES_LOAD_START ===
try{
. (Join-Path $ModulesDir "Core.ps1")
. (Join-Path $ModulesDir "Reliability.ps1")
. (Join-Path $ModulesDir "MirrorDetect.ps1")
. (Join-Path $ModulesDir "NetworkOpt.ps1")
. (Join-Path $ModulesDir "SoftwareInstaller.ps1")
. (Join-Path $ModulesDir "Diagnostics.ps1")
. (Join-Path $ModulesDir "SystemOpt.ps1")
. (Join-Path $ModulesDir "ComfortOpt.ps1")
. (Join-Path $ModulesDir "LabToolkit.ps1")
. (Join-Path $ModulesDir "BloatwarePurge.ps1")
. (Join-Path $ModulesDir "DevProfiles.ps1")
. (Join-Path $ModulesDir "SystemRepair.ps1")
}catch{Write-Host "  [X] 模块加载失败：$($_.Exception.Message)" -ForegroundColor Red;exit 1}
# === LABBOOST_MODULES_LOAD_END ===
# === LABBOOST_CONFIG_LOAD_START ===
try{
if(-not(Test-Path $ConfigPath -PathType Leaf)){throw "未找到配置文件：$ConfigPath"}
$Config=Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8|ConvertFrom-Json
$check=Test-LabConfigObject -Candidate $Config
if(-not $check.Valid){throw ("配置校验失败："+($check.Errors -join "；"))}
}catch{Write-Host "  [X] $($_.Exception.Message)" -ForegroundColor Red;exit 1}
# === LABBOOST_CONFIG_LOAD_END ===
$cacheDirName=if($Config.settings.cacheDirName){[string]$Config.settings.cacheDirName}else{"cache"}
if($cacheDirName -notmatch '^[A-Za-z0-9._-]+$'){Write-Host "  [X] cacheDirName 必须是单层目录名：$cacheDirName" -ForegroundColor Red;exit 1}
$CacheDir=Join-Path $RootDir $cacheDirName
if($RefreshCache){$script:LabRefreshCache=$true}
$script:LabDryRun=[bool]$DryRun
$script:LabKeepGhostLog=-not $NoKeepLog
if($KeepLog){$script:LabKeepGhostLog=$true}
if($SafeMode){$Config.settings.allowAutoPurgeMedium=$false;$Config.settings.enableIfeoShieldInPipeline=$false;$IncludeMedium=$false}
Initialize-LabLogger -RootDir $RootDir
$IsAdmin=Test-IsAdministrator
$script:PipelineMirrorContext=$null
function Reset-LabRunStats{
$script:LabStats.StartTime=Get-Date;$script:LabStats.CacheHits=0;$script:LabStats.DownloadsDone=0
$script:LabStats.InstalledItems.Clear();$script:LabStats.SkippedItems.Clear();$script:LabStats.FailedItems.Clear()
$script:LabStats.OptimizationsDone.Clear();$script:LabStats.ComfortTweaksDone.Clear()
$script:LabStats.BloatwarePurgedCount=0;$script:LabStats.BloatwareResidualCount=0;$script:LabStats.DiskFreedMB=0
$script:LabStats.ItemResults.Clear();$script:LabStats.StepResults.Clear();$script:LabStats.ExpectedSteps.Clear()
$script:LabStats.ResidualItems.Clear();$script:LabStats.PreflightWarnings.Clear();$script:LabStats.ReportFiles=@()
$script:LabStats.NetworkComparison=$null;$script:LabStats.LastDownloadErrors=@{}
$script:PipelineMirrorContext=$null;$script:LabNetworkBefore=$null
}
function Get-FallbackMirrorContext{
[PSCustomObject]@{UseDomesticMirror=$true;NpmMirrorAvailable=$false;AliveGitHubProxies=@();GitHubProxiesProbed=$false;IsOnline=$false;CaptivePortal=$null;Proxy=$null}
}
function Invoke-FullPipeline{
param([switch]$Confirmed)
Reset-LabRunStats
Register-LabExpectedSteps -Names @("运行前预检","运行前备份","流氓软件清理","镜像与下载源检测","校园网核心修复","网络优化","GitHub Hosts","软件与运行库安装","压缩包文件关联","机房系统修复中心","系统优化","舒适度优化","个人配置恢复","诊断报告导出","机房体检")
$allowMedium=($IncludeMedium -or $Confirmed) -and -not $SafeMode
[void](Invoke-LabStepSafely -Name "运行前预检" -Action {Invoke-LabPreflight -Config $Config -RootDir $RootDir -CacheDir $CacheDir})
[void](Invoke-LabStepSafely -Name "运行前备份" -Action {New-LabPreRunBackup -Config $Config -RootDir $RootDir -CreateRestorePoint:([bool]$Config.settings.createRestorePoint)})
if($NoPurge -or -not $Config.settings.autoPurgeBloatwareInPipeline){
[void](Add-LabStepResult -Name "流氓软件清理" -Status "Skipped" -Reason "已通过参数或配置关闭")
}else{
[void](Invoke-LabStepSafely -Name "流氓软件清理" -Action {Invoke-BloatwarePurge -Config $Config -AutoConfirm -IncludeMedium:$allowMedium})
}
$script:PipelineMirrorContext=Invoke-LabStepSafely -Name "镜像与下载源检测" -Action {Invoke-MirrorDetection -Config $Config}
if(-not $script:PipelineMirrorContext){$script:PipelineMirrorContext=Get-FallbackMirrorContext;Write-LabLog "镜像检测失败，使用离线缓存与默认源继续" "WARN"}
[void](Invoke-LabStepSafely -Name "校园网核心修复" -Action {Invoke-LabNetworkCoreRepair -Config $Config -RootDir $RootDir -ConfirmHighRisk:$Confirmed})
[void](Invoke-LabStepSafely -Name "网络优化" -Action {Invoke-NetworkOptimization -Config $Config -RootDir $RootDir})
if($Config.settings.enableGitHubHostsBoost){
[void](Invoke-LabStepSafely -Name "GitHub Hosts" -FailureWhenFalse -Action {Update-GitHubHostsBoost})
}else{[void](Add-LabStepResult -Name "GitHub Hosts" -Status "Skipped" -Reason "配置已关闭")}
[void](Invoke-LabStepSafely -Name "软件与运行库安装" -Action {
Invoke-SoftwareInstallation -Config $Config -MirrorContext $script:PipelineMirrorContext -CacheDir $CacheDir -RefreshCache:$RefreshCache
$failed=@($script:LabStats.ItemResults|Where-Object{$_.Category -eq "软件安装" -and $_.Status -in @("Failed","Partial")})
[PSCustomObject]@{Status=if($failed.Count -eq 0){"Success"}else{"Partial"};Reason="软件安装失败/部分成功 $($failed.Count) 项"}
})
[void](Invoke-LabStepSafely -Name "压缩包文件关联" -Action {
if(Test-Path "C:\Program Files\7-Zip\7zFM.exe"){Repair-ArchiveFileAssociations;[PSCustomObject]@{Status="Success";Reason="已恢复 7-Zip 关联并逐项复查"}}
else{[PSCustomObject]@{Status="Skipped";Reason="未检测到 7-Zip"}}
})
if($Config.settings.enableSystemRepairInPipeline){
[void](Invoke-LabStepSafely -Name "机房系统修复中心" -Action {Invoke-LabSystemRepairCenter -Config $Config -RootDir $RootDir -CacheDir $CacheDir -MirrorContext $script:PipelineMirrorContext -AutoSafe -ConfirmHighRisk:$Confirmed})
}else{[void](Add-LabStepResult -Name "机房系统修复中心" -Status "Skipped" -Reason "配置已关闭")}
[void](Invoke-LabStepSafely -Name "系统优化" -Action {Invoke-SystemOptimization -Config $Config})
[void](Invoke-LabStepSafely -Name "舒适度优化" -Action {Invoke-ComfortOptimization -Config $Config})
[void](Invoke-LabStepSafely -Name "个人配置恢复" -Action {
if(-not $Config.settings.autoImportLabProfile){[PSCustomObject]@{Status="Skipped";Reason="默认不自动导入 LabProfile.zip，避免覆盖个人配置；可在工具箱手动恢复"}}
elseif(Test-Path (Join-Path $RootDir "LabProfile.zip") -PathType Leaf){[void](Import-LabUserProfile -RootDir $RootDir -Quiet);[PSCustomObject]@{Status="Success";Reason="已按配置处理 LabProfile.zip"}}
else{[PSCustomObject]@{Status="Skipped";Reason="未找到 LabProfile.zip"}}
})
[void](Invoke-LabStepSafely -Name "诊断报告导出" -Action {Export-LabDiagnosticReport -Config $Config -RootDir $RootDir})
[void](Invoke-LabStepSafely -Name "机房体检" -Action {Show-LabMachineAudit -Config $Config})
Show-LabSummary
}
function Invoke-DryRunCheck{
Reset-LabRunStats
Register-LabExpectedSteps -Names @("运行前预检","流氓软件只检查","镜像与下载源检测","离线缓存完整性检查","驱动健康检查","机房体检","诊断报告导出")
Write-LabLog "DryRun 只检查：不会删除软件、安装组件或修改系统设置" "STEP"
[void](Invoke-LabStepSafely -Name "运行前预检" -Action {Invoke-LabPreflight -Config $Config -RootDir $RootDir -CacheDir $CacheDir})
[void](Invoke-LabStepSafely -Name "流氓软件只检查" -Action {Invoke-BloatwarePurge -Config $Config -ScanOnly})
$script:PipelineMirrorContext=Invoke-LabStepSafely -Name "镜像与下载源检测" -Action {Invoke-MirrorDetection -Config $Config}
[void](Invoke-LabStepSafely -Name "离线缓存完整性检查" -Action {Test-LabOfflineCacheIntegrity -Config $Config -CacheDir $CacheDir -ComputeHash})
[void](Invoke-LabStepSafely -Name "驱动健康检查" -Action {Get-LabDriverRuntimeHealth -Config $Config -CacheDir $CacheDir -MirrorContext $script:PipelineMirrorContext})
[void](Invoke-LabStepSafely -Name "机房体检" -Action {Show-LabMachineAudit -Config $Config})
[void](Invoke-LabStepSafely -Name "诊断报告导出" -Action {Export-LabDiagnosticReport -Config $Config -RootDir $RootDir})
Show-LabSummary
}
function Confirm-FullPipeline{
if($Yes -or $DryRun){return $true}
Write-Host "";Write-Host "  即将执行预检备份、HIGH 清理、校园网修复、软件安装、系统修复与优化。" -ForegroundColor Yellow
Write-Host "  MEDIUM 默认不删；每一步失败都会记录原因并继续。" -ForegroundColor Gray
$answer=Read-Host "  输入 Y 开始，直接回车取消";return ($answer -match '^[Yy](es)?$')
}
function Show-ToolkitSubMenu{
while($true){
Show-LabBanner -Version $Config.meta.version -IsAdmin $IsAdmin -CacheDir $CacheDir
Write-Host "";Write-Host "   [1]代码打包 [2]查杀端口 [3]GitHub Hosts [4]网络测速 [5]下载源巡检 [6]配置胶囊"
Write-Host "   [7]U 盘急救 [8]局域网秒传 [9]代码热备份 [10]导出便携包 [11]报告+日志打包 [12]缓存检查 [0]返回"
$sub=Read-Host "   请选择 [0-12]"
switch($sub.Trim()){
"1"{Invoke-FastProjectBackup}"2"{Invoke-PortKillerInteractive}"3"{[void](Update-GitHubHostsBoost)}"4"{Invoke-NetworkSpeedTest}
"5"{$ctx=Invoke-MirrorDetection -Config $Config;[void](Test-AllDownloadSourcesHealth -Config $Config -MirrorContext $ctx)}
"6"{$cap=Read-Host "   [1]导出 [2]恢复 [0]取消";if($cap.Trim() -eq "1"){[void](Export-LabUserProfile -RootDir $RootDir)}elseif($cap.Trim() -eq "2"){[void](Import-LabUserProfile -RootDir $RootDir)}}
"7"{Invoke-UsbShortcutVirusRescue}"8"{Start-LanQuickDropServer}"9"{Start-ProjectAutoSyncGuard}
"10"{[void](Export-LabLitePackage -RootDir $RootDir -Version $Config.meta.version)}
"11"{[void](Export-LabDiagnosticReport -Config $Config -RootDir $RootDir);[void](Export-LabLogPackage -RootDir $RootDir)}
"12"{[void](Test-LabOfflineCacheIntegrity -Config $Config -CacheDir $CacheDir -ComputeHash)}
"0"{return}default{Write-Host "   无效输入" -ForegroundColor Red}
}
if($sub.Trim() -ne "0"){Read-Host "   按 Enter 返回工具箱"|Out-Null}
}
}
function Show-InteractiveMenu{
while($true){
Show-LabBanner -Version $Config.meta.version -IsAdmin $IsAdmin -CacheDir $CacheDir
Write-Host "";Write-Host "   [1]全自动武装（确认后执行） [G]幽灵模式 [C]流氓清理 [D]开发环境 [R]系统修复中心"
Write-Host "   [2]体检 [3]网络优化 [4]软件安装 [5]系统/舒适度 [6]工具箱 [7]离线缓存 [8]清痕迹 [9]还原网络 [T]失败重试 [0]退出"
$choice=Read-Host "   请输入选项"
if([string]::IsNullOrWhiteSpace($choice)){continue}
switch($choice.Trim().ToUpperInvariant()){
"1"{if(Confirm-FullPipeline){Invoke-FullPipeline};Read-Host "   按 Enter 返回"|Out-Null}
"G"{if((Confirm-LabSelfDestruct -RootDir $RootDir -KeepLog $script:LabKeepGhostLog) -and (Confirm-FullPipeline)){Invoke-FullPipeline;$code=Get-LabExitCode;[void](Invoke-LabSelfDestruct -RootDir $RootDir -KeepLog $script:LabKeepGhostLog);exit $code}}
"C"{Reset-LabRunStats;[void](Invoke-BloatwarePurge -Config $Config);Show-LabSummary}
"D"{Reset-LabRunStats;Show-DevProfilesMenu -Config $Config -CacheDir $CacheDir -IsAdmin $IsAdmin}
"R"{Reset-LabRunStats;[void](Invoke-LabPreflight -Config $Config -RootDir $RootDir -CacheDir $CacheDir);[void](New-LabPreRunBackup -Config $Config -RootDir $RootDir);$ctx=Invoke-MirrorDetection -Config $Config;[void](Invoke-LabSystemRepairCenter -Config $Config -RootDir $RootDir -CacheDir $CacheDir -MirrorContext $ctx);[void](Export-LabDiagnosticReport -Config $Config -RootDir $RootDir);Show-LabSummary}
"2"{Reset-LabRunStats;[void](Show-LabMachineAudit -Config $Config)}
"3"{Reset-LabRunStats;[void](Invoke-LabPreflight -Config $Config -RootDir $RootDir -CacheDir $CacheDir);[void](New-LabPreRunBackup -Config $Config -RootDir $RootDir);[void](Invoke-MirrorDetection -Config $Config);[void](Invoke-LabNetworkCoreRepair -Config $Config -RootDir $RootDir);[void](Invoke-NetworkOptimization -Config $Config -RootDir $RootDir);[void](Update-GitHubHostsBoost);Show-LabSummary}
"4"{Reset-LabRunStats;$ctx=Invoke-MirrorDetection -Config $Config;Invoke-SoftwareInstallation -Config $Config -MirrorContext $ctx -CacheDir $CacheDir -RefreshCache:$RefreshCache;Show-LabSummary}
"5"{Reset-LabRunStats;[void](Invoke-SystemOptimization -Config $Config);[void](Invoke-ComfortOptimization -Config $Config);Show-LabSummary}
"6"{Show-ToolkitSubMenu}
"7"{Reset-LabRunStats;$ctx=Invoke-MirrorDetection -Config $Config;Invoke-SoftwareInstallation -Config $Config -MirrorContext $ctx -CacheDir $CacheDir -DownloadOnly -RefreshCache:$RefreshCache;Show-LabSummary}
"8"{Invoke-SafeSignOutCleanup}
"9"{[void](Restore-LabNetworkConfig -RootDir $RootDir)}
"T"{Show-LabRetryCenter -Config $Config -RootDir $RootDir -CacheDir $CacheDir -MirrorContext $script:PipelineMirrorContext}
"0"{return}default{Write-Host "   无效输入" -ForegroundColor Red}
}
}
}
Show-LabBanner -Version $Config.meta.version -IsAdmin $IsAdmin -CacheDir $CacheDir
$majorModes=@($Auto,$SelfDestruct,$PurgeBloatware,$DevProfile,$SwapMirrors,$UsbRescue,$ExportLiteZip,$DownloadOnly,$Audit,$CheckSources,$RestoreNetwork,$DryRun,$PreflightOnly,$ExportReport,$RetryCenter,$CheckCache,$SystemRepair|Where-Object{$_}).Count
if($majorModes -gt 1){Write-Host "  [X] 不能同时指定多个主模式，请只选择一个。" -ForegroundColor Red;exit 1}
if($ExportConfig){Reset-LabRunStats;$ok=Export-LabConfig -RootDir $RootDir -DestinationPath $ExportConfig;exit $(if($ok){0}else{2})}
if($ImportConfig){Reset-LabRunStats;$ok=Import-LabConfig -RootDir $RootDir -SourcePath $ImportConfig;exit $(if($ok){0}else{2})}
if($RestoreBackup){
Reset-LabRunStats
if(-not $Yes){$answer=Read-Host "  确认从 $RestoreBackup 恢复？输入 Y 确认";if($answer -notmatch '^[Yy](es)?$'){exit 0}}
[void](Restore-LabPreRunBackup -RootDir $RootDir -BackupDirectory $RestoreBackup -IncludeRegistry:$RestoreRegistry);Show-LabSummary;exit (Get-LabExitCode)
}
if($DryRun){Invoke-DryRunCheck;exit (Get-LabExitCode)}
if($PreflightOnly){Reset-LabRunStats;[void](Invoke-LabPreflight -Config $Config -RootDir $RootDir -CacheDir $CacheDir);[void](Export-LabDiagnosticReport -Config $Config -RootDir $RootDir);Show-LabSummary;exit (Get-LabExitCode)}
if($ExportReport){Reset-LabRunStats;[void](Invoke-LabPreflight -Config $Config -RootDir $RootDir -CacheDir $CacheDir);[void](Show-LabMachineAudit -Config $Config);[void](Export-LabDiagnosticReport -Config $Config -RootDir $RootDir);Show-LabSummary;exit (Get-LabExitCode)}
if($CheckCache){Reset-LabRunStats;[void](Test-LabOfflineCacheIntegrity -Config $Config -CacheDir $CacheDir -ComputeHash);[void](Export-LabDiagnosticReport -Config $Config -RootDir $RootDir);Show-LabSummary;exit (Get-LabExitCode)}
if($Audit){Reset-LabRunStats;[void](Show-LabMachineAudit -Config $Config);exit (Get-LabExitCode)}
if($CheckSources){Reset-LabRunStats;$ctx=Invoke-MirrorDetection -Config $Config;$allOk=Test-AllDownloadSourcesHealth -Config $Config -MirrorContext $ctx;exit $(if($allOk){0}else{2})}
if($RestoreNetwork){Reset-LabRunStats;[void](Restore-LabNetworkConfig -RootDir $RootDir);exit (Get-LabExitCode)}
if($SwapMirrors){Reset-LabRunStats;[void](Invoke-DevMirrorsAllInOne);Show-LabSummary;exit (Get-LabExitCode)}
if($UsbRescue){Reset-LabRunStats;Invoke-UsbShortcutVirusRescue;exit (Get-LabExitCode)}
if($ExportLiteZip){Reset-LabRunStats;$zip=Export-LabLitePackage -RootDir $RootDir -Version $Config.meta.version -NoPrompt:$Yes;exit $(if($zip){0}else{2})}
if($DevProfile){Reset-LabRunStats;Show-DevProfilesMenu -Config $Config -CacheDir $CacheDir -IsAdmin $IsAdmin;exit (Get-LabExitCode)}
if($DownloadOnly){Reset-LabRunStats;[void](Invoke-LabPreflight -Config $Config -RootDir $RootDir -CacheDir $CacheDir);$ctx=Invoke-MirrorDetection -Config $Config;if(-not $ctx){$ctx=Get-FallbackMirrorContext};Invoke-SoftwareInstallation -Config $Config -MirrorContext $ctx -CacheDir $CacheDir -DownloadOnly -RefreshCache:$RefreshCache;[void](Export-LabDiagnosticReport -Config $Config -RootDir $RootDir);Show-LabSummary;exit (Get-LabExitCode)}
if($PurgeBloatware){Reset-LabRunStats;[void](Invoke-LabPreflight -Config $Config -RootDir $RootDir -CacheDir $CacheDir);[void](New-LabPreRunBackup -Config $Config -RootDir $RootDir);if($Yes){[void](Invoke-BloatwarePurge -Config $Config -AutoConfirm -IncludeMedium:$IncludeMedium)}else{[void](Invoke-BloatwarePurge -Config $Config)};[void](Export-LabDiagnosticReport -Config $Config -RootDir $RootDir);Show-LabSummary;exit (Get-LabExitCode)}
if($SystemRepair){Reset-LabRunStats;[void](Invoke-LabPreflight -Config $Config -RootDir $RootDir -CacheDir $CacheDir);[void](New-LabPreRunBackup -Config $Config -RootDir $RootDir);$ctx=Invoke-MirrorDetection -Config $Config;[void](Invoke-LabSystemRepairCenter -Config $Config -RootDir $RootDir -CacheDir $CacheDir -MirrorContext $ctx -AutoSafe:$Yes -ConfirmHighRisk:$Yes);[void](Export-LabDiagnosticReport -Config $Config -RootDir $RootDir);Show-LabSummary;exit (Get-LabExitCode)}
if($RetryCenter){Reset-LabRunStats;Show-LabRetryCenter -Config $Config -RootDir $RootDir -CacheDir $CacheDir;exit (Get-LabExitCode)}
if($SelfDestruct){
if($Yes -or (Confirm-LabSelfDestruct -RootDir $RootDir -KeepLog $script:LabKeepGhostLog)){Invoke-FullPipeline -Confirmed:$Yes;$code=Get-LabExitCode;[void](Invoke-LabSelfDestruct -RootDir $RootDir -KeepLog $script:LabKeepGhostLog);exit $code}
Write-LabLog "已取消幽灵模式" "INFO";exit 0
}
if($Auto){Write-LabLog "全自动：默认仅清 HIGH，MEDIUM 需 -Yes/-IncludeMedium" "INFO";Invoke-FullPipeline -Confirmed:$Yes;exit (Get-LabExitCode)}
Show-InteractiveMenu
