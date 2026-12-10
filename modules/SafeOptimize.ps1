# ==============================================================================
# LabBoost SafeOptimize Module v4.3
# 灵感来源：ZyperWin++ 的优化项说明、框选检查、配置导入导出、Appx 管理、
# 垃圾清理进度等功能思路（https://github.com/ZyperWave/ZyperWinOptimize）。
# 该仓库未发现 LICENSE 文件，本模块未复制其代码，全部为 PowerShell 5.1 自行实现。
# 明确排除：破解/第三方激活、禁用 Defender、强力卸载 Edge、Office 强力卸载。
# 激活仅提供状态检测，以及用户自备合法授权/学校正版 KMS 的手动正规入口；
# 不内置任何密钥，不预置或连接任何第三方激活服务器。
# ==============================================================================

function Confirm-LabRiskAction {
    param([string]$Message, [switch]$Confirmed)
    if ($script:LabDryRun) {
        Write-LabLog "DryRun 只检查：已跳过修改操作（$Message）" "WARN"
        return $false
    }
    if ($Confirmed) { return $true }
    $answer = Read-Host "  $Message 输入 Y 确认，直接回车取消"
    return ($answer -match '^[Yy](es)?$')
}

function Get-LabOptimizationCatalog {
    @(
        [PSCustomObject]@{ Id="junk-temp"; Name="临时文件与缓存清理"; Category="垃圾清理"; Risk="黄"; Default=$false; Reversible="不可恢复（仅删过期临时文件）"; Description="清理用户/系统 Temp、崩溃转储与应用缓存，先估算大小并显示进度，跳过占用文件。" }
        [PSCustomObject]@{ Id="appx-inventory"; Name="Appx 应用清单"; Category="Appx 管理"; Risk="绿"; Default=$true; Reversible="只读"; Description="列出当前用户 Appx，标记常见消费类候选与受保护组件，默认不卸载。" }
        [PSCustomObject]@{ Id="appx-cleanup"; Name="Appx 候选卸载"; Category="Appx 管理"; Risk="黄"; Default=$false; Reversible="不删预置包；部分应用未必能在 Microsoft Store 重装，卸载前请确认"; Description="仅卸载清单中明确列出的消费类应用；Store、运行库、Edge、教学相关组件受保护，需确认。" }
        [PSCustomObject]@{ Id="service-plan"; Name="服务项优化清单"; Category="服务优化"; Risk="绿"; Default=$true; Reversible="只读"; Description="展示遥测、零售演示、Xbox 等服务的当前状态与建议，不直接修改。" }
        [PSCustomObject]@{ Id="service-apply"; Name="服务项改为手动"; Category="服务优化"; Risk="黄"; Default=$false; Reversible="可按备份 JSON 还原启动类型"; Description="仅把清单内非关键服务改为手动启动，修改前备份原启动类型，需确认；不碰 Defender、更新、打印、校园网相关服务。" }
        [PSCustomObject]@{ Id="profile-export"; Name="优化配置导入导出"; Category="配置"; Risk="黄"; Default=$false; Reversible="只保存选择，不含密钥；覆盖已有文件需确认"; Description="导出/导入优化项选择，便于同机房多台机器复用同一套保守配置。" }
        [PSCustomObject]@{ Id="activation-status"; Name="Windows/Office 激活与安装状态检测"; Category="授权状态"; Risk="绿"; Default=$true; Reversible="只读"; Description="读取 Windows 授权状态、Office 安装与授权状态；只显示末五位，不读取或保存完整密钥。" }
        [PSCustomObject]@{ Id="official-activation"; Name="自备合法授权正规激活入口"; Category="授权状态"; Risk="黄"; Default=$false; Reversible="以微软/学校授权规则为准"; Description="用户手动输入自备合法密钥，或学校官方 KMS 主机名；不内置密钥、不预置第三方服务器，需明确确认授权来源。" }
        [PSCustomObject]@{ Id="excluded-defender"; Name="禁用 Defender（已排除）"; Category="已排除"; Risk="红"; Default=$false; Reversible="不提供"; Description="机房机器不应关闭防护，本工具不提供此功能。" }
        [PSCustomObject]@{ Id="excluded-edge"; Name="强力卸载 Edge（已排除）"; Category="已排除"; Risk="红"; Default=$false; Reversible="不提供"; Description="Edge/WebView2 可能被教学软件依赖，本工具不提供强卸。" }
        [PSCustomObject]@{ Id="excluded-crack"; Name="破解/第三方激活（已排除）"; Category="已排除"; Risk="红"; Default=$false; Reversible="不提供"; Description="不提供破解工具、第三方 KMS 或内置密钥；仅支持自备合法授权与学校正版入口。" }
        [PSCustomObject]@{ Id="excluded-office"; Name="Office 快速安装/强力卸载（已排除）"; Category="已排除"; Risk="红"; Default=$false; Reversible="不提供"; Description="机房 Office 应由学校统一部署；本工具只检测安装与激活状态。" }
    )
}

function Show-LabOptimizationCatalog {
    Write-LabLog "安全优化目录（绿=只读/低风险，黄=需确认，红=已排除不提供）" "STEP"
    foreach ($item in @(Get-LabOptimizationCatalog)) {
        $defaultText = if ($item.Default) { "默认开" } else { "默认关" }
        Write-Host ("  [{0}] {1} / {2} / {3}" -f $item.Risk, $item.Name, $item.Category, $defaultText) -ForegroundColor White
        Write-Host ("      {0} 可逆性：{1}" -f $item.Description, $item.Reversible) -ForegroundColor Gray
    }
    [void](Add-LabItemResult -Category "安全优化" -Name "优化项说明与风险分级" -Status "Success" -Reason "已展示绿/黄/红分级，红项明确排除")
    return [PSCustomObject]@{ Status="Success"; Reason="已展示优化目录" }
}

function Export-LabOptimizationProfile {
    param([Parameter(Mandatory=$true)][string]$Path, [string[]]$SelectedIds = @(), [switch]$Confirmed)
    if ($script:LabDryRun) { Write-LabLog "DryRun 只检查：拒绝导出覆盖文件" "WARN"; return $false }
    if ((Test-Path -LiteralPath $Path -PathType Leaf) -and -not $Confirmed) {
        $answer = Read-Host "  目标文件已存在：$Path，输入 Y 覆盖，直接回车取消"
        if ($answer -notmatch '^[Yy](es)?$') {
            [void](Add-LabItemResult -Category "安全优化" -Name "优化配置导出" -Status "Skipped" -Reason "目标已存在且用户未确认覆盖")
            return $false
        }
    }
    $catalog = @(Get-LabOptimizationCatalog)
    if (-not $SelectedIds -or $SelectedIds.Count -eq 0) {
        $SelectedIds = @($catalog | Where-Object { $_.Default -and $_.Risk -ne "红" } | ForEach-Object { $_.Id })
    }
    $valid = @($catalog | Where-Object { $_.Risk -ne "红" } | ForEach-Object { $_.Id })
    $selected = @($SelectedIds | Where-Object { $valid -contains $_ } | Select-Object -Unique)
    $profile = [ordered]@{
        format = "LabBoostOptimizationProfile"
        version = "4.3.0"
        exportedAt = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
        selectedIds = $selected
        note = "仅保存优化项选择，不含任何密钥或激活服务器信息。"
    }
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path $dir -PathType Container)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $json = $profile | ConvertTo-Json -Depth 5
    [System.IO.File]::WriteAllText($Path, $json, (New-Object System.Text.UTF8Encoding($true)))
    [void](Add-LabItemResult -Category "安全优化" -Name "优化配置导出" -Status "Success" -Reason "已导出 $($selected.Count) 项到 $Path")
    return $true
}

