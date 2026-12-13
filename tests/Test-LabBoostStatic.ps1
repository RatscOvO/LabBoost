# LabBoost 静态测试：在 Windows PowerShell 5.1/7 中解析全部脚本并检查必需文件与关键标记。
[CmdletBinding()]
param([string]$RootDir = "")
$ErrorActionPreference = "Stop"
if ([string]::IsNullOrWhiteSpace($RootDir)) {
    $scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
    $RootDir = Split-Path -Parent $scriptDir
}
$required = @(
    "启动-LabBoost.bat", "README.md", "LICENSE", "docs\CHANGELOG.md", "tools\Build-Portable.ps1",
    "shortcuts\全自动一键运行.bat", "shortcuts\幽灵模式-装完自动销毁.bat", "shortcuts\一键导出最简便携包.bat",
    "app\LabBoost.ps1", "app\config.json", "app\web\index.html",
    "app\modules\Core.ps1", "app\modules\Reliability.ps1", "app\modules\MirrorDetect.ps1", "app\modules\NetworkOpt.ps1",
    "app\modules\SoftwareInstaller.ps1", "app\modules\Diagnostics.ps1", "app\modules\SystemOpt.ps1", "app\modules\ComfortOpt.ps1",
    "app\modules\LabToolkit.ps1", "app\modules\BloatwarePurge.ps1", "app\modules\DevProfiles.ps1", "app\modules\SystemRepair.ps1", "app\modules\SafeOptimize.ps1", "app\modules\Nearby.ps1", "app\modules\WebUI.ps1",
    "tests\Test-LabBoostStatic.ps1", "tests\static_validation.py", "tests\Test-LabBoostUnit.ps1"
)
$missing = @($required | Where-Object { -not (Test-Path (Join-Path $RootDir $_) -PathType Leaf) })
if ($missing.Count -gt 0) { throw "缺少必需文件：$($missing -join '、')" }
$config = Get-Content -LiteralPath (Join-Path $RootDir "app\config.json") -Raw -Encoding UTF8 | ConvertFrom-Json
if ($config.meta.version -ne "5.4.0") { throw "config.json 版本不是 5.4.0（实际：$($config.meta.version)）" }
$parseErrors = [System.Collections.Generic.List[string]]::new()
foreach ($file in @(Get-ChildItem -LiteralPath $RootDir -Recurse -Filter "*.ps1" -File)) {
    $tokens = $null; $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$errors)
    foreach ($err in @($errors)) { $parseErrors.Add("$($file.FullName):$($err.Extent.StartLineNumber) $($err.Message)") }
}
if ($parseErrors.Count -gt 0) { throw ("PowerShell 语法错误：`n" + ($parseErrors -join "`n")) }

function Assert-LabMainMarkers {
    param([string]$Text, [string[]]$Markers)
    foreach ($needle in $Markers) {
        if ([string]::IsNullOrEmpty($needle)) { throw "内部错误：存在空标记项" }
        if (-not $Text.Contains($needle)) { throw "主脚本缺少关键标记：$needle" }
    }
}

# 全部使用单引号字面量，防止 $CoursePreset / $Cli 在双引号中被展开为空串导致假通过！
$mainMarkers = @(
    'LABBOOST_MODULES_LOAD_START', 'LABBOOST_CONFIG_LOAD_START', '-DryRun', 'Invoke-LabStepSafely',
    'Get-LabExitCode', '-ConfirmHighRisk', '-EnvironmentClean', 'DryRun 只检查，不能与',
    'Invoke-LabSafeOptimizeCheck', '-AllowContinueWithoutBackup', '-IncludeSystemTemp',
    'Test-LabBackupGate', '$CoursePreset', 'Invoke-LabHomeworkPackager', 'Write-LabProgressBar',
    'Invoke-PipelineSkip', 'Start-LabWebUI', '$Cli'
)
$main = Get-Content -LiteralPath (Join-Path $RootDir "app\LabBoost.ps1") -Raw -Encoding UTF8
Assert-LabMainMarkers -Text $main -Markers $mainMarkers

# 缺失标记反例自检：确认删掉 $CoursePreset 或 $Cli 时校验器确实会报错拒绝
foreach ($negMarker in @('$CoursePreset', '$Cli')) {
    $broken = $main.Replace($negMarker, "")
    $caught = $false
    try { Assert-LabMainMarkers -Text $broken -Markers $mainMarkers } catch { $caught = $true }
    if (-not $caught) { throw "静态测试反例自检失败：缺少 $negMarker 时未触发报错" }
}

Write-Host "LabBoost 静态测试通过：必需文件齐全，config.json 合法，全部 PowerShell 脚本可解析，字面量标记与反例自检通过。"
exit 0
