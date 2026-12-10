# LabBoost 静态测试：在 Windows PowerShell 5.1/7 中解析全部脚本并检查必需文件。
[CmdletBinding()]
param([string]$RootDir = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = "Stop"
$required = @(
    "LabBoost.ps1", "Build-Portable.ps1", "config.json", "README.md", "CHANGELOG.md",
    "一键启动-机房武装神器.bat", "全自动一键运行.bat", "幽灵模式-装完自动销毁.bat", "一键导出最简便携包.bat",
    "modules\Core.ps1", "modules\Reliability.ps1", "modules\MirrorDetect.ps1", "modules\NetworkOpt.ps1",
    "modules\SoftwareInstaller.ps1", "modules\Diagnostics.ps1", "modules\SystemOpt.ps1", "modules\ComfortOpt.ps1",
    "modules\LabToolkit.ps1", "modules\BloatwarePurge.ps1", "modules\DevProfiles.ps1", "modules\SystemRepair.ps1", "modules\SafeOptimize.ps1"
)
$missing = @($required | Where-Object { -not (Test-Path (Join-Path $RootDir $_) -PathType Leaf) })
if ($missing.Count -gt 0) { throw "缺少必需文件：$($missing -join '、')" }
$config = Get-Content -LiteralPath (Join-Path $RootDir "config.json") -Raw -Encoding UTF8 | ConvertFrom-Json
if ($config.meta.version -ne "4.4.0") { throw "config.json 版本不是 4.4.0" }
$parseErrors = [System.Collections.Generic.List[string]]::new()
foreach ($file in @(Get-ChildItem -LiteralPath $RootDir -Recurse -Filter "*.ps1" -File)) {
    $tokens = $null; $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$errors)
    foreach ($err in @($errors)) { $parseErrors.Add("$($file.FullName):$($err.Extent.StartLineNumber) $($err.Message)") }
}
if ($parseErrors.Count -gt 0) { throw ("PowerShell 语法错误：`n" + ($parseErrors -join "`n")) }
$main = Get-Content -LiteralPath (Join-Path $RootDir "LabBoost.ps1") -Raw -Encoding UTF8
foreach ($needle in @("LABBOOST_MODULES_LOAD_START", "LABBOOST_CONFIG_LOAD_START", "-DryRun", "Invoke-LabStepSafely", "Get-LabExitCode", "-ConfirmHighRisk", "-EnvironmentClean", "DryRun 只检查，不能与", "Invoke-LabSafeOptimizeCheck", "-AllowContinueWithoutBackup", "-IncludeSystemTemp", "Test-LabBackupGate", "-CoursePreset", "Invoke-LabHomeworkPackager", "Write-LabProgressBar")) {
    if (-not $main.Contains($needle)) { throw "主脚本缺少关键标记：$needle" }
}
Write-Host "LabBoost 静态测试通过：必需文件齐全，config.json 合法，全部 PowerShell 脚本可解析。"
exit 0
