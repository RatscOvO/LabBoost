# LabBoost v5.4.0 主控：默认本地 Web 控制台，-Cli 进入 TUI：先检查、克制清理、逐步隔离、安装后复查、失败可定位、可备份恢复。
# -DryRun 只检查（与任何写模式组合直接拒绝）；-Auto 打印破坏清单并确认（-Yes 只跳过该确认）；
# MEDIUM 需 -IncludeMedium，高风险修复需 -ConfirmHighRisk，环境清理需有选中目标或 -EnvironmentClean。
# 退出码：0 成功；2 部分失败/残留/只检查发现问题；1 致命错误。
[CmdletBinding()]
param(
    [switch]$Auto,[switch]$SelfDestruct,[switch]$PurgeBloatware,[switch]$DevProfile,
    [switch]$SwapMirrors,[switch]$UsbRescue,[switch]$ExportLiteZip,[switch]$DownloadOnly,
    [switch]$RefreshCache,[switch]$Audit,[switch]$CheckSources,[switch]$RestoreNetwork,
    [switch]$Yes,[switch]$SafeMode,[switch]$DryRun,[switch]$PreflightOnly,
    [switch]$ExportReport,[switch]$RetryCenter,[switch]$CheckCache,[switch]$SystemRepair,
    [switch]$KeepLog,[switch]$NoKeepLog,[switch]$NoPurge,[switch]$IncludeMedium,
    [switch]$SafeOptimize,[switch]$AppxInventory,[switch]$JunkCleanup,[switch]$ServicePlan,
    [switch]$ActivationStatus,[switch]$OfficialActivation,[switch]$ConfirmHighRisk,[switch]$EnvironmentClean,
    [string]$ExportOptProfile="",[string]$ImportOptProfile="",[string]$RestoreServiceBackup="",
    [string]$ExportConfig="",[string]$ImportConfig="",[string]$RestoreBackup="",[string]$RestoreActivationBackup="",
    [switch]$RestoreRegistry,[switch]$AllowContinueWithoutBackup,[switch]$IncludeSystemTemp,[switch]$Cli,[switch]$WebUI,
    [ValidateSet("","cpp","java","python","web","algo")][string]$CoursePreset="",
    [string]$RemovalKeys="",[string]$StoreApp="",[switch]$OpenPcl,
    [ValidateSet("","glass","night","lite","restore","clean")][string]$DesktopPlan=""
)
$ErrorActionPreference="Continue"
try{[Console]::InputEncoding=[Text.Encoding]::UTF8;[Console]::OutputEncoding=[Text.Encoding]::UTF8;$OutputEncoding=[Text.Encoding]::UTF8}catch{}
$RootDir=Split-Path -Parent $MyInvocation.MyCommand.Path
if([string]::IsNullOrWhiteSpace($RootDir)){$RootDir=(Get-Location).Path}
$PackageRoot=if((Split-Path -Leaf $RootDir) -ieq "app"){Split-Path -Parent $RootDir}else{$RootDir}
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
. (Join-Path $ModulesDir "SafeOptimize.ps1")
. (Join-Path $ModulesDir "Nearby.ps1")
. (Join-Path $ModulesDir "WebUI.ps1")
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
$script:LabSafeMode=[bool]$SafeMode
if($SafeMode){$Config.settings.allowAutoPurgeMedium=$false;$Config.settings.enableIfeoShieldInPipeline=$false;$IncludeMedium=$false;$EnvironmentClean=$false}
Initialize-LabLogger -RootDir $RootDir
if($env:LABBOOST_TASK_LIVE -eq "1"){
 $script:LabLiveFile=Join-Path (Join-Path $RootDir "logs") "web-live.log"
}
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
$script:LabPipelineStepIndex=0;$script:LabPipelineStepTotal=16
function Invoke-PipelineStep{
param([string]$Name,[scriptblock]$Action,[switch]$ReadOnly,[switch]$FailureWhenFalse)
$script:LabPipelineStepIndex++
Write-LabLog "[步骤 $script:LabPipelineStepIndex/$script:LabPipelineStepTotal] $Name" "STEP"
Write-LabProgressBar -Current $script:LabPipelineStepIndex -Total $script:LabPipelineStepTotal -Name $Name
return Invoke-LabStepSafely -Name $Name -Action $Action -ReadOnly:$ReadOnly -FailureWhenFalse:$FailureWhenFalse
}
function Invoke-PipelineSkip{
param([string]$Name,[string]$Reason)
$script:LabPipelineStepIndex++
Write-LabLog "[步骤 $script:LabPipelineStepIndex/$script:LabPipelineStepTotal] $Name" "STEP"
Write-LabProgressBar -Current $script:LabPipelineStepIndex -Total $script:LabPipelineStepTotal -Name $Name
return Add-LabStepResult -Name $Name -Status "Skipped" -Reason $Reason
}
function Invoke-FullPipeline{
Reset-LabRunStats
Register-LabExpectedSteps -Names @("运行前预检","运行前备份","流氓软件清理","镜像与下载源检测","校园网核心修复","网络优化","GitHub Hosts","软件与运行库安装","压缩包文件关联","机房系统修复中心","系统优化","舒适度优化","个人配置恢复","安全优化与授权状态只检查","诊断报告导出","机房体检")
# H3: -Yes 只确认流水线本身；MEDIUM 只认 -IncludeMedium，高风险只认 -ConfirmHighRisk。
$allowMedium=[bool]$IncludeMedium -and -not $SafeMode
[void](Invoke-PipelineStep -Name "运行前预检" -Action {Invoke-LabPreflight -Config $Config -RootDir $RootDir -CacheDir $CacheDir})
$backupOutput=Invoke-PipelineStep -Name "运行前备份" -Action {New-LabPreRunBackup -Config $Config -RootDir $RootDir -CreateRestorePoint:([bool]$Config.settings.createRestorePoint)}
$backupStatus=$null
foreach($candidateObject in @($backupOutput)){if($candidateObject -and $candidateObject.PSObject.Properties["Status"]){$backupStatus=[string]$candidateObject.Status}}
if($backupStatus -ne "Success" -and -not $AllowContinueWithoutBackup){
Write-LabLog "运行前备份未完全成功（$backupStatus），且未用 -AllowContinueWithoutBackup 明确接受风险（-Yes 不绕过备份闸门）：破坏性步骤 fail-closed 跳过，只做安全优化只检查、报告与体检" "ERROR"
if($Config.settings.enableSafeOptimizeCheckInPipeline){[void](Invoke-PipelineStep -Name "安全优化与授权状态只检查" -ReadOnly -Action {Invoke-LabSafeOptimizeCheck -Config $Config})}else{[void](Invoke-PipelineSkip -Name "安全优化与授权状态只检查" -Reason "配置 enableSafeOptimizeCheckInPipeline 已关闭")}
[void](Invoke-PipelineStep -Name "诊断报告导出" -ReadOnly -Action {Export-LabDiagnosticReport -Config $Config -RootDir $RootDir})
[void](Invoke-PipelineStep -Name "机房体检" -ReadOnly -Action {Show-LabMachineAudit -Config $Config})
Show-LabSummary
return
}
if($NoPurge -or -not $Config.settings.autoPurgeBloatwareInPipeline){
[void](Invoke-PipelineSkip -Name "流氓软件清理" -Reason "已通过参数或配置关闭")
}else{
[void](Invoke-PipelineStep -Name "流氓软件清理" -Action {Invoke-BloatwarePurge -Config $Config -AutoConfirm -IncludeMedium:$allowMedium -ConfirmHighRisk:$ConfirmHighRisk -EnvironmentClean:$EnvironmentClean})
}
$script:PipelineMirrorContext=Invoke-PipelineStep -Name "镜像与下载源检测" -Action {Invoke-MirrorDetection -Config $Config}
if(-not $script:PipelineMirrorContext){$script:PipelineMirrorContext=Get-FallbackMirrorContext;Write-LabLog "镜像检测失败，使用离线缓存与默认源继续" "WARN"}
[void](Invoke-PipelineStep -Name "校园网核心修复" -Action {Invoke-LabNetworkCoreRepair -Config $Config -RootDir $RootDir -ConfirmHighRisk:$ConfirmHighRisk})
[void](Invoke-PipelineStep -Name "网络优化" -Action {Invoke-NetworkOptimization -Config $Config -RootDir $RootDir})
if($Config.settings.enableGitHubHostsBoost){
[void](Invoke-PipelineStep -Name "GitHub Hosts" -FailureWhenFalse -Action {Update-GitHubHostsBoost})
}else{[void](Invoke-PipelineSkip -Name "GitHub Hosts" -Reason "配置已关闭")}
[void](Invoke-PipelineStep -Name "软件与运行库安装" -Action {
Invoke-SoftwareInstallation -Config $Config -MirrorContext $script:PipelineMirrorContext -CacheDir $CacheDir -RefreshCache:$RefreshCache
$failed=@($script:LabStats.ItemResults|Where-Object{$_.Category -eq "软件安装" -and $_.Status -in @("Failed","Partial")})
[PSCustomObject]@{Status=if($failed.Count -eq 0){"Success"}else{"Partial"};Reason="软件安装失败/部分成功 $($failed.Count) 项"}
})
[void](Invoke-PipelineStep -Name "压缩包文件关联" -Action {
if(Test-Path "C:\Program Files\7-Zip\7zFM.exe"){Repair-ArchiveFileAssociations;[PSCustomObject]@{Status="Success";Reason="已恢复 7-Zip 关联并逐项复查"}}
else{[PSCustomObject]@{Status="Skipped";Reason="未检测到 7-Zip"}}
})
if($Config.settings.enableSystemRepairInPipeline){
[void](Invoke-PipelineStep -Name "机房系统修复中心" -Action {Invoke-LabSystemRepairCenter -Config $Config -RootDir $RootDir -CacheDir $CacheDir -MirrorContext $script:PipelineMirrorContext -AutoSafe -ConfirmHighRisk:$ConfirmHighRisk})
}else{[void](Invoke-PipelineSkip -Name "机房系统修复中心" -Reason "配置已关闭")}
[void](Invoke-PipelineStep -Name "系统优化" -Action {Invoke-SystemOptimization -Config $Config})
[void](Invoke-PipelineStep -Name "舒适度优化" -Action {Invoke-ComfortOptimization -Config $Config})
[void](Invoke-PipelineStep -Name "个人配置恢复" -Action {
if(-not $Config.settings.autoImportLabProfile){[PSCustomObject]@{Status="Skipped";Reason="默认不自动导入 LabProfile.zip，避免覆盖个人配置；可在工具箱手动恢复"}}
elseif(Test-Path (Join-Path $RootDir "LabProfile.zip") -PathType Leaf){[void](Import-LabUserProfile -RootDir $RootDir -Quiet);[PSCustomObject]@{Status="Success";Reason="已按配置处理 LabProfile.zip"}}
else{[PSCustomObject]@{Status="Skipped";Reason="未找到 LabProfile.zip"}}
})
if($Config.settings.enableSafeOptimizeCheckInPipeline){
[void](Invoke-PipelineStep -Name "安全优化与授权状态只检查" -ReadOnly -Action {Invoke-LabSafeOptimizeCheck -Config $Config})
}else{[void](Invoke-PipelineSkip -Name "安全优化与授权状态只检查" -Reason "配置 enableSafeOptimizeCheckInPipeline 已关闭")}
[void](Invoke-PipelineStep -Name "诊断报告导出" -Action {Export-LabDiagnosticReport -Config $Config -RootDir $RootDir})
[void](Invoke-PipelineStep -Name "机房体检" -Action {Show-LabMachineAudit -Config $Config})
Show-LabSummary
}
function Invoke-DryRunCheck{
Reset-LabRunStats
Register-LabExpectedSteps -Names @("运行前预检","流氓软件只检查","镜像与下载源检测","离线缓存完整性检查","驱动健康检查","安全优化与授权状态只检查","机房体检","诊断报告导出")
Write-LabLog "DryRun 只检查：不改系统设置；仍会写日志/诊断报告并做镜像/校园网探测" "STEP"
[void](Invoke-LabStepSafely -Name "运行前预检" -ReadOnly -Action {Invoke-LabPreflight -Config $Config -RootDir $RootDir -CacheDir $CacheDir})
[void](Invoke-LabStepSafely -Name "流氓软件只检查" -ReadOnly -Action {Invoke-BloatwarePurge -Config $Config -ScanOnly})
$script:PipelineMirrorContext=Invoke-LabStepSafely -Name "镜像与下载源检测" -ReadOnly -Action {Invoke-MirrorDetection -Config $Config}
[void](Invoke-LabStepSafely -Name "离线缓存完整性检查" -ReadOnly -Action {Test-LabOfflineCacheIntegrity -Config $Config -CacheDir $CacheDir -ComputeHash})
[void](Invoke-LabStepSafely -Name "驱动健康检查" -ReadOnly -Action {Get-LabDriverRuntimeHealth -Config $Config -CacheDir $CacheDir -MirrorContext $script:PipelineMirrorContext})
if($Config.settings.enableSafeOptimizeCheckInPipeline){
[void](Invoke-LabStepSafely -Name "安全优化与授权状态只检查" -ReadOnly -Action {Invoke-LabSafeOptimizeCheck -Config $Config -SkipActivation:(-not [bool]$Config.settings.activationCheckInDryRun)})
}else{[void](Add-LabStepResult -Name "安全优化与授权状态只检查" -Status "Skipped" -Reason "配置 enableSafeOptimizeCheckInPipeline 已关闭")}
[void](Invoke-LabStepSafely -Name "机房体检" -ReadOnly -Action {Show-LabMachineAudit -Config $Config})
[void](Invoke-LabStepSafely -Name "诊断报告导出" -ReadOnly -Action {Export-LabDiagnosticReport -Config $Config -RootDir $RootDir})
Show-LabSummary
}
function Confirm-FullPipeline{
if($Yes){return $true}
Write-Host "";Write-Host "  即将执行全自动流水线，破坏/修改清单：" -ForegroundColor Yellow
Write-Host "  - 运行前备份（失败则破坏性步骤跳过；-Yes 不绕过，需另加 -AllowContinueWithoutBackup）" -ForegroundColor Gray
Write-Host "  - 流氓软件清理：HIGH 自动删；MEDIUM 仅 -IncludeMedium；环境残留清理仅在有选中目标或 -EnvironmentClean 时" -ForegroundColor Gray
Write-Host "  - 校园网修复、DNS/网络优化、GitHub Hosts 注入" -ForegroundColor Gray
Write-Host "  - 软件与运行库下载安装（签名/发布者/哈希校验后才执行）" -ForegroundColor Gray
Write-Host "  - 系统修复（高风险项仅 -ConfirmHighRisk）、系统优化、舒适度优化" -ForegroundColor Gray
Write-Host "  - 安全优化只检查（不自动卸载 Appx/改服务/清垃圾）、诊断报告、体检" -ForegroundColor Gray
$answer=Read-Host "  输入 Y 开始，直接回车取消";return ($answer -match '^[Yy](es)?$')
}
function Test-LabBackupGate{
param([string]$ActionName)
$bk=New-LabPreRunBackup -Config $Config -RootDir $RootDir
if($bk.Status -eq "Success"){return $true}
if($AllowContinueWithoutBackup){Write-LabLog "备份未完全成功（$($bk.Status)），已用 -AllowContinueWithoutBackup 明确接受风险，继续$ActionName" "WARN";return $true}
Write-Host "  [WARN] 运行前备份未完全成功（$($bk.Status)）：$($bk.Reason)" -ForegroundColor Yellow
$answer=Read-Host "  仍要继续$ActionName？输入 Y 继续，直接回车中止"
if($answer -match '^[Yy](es)?$'){return $true}
Write-LabLog "备份未完全成功，用户中止$ActionName" "WARN";return $false
}
function Show-ToolkitSubMenu{
while($true){
Show-LabBanner -Version $Config.meta.version -IsAdmin $IsAdmin -CacheDir $CacheDir
Write-Host "";Write-Host "   [1]代码打包 [2]查杀端口 [3]GitHub Hosts [4]网络测速 [5]下载源巡检 [6]配置胶囊"
Write-Host "   [7]U 盘急救 [8]局域网秒传 [9]代码热备份 [10]导出便携包 [11]报告+日志打包 [12]缓存检查 [13]下机交作业打包 [0]返回"
$sub=Read-Host "   请选择 [0-13]"
switch($sub.Trim()){
"1"{Invoke-FastProjectBackup}"2"{Invoke-PortKillerInteractive}"3"{[void](Update-GitHubHostsBoost)}"4"{Invoke-NetworkSpeedTest}
"5"{$ctx=Invoke-MirrorDetection -Config $Config;[void](Test-AllDownloadSourcesHealth -Config $Config -MirrorContext $ctx)}
"6"{$cap=Read-Host "   [1]导出 [2]恢复 [0]取消";if($cap.Trim() -eq "1"){[void](Export-LabUserProfile -RootDir $RootDir)}elseif($cap.Trim() -eq "2"){[void](Import-LabUserProfile -RootDir $RootDir)}}
"7"{Invoke-UsbShortcutVirusRescue}"8"{Start-LanQuickDropServer}"9"{Start-ProjectAutoSyncGuard}
"10"{[void](Export-LabLitePackage -RootDir $RootDir -Version $Config.meta.version)}
"11"{[void](Export-LabDiagnosticReport -Config $Config -RootDir $RootDir);[void](Export-LabLogPackage -RootDir $RootDir)}
"12"{[void](Test-LabOfflineCacheIntegrity -Config $Config -CacheDir $CacheDir -ComputeHash)}
"13"{[void](Invoke-LabHomeworkPackager)}
"0"{return}default{Write-Host "   无效输入" -ForegroundColor Red}
}
if($sub.Trim() -ne "0"){Read-Host "   按 Enter 返回工具箱"|Out-Null}
}
}
function Show-InteractiveMenu{
while($true){
Show-LabBanner -Version $Config.meta.version -IsAdmin $IsAdmin -CacheDir $CacheDir
Write-Host ""
Write-LabSectionBox -Title "常用入口" -Lines @("[W] 打开控制台 · 同学互传、应用与桌面","[P] 只检查捆绑软件，不执行卸载")
Write-LabSectionBox -Title "部署与体检" -Lines @("[1] 全自动武装（确认后执行）   [G] 幽灵模式（完成后自毁）","[2] 机房只读体检               [T] 失败项重试")
Write-LabSectionBox -Title "清理与修复" -Lines @("[C] 流氓软件清理               [R] 系统修复中心","[Z] 安全优化中心               [9] 还原网络")
Write-LabSectionBox -Title "软件与开发" -Lines @("[4] 软件与运行库               [D] 开发环境配置","[3] 网络与镜像优化             [7] 离线缓存下载","[5] 系统 / 舒适度优化")
Write-LabSectionBox -Title "实用工具" -Lines @("[6] 应急工具箱                 [8] 下机清痕迹","[0] 退出")
Write-Host "   提示: 首次使用建议先 -DryRun 只检查 | 报告输出目录: logs\" -ForegroundColor DarkGray
$choice=Read-Host "   请输入选项"
if([string]::IsNullOrWhiteSpace($choice)){continue}
switch($choice.Trim().ToUpperInvariant()){
"W"{[void](Start-LabWebUI -Config $Config -RootDir $RootDir -PackageRoot $PackageRoot -CacheDir $CacheDir -IsAdmin $IsAdmin -MainScriptPath $PSCommandPath)}
"P"{$list=@(Get-LabRemovalPreview -Config $Config); if($list.Count){$list|ForEach-Object{[PSCustomObject]$_}|Format-Table name,publisher,reason -AutoSize -Wrap|Out-Host}else{Write-Host "未发现匹配项"};Read-Host "   按 Enter 返回"|Out-Null}
"1"{if(Confirm-FullPipeline){Invoke-FullPipeline};Read-Host "   按 Enter 返回"|Out-Null}
"G"{if((Confirm-LabSelfDestruct -RootDir $PackageRoot -KeepLog $script:LabKeepGhostLog) -and (Confirm-FullPipeline)){Invoke-FullPipeline;$code=Get-LabExitCode;[void](Invoke-LabSelfDestruct -RootDir $PackageRoot -KeepLog $script:LabKeepGhostLog);exit $code}}
"C"{Reset-LabRunStats;if(Test-LabBackupGate -ActionName "流氓清理"){[void](Invoke-BloatwarePurge -Config $Config)};Show-LabSummary}
"D"{Reset-LabRunStats;Show-DevProfilesMenu -Config $Config -CacheDir $CacheDir -IsAdmin $IsAdmin}
"R"{Reset-LabRunStats;[void](Invoke-LabPreflight -Config $Config -RootDir $RootDir -CacheDir $CacheDir);if(Test-LabBackupGate -ActionName "系统修复"){$ctx=Invoke-MirrorDetection -Config $Config;[void](Invoke-LabSystemRepairCenter -Config $Config -RootDir $RootDir -CacheDir $CacheDir -MirrorContext $ctx)};[void](Export-LabDiagnosticReport -Config $Config -RootDir $RootDir);Show-LabSummary}
"2"{Reset-LabRunStats;[void](Show-LabMachineAudit -Config $Config)}
"3"{Reset-LabRunStats;[void](Invoke-LabPreflight -Config $Config -RootDir $RootDir -CacheDir $CacheDir);if(Test-LabBackupGate -ActionName "网络优化"){[void](Invoke-MirrorDetection -Config $Config);[void](Invoke-LabNetworkCoreRepair -Config $Config -RootDir $RootDir);[void](Invoke-NetworkOptimization -Config $Config -RootDir $RootDir);[void](Update-GitHubHostsBoost)};Show-LabSummary}
"4"{Reset-LabRunStats;$ctx=Invoke-MirrorDetection -Config $Config;Invoke-SoftwareInstallation -Config $Config -MirrorContext $ctx -CacheDir $CacheDir -RefreshCache:$RefreshCache;Show-LabSummary}
"5"{Reset-LabRunStats;[void](Invoke-SystemOptimization -Config $Config);[void](Invoke-ComfortOptimization -Config $Config);Show-LabSummary}
"6"{Show-ToolkitSubMenu}
"7"{Reset-LabRunStats;$ctx=Invoke-MirrorDetection -Config $Config;Invoke-SoftwareInstallation -Config $Config -MirrorContext $ctx -CacheDir $CacheDir -DownloadOnly -RefreshCache:$RefreshCache;Show-LabSummary}
"8"{Invoke-SafeSignOutCleanup}
"9"{[void](Restore-LabNetworkConfig -RootDir $RootDir)}
"Z"{Reset-LabRunStats;Show-LabSafeOptimizeMenu -Config $Config -RootDir $RootDir;Show-LabSummary}
"T"{Show-LabRetryCenter -Config $Config -RootDir $RootDir -CacheDir $CacheDir -MirrorContext $script:PipelineMirrorContext}
"0"{return}default{Write-Host "   无效输入" -ForegroundColor Red}
}
}
}
if($Cli -or $Auto -or $SelfDestruct){Show-LabBanner -Version $Config.meta.version -IsAdmin $IsAdmin -CacheDir $CacheDir}
$stringModes=@($StoreApp,$DesktopPlan,$ExportConfig,$ImportConfig,$RestoreBackup,$ExportOptProfile,$ImportOptProfile,$RestoreServiceBackup,$RestoreActivationBackup|Where-Object{-not [string]::IsNullOrWhiteSpace($_)}).Count
$majorModes=@($WebUI,$Auto,$SelfDestruct,$PurgeBloatware,$DevProfile,$SwapMirrors,$UsbRescue,$ExportLiteZip,$DownloadOnly,$Audit,$CheckSources,$RestoreNetwork,$DryRun,$PreflightOnly,$ExportReport,$RetryCenter,$CheckCache,$SystemRepair,$SafeOptimize,$AppxInventory,$JunkCleanup,$ServicePlan,$ActivationStatus,$OfficialActivation|Where-Object{$_}).Count + $stringModes + $(if($CoursePreset){1}else{0})
if($majorModes -gt 1){Write-Host "  [X] 不能同时指定多个主模式，请只选择一个。" -ForegroundColor Red;exit 1}
# H1: DryRun 全局闸门，置于所有写操作之前；与写模式/字符串参数组合直接拒绝。
if($Cli -and $majorModes -gt 0){Write-Host "  [X] -Cli 不能与主模式同时指定。" -ForegroundColor Red;exit 1}
if($DryRun -and ($stringModes -gt 0 -or $RestoreRegistry -or $IncludeMedium -or $ConfirmHighRisk -or $EnvironmentClean -or $RefreshCache -or $AllowContinueWithoutBackup -or $IncludeSystemTemp)){
Write-Host "  [X] -DryRun 只检查，不能与导出/导入/恢复/MEDIUM/高风险/环境清理/刷新缓存组合。" -ForegroundColor Red;exit 1
}
if($PSBoundParameters.ContainsKey("RemovalKeys") -and ($DesktopPlan -ne "clean" -or $RemovalKeys -cnotmatch '\A[A-F0-9]{32}(?:_[A-F0-9]{32}){0,63}\z')){throw "无效的清理选择"}
if($OpenPcl -and $StoreApp -ne "pcl"){Write-Host "启动选项仅限 PCL2";exit 1}
if($StoreApp -or $DesktopPlan){
    if(-not $Yes){Write-Host "请从 Web 确认，或明确指定 -Yes";exit 1}
    try{
        if($StoreApp){Invoke-LabAppInstall -Id $StoreApp -CacheDir $CacheDir -Launch:$OpenPcl}
        elseif($DesktopPlan -eq "clean"){Invoke-LabQuickRemoval -Config $Config -RootDir $RootDir -RemovalKeys $RemovalKeys}
        else{Set-LabDesktopStyle -Style $DesktopPlan}
        exit 0
    }catch{Write-LabLog $_.Exception.Message "ERROR";exit 2}
}
if($ExportConfig){Reset-LabRunStats;$ok=Export-LabConfig -RootDir $RootDir -DestinationPath $ExportConfig -Confirmed:$Yes;exit $(if($ok){0}else{2})}
if($ImportConfig){Reset-LabRunStats;$ok=Import-LabConfig -RootDir $RootDir -SourcePath $ImportConfig -Confirmed:$Yes;exit $(if($ok){0}else{2})}
if($RestoreBackup){
Reset-LabRunStats
if(-not $Yes){$answer=Read-Host "  确认从 $RestoreBackup 恢复？输入 Y 确认";if($answer -notmatch '^[Yy](es)?$'){exit 0}}
[void](Restore-LabPreRunBackup -RootDir $RootDir -BackupDirectory $RestoreBackup -IncludeRegistry:$RestoreRegistry -Confirmed:$Yes);Show-LabSummary;exit (Get-LabExitCode)
}
if($ExportOptProfile){Reset-LabRunStats;$ok=Export-LabOptimizationProfile -Path $ExportOptProfile -Confirmed:$Yes;exit $(if($ok){0}else{2})}
if($ImportOptProfile){
Reset-LabRunStats
try{$ids=@(Import-LabOptimizationProfile -Path $ImportOptProfile)}catch{Write-LabLog $_.Exception.Message "ERROR";exit 2}
try{$profileDir=Join-Path $RootDir "logs";if(-not(Test-Path -LiteralPath $profileDir)){New-Item -ItemType Directory -Path $profileDir -Force|Out-Null};[ordered]@{importedAt=(Get-Date -Format "yyyy-MM-dd HH:mm:ss");selectedIds=$ids}|ConvertTo-Json|Out-File -LiteralPath (Join-Path $profileDir "imported-opt-profile.json") -Encoding UTF8}catch{Write-LabLog "导入选择保存失败：$($_.Exception.Message)" "WARN"}
foreach($id in $ids){
switch($id){
"appx-inventory"{[void](Get-LabAppxInventory)}
"service-plan"{[void](Get-LabServiceOptimizationPlan)}
"activation-status"{[void](Get-LabActivationStatus)}
"junk-temp"{$a=Read-Host "  [黄] 执行垃圾清理？输入 Y 确认";if($a -match '^[Yy]'){[void](Invoke-LabJunkCleanup -Config $Config -Confirmed)}else{Write-LabLog "已跳过黄项 junk-temp" "INFO"}}
"appx-cleanup"{$a=Read-Host "  [黄] 执行 Appx 候选卸载？输入 Y 确认";if($a -match '^[Yy]'){[void](Invoke-LabAppxCleanup -Confirmed)}else{Write-LabLog "已跳过黄项 appx-cleanup" "INFO"}}
"service-apply"{$a=Read-Host "  [黄] 执行服务改为手动？输入 Y 确认";if($a -match '^[Yy]'){[void](Invoke-LabServiceOptimization -RootDir $RootDir -Confirmed)}else{Write-LabLog "已跳过黄项 service-apply" "INFO"}}
"official-activation"{$a=Read-Host "  [黄] 进入正规激活入口？输入 Y 确认";if($a -match '^[Yy]'){[void](Invoke-LabOfficialActivation -RootDir $RootDir)}else{Write-LabLog "已跳过黄项 official-activation" "INFO"}}
default{Write-LabLog "优化项 $id 已记录选择，无自动执行动作" "INFO"}
}
}
Show-LabSummary;exit (Get-LabExitCode)
}
if($RestoreActivationBackup){Reset-LabRunStats;try{[void](Restore-LabActivationBackup -BackupPath $RestoreActivationBackup)}catch{Write-LabLog $_.Exception.Message "ERROR"};Show-LabSummary;exit (Get-LabExitCode)}
if($RestoreServiceBackup){Reset-LabRunStats;[void](Restore-LabServiceOptimization -BackupPath $RestoreServiceBackup -Confirmed:$Yes);Show-LabSummary;exit (Get-LabExitCode)}
if($SafeOptimize){Reset-LabRunStats;[void](Invoke-LabSafeOptimizeCheck -Config $Config);[void](Export-LabDiagnosticReport -Config $Config -RootDir $RootDir);Show-LabSummary;exit (Get-LabExitCode)}
if($AppxInventory){Reset-LabRunStats;[void](Get-LabAppxInventory);Show-LabSummary;exit (Get-LabExitCode)}
if($JunkCleanup){Reset-LabRunStats;[void](Invoke-LabJunkCleanup -Config $Config -Confirmed:$Yes -NonInteractive:$Yes -IncludeSystemTemp:$IncludeSystemTemp);Show-LabSummary;exit (Get-LabExitCode)}
if($ServicePlan){Reset-LabRunStats;[void](Get-LabServiceOptimizationPlan);Show-LabSummary;exit (Get-LabExitCode)}
if($ActivationStatus){Reset-LabRunStats;[void](Get-LabActivationStatus);Show-LabSummary;exit (Get-LabExitCode)}
if($OfficialActivation){Reset-LabRunStats;[void](Invoke-LabOfficialActivation -RootDir $RootDir);Show-LabSummary;exit (Get-LabExitCode)}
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
if($CoursePreset){Reset-LabRunStats;try{$ctx=Invoke-MirrorDetection -Config $Config}catch{$ctx=$null};if(-not $ctx){$ctx=Get-FallbackMirrorContext;Write-LabLog "镜像检测失败，使用离线缓存与默认源继续" "WARN"};[void](Invoke-LabCoursePreset -Preset $CoursePreset -Config $Config -CacheDir $CacheDir -MirrorContext $ctx -Confirmed:$Yes);Show-LabSummary;exit (Get-LabExitCode)}
if($DevProfile){Reset-LabRunStats;Show-DevProfilesMenu -Config $Config -CacheDir $CacheDir -IsAdmin $IsAdmin;exit (Get-LabExitCode)}
if($DownloadOnly){Reset-LabRunStats;[void](Invoke-LabPreflight -Config $Config -RootDir $RootDir -CacheDir $CacheDir);$ctx=Invoke-MirrorDetection -Config $Config;if(-not $ctx){$ctx=Get-FallbackMirrorContext};Invoke-SoftwareInstallation -Config $Config -MirrorContext $ctx -CacheDir $CacheDir -DownloadOnly -RefreshCache:$RefreshCache;[void](Export-LabDiagnosticReport -Config $Config -RootDir $RootDir);Show-LabSummary;exit (Get-LabExitCode)}
if($PurgeBloatware){Reset-LabRunStats;[void](Invoke-LabPreflight -Config $Config -RootDir $RootDir -CacheDir $CacheDir);$bk=New-LabPreRunBackup -Config $Config -RootDir $RootDir;if($bk.Status -ne "Success" -and -not $AllowContinueWithoutBackup){Write-LabLog "备份未完全成功且未用 -AllowContinueWithoutBackup 接受风险（-Yes 不绕过），已中止清理" "ERROR";[void](Export-LabDiagnosticReport -Config $Config -RootDir $RootDir);Show-LabSummary;exit 2};if($Yes){[void](Invoke-BloatwarePurge -Config $Config -AutoConfirm -IncludeMedium:$IncludeMedium -ConfirmHighRisk:$ConfirmHighRisk -EnvironmentClean:$EnvironmentClean)}else{[void](Invoke-BloatwarePurge -Config $Config -ConfirmHighRisk:$ConfirmHighRisk -EnvironmentClean:$EnvironmentClean)};[void](Export-LabDiagnosticReport -Config $Config -RootDir $RootDir);Show-LabSummary;exit (Get-LabExitCode)}
if($SystemRepair){Reset-LabRunStats;[void](Invoke-LabPreflight -Config $Config -RootDir $RootDir -CacheDir $CacheDir);$bk=New-LabPreRunBackup -Config $Config -RootDir $RootDir;if($bk.Status -ne "Success" -and -not $AllowContinueWithoutBackup){Write-LabLog "备份未完全成功且未用 -AllowContinueWithoutBackup 接受风险（-Yes 不绕过），已中止系统修复" "ERROR";[void](Export-LabDiagnosticReport -Config $Config -RootDir $RootDir);Show-LabSummary;exit 2};$ctx=Invoke-MirrorDetection -Config $Config;[void](Invoke-LabSystemRepairCenter -Config $Config -RootDir $RootDir -CacheDir $CacheDir -MirrorContext $ctx -AutoSafe:$Yes -ConfirmHighRisk:$ConfirmHighRisk);[void](Export-LabDiagnosticReport -Config $Config -RootDir $RootDir);Show-LabSummary;exit (Get-LabExitCode)}
if($RetryCenter){Reset-LabRunStats;Show-LabRetryCenter -Config $Config -RootDir $RootDir -CacheDir $CacheDir;exit (Get-LabExitCode)}
if($SelfDestruct){
if($Yes -or ((Confirm-LabSelfDestruct -RootDir $PackageRoot -KeepLog $script:LabKeepGhostLog) -and (Confirm-FullPipeline))){Invoke-FullPipeline;$code=Get-LabExitCode;[void](Invoke-LabSelfDestruct -RootDir $PackageRoot -KeepLog $script:LabKeepGhostLog);exit $code}
Write-LabLog "已取消幽灵模式" "INFO";exit 0
}
if($Auto){
if(-not (Confirm-FullPipeline)){Write-LabLog "已取消全自动流水线" "INFO";exit 0}
Write-LabLog "全自动：默认仅清 HIGH；MEDIUM 需 -IncludeMedium，高风险需 -ConfirmHighRisk" "INFO";Invoke-FullPipeline;exit (Get-LabExitCode)}
if($WebUI -or (-not $Cli -and $majorModes -eq 0)){Reset-LabRunStats;[void](Start-LabWebUI -Config $Config -RootDir $RootDir -PackageRoot $PackageRoot -CacheDir $CacheDir -IsAdmin $IsAdmin -MainScriptPath $MyInvocation.MyCommand.Path);exit (Get-LabExitCode)}
Show-InteractiveMenu
