# LabBoost v5.2.2 单文件便携包构建器（tools/ 下，默认包根为上级目录）：合并模块并明文内嵌 HTML/config.json，避免 Base64 触发杀软混淆误报。
[CmdletBinding()]
param(
    [string]$RootDir = "",
    [string]$OutputPath = ""
)
$ErrorActionPreference = "Stop"
if ([string]::IsNullOrWhiteSpace($RootDir)) { $RootDir = if ($PSScriptRoot) { Split-Path -Parent $PSScriptRoot } else { (Get-Location).Path } }
if ([string]::IsNullOrWhiteSpace($OutputPath)) {
    $OutputPath = Join-Path (Join-Path $RootDir "dist") "LabBoost-AllInOne.ps1"
}
$mainPath = Join-Path $RootDir "app\LabBoost.ps1"
$configPath = Join-Path $RootDir "app\config.json"
$modules = @("Core.ps1","Reliability.ps1","MirrorDetect.ps1","NetworkOpt.ps1","SoftwareInstaller.ps1","Diagnostics.ps1","SystemOpt.ps1","ComfortOpt.ps1","LabToolkit.ps1","BloatwarePurge.ps1","DevProfiles.ps1","SystemRepair.ps1","SafeOptimize.ps1","Nearby.ps1","WebUI.ps1")
foreach ($required in @($mainPath, $configPath) + @($modules | ForEach-Object { Join-Path (Join-Path $RootDir "app\modules") $_ })) {
    if (-not (Test-Path $required -PathType Leaf)) { throw "缺少必需文件：$required" }
}
$main = Get-Content -LiteralPath $mainPath -Raw -Encoding UTF8
$moduleStart = "# === LABBOOST_MODULES_LOAD_START ==="
$moduleEnd = "# === LABBOOST_MODULES_LOAD_END ==="
$configStart = "# === LABBOOST_CONFIG_LOAD_START ==="
$configEnd = "# === LABBOOST_CONFIG_LOAD_END ==="
foreach ($marker in @($moduleStart, $moduleEnd, $configStart, $configEnd)) {
    if (-not $main.Contains($marker)) { throw "主脚本缺少构建标记：$marker" }
}
$moduleText = [System.Collections.Generic.List[string]]::new()
foreach ($module in $modules) {
    $moduleText.Add("# ----- modules/$module -----")
    $moduleText.Add((Get-Content -LiteralPath (Join-Path (Join-Path $RootDir "app\modules") $module) -Raw -Encoding UTF8))
}
$pattern = "(?s)" + [regex]::Escape($moduleStart) + ".*?" + [regex]::Escape($moduleEnd)
$moduleReplacement = $moduleText -join "`r`n"
$main = [regex]::Replace($main, $pattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($match) $moduleReplacement }, 1)
$webHtmlPath = Join-Path $RootDir "app\web\index.html"
if (-not (Test-Path $webHtmlPath -PathType Leaf)) { throw "缺少必需文件：$webHtmlPath" }
$webHtmlText = [System.IO.File]::ReadAllText($webHtmlPath, [System.Text.Encoding]::UTF8)
$configJson = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8
$null = $configJson | ConvertFrom-Json
# 使用原生明文单引号 Here-String 内嵌 HTML 与配置（比 Base64 更透明且显著降低安全软件误报）
$sq = [string][char]39
$hsOpen = "@" + $sq
$hsClose = $sq + "@"
if ($webHtmlText -match ("(?m)^" + $hsClose)) { throw "index.html 包含不支持的行首单引号 Here-String 结束序列，无法安全明文内嵌" }
if ($configJson -match ("(?m)^" + $hsClose)) { throw "config.json 包含不支持的行首单引号 Here-String 结束序列，无法安全明文内嵌" }
$configBlock = @(
    "`$script:LabWebHtmlText = $hsOpen",
    $webHtmlText,
    $hsClose,
    "try {",
    "    `$embeddedConfigJson = $hsOpen",
    $configJson,
    $hsClose,
    "    `$Config = `$embeddedConfigJson | ConvertFrom-Json",
    "    `$check = Test-LabConfigObject -Candidate `$Config",
    '    if (-not $check.Valid) { throw ("内嵌配置校验失败：" + ($check.Errors -join "；")) }',
    "} catch {",
    '    Write-Host "  [X] $($_.Exception.Message)" -ForegroundColor Red',
    "    exit 1",
    "}"
) -join "`r`n"
$pattern = "(?s)" + [regex]::Escape($configStart) + ".*?" + [regex]::Escape($configEnd)
$main = [regex]::Replace($main, $pattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($match) $configBlock }, 1)
$outputDir = Split-Path $OutputPath -Parent
if ($outputDir -and -not (Test-Path $outputDir)) { New-Item -ItemType Directory -Path $outputDir -Force | Out-Null }
$utf8Bom = New-Object System.Text.UTF8Encoding($true)
[System.IO.File]::WriteAllText($OutputPath, $main.Replace("`n", "`r`n").Replace("`r`r`n", "`r`n"), $utf8Bom)
Write-Host "单文件便携版已生成：$OutputPath"
Write-Host "日志与缓存将生成在单文件脚本所在目录。建议先运行 -DryRun 只检查。"