function Import-LabOptimizationProfile {
    param([Parameter(Mandatory=$true)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "未找到优化配置：$Path" }
    if ((Get-Item -LiteralPath $Path).Length -gt 1048576) { throw "优化配置文件过大（>1MB），拒绝导入" }
    try { $profile = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json }
    catch { throw "优化配置 JSON 无法解析：$($_.Exception.Message)" }
    if ($profile.format -ne "LabBoostOptimizationProfile") { throw "不是 LabBoost 优化配置文件" }
    if ([string]$profile.version -notmatch '^\d+\.\d+\.\d+$') { throw "优化配置 version 字段不合法" }
    if ($null -eq $profile.selectedIds -or $profile.selectedIds -is [string]) { throw "优化配置 selectedIds 必须是数组" }
    foreach ($sid in @($profile.selectedIds)) {
        if ($sid -isnot [string] -or $sid -notmatch '^[a-z0-9-]+$') { throw "优化配置 selectedIds 含非法项：$sid" }
    }
    $valid = @(Get-LabOptimizationCatalog | Where-Object { $_.Risk -ne "红" } | ForEach-Object { $_.Id })
    $selected = @($profile.selectedIds | Where-Object { $valid -contains $_ } | Select-Object -Unique)
    $rejected = @($profile.selectedIds | Where-Object { $valid -notcontains $_ })
    if ($rejected.Count -gt 0) {
        Write-LabLog "导入配置中 $($rejected.Count) 个未知/红项已被忽略" "WARN"
    }
    [void](Add-LabItemResult -Category "安全优化" -Name "优化配置导入" -Status "Success" -Reason "已导入 $($selected.Count) 项（黄项执行时仍需确认）")
    return $selected
}

function Get-LabAppxInventory {
    $candidateNames = @(
        "Microsoft.BingNews","Microsoft.BingWeather","Microsoft.GetHelp","Microsoft.Getstarted",
        "Microsoft.MicrosoftOfficeHub","Microsoft.MicrosoftSolitaireCollection","Microsoft.People",
        "Microsoft.SkypeApp","Microsoft.YourPhone","Microsoft.ZuneMusic","Microsoft.ZuneVideo",
        "Microsoft.XboxApp","Microsoft.XboxGamingOverlay","Microsoft.XboxIdentityProvider",
        "Microsoft.Clipchamp","MicrosoftTeams","Disney.37853FC22B2CE","SpotifyAB.SpotifyMusic"
    )
    $protectedPattern = "Microsoft\.WindowsStore|Microsoft\.DesktopAppInstaller|Microsoft\.NET|Microsoft\.VCLibs|Microsoft\.UI\.Xaml|Microsoft\.MicrosoftEdge|Microsoft\.Windows\.|Microsoft\.SecHealthUI|Microsoft\.StorePurchaseApp|Microsoft\.WindowsTerminal|Microsoft\.WindowsNotepad|Microsoft\.Paint|Microsoft\.WindowsCalculator|Microsoft\.Windows.Photos"
    $rows = [System.Collections.Generic.List[PSCustomObject]]::new()
    try {
        $packages = @(Get-AppxPackage -ErrorAction Stop)
    } catch {
        [void](Add-LabItemResult -Category "Appx 管理" -Name "Appx 清单" -Status "Failed" -Reason $_.Exception.Message)
        return @()
    }
    foreach ($pkg in $packages) {
        $kind = "保留"
        if ($pkg.Name -match $protectedPattern -or $pkg.IsFramework -or $pkg.NonRemovable) { $kind = "受保护" }
        elseif ($candidateNames -contains $pkg.Name) { $kind = "候选" }
        $rows.Add([PSCustomObject]@{
            Name = $pkg.Name; Version = [string]$pkg.Version; Kind = $kind
            PackageFullName = $pkg.PackageFullName; Publisher = $pkg.Publisher
        })
    }
    $candidates = @($rows | Where-Object { $_.Kind -eq "候选" })
    Write-LabLog "Appx 共 $($rows.Count) 个，消费类候选 $($candidates.Count) 个（默认不卸载）" "INFO"
    foreach ($row in $candidates) { Write-Host "  [候选] $($row.Name) $($row.Version)" -ForegroundColor Yellow }
    [void](Add-LabItemResult -Category "Appx 管理" -Name "Appx 清单" -Status "Success" -Reason "共 $($rows.Count) 个，候选 $($candidates.Count) 个")
    return @($rows)
}

function Invoke-LabAppxCleanup {
    param([switch]$Confirmed, [bool]$RequireConfirm = $true)
    if (-not $RequireConfirm) { $Confirmed = $true }
    $inventory = @(Get-LabAppxInventory)
    $candidates = @($inventory | Where-Object { $_.Kind -eq "候选" })
    if ($candidates.Count -eq 0) {
        return [PSCustomObject]@{ Status="Skipped"; Reason="未发现 Appx 候选" }
    }
    if (-not (Confirm-LabRiskAction -Message "将卸载 $($candidates.Count) 个 Appx 候选（不删预置包；部分应用未必能从商店重装）。" -Confirmed:$Confirmed)) {
        [void](Add-LabItemResult -Category "Appx 管理" -Name "Appx 候选卸载" -Status "Skipped" -Reason "用户未确认或 DryRun")
        return [PSCustomObject]@{ Status="Skipped"; Reason="未确认" }
    }
    $ok = 0; $fail = 0
    for ($i = 0; $i -lt $candidates.Count; $i++) {
        $item = $candidates[$i]
        Write-Progress -Activity "Appx 候选卸载" -Status $item.Name -PercentComplete ([int](($i + 1) * 100 / $candidates.Count))
        try {
            Remove-AppxPackage -Package $item.PackageFullName -ErrorAction Stop
            $ok++
            [void](Add-LabItemResult -Category "Appx 管理" -Name $item.Name -Status "Success" -Reason "已卸载当前用户包")
        } catch {
            $fail++
            [void](Add-LabItemResult -Category "Appx 管理" -Name $item.Name -Status "Failed" -Reason $_.Exception.Message)
        }
    }
    Write-Progress -Activity "Appx 候选卸载" -Completed
    $status = if ($fail -eq 0) { "Success" } else { "Partial" }
    return [PSCustomObject]@{ Status=$status; Reason="成功 $ok，失败 $fail" }
}

function Get-LabJunkCleanupTargets {
    # H14: 根目录规范化白名单。$env:TEMP 只有等于当前用户 LocalAppData\Temp
    # （或位于用户配置目录下的 Temp）时才接受，不信任被改写的 TEMP 指向任意目录。
    $targets = [System.Collections.Generic.List[PSCustomObject]]::new()
    $seen = @{}
    $userTemp = Join-Path $env:LOCALAPPDATA "Temp"
    $defs = @(
        @{ Name="用户临时文件"; Path=$userTemp; IsSystemTemp=$false },
        @{ Name="崩溃转储"; Path=(Join-Path $env:LOCALAPPDATA "CrashDumps"); IsSystemTemp=$false },
        @{ Name="网络缓存"; Path=(Join-Path $env:LOCALAPPDATA "Microsoft\Windows\INetCache"); IsSystemTemp=$false },
        @{ Name="着色器缓存"; Path=(Join-Path $env:LOCALAPPDATA "D3DSCache"); IsSystemTemp=$false },
        @{ Name="系统临时文件"; Path=(Join-Path $env:SystemRoot "Temp"); IsSystemTemp=$true }
    )
    if ($env:TEMP) {
        try {
            $tempFull = ([System.IO.Path]::GetFullPath($env:TEMP)).TrimEnd('\')
            $userTempFull = ([System.IO.Path]::GetFullPath($userTemp)).TrimEnd('\')
            if (-not $tempFull.Equals($userTempFull, [System.StringComparison]::OrdinalIgnoreCase)) {
                if ((Test-LabPathUnderRoot -Path $tempFull -Root $env:USERPROFILE) -and (Split-Path $tempFull -Leaf) -ieq "Temp") {
                    $defs = @(@{ Name="用户临时文件(TEMP)"; Path=$tempFull; IsSystemTemp=$false }) + $defs
                } else {
                    Write-LabLog "环境变量 TEMP 指向非用户 Temp 目录，已忽略该清理根：$tempFull" "WARN"
                }
            }
        } catch {}
    }
    foreach ($def in $defs) {
        if ([string]::IsNullOrWhiteSpace($def.Path)) { continue }
        try { $full = [System.IO.Path]::GetFullPath($def.Path).TrimEnd('\') } catch { continue }
        $key = $full.ToLowerInvariant()
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        if ((Test-Path -LiteralPath $full -PathType Container) -and (Test-LabReparsePoint -Path $full)) {
            Write-LabLog "垃圾清理根是重解析点，已跳过：$full" "WARN"
            continue
        }
        $targets.Add([PSCustomObject]@{ Name=$def.Name; Path=$full; IsSystemTemp=[bool]$def.IsSystemTemp })
    }
    return @($targets)
}

function Get-LabJunkFilesUnderRoot {
    param([string]$Root, [datetime]$Cutoff)
    $files = [System.Collections.Generic.List[object]]::new()
    $stack = [System.Collections.Generic.Stack[string]]::new()
    $stack.Push($Root)
    while ($stack.Count -gt 0) {
        $dir = $stack.Pop()
        foreach ($child in @(Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue)) {
            if ($child.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { continue }
            if ($child.PSIsContainer) { $stack.Push($child.FullName) }
            elseif ($child.LastWriteTime -lt $Cutoff) { $files.Add($child) }
        }
    }
    return @($files)
}

function Invoke-LabJunkCleanup {
    param($Config, [switch]$Confirmed, [switch]$ScanOnly)
    $minAgeDays = 1
    if ($Config -and $Config.settings -and $null -ne $Config.settings.junkCleanupMinAgeDays) {
        $rawAge = $Config.settings.junkCleanupMinAgeDays
        $parsedAge = 0
        if ([int]::TryParse([string]$rawAge, [ref]$parsedAge)) { $minAgeDays = $parsedAge }
        else { Write-LabLog "junkCleanupMinAgeDays 不是整数，已按 1 天处理：$rawAge" "WARN" }
    }
    if ($minAgeDays -lt 1) { Write-LabLog "junkCleanupMinAgeDays=$minAgeDays 小于 1，已钳制为 1（不删当天文件）" "WARN"; $minAgeDays = 1 }
    if ($minAgeDays -gt 90) { Write-LabLog "junkCleanupMinAgeDays=$minAgeDays 大于 90，已钳制为 90" "WARN"; $minAgeDays = 90 }
    $cutoff = (Get-Date).AddDays(-$minAgeDays)
    $plan = [System.Collections.Generic.List[PSCustomObject]]::new()
    $totalBytes = [int64]0
    foreach ($target in @(Get-LabJunkCleanupTargets)) {
        if (-not (Test-Path -LiteralPath $target.Path -PathType Container)) { continue }
        $files = @(Get-LabJunkFilesUnderRoot -Root $target.Path -Cutoff $cutoff)
        $bytes = [int64]0
        foreach ($f in $files) { $bytes += [int64]$f.Length }
        $totalBytes += $bytes
        $plan.Add([PSCustomObject]@{ Name=$target.Name; Path=$target.Path; IsSystemTemp=$target.IsSystemTemp; Files=$files; Bytes=$bytes })
        Write-LabLog ("垃圾清理估算 [{0}] {1}：{2} 个文件，约 {3:N1} MB" -f $target.Name, $target.Path, $files.Count, ($bytes / 1MB)) "INFO"
    }
    $totalMB = [math]::Round($totalBytes / 1MB, 1)
    if ($ScanOnly -or $script:LabDryRun) {
        [void](Add-LabItemResult -Category "垃圾清理" -Name "过期临时文件扫描" -Status "Success" -Reason "预计可清理约 $totalMB MB（未删除，黄项需确认）")
        return [PSCustomObject]@{ Status="Success"; Reason="只扫描，预计 $totalMB MB" }
    }
    if ($totalBytes -le 0) {
        return [PSCustomObject]@{ Status="Skipped"; Reason="无过期临时文件" }
    }
    foreach ($entry in $plan) {
        if ($entry.Files.Count -gt 0) {
            Write-Host ("  [黄] {0} {1}：{2} 个文件，约 {3:N1} MB" -f $entry.Name, $entry.Path, $entry.Files.Count, ($entry.Bytes / 1MB)) -ForegroundColor Yellow
        }
    }
    if (-not (Confirm-LabRiskAction -Message "将删除约 $totalMB MB 过期临时文件（不可恢复，占用文件自动跳过）。" -Confirmed:$Confirmed)) {
        [void](Add-LabItemResult -Category "垃圾清理" -Name "过期临时文件清理" -Status "Skipped" -Reason "用户未确认")
        return [PSCustomObject]@{ Status="Skipped"; Reason="未确认" }
    }
    # 系统 Temp 单独确认：管理员运行可能删其他用户/服务临时文件，-Yes 也不绕过。
    $includeSystemTemp = $true
    $systemEntries = @($plan | Where-Object { $_.IsSystemTemp -and $_.Files.Count -gt 0 })
    if ($systemEntries.Count -gt 0) {
        $sysAnswer = Read-Host "  其中含系统 Temp（$($systemEntries[0].Path)），可能含其他用户/服务临时文件。输入 Y 才一并清理，直接回车跳过系统 Temp"
        $includeSystemTemp = ($sysAnswer -match '^[Yy](es)?$')
        if (-not $includeSystemTemp) { Write-LabLog "已跳过系统 Temp 清理" "INFO" }
    }
    $freed = [int64]0; $deleted = 0; $skipped = 0; $index = 0
    $workItems = [System.Collections.Generic.List[PSCustomObject]]::new()
    foreach ($entry in $plan) {
        if ($entry.IsSystemTemp -and -not $includeSystemTemp) { continue }
        foreach ($f in $entry.Files) { $workItems.Add([PSCustomObject]@{ Root=$entry.Path; File=$f }) }
    }
    foreach ($work in $workItems) {
        $index++
        if ($workItems.Count -gt 0) {
            Write-Progress -Activity "垃圾清理" -Status ("{0}/{1}" -f $index, $workItems.Count) -PercentComplete ([int]($index * 100 / $workItems.Count))
        }
        try {
            $filePath = $work.File.FullName
            # 删除前复查 containment、重解析点与年龄，防止枚举后被替换/链接穿透。
            if (-not (Test-LabPathUnderRoot -Path $filePath -Root $work.Root)) { $skipped++; continue }
            $current = Get-Item -LiteralPath $filePath -Force -ErrorAction Stop
            if ($current.PSIsContainer) { $skipped++; continue }
            if ($current.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { $skipped++; continue }
            if ($current.LastWriteTime -ge $cutoff) { $skipped++; continue }
            $len = $current.Length
            Remove-Item -LiteralPath $filePath -Force -ErrorAction Stop
            $freed += $len; $deleted++
        } catch { $skipped++ }
    }
    Write-Progress -Activity "垃圾清理" -Completed
    $freedMB = [math]::Round($freed / 1MB, 1)
    if ($script:LabStats) { $script:LabStats.DiskFreedMB += $freedMB }
    $status = if ($skipped -eq 0) { "Success" } else { "Partial" }
    [void](Add-LabItemResult -Category "垃圾清理" -Name "过期临时文件清理" -Status $status -Reason "删除 $deleted 个，跳过 $skipped 个，释放约 $freedMB MB")
    return [PSCustomObject]@{ Status=$status; Reason="释放约 $freedMB MB，跳过 $skipped 个" }
}

function Get-LabServiceWhitelist {
    return @("DiagTrack","dmwappushservice","RetailDemo","MapsBroker","Fax","XblGameSave","XboxNetApiSvc","WalletService")
}

function Get-LabServiceOptimizationPlan {
    $defs = @(
        @{ Name="DiagTrack"; Display="遥测服务"; Risk="黄"; Reason="机房通常不需要持续遥测上报，改为手动" },
        @{ Name="dmwappushservice"; Display="WAP 推送路由"; Risk="黄"; Reason="普通机房教学很少使用，改为手动" },
        @{ Name="RetailDemo"; Display="零售演示"; Risk="黄"; Reason="演示模式服务，机房不需要" },
        @{ Name="MapsBroker"; Display="离线地图代理"; Risk="黄"; Reason="不用离线地图时可手动" },
        @{ Name="Fax"; Display="传真"; Risk="黄"; Reason="无传真设备时可手动" },
        @{ Name="XblGameSave"; Display="Xbox 游戏存档"; Risk="黄"; Reason="教学机通常不用 Xbox 存档同步" },
        @{ Name="XboxNetApiSvc"; Display="Xbox 网络"; Risk="黄"; Reason="教学机通常不用 Xbox 网络服务" },
        @{ Name="WalletService"; Display="钱包服务"; Risk="黄"; Reason="机房教学通常不需要" }
    )
    $rows = [System.Collections.Generic.List[PSCustomObject]]::new()
    foreach ($def in $defs) {
        $svc = Get-Service -Name $def.Name -ErrorAction SilentlyContinue
        if (-not $svc) {
            $rows.Add([PSCustomObject]@{ Name=$def.Name; Display=$def.Display; Risk=$def.Risk; Exists=$false; Status="不存在"; StartType=""; Reason=$def.Reason })
        } else {
            $rows.Add([PSCustomObject]@{ Name=$def.Name; Display=$def.Display; Risk=$def.Risk; Exists=$true; Status=[string]$svc.Status; StartType=[string]$svc.StartType; Reason=$def.Reason })
        }
    }
    foreach ($row in $rows) {
        Write-Host ("  [{0}] {1} ({2}) 状态={3} 启动={4}；{5}" -f $row.Risk, $row.Display, $row.Name, $row.Status, $row.StartType, $row.Reason) -ForegroundColor Gray
    }
    Write-LabLog "服务清单不含 Defender、Windows Update、打印、校园网/教学相关服务" "INFO"
    [void](Add-LabItemResult -Category "服务优化" -Name "服务项优化清单" -Status "Success" -Reason "已列出 $($rows.Count) 项，未修改")
    return @($rows)
}

function Invoke-LabServiceOptimization {
    param([string]$RootDir = "", [switch]$Confirmed, [bool]$RequireConfirm = $true)
    if (-not $RequireConfirm) { $Confirmed = $true }
    $plan = @(Get-LabServiceOptimizationPlan | Where-Object { $_.Exists -and $_.StartType -ne "Manual" -and $_.StartType -ne "Disabled" })
    if ($plan.Count -eq 0) {
        return [PSCustomObject]@{ Status="Skipped"; Reason="清单服务已是手动/禁用或不存在" }
    }
    if (-not (Confirm-LabRiskAction -Message "将把 $($plan.Count) 个非关键服务改为手动启动，并先备份原启动类型。" -Confirmed:$Confirmed)) {
        [void](Add-LabItemResult -Category "服务优化" -Name "服务改为手动" -Status "Skipped" -Reason "用户未确认或 DryRun")
        return [PSCustomObject]@{ Status="Skipped"; Reason="未确认" }
    }
    $backupDir = if ($RootDir) { Join-Path $RootDir "logs" } else { Join-Path $env:TEMP "LabBoost\logs" }
    if (-not (Test-Path $backupDir -PathType Container)) { New-Item -ItemType Directory -Path $backupDir -Force | Out-Null }
    $backupPath = Join-Path $backupDir ("service_backup_" + (Get-Date -Format "yyyyMMdd_HHmmss") + "_" + $PID + "_" + [guid]::NewGuid().ToString("N").Substring(0,6) + ".json")
    $backup = @($plan | ForEach-Object { [ordered]@{ name=$_.Name; startType=$_.StartType } })
    [System.IO.File]::WriteAllText($backupPath, ($backup | ConvertTo-Json -Depth 4), (New-Object System.Text.UTF8Encoding($true)))
    $ok = 0; $fail = 0
    foreach ($row in $plan) {
        try {
            Set-Service -Name $row.Name -StartupType Manual -ErrorAction Stop
            $check = Get-Service -Name $row.Name -ErrorAction Stop
            if ([string]$check.StartType -ne "Manual") { throw "复查启动类型仍为 $($check.StartType)" }
            $ok++
            [void](Add-LabItemResult -Category "服务优化" -Name $row.Name -Status "Success" -Reason "已改为手动（原 $($row.StartType)）")
        } catch {
            $fail++
            [void](Add-LabItemResult -Category "服务优化" -Name $row.Name -Status "Failed" -Reason $_.Exception.Message)
        }
    }
    Write-LabLog "服务启动类型备份：$backupPath" "INFO"
    $status = if ($fail -eq 0) { "Success" } else { "Partial" }
    return [PSCustomObject]@{ Status=$status; Reason="成功 $ok，失败 $fail，备份 $backupPath" }
}

function Restore-LabServiceOptimization {
    param([Parameter(Mandatory=$true)][string]$BackupPath, [switch]$Confirmed)
    if ($script:LabDryRun) {
        [void](Add-LabItemResult -Category "服务优化" -Name "服务备份还原" -Status "Skipped" -Reason "DryRun 只检查，拒绝还原")
        return [PSCustomObject]@{ Status="Skipped"; Reason="DryRun" }
    }
    if (-not (Test-Path -LiteralPath $BackupPath -PathType Leaf)) { throw "未找到服务备份：$BackupPath" }
    if ((Get-Item -LiteralPath $BackupPath).Length -gt 1048576) { throw "服务备份文件过大（>1MB），拒绝还原" }
    try { $parsed = Get-Content -LiteralPath $BackupPath -Raw -Encoding UTF8 | ConvertFrom-Json }
    catch { throw "服务备份 JSON 无法解析：$($_.Exception.Message)" }
    $items = @($parsed)
    if ($items.Count -eq 0) { throw "服务备份为空，拒绝还原" }
    # H2: 只允许原 8 项白名单，拒绝 Disabled/未知/重复/畸形项，
    # 防止篡改备份把 Defender/更新/打印/校园网服务改掉。
    $whitelist = @(Get-LabServiceWhitelist)
    $seen = @{}
    $validated = [System.Collections.Generic.List[PSCustomObject]]::new()
    foreach ($item in $items) {
        $name = [string]$item.name
        $type = [string]$item.startType
        if ([string]::IsNullOrWhiteSpace($name) -or $whitelist -notcontains $name) {
            throw "服务备份含白名单外服务 [$name]，拒绝整份还原（仅允许：$($whitelist -join '、')）"
        }
        if ($seen.ContainsKey($name.ToLowerInvariant())) { throw "服务备份含重复项 [$name]，拒绝还原" }
        $seen[$name.ToLowerInvariant()] = $true
        if ($type -notin @("Automatic","Manual")) {
            throw "服务 [$name] 的启动类型 [$type] 不允许还原（拒绝 Disabled 与未知类型）"
        }
        $svc = Get-Service -Name $name -ErrorAction SilentlyContinue
        $current = if ($svc) { [string]$svc.StartType } else { "不存在" }
        $validated.Add([PSCustomObject]@{ Name=$name; Target=$type; Current=$current; Exists=[bool]$svc })
    }
    Write-Host "  服务备份还原清单（当前 -> 目标）：" -ForegroundColor Yellow
    foreach ($row in $validated) {
        Write-Host ("    {0}：{1} -> {2}" -f $row.Name, $row.Current, $row.Target) -ForegroundColor White
    }
    # -Yes/-Confirmed 不绕过清单确认。
    $answer = Read-Host "  确认按以上清单还原？输入 Y 确认，直接回车取消"
    if ($answer -notmatch '^[Yy](es)?$') {
        [void](Add-LabItemResult -Category "服务优化" -Name "服务备份还原" -Status "Skipped" -Reason "用户未确认还原清单")
        return [PSCustomObject]@{ Status="Skipped"; Reason="未确认" }
    }
    $ok = 0; $fail = 0
    foreach ($row in $validated) {
        try {
            if (-not $row.Exists) { throw "服务不存在" }
            Set-Service -Name $row.Name -StartupType $row.Target -ErrorAction Stop
            $check = Get-Service -Name $row.Name -ErrorAction Stop
            if ([string]$check.StartType -ne $row.Target) { throw "复查启动类型仍为 $($check.StartType)" }
            $ok++
            [void](Add-LabItemResult -Category "服务优化" -Name "还原 $($row.Name)" -Status "Success" -Reason "$($row.Current) -> $($row.Target)，复查通过")
        } catch {
            $fail++
            [void](Add-LabItemResult -Category "服务优化" -Name "还原 $($row.Name)" -Status "Failed" -Reason $_.Exception.Message)
        }
    }
    $status = if ($fail -eq 0) { "Success" } elseif ($ok -gt 0) { "Partial" } else { "Failed" }
    return [PSCustomObject]@{ Status=$status; Reason="恢复成功 $ok，失败 $fail" }
}

function Get-LabOfficeInstallStatus {
    $result = [PSCustomObject]@{
        Installed=$false; Products=@(); ClickToRun=$false; OsppPath=""; LicenseStatus="未检测"
    }
    $products = [System.Collections.Generic.List[string]]::new()
    $uninstallRoots = @(
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*"
    )
    foreach ($rootPath in $uninstallRoots) {
        foreach ($entry in @(Get-ItemProperty $rootPath -ErrorAction SilentlyContinue)) {
            if ($entry.DisplayName -match "Microsoft (Office|365)|Microsoft Office|Office 20") {
                if ($products -notcontains $entry.DisplayName) { $products.Add([string]$entry.DisplayName) }
            }
        }
    }
    $ctr = Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration" -ErrorAction SilentlyContinue
    if ($ctr -and $ctr.ProductReleaseIds) {
        $result.ClickToRun = $true
        foreach ($id in ([string]$ctr.ProductReleaseIds -split ",")) {
            $label = "ClickToRun: $id"
            if ($products -notcontains $label) { $products.Add($label) }
        }
    }
    $osppCandidates = @(
        (Join-Path $env:ProgramFiles "Microsoft Office\Office16\ospp.vbs"),
        (Join-Path ${env:ProgramFiles(x86)} "Microsoft Office\Office16\ospp.vbs"),
        (Join-Path $env:ProgramFiles "Microsoft Office\Office15\ospp.vbs"),
        (Join-Path ${env:ProgramFiles(x86)} "Microsoft Office\Office15\ospp.vbs")
    )
    foreach ($candidate in $osppCandidates) {
        if ($candidate -and (Test-Path $candidate -PathType Leaf)) { $result.OsppPath = $candidate; break }
    }
    $result.Products = @($products)
    $result.Installed = ($products.Count -gt 0 -or [bool]$result.OsppPath)
    if ($result.OsppPath) {
        try {
            $output = & cscript.exe //Nologo $result.OsppPath /dstatus 2>&1 | Out-String
            $match = [regex]::Match($output, "LICENSE STATUS:\s*---([A-Z_]+)---")
            if ($match.Success) { $result.LicenseStatus = $match.Groups[1].Value }
            else { $result.LicenseStatus = "未能解析（请在 Office 账户页核对）" }
        } catch { $result.LicenseStatus = "检测失败：$($_.Exception.Message)" }
    }
    return $result
}

function Get-LabActivationStatus {
    Write-LabLog "Windows/Office 激活与安装状态检测（只读，不保存完整密钥）" "STEP"
    $statusMap = @{ 0="未授权"; 1="已激活"; 2="宽限期"; 3="宽限期（附加）"; 4="宽限期（非正版）"; 5="通知状态"; 6="宽限期（延长）" }
    $windowsRows = [System.Collections.Generic.List[PSCustomObject]]::new()
    try {
        $products = @(Get-CimInstance SoftwareLicensingProduct -Filter "PartialProductKey IS NOT NULL" -ErrorAction Stop |
            Where-Object { $_.Name -match "Windows" })
        foreach ($product in $products) {
            $code = [int]$product.LicenseStatus
            $text = if ($statusMap.ContainsKey($code)) { $statusMap[$code] } else { "状态码 $code" }
            $windowsRows.Add([PSCustomObject]@{
                Name=$product.Name; Status=$text; StatusCode=$code
                Channel=[string]$product.ProductKeyChannel; PartialKey=[string]$product.PartialProductKey
            })
            Write-Host ("  Windows：{0}；状态={1}；渠道={2}；末五位={3}" -f $product.Name, $text, $product.ProductKeyChannel, $product.PartialProductKey) -ForegroundColor White
        }
        if ($windowsRows.Count -eq 0) { Write-LabLog "未读到带末五位的 Windows 授权产品，可能尚未安装密钥" "WARN" }
    } catch {
        Write-LabLog "Windows 激活状态读取失败：$($_.Exception.Message)" "ERROR"
    }
    $office = Get-LabOfficeInstallStatus
    if ($office.Installed) {
        Write-Host ("  Office：已安装（{0}）；授权状态={1}" -f ($office.Products -join "、"), $office.LicenseStatus) -ForegroundColor White
    } else {
        Write-Host "  Office：未检测到安装（本工具不提供快速安装/强力卸载，请走学校统一部署）" -ForegroundColor Yellow
    }
    $winText = if ($windowsRows.Count -gt 0) { ($windowsRows | ForEach-Object { $_.Status }) -join "、" } else { "未读到" }
    $detectStatus = if ($windowsRows.Count -gt 0) { "Success" } else { "Partial" }
    [void](Add-LabItemResult -Category "授权状态" -Name "Windows/Office 状态检测" -Status $detectStatus -Reason "Windows=$winText；Office安装=$($office.Installed)，授权=$($office.LicenseStatus)")
    return [PSCustomObject]@{ Status=$detectStatus; Reason="Windows=$winText；Office=$($office.LicenseStatus)"; Windows=@($windowsRows); Office=$office }
}

function Test-LabKmsHostName {
    param([string]$HostName)
    if ([string]::IsNullOrWhiteSpace($HostName)) { return $false }
    $h = $HostName.Trim()
    if ($h -match ':' ) { return $false }  # 不接受端口/IPv6，避免歧义
    $ip = $null
    if ([System.Net.IPAddress]::TryParse($h, [ref]$ip)) {
        return ($ip.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork)
    }
    if ($h.Length -gt 253 -or $h.StartsWith('.') -or $h.EndsWith('.') -or $h.Contains('..')) { return $false }
    foreach ($label in ($h -split '\.')) {
        if ($label -notmatch '^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$') { return $false }
    }
    return $true
}

function Invoke-LabLicensingStep {
    param(
        [Parameter(Mandatory=$true)][string]$ScriptPath,
        [Parameter(Mandatory=$true)][string[]]$Arguments,
        [Parameter(Mandatory=$true)][string]$StepName,
        [Parameter(Mandatory=$true)][string]$SuccessPattern
    )
    $output = & cscript.exe //Nologo $ScriptPath @Arguments 2>&1 | Out-String
    $exitCode = $LASTEXITCODE
    $hasError = ($output -match '(?i)error\s*[:：]|0x[0-9A-Fa-f]{8}|failed|失败')
    $hasSuccess = ($output -match $SuccessPattern)
    if ($exitCode -ne 0 -or $hasError -or -not $hasSuccess) {
        $summary = (($output -split "`r?`n") | Where-Object { $_ -and $_ -notmatch '[A-Za-z0-9]{5}(-[A-Za-z0-9]{5}){4}' } | Select-Object -Last 3) -join ' | '
        return [PSCustomObject]@{ Success=$false; Reason="$StepName 未明确成功（退出码 $exitCode）：$summary" }
    }
    return [PSCustomObject]@{ Success=$true; Reason="$StepName 成功" }
}

function Save-LabActivationBackup {
    param([bool]$IsOffice, [string]$RootDir = "")
    $backupDir = if ($RootDir) { Join-Path $RootDir "logs" } else { Join-Path ([Environment]::GetFolderPath("Desktop")) "LabBoost_logs" }
    if (-not (Test-Path -LiteralPath $backupDir -PathType Container)) {
        New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
    }
    $kmsName = ""; $kmsPort = ""
    try {
        $sppPath = if ($IsOffice) {
            "HKLM:\SOFTWARE\Microsoft\OfficeSoftwareProtectionPlatform"
        } else {
            "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SoftwareProtectionPlatform"
        }
        $spp = Get-ItemProperty -Path $sppPath -ErrorAction SilentlyContinue
        if ($spp) {
            $kmsName = [string]$spp.KeyManagementServiceName
            $kmsPort = [string]$spp.KeyManagementServicePort
        }
    } catch {}
    $status = Get-LabActivationStatus
    $backup = [ordered]@{
        format = "LabBoostActivationBackup"
        version = "4.3.0"
        createdAt = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
        computerName = $env:COMPUTERNAME
        target = if ($IsOffice) { "Office" } else { "Windows" }
        originalKmsName = $kmsName
        originalKmsPort = $kmsPort
        windowsChannels = @($status.Windows | ForEach-Object { $_.Channel })
        windowsPartialKeys = @($status.Windows | ForEach-Object { $_.PartialKey })
        officeLicenseStatus = [string]$status.Office.LicenseStatus
        note = "只保存原 KMS 主机与渠道/末五位，不含完整密钥。还原只恢复 KMS 主机设置，不恢复已更换的密钥。"
    }
    $path = Join-Path $backupDir ("activation_backup_" + (Get-Date -Format "yyyyMMdd_HHmmss") + "_" + $PID + ".json")
    [System.IO.File]::WriteAllText($path, ($backup | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($true)))
    Write-LabLog "已备份原激活/KMS 设置：$path（原 KMS：$(if ($kmsName) { $kmsName } else { '未设置' })）" "INFO"
    return $path
}

function Restore-LabActivationBackup {
    param([Parameter(Mandatory=$true)][string]$BackupPath)
    if ($script:LabDryRun) { return [PSCustomObject]@{ Status="Skipped"; Reason="DryRun 只检查，拒绝还原激活设置" } }
    if (-not (Test-Path -LiteralPath $BackupPath -PathType Leaf)) { throw "未找到激活备份：$BackupPath" }
    try { $backup = Get-Content -LiteralPath $BackupPath -Raw -Encoding UTF8 | ConvertFrom-Json }
    catch { throw "激活备份 JSON 无法解析：$($_.Exception.Message)" }
    if ($backup.format -ne "LabBoostActivationBackup") { throw "不是 LabBoost 激活备份文件" }
    if ($backup.target -notin @("Windows","Office")) { throw "激活备份 target 不合法：$($backup.target)" }
    $kmsName = [string]$backup.originalKmsName
    if ($kmsName -and -not (Test-LabKmsHostName -HostName $kmsName)) { throw "备份中的原 KMS 主机名不合法，拒绝还原：$kmsName" }
    Write-Host ("  将把 {0} 的 KMS 主机恢复为：{1}（不恢复已更换的密钥）" -f $backup.target, $(if ($kmsName) { $kmsName } else { "未设置（清除）" })) -ForegroundColor Yellow
    $answer = Read-Host "  输入 Y 确认，直接回车取消"
    if ($answer -notmatch '^[Yy](es)?$') { return [PSCustomObject]@{ Status="Skipped"; Reason="用户未确认" } }
    $isOffice = ($backup.target -eq "Office")
    if ($isOffice) {
        $office = Get-LabOfficeInstallStatus
        if (-not $office.OsppPath) { return [PSCustomObject]@{ Status="Failed"; Reason="未检测到 Office/ospp.vbs" } }
        $step = if ($kmsName) {
            Invoke-LabLicensingStep -ScriptPath $office.OsppPath -Arguments @("/sethst:$kmsName") -StepName "恢复 Office KMS 主机" -SuccessPattern '(?i)successfully applied|成功'
        } else {
            Invoke-LabLicensingStep -ScriptPath $office.OsppPath -Arguments @("/remhst") -StepName "清除 Office KMS 主机" -SuccessPattern '(?i)successfully applied|成功'
        }
    } else {
        $slmgr = Join-Path $env:SystemRoot "System32\slmgr.vbs"
        $step = if ($kmsName) {
            Invoke-LabLicensingStep -ScriptPath $slmgr -Arguments @("/skms", $kmsName) -StepName "恢复 Windows KMS 主机" -SuccessPattern '(?i)successfully|成功'
        } else {
            Invoke-LabLicensingStep -ScriptPath $slmgr -Arguments @("/ckms") -StepName "清除 Windows KMS 主机" -SuccessPattern '(?i)successfully|成功|cleared'
        }
    }
    $status = if ($step.Success) { "Success" } else { "Failed" }
    [void](Add-LabItemResult -Category "授权状态" -Name "激活备份还原" -Status $status -Reason $step.Reason)
    return [PSCustomObject]@{ Status=$status; Reason=$step.Reason }
}

function Invoke-LabOfficialActivation {
    param([switch]$Confirmed, [string]$RootDir = "")
    if ($script:LabDryRun) {
        Write-LabLog "DryRun 只检查：不会执行激活" "WARN"
        return [PSCustomObject]@{ Status="Skipped"; Reason="DryRun" }
    }
    Write-Host ""
    Write-Host "  正规激活入口：仅限自备合法授权，或学校官方 KMS。工具无法核验授权来源，" -ForegroundColor Yellow
    Write-Host "  输入 YES 只是你的自证确认；填入第三方 KMS 仍会连接该主机，请勿这样做。" -ForegroundColor Yellow
    Write-Host "  不内置/不保存密钥；密钥会作为 cscript 命令行参数传递，本机进程列表在执行瞬间可能可见。" -ForegroundColor Yellow
    Write-Host "  执行前会备份原 KMS 主机/渠道，可用 -RestoreActivationBackup 还原 KMS 设置（不恢复已换密钥）。" -ForegroundColor Gray
    Write-Host "  [1] Windows：输入自备合法密钥  [2] Windows：学校官方 KMS  [3] Office：输入自备合法密钥  [4] Office：学校官方 KMS  [0] 取消"
    $choice = (Read-Host "  请选择").Trim()
    if ($choice -eq "0" -or [string]::IsNullOrWhiteSpace($choice)) {
        return [PSCustomObject]@{ Status="Skipped"; Reason="用户取消" }
    }
    if ($choice -notin @("1","2","3","4")) {
        return [PSCustomObject]@{ Status="Skipped"; Reason="无效选择" }
    }
    $confirmText = Read-Host "  请自证确认授权来源合法（自备正版或学校官方，工具无法核验），输入 YES 继续"
    if ($confirmText -ne "YES") {
        return [PSCustomObject]@{ Status="Skipped"; Reason="未确认合法授权来源" }
    }
    $isOffice = ($choice -in @("3","4"))
    $isKms = ($choice -in @("2","4"))
    $office = $null
    if ($isOffice) {
        $office = Get-LabOfficeInstallStatus
        if (-not $office.OsppPath) {
            [void](Add-LabItemResult -Category "授权状态" -Name "Office 正规激活" -Status "Failed" -Reason "未检测到 Office/ospp.vbs")
            return [PSCustomObject]@{ Status="Failed"; Reason="未检测到 Office" }
        }
    }
    $key = ""; $hostName = ""
    if (-not $isKms) {
        $secure = Read-Host "  请输入自备合法密钥（输入不回显、不保存）" -AsSecureString
        $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
        try { $key = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) }
        finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
        if ($key -notmatch '^[A-Za-z0-9]{5}(-[A-Za-z0-9]{5}){4}$') {
            return [PSCustomObject]@{ Status="Failed"; Reason="密钥格式不正确（应为 5x5 格式）" }
        }
    } else {
        $hostName = (Read-Host "  请输入学校官方 KMS 主机名或 IPv4（不接受端口/IPv6，不要填第三方地址）").Trim()
        if (-not (Test-LabKmsHostName -HostName $hostName)) {
            return [PSCustomObject]@{ Status="Failed"; Reason="KMS 主机名格式不正确（应为合法主机名或 IPv4，不带端口）" }
        }
        $optionalKey = Read-Host "  如学校要求先装批量许可密钥，请输入（没有则直接回车；不保存）" -AsSecureString
        $ptr2 = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($optionalKey)
        try { $key = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr2) }
        finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr2) }
        if ($key -and $key -notmatch '^[A-Za-z0-9]{5}(-[A-Za-z0-9]{5}){4}$') {
            return [PSCustomObject]@{ Status="Failed"; Reason="密钥格式不正确（应为 5x5 格式）" }
        }
    }
    $backupPath = ""
    try {
        $backupPath = Save-LabActivationBackup -IsOffice $isOffice -RootDir $RootDir
    } catch {
        return [PSCustomObject]@{ Status="Failed"; Reason="原激活/KMS 设置备份失败，已中止激活：$($_.Exception.Message)" }
    }
    $steps = [System.Collections.Generic.List[PSCustomObject]]::new()
    try {
        if (-not $isOffice) {
            $slmgr = Join-Path $env:SystemRoot "System32\slmgr.vbs"
            if ($key) { $steps.Add([PSCustomObject]@{ Script=$slmgr; Args=@("/ipk", $key); Name="安装 Windows 密钥"; Pattern='(?i)installed product key.*successfully|成功.*安装.*密钥|密钥.*成功' }) }
            if ($isKms) { $steps.Add([PSCustomObject]@{ Script=$slmgr; Args=@("/skms", $hostName); Name="设置 Windows KMS 主机"; Pattern='(?i)key management service machine name set to.*successfully|成功.*KMS' }) }
            $steps.Add([PSCustomObject]@{ Script=$slmgr; Args=@("/ato"); Name="Windows 激活"; Pattern='(?i)product activated successfully|激活成功|成功激活' })
        } else {
            if ($key) { $steps.Add([PSCustomObject]@{ Script=$office.OsppPath; Args=@("/inpkey:$key"); Name="安装 Office 密钥"; Pattern='(?i)product key installation successful|成功' }) }
            if ($isKms) { $steps.Add([PSCustomObject]@{ Script=$office.OsppPath; Args=@("/sethst:$hostName"); Name="设置 Office KMS 主机"; Pattern='(?i)successfully applied|成功' }) }
            $steps.Add([PSCustomObject]@{ Script=$office.OsppPath; Args=@("/act"); Name="Office 激活"; Pattern='(?i)product activation successful|激活成功|成功激活' })
        }
        foreach ($stepDef in $steps) {
            $stepResult = Invoke-LabLicensingStep -ScriptPath $stepDef.Script -Arguments $stepDef.Args -StepName $stepDef.Name -SuccessPattern $stepDef.Pattern
            if (-not $stepResult.Success) {
                [void](Add-LabItemResult -Category "授权状态" -Name "正规激活入口" -Status "Failed" -Reason "$($stepResult.Reason)；已中止后续步骤，原设置备份：$backupPath")
                return [PSCustomObject]@{ Status="Failed"; Reason="$($stepResult.Reason)；已中止，原设置备份：$backupPath" }
            }
            Write-LabLog $stepResult.Reason "OK"
        }
    } finally {
        $key = ""
        $hostName = ""
        $steps.Clear()
    }
    $recheck = Get-LabActivationStatus
    $success = if ($isOffice) {
        ([string]$recheck.Office.LicenseStatus -eq "LICENSED")
    } else {
        @($recheck.Windows | Where-Object { $_.StatusCode -eq 1 }).Count -gt 0
    }
    if ($success) {
        [void](Add-LabItemResult -Category "授权状态" -Name "正规激活入口" -Status "Success" -Reason "逐步校验通过且结构化状态复查为已激活（未保存密钥，原设置备份：$backupPath）")
        return [PSCustomObject]@{ Status="Success"; Reason="激活成功且复查通过，原设置备份：$backupPath" }
    }
    [void](Add-LabItemResult -Category "授权状态" -Name "正规激活入口" -Status "Partial" -Reason "各步返回成功但结构化状态复查未确认已激活，请看上方状态或联系学校管理员；原设置备份：$backupPath")
    return [PSCustomObject]@{ Status="Partial"; Reason="未确认已激活，已复查状态；原设置备份：$backupPath" }
}

function Invoke-LabSafeOptimizeCheck {
    param($Config, [switch]$SkipActivation)
    [void](Show-LabOptimizationCatalog)
    [void](Get-LabAppxInventory)
    $junk = Invoke-LabJunkCleanup -Config $Config -ScanOnly
    [void](Get-LabServiceOptimizationPlan)
    $activationStatus = "Success"
    if ($SkipActivation) {
        Write-LabLog "按配置 activationCheckInDryRun=false 跳过激活状态检测" "INFO"
        [void](Add-LabItemResult -Category "授权状态" -Name "Windows/Office 状态检测" -Status "Skipped" -Reason "配置关闭 DryRun 激活检测")
    } else {
        $activation = Get-LabActivationStatus
        $activationStatus = [string]$activation.Status
    }
    $status = if ($junk.Status -eq "Success" -and $activationStatus -eq "Success") { "Success" } else { "Partial" }
    return [PSCustomObject]@{ Status=$status; Reason="安全优化只检查完成，未修改系统（垃圾仅估算，Appx/服务仅清单）" }
}

function Show-LabSafeOptimizeMenu {
    param($Config, [string]$RootDir = "")
    while ($true) {
        Write-Host ""
        Write-Host "   安全优化中心（灵感来自 ZyperWin++，自行实现；红项不提供）" -ForegroundColor Cyan
        Write-Host "   [1]优化目录/风险分级 [2]全部只检查 [3]垃圾清理 [4]Appx 清单 [5]Appx 候选卸载"
        Write-Host "   [6]服务清单 [7]服务改为手动 [8]激活/Office 状态 [9]正规激活入口"
        Write-Host "   [10]导出优化档案 [11]导入优化档案 [12]还原激活备份 [0]返回"
        $choice = (Read-Host "   请选择").Trim()
        switch ($choice) {
            "1" { [void](Show-LabOptimizationCatalog) }
            "2" { [void](Invoke-LabSafeOptimizeCheck -Config $Config) }
            "3" { [void](Invoke-LabJunkCleanup -Config $Config) }
            "4" { [void](Get-LabAppxInventory) }
            "5" { [void](Invoke-LabAppxCleanup -RequireConfirm ([bool]$Config.settings.appxCleanupRequireConfirm)) }
            "6" { [void](Get-LabServiceOptimizationPlan) }
            "7" { [void](Invoke-LabServiceOptimization -RootDir $RootDir -RequireConfirm ([bool]$Config.settings.serviceOptimizationRequireConfirm)) }
            "8" { [void](Get-LabActivationStatus) }
            "9" { [void](Invoke-LabOfficialActivation -RootDir $RootDir) }
            "10" { $path = Read-Host "   导出路径"; if ($path) { [void](Export-LabOptimizationProfile -Path $path.Trim().Trim('"')) } }
            "11" { $path = Read-Host "   导入路径"; if ($path) { try { $ids = @(Import-LabOptimizationProfile -Path $path.Trim().Trim('"')); Write-LabLog "已导入优化选择：$($ids -join ',')；黄项请在对应菜单逐项确认执行" "INFO" } catch { Write-LabLog $_.Exception.Message "ERROR" } } }
            "12" { $path = Read-Host "   激活备份 JSON 路径"; if ($path) { try { [void](Restore-LabActivationBackup -BackupPath $path.Trim().Trim('"')) } catch { Write-LabLog $_.Exception.Message "ERROR" } } }
            "0" { return }
            default { Write-Host "   无效输入" -ForegroundColor Red }
        }
        if ($choice -ne "0") { Read-Host "   按 Enter 继续" | Out-Null }
    }
}
