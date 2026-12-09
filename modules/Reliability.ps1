# ==============================================================================
# LabBoost Reliability Module v4.1
# 结构化结果、步骤隔离、预检、备份、诊断报告、日志打包、缓存检查、失败重试中心
# ==============================================================================

$script:LabPreflightReport = $null
$script:LabBackupDirectory = $null
$script:LabKeepGhostLog = $true
$script:LabDryRun = $false

function ConvertTo-LabStatusText {
    param([string]$Status)
    switch ($Status) {
        "Success" { return "成功" }
        "Skipped" { return "跳过" }
        "Failed" { return "失败" }
        "NotExecuted" { return "未执行" }
        "Partial" { return "部分成功" }
        "Residual" { return "仍有残留" }
        default { return $Status }
    }
}

function Add-LabItemResult {
    param(
        [Parameter(Mandatory = $true)][string]$Category,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)]
        [ValidateSet("Success", "Skipped", "Failed", "NotExecuted", "Partial", "Residual")]
        [string]$Status,
        [string]$Reason = "",
        [string]$Detail = ""
    )
    if (-not $script:LabStats.ItemResults) {
        $script:LabStats.ItemResults = [System.Collections.Generic.List[PSCustomObject]]::new()
    }
    # 同一类别+名称只保留最后一次结论，避免重试后报告重复或新旧状态并存。
    for ($i = $script:LabStats.ItemResults.Count - 1; $i -ge 0; $i--) {
        $old = $script:LabStats.ItemResults[$i]
        if ($old.Category -eq $Category -and $old.Name -eq $Name) {
            $script:LabStats.ItemResults.RemoveAt($i)
        }
    }
    $entry = [PSCustomObject]@{
        Time     = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
        Category = $Category
        Name     = $Name
        Status   = $Status
        Reason   = $Reason
        Detail   = $Detail
    }
    $script:LabStats.ItemResults.Add($entry)

    # 兼容旧版汇总字段；失败/残留进入 FailedItems，跳过进入 SkippedItems。
    foreach ($listName in @("InstalledItems", "SkippedItems", "FailedItems")) {
        $list = $script:LabStats[$listName]
        if ($list) {
            while ($list.Contains($Name)) { [void]$list.Remove($Name) }
        }
    }
    if ($Status -eq "Success" -and $Category -in @("软件安装", "开发环境", "离线缓存")) {
        $script:LabStats.InstalledItems.Add($Name)
    } elseif ($Status -eq "Skipped") {
        $script:LabStats.SkippedItems.Add($Name)
    } elseif ($Status -in @("Failed", "Residual", "Partial")) {
        $script:LabStats.FailedItems.Add($Name)
    }

    $level = switch ($Status) {
        "Success" { "OK" }
        "Skipped" { "WARN" }
        "NotExecuted" { "WARN" }
        default { "ERROR" }
    }
    $reasonText = if ([string]::IsNullOrWhiteSpace($Reason)) { "" } else { "：$Reason" }
    Write-LabLog "[$(ConvertTo-LabStatusText $Status)] [$Category] $Name$reasonText" $level
    return $entry
}

function Add-LabStepResult {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)]
        [ValidateSet("Success", "Skipped", "Failed", "NotExecuted", "Partial", "Residual")]
        [string]$Status,
        [string]$Reason = "",
        [double]$ElapsedSeconds = 0
    )
    if (-not $script:LabStats.StepResults) {
        $script:LabStats.StepResults = [System.Collections.Generic.List[PSCustomObject]]::new()
    }
    for ($i = $script:LabStats.StepResults.Count - 1; $i -ge 0; $i--) {
        if ($script:LabStats.StepResults[$i].Name -eq $Name) {
            $script:LabStats.StepResults.RemoveAt($i)
        }
    }
    $entry = [PSCustomObject]@{
        Time           = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
        Name           = $Name
        Status         = $Status
        Reason         = $Reason
        ElapsedSeconds = [math]::Round($ElapsedSeconds, 1)
    }
    $script:LabStats.StepResults.Add($entry)
    $level = switch ($Status) {
        "Success" { "OK" }
        "Skipped" { "WARN" }
        "NotExecuted" { "WARN" }
        default { "ERROR" }
    }
    $reasonText = if ([string]::IsNullOrWhiteSpace($Reason)) { "" } else { "：$Reason" }
    Write-LabLog "[步骤$(ConvertTo-LabStatusText $Status)] $Name$reasonText" $level
    return $entry
}

function Register-LabExpectedSteps {
    param([string[]]$Names)
    $script:LabStats.ExpectedSteps = [System.Collections.Generic.List[string]]::new()
    foreach ($name in $Names) {
        if (-not [string]::IsNullOrWhiteSpace($name)) {
            $script:LabStats.ExpectedSteps.Add($name)
        }
    }
}

function Invoke-LabStepSafely {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][scriptblock]$Action,
        [switch]$FailureWhenFalse,
        [switch]$PartialWhenResidual
    )
    if ($script:LabDryRun -and $Name -notmatch '预检|镜像检测|体检|缓存完整性|诊断报告|驱动|残留复查|网络快照|只检查') {
        [void](Add-LabStepResult -Name $Name -Status "Skipped" -Reason "DryRun 只检查模式：未执行任何修改" -ElapsedSeconds 0)
        return $null
    }
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $output = & $Action
        $sw.Stop()
        $status = "Success"
        $reason = "已执行并完成"
        $statusObject = $null
        foreach ($candidateObject in @($output)) {
            if ($candidateObject -and $candidateObject.PSObject.Properties["Status"]) {
                $statusObject = $candidateObject
            }
        }
        if ($FailureWhenFalse -and @($output) -contains $false) {
            $status = "Failed"
            $reason = "功能返回失败，详见上方逐项原因"
        } elseif ($statusObject) {
            $candidate = [string]$statusObject.Status
            if ($candidate -in @("Success", "Skipped", "Failed", "NotExecuted", "Partial", "Residual")) {
                $status = $candidate
            }
            if ($statusObject.PSObject.Properties["Reason"] -and $statusObject.Reason) {
                $reason = [string]$statusObject.Reason
            }
        } elseif ($PartialWhenResidual -and $script:LabStats.BloatwareResidualCount -gt 0) {
            $status = "Partial"
            $reason = "已清理 $($script:LabStats.BloatwarePurgedCount) 项，仍有 $($script:LabStats.BloatwareResidualCount) 项残留"
        }
        [void](Add-LabStepResult -Name $Name -Status $status -Reason $reason -ElapsedSeconds $sw.Elapsed.TotalSeconds)
        return $output
    } catch {
        $sw.Stop()
        $msg = $_.Exception.Message
        if ($_.InvocationInfo -and $_.InvocationInfo.ScriptName) {
            $msg = "$msg（$($_.InvocationInfo.ScriptName):$($_.InvocationInfo.ScriptLineNumber)）"
        }
        [void](Add-LabItemResult -Category "步骤异常" -Name $Name -Status "Failed" -Reason $msg)
        [void](Add-LabStepResult -Name $Name -Status "Failed" -Reason $msg -ElapsedSeconds $sw.Elapsed.TotalSeconds)
        return $null
    }
}

function Get-LabFreeSpaceGB {
    param([string]$Path)
    try {
        $root = [System.IO.Path]::GetPathRoot([System.IO.Path]::GetFullPath($Path))
        $drive = New-Object System.IO.DriveInfo($root)
        if ($drive.IsReady) {
            return [math]::Round($drive.AvailableFreeSpace / 1GB, 2)
        }
    } catch {}
    return -1
}

function Test-LabDirectoryWritable {
    param([string]$Path)
    try {
        if (-not (Test-Path $Path -PathType Container)) {
            New-Item -ItemType Directory -Path $Path -Force -ErrorAction Stop | Out-Null
        }
        $probe = Join-Path $Path (".labboost_write_test_" + [guid]::NewGuid().ToString("N") + ".tmp")
        [System.IO.File]::WriteAllText($probe, "ok")
        Remove-Item -LiteralPath $probe -Force -ErrorAction Stop
        return $true
    } catch {
        return $false
    }
}

function Test-LabCaptivePortal {
    param([int]$TimeoutSec = 5)
    $result = [PSCustomObject]@{
        Checked         = $true
        CaptiveSuspected = $false
        Online          = $false
        StatusCode      = 0
        FinalUrl        = ""
        Reason          = ""
    }
    try {
        $req = [System.Net.HttpWebRequest]::Create("http://www.msftconnecttest.com/connecttest.txt")
        $req.Method = "GET"
        $req.Timeout = $TimeoutSec * 1000
        $req.ReadWriteTimeout = $TimeoutSec * 1000
        $req.AllowAutoRedirect = $false
        $req.UserAgent = "LabBoost/4.1"
        $resp = $req.GetResponse()
        try {
            $result.StatusCode = [int]$resp.StatusCode
            $result.FinalUrl = [string]$resp.ResponseUri.AbsoluteUri
            $reader = New-Object System.IO.StreamReader($resp.GetResponseStream())
            try { $body = $reader.ReadToEnd() } finally { $reader.Close() }
            if ($result.StatusCode -eq 200 -and $body.Trim() -eq "Microsoft Connect Test") {
                $result.Online = $true
                $result.Reason = "微软联网探测返回预期正文"
            } elseif ($result.StatusCode -in @(301, 302, 303, 307, 308)) {
                $result.CaptiveSuspected = $true
                $location = [string]$resp.Headers["Location"]
                $result.Reason = "联网探测被重定向到 $location，疑似校园网认证页"
            } else {
                $result.CaptiveSuspected = $true
                $snippet = ($body -replace "\s+", " ").Trim()
                if ($snippet.Length -gt 120) { $snippet = $snippet.Substring(0, 120) }
                $result.Reason = "联网探测正文不符合预期（HTTP $($result.StatusCode)）：$snippet"
            }
        } finally {
            $resp.Close()
        }
    } catch [System.Net.WebException] {
        if ($_.Exception.Response) {
            $result.StatusCode = [int]$_.Exception.Response.StatusCode
            if ($result.StatusCode -in @(301, 302, 303, 307, 308)) {
                $result.CaptiveSuspected = $true
                $result.Reason = "联网探测被重定向，疑似校园网认证页"
            } else {
                $result.Reason = "联网探测 HTTP $($result.StatusCode)：$($_.Exception.Message)"
            }
            $_.Exception.Response.Close()
        } else {
            $result.Reason = "联网探测失败：$($_.Exception.Message)"
        }
    } catch {
        $result.Reason = "联网探测异常：$($_.Exception.Message)"
    }
    return $result
}

function Invoke-LabPreflight {
    param(
        [Parameter(Mandatory = $true)]$Config,
        [Parameter(Mandatory = $true)][string]$RootDir,
        [Parameter(Mandatory = $true)][string]$CacheDir,
        [switch]$SkipNetworkProbe
    )
    Write-LabLog "运行前预检：权限、系统、磁盘、目录可写性与校园网状态" "STEP"
    $warnings = [System.Collections.Generic.List[string]]::new()
    $isAdmin = Test-IsAdministrator
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $osCaption = if ($os) { $os.Caption.Trim() } else { "Windows（无法读取版本）" }
    $osBuild = [System.Environment]::OSVersion.Version.Build
    $psVersion = $PSVersionTable.PSVersion.ToString()
    $is64 = [System.Environment]::Is64BitOperatingSystem
    $rootFree = Get-LabFreeSpaceGB -Path $RootDir
    $systemFree = Get-LabFreeSpaceGB -Path $env:SystemRoot
    $minFree = 5
    if ($Config.settings.minFreeDiskGB) { $minFree = [double]$Config.settings.minFreeDiskGB }
    $rootWritable = Test-LabDirectoryWritable -Path $RootDir
    $cacheWritable = Test-LabDirectoryWritable -Path $CacheDir
    $toolsDir = if ($Config.settings.toolsInstallDir) { [string]$Config.settings.toolsInstallDir } else { "C:\LabTools" }
    $toolsWritable = Test-LabDirectoryWritable -Path $toolsDir
    if (-not $toolsWritable -and -not $isAdmin) {
        $fallbackTools = Join-Path $env:LOCALAPPDATA "LabTools"
        if (Test-LabDirectoryWritable -Path $fallbackTools) {
            $Config.settings.toolsInstallDir = $fallbackTools
            $toolsDir = $fallbackTools
            $toolsWritable = $true
            $warnings.Add("C:\LabTools 不可写，已降级使用当前用户目录 $fallbackTools")
        }
    }

    if (-not $isAdmin) {
        $warnings.Add("当前不是管理员：机器级运行库、DNS/Hosts、服务与 HKLM 流氓残留、IFEO、部分系统优化可能失败或跳过；用户级软件仍会继续尝试")
    }
    if ($osBuild -lt 10240) {
        $warnings.Add("Windows Build $osBuild 过旧，VS Code/.NET 8/WebView2 等组件可能不支持")
    }
    if ($PSVersionTable.PSVersion -lt [version]"5.1") {
        $warnings.Add("PowerShell $psVersion 低于 5.1，部分命令可能不存在")
    }
    if (-not $is64) {
        $warnings.Add("当前系统不是 64 位，多数 x64 安装包无法安装")
    }
    if ($systemFree -ge 0 -and $systemFree -lt $minFree) {
        $warnings.Add("系统盘剩余空间仅 $systemFree GB，低于建议值 $minFree GB，下载和安装可能失败")
    }
    if (-not $rootWritable) {
        $warnings.Add("脚本目录不可写：$RootDir，日志和缓存将尝试使用备用目录")
    }
    if (-not $cacheWritable) {
        $warnings.Add("缓存目录不可写：$CacheDir，离线包无法保存")
    }
    if (-not $toolsWritable) {
        $warnings.Add("工具目录不可写：$toolsDir，免安装工具可能部署失败")
    }

    $captive = $null
    if (-not $SkipNetworkProbe) {
        $captive = Test-LabCaptivePortal -TimeoutSec 5
        if ($captive.CaptiveSuspected) {
            $warnings.Add("$($captive.Reason)。请先在浏览器完成校园网认证；LabBoost 仍会尝试离线缓存，不会把下载失败误报为成功")
        } elseif (-not $captive.Online) {
            $warnings.Add("$($captive.Reason)。下载可能失败，离线缓存仍可使用")
        }
    }

    $adapter = $null
    try { $adapter = Get-PrimaryNetworkAdapter } catch {}
    if (-not $adapter) {
        $warnings.Add("未检测到已连接的活动网卡，DNS 与下载功能可能失败")
    }

    $report = [PSCustomObject]@{
        Time              = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
        IsAdmin           = $isAdmin
        OsCaption         = $osCaption
        OsBuild           = $osBuild
        PowerShellVersion = $psVersion
        Is64Bit           = $is64
        RootDir           = $RootDir
        CacheDir          = $CacheDir
        ToolsDir          = $toolsDir
        RootWritable      = $rootWritable
        CacheWritable     = $cacheWritable
        ToolsWritable     = $toolsWritable
        RootFreeGB        = $rootFree
        SystemFreeGB      = $systemFree
        AdapterName       = if ($adapter) { $adapter.Name } else { "" }
        AdapterStatus     = if ($adapter) { [string]$adapter.Status } else { "未检测到" }
        CaptivePortal     = $captive
        Warnings          = $warnings.ToArray()
    }
    $script:LabPreflightReport = $report
    $script:LabStats.PreflightWarnings = $warnings

    Write-LabLog "预检结果：$osCaption (Build $osBuild)，PowerShell $psVersion，管理员=$isAdmin，系统盘剩余 $systemFree GB" "INFO"
    foreach ($warning in $warnings) {
        Write-LabLog "预检警告：$warning" "WARN"
    }
    if ($warnings.Count -eq 0) {
        [void](Add-LabItemResult -Category "运行前预检" -Name "环境预检" -Status "Success" -Reason "权限、磁盘、目录与联网探测未发现明显阻碍")
    } else {
        [void](Add-LabItemResult -Category "运行前预检" -Name "环境预检" -Status "Partial" -Reason ($warnings -join "；"))
    }
    return $report
}

function New-LabPreRunBackup {
    param(
        [Parameter(Mandatory = $true)]$Config,
        [Parameter(Mandatory = $true)][string]$RootDir,
        [switch]$CreateRestorePoint
    )
    Write-LabLog "运行前备份：保存配置、Hosts、网络与卸载注册表快照" "STEP"
    $stamp = Get-Date -Format "yyyyMMdd_HHmmss"
    $backupDir = Join-Path (Join-Path $RootDir "logs") ("backup_" + $stamp + "_" + $PID)
    try {
        New-Item -ItemType Directory -Path $backupDir -Force -ErrorAction Stop | Out-Null
    } catch {
        $backupDir = Join-Path ([Environment]::GetFolderPath("Desktop")) ("LabBoost_backup_" + $stamp)
        New-Item -ItemType Directory -Path $backupDir -Force -ErrorAction Stop | Out-Null
    }
    $script:LabBackupDirectory = $backupDir
    $saved = [System.Collections.Generic.List[string]]::new()
    $failed = [System.Collections.Generic.List[string]]::new()

    try {
        $configPath = Join-Path $RootDir "config.json"
        if (Test-Path $configPath) {
            Copy-Item -LiteralPath $configPath -Destination (Join-Path $backupDir "config.json") -Force -ErrorAction Stop
            $saved.Add("config.json")
        }
    } catch { $failed.Add("config.json：$($_.Exception.Message)") }

    try {
        $hostsPath = Join-Path $env:SystemRoot "System32\drivers\etc\hosts"
        if (Test-Path $hostsPath) {
            Copy-Item -LiteralPath $hostsPath -Destination (Join-Path $backupDir "hosts.bak") -Force -ErrorAction Stop
            $saved.Add("hosts")
        }
    } catch { $failed.Add("hosts：$($_.Exception.Message)") }

    $regExports = @(
        @{ Name = "uninstall_hklm.reg"; Key = "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall" },
        @{ Name = "uninstall_hklm_wow6432.reg"; Key = "HKLM\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall" },
        @{ Name = "uninstall_hkcu.reg"; Key = "HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall" },
        @{ Name = "run_hkcu.reg"; Key = "HKCU\Software\Microsoft\Windows\CurrentVersion\Run" },
        @{ Name = "run_hklm.reg"; Key = "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Run" },
        @{ Name = "internet_settings_hkcu.reg"; Key = "HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings" }
    )
    foreach ($item in $regExports) {
        try {
            $out = Join-Path $backupDir $item.Name
            $proc = Start-Process -FilePath "reg.exe" -ArgumentList @("export", $item.Key, $out, "/y") -Wait -PassThru -WindowStyle Hidden -ErrorAction Stop
            if ($proc.ExitCode -eq 0 -and (Test-Path $out)) {
                $saved.Add($item.Name)
            } else {
                $failed.Add("$($item.Name)：reg.exe 退出码 $($proc.ExitCode)")
            }
        } catch {
            $failed.Add("$($item.Name)：$($_.Exception.Message)")
        }
    }

    try {
        $adapter = Get-PrimaryNetworkAdapter
        if ($adapter) {
            Save-NetworkBackup -RootDir $RootDir -Adapter $adapter
            $networkBackup = Join-Path $RootDir "logs\network_backup.json"
            if (Test-Path $networkBackup) {
                Copy-Item -LiteralPath $networkBackup -Destination (Join-Path $backupDir "network_backup.json") -Force
                $saved.Add("network_backup.json")
            }
            $ipConfig = [ordered]@{
                AdapterName = $adapter.Name
                InterfaceIndex = $adapter.ifIndex
                InterfaceGuid = [string]$adapter.InterfaceGuid
                Status = [string]$adapter.Status
                LinkSpeed = [string]$adapter.LinkSpeed
                IPv4 = @((Get-NetIPAddress -InterfaceIndex $adapter.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue) | ForEach-Object { $_.IPAddress })
                IPv6 = @((Get-NetIPAddress -InterfaceIndex $adapter.ifIndex -AddressFamily IPv6 -ErrorAction SilentlyContinue) | ForEach-Object { $_.IPAddress })
                DnsServers = @((Get-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ErrorAction SilentlyContinue).ServerAddresses)
                Proxy = Get-SystemProxyInfo
            }
            $ipConfig | ConvertTo-Json -Depth 5 | Out-File -FilePath (Join-Path $backupDir "network_snapshot.json") -Encoding UTF8
            $saved.Add("network_snapshot.json")
        }
    } catch {
        $failed.Add("网络快照：$($_.Exception.Message)")
    }

    if ($CreateRestorePoint) {
        if (-not (Test-IsAdministrator)) {
            [void](Add-LabItemResult -Category "运行前备份" -Name "Windows 还原点" -Status "Skipped" -Reason "创建还原点需要管理员权限")
        } else {
            try {
                Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction SilentlyContinue
                Checkpoint-Computer -Description "LabBoost v4.1 运行前备份 $stamp" -RestorePointType "MODIFY_SETTINGS" -ErrorAction Stop
                [void](Add-LabItemResult -Category "运行前备份" -Name "Windows 还原点" -Status "Success" -Reason "已请求创建还原点")
                $saved.Add("Windows 还原点")
            } catch {
                [void](Add-LabItemResult -Category "运行前备份" -Name "Windows 还原点" -Status "Failed" -Reason $_.Exception.Message)
                $failed.Add("Windows 还原点：$($_.Exception.Message)")
            }
        }
    } else {
        [void](Add-LabItemResult -Category "运行前备份" -Name "Windows 还原点" -Status "Skipped" -Reason "配置未启用自动创建还原点；已保存注册表、Hosts 与网络快照")
    }

    $status = if ($failed.Count -eq 0) { "Success" } elseif ($saved.Count -gt 0) { "Partial" } else { "Failed" }
    $reason = "备份目录 $backupDir；已保存 $($saved.Count) 项"
    if ($failed.Count -gt 0) { $reason += "；失败：" + ($failed -join "；") }
    [void](Add-LabItemResult -Category "运行前备份" -Name "配置与注册表快照" -Status $status -Reason $reason)
    return [PSCustomObject]@{ Status = $status; Reason = $reason; BackupDirectory = $backupDir }
}

function Get-LabDiagnosticData {
    param($Config, [string]$RootDir)
    $expected = @()
    if ($script:LabStats.ExpectedSteps) { $expected = @($script:LabStats.ExpectedSteps) }
    $doneNames = @($script:LabStats.StepResults | ForEach-Object { $_.Name })
    $notExecuted = @($expected | Where-Object { $doneNames -notcontains $_ } | ForEach-Object {
        [PSCustomObject]@{ Name = $_; Status = "NotExecuted"; Reason = "流程未到达该步骤或已取消" }
    })
    return [ordered]@{
        GeneratedAt       = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
        LabBoostVersion   = if ($Config -and $Config.meta.version) { [string]$Config.meta.version } else { "4.1.0" }
        RootDir           = $RootDir
        LogFile           = $script:LabLogFile
        BackupDirectory   = $script:LabBackupDirectory
        Preflight         = $script:LabPreflightReport
        ExpectedSteps     = $expected
        StepResults       = @($script:LabStats.StepResults)
        NotExecutedSteps  = $notExecuted
        ItemResults       = @($script:LabStats.ItemResults)
        ResidualItems     = @($script:LabStats.ResidualItems)
        InstalledItems    = @($script:LabStats.InstalledItems)
        SkippedItems      = @($script:LabStats.SkippedItems)
        FailedItems       = @($script:LabStats.FailedItems)
        OptimizationsDone = @($script:LabStats.OptimizationsDone)
        ComfortTweaksDone = @($script:LabStats.ComfortTweaksDone)
        BloatwarePurgedCount = $script:LabStats.BloatwarePurgedCount
        BloatwareResidualCount = $script:LabStats.BloatwareResidualCount
        CacheHits         = $script:LabStats.CacheHits
        DownloadsDone     = $script:LabStats.DownloadsDone
        DiskFreedMB       = $script:LabStats.DiskFreedMB
    }
}

function Export-LabDiagnosticReport {
    param(
        [Parameter(Mandatory = $true)]$Config,
        [Parameter(Mandatory = $true)][string]$RootDir,
        [string]$OutputDir = ""
    )
    if ([string]::IsNullOrWhiteSpace($OutputDir)) {
        $OutputDir = Join-Path $RootDir "logs"
    }
    try {
        New-Item -ItemType Directory -Path $OutputDir -Force -ErrorAction Stop | Out-Null
    } catch {
        $OutputDir = Join-Path ([Environment]::GetFolderPath("Desktop")) "LabBoost_reports"
        New-Item -ItemType Directory -Path $OutputDir -Force -ErrorAction Stop | Out-Null
    }
    $stamp = Get-Date -Format "yyyyMMdd_HHmmss"
    $base = Join-Path $OutputDir ("LabBoost_report_" + $stamp + "_" + $PID)
    $data = Get-LabDiagnosticData -Config $Config -RootDir $RootDir
    $jsonPath = "$base.json"
    $txtPath = "$base.txt"
    $htmlPath = "$base.html"

    $data | ConvertTo-Json -Depth 10 | Out-File -FilePath $jsonPath -Encoding UTF8

    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add("LabBoost 诊断报告")
    $lines.Add("生成时间：$($data.GeneratedAt)")
    $lines.Add("版本：$($data.LabBoostVersion)")
    $lines.Add("日志：$($data.LogFile)")
    $lines.Add("备份目录：$($data.BackupDirectory)")
    $lines.Add("")
    $lines.Add("[步骤结果]")
    foreach ($step in $data.StepResults) {
        $lines.Add("- [$(ConvertTo-LabStatusText $step.Status)] $($step.Name)：$($step.Reason)（$($step.ElapsedSeconds) 秒）")
    }
    foreach ($step in $data.NotExecutedSteps) {
        $lines.Add("- [未执行] $($step.Name)：$($step.Reason)")
    }
    $lines.Add("")
    $lines.Add("[逐项结果]")
    foreach ($item in $data.ItemResults) {
        $lines.Add("- [$(ConvertTo-LabStatusText $item.Status)] [$($item.Category)] $($item.Name)：$($item.Reason)")
        if ($item.Detail) { $lines.Add("  详情：$($item.Detail)") }
    }
    $lines.Add("")
    $lines.Add("[流氓清理残留]")
    if ($data.ResidualItems.Count -eq 0) {
        $lines.Add("- 未记录残留项")
    } else {
        foreach ($item in $data.ResidualItems) {
            $lines.Add("- [$($item.Type)] $($item.Name)：$($item.Reason) $($item.Detail)")
        }
    }
    $lines.Add("")
    $lines.Add("说明：驱动问题请优先通过 Windows Update 或电脑/主板厂商官方来源处理，不要安装来源不明的第三方驱动包。")
    $lines -join "`r`n" | Out-File -FilePath $txtPath -Encoding UTF8

    $encode = { param($value) [System.Net.WebUtility]::HtmlEncode([string]$value) }
    $stepRows = foreach ($step in $data.StepResults) {
        "<tr><td>$(& $encode (ConvertTo-LabStatusText $step.Status))</td><td>$(& $encode $step.Name)</td><td>$(& $encode $step.Reason)</td><td>$($step.ElapsedSeconds)s</td></tr>"
    }
    $notRows = foreach ($step in $data.NotExecutedSteps) {
        "<tr><td>未执行</td><td>$(& $encode $step.Name)</td><td>$(& $encode $step.Reason)</td><td>-</td></tr>"
    }
    $itemRows = foreach ($item in $data.ItemResults) {
        "<tr><td>$(& $encode (ConvertTo-LabStatusText $item.Status))</td><td>$(& $encode $item.Category)</td><td>$(& $encode $item.Name)</td><td>$(& $encode $item.Reason)</td></tr>"
    }
    $residualRows = foreach ($item in $data.ResidualItems) {
        "<tr><td>$(& $encode $item.Type)</td><td>$(& $encode $item.Name)</td><td>$(& $encode $item.Reason)</td><td>$(& $encode $item.Detail)</td></tr>"
    }
    $html = @"
<!DOCTYPE html>
<html lang="zh-CN"><head><meta charset="utf-8"><title>LabBoost 诊断报告</title>
<style>body{font-family:'Microsoft YaHei',sans-serif;margin:24px;color:#222}table{border-collapse:collapse;width:100%;margin:12px 0 28px}th,td{border:1px solid #ccc;padding:7px;text-align:left;vertical-align:top}th{background:#eef4ff}code{background:#f3f3f3;padding:2px 4px}</style></head>
<body><h1>LabBoost 诊断报告</h1>
<p>生成时间：$(& $encode $data.GeneratedAt)；版本：$(& $encode $data.LabBoostVersion)</p>
<p>日志：<code>$(& $encode $data.LogFile)</code><br>备份目录：<code>$(& $encode $data.BackupDirectory)</code></p>
<h2>步骤结果</h2><table><tr><th>状态</th><th>步骤</th><th>原因</th><th>耗时</th></tr>$($stepRows -join "`n")$($notRows -join "`n")</table>
<h2>逐项结果</h2><table><tr><th>状态</th><th>类别</th><th>项目</th><th>原因</th></tr>$($itemRows -join "`n")</table>
<h2>流氓清理残留</h2><table><tr><th>类型</th><th>名称</th><th>可能原因</th><th>详情</th></tr>$($residualRows -join "`n")</table>
<p>驱动问题请优先通过 Windows Update 或电脑/主板厂商官方来源处理，不要安装来源不明的第三方驱动包。</p>
</body></html>
"@
    $html | Out-File -FilePath $htmlPath -Encoding UTF8

    $script:LabStats.ReportFiles = @($txtPath, $jsonPath, $htmlPath)
    Write-LabLog "诊断报告已导出：$txtPath；$jsonPath；$htmlPath" "OK"
    return [PSCustomObject]@{
        Status = "Success"
        Reason = "已导出 TXT、JSON、HTML 三种报告"
        TxtPath = $txtPath
        JsonPath = $jsonPath
        HtmlPath = $htmlPath
    }
}

function Export-LabLogPackage {
    param(
        [Parameter(Mandatory = $true)][string]$RootDir,
        [string]$OutputDir = ""
    )
    $logDir = Join-Path $RootDir "logs"
    if (-not (Test-Path $logDir -PathType Container)) {
        [void](Add-LabItemResult -Category "日志打包" -Name "日志压缩包" -Status "Failed" -Reason "日志目录不存在：$logDir")
        return $null
    }
    if ([string]::IsNullOrWhiteSpace($OutputDir)) {
        $OutputDir = [Environment]::GetFolderPath("Desktop")
    }
    New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
    $zipPath = Join-Path $OutputDir ("LabBoost_logs_" + (Get-Date -Format "yyyyMMdd_HHmmss") + ".zip")
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
        if (Test-Path $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
        [System.IO.Compression.ZipFile]::CreateFromDirectory($logDir, $zipPath, [System.IO.Compression.CompressionLevel]::Optimal, $true)
        [void](Add-LabItemResult -Category "日志打包" -Name "日志压缩包" -Status "Success" -Reason $zipPath)
        return $zipPath
    } catch {
        [void](Add-LabItemResult -Category "日志打包" -Name "日志压缩包" -Status "Failed" -Reason $_.Exception.Message)
        return $null
    }
}

function Test-LabOfflineCacheIntegrity {
    param(
        [Parameter(Mandatory = $true)]$Config,
        [Parameter(Mandatory = $true)][string]$CacheDir,
        [switch]$ComputeHash
    )
    Write-LabLog "离线缓存完整性检查：大小、文件头、ZIP 目录、签名与可选 SHA256" "STEP"
    $toolsDir = if ($Config.settings.toolsInstallDir) { [string]$Config.settings.toolsInstallDir } else { "C:\LabTools" }
    $entries = [System.Collections.Generic.List[PSCustomObject]]::new()
    $ariaPkg = Join-Path $CacheDir "aria2-win64.zip"
    $entries.Add([PSCustomObject]@{
        Name = "Aria2c 16线程下载引擎"; OutFile = $ariaPkg; MinSizeBytes = [int64]1500000; RequireValidSignature = $false
    })
    foreach ($item in @($Config.software | Where-Object { $_.enabled -and $_.id -ne "aria2" })) {
        try {
            $desc = Get-SoftwareComponentDescriptor -Id $item.id -CacheDir $CacheDir -ToolsDir $toolsDir -MirrorContext $null
            if ($desc) {
                $entries.Add([PSCustomObject]@{
                    Name = $item.name
                    OutFile = $desc.OutFile
                    MinSizeBytes = $desc.MinSizeBytes
                    RequireValidSignature = [bool]$desc.RequireValidSignature
                })
            }
        } catch {
            [void](Add-LabItemResult -Category "离线缓存" -Name $item.name -Status "Failed" -Reason "无法生成缓存描述：$($_.Exception.Message)")
        }
    }

    $manifestPath = Join-Path $CacheDir "cache_manifest.json"
    $manifest = @{}
    if (Test-Path $manifestPath -PathType Leaf) {
        try {
            $parsedManifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($prop in $parsedManifest.PSObject.Properties) { $manifest[$prop.Name] = [string]$prop.Value }
        } catch {
            Write-LabLog "缓存校验清单读取失败，将重新生成：$($_.Exception.Message)" "WARN"
        }
    }
    $newManifest = [ordered]@{}
    $valid = 0
    foreach ($entry in $entries) {
        if (-not (Test-Path $entry.OutFile -PathType Leaf)) {
            [void](Add-LabItemResult -Category "离线缓存" -Name $entry.Name -Status "Skipped" -Reason "缓存文件不存在：$($entry.OutFile)")
            continue
        }
        $leaf = Split-Path $entry.OutFile -Leaf
        $expectedHash = if ($manifest.ContainsKey($leaf)) { $manifest[$leaf] } else { "" }
        $verify = Get-LabFileVerification -FilePath $entry.OutFile -MinSizeBytes $entry.MinSizeBytes -RequireValidSignature:$entry.RequireValidSignature -ComputeHash:($ComputeHash -or $expectedHash) -ExpectedSha256 $expectedHash
        if ($verify.Valid) {
            $valid++
            if ($verify.Sha256) { $newManifest[$leaf] = $verify.Sha256 }
            $detail = "大小 $($verify.SizeBytes) 字节；签名 $($verify.SignatureStatus)"
            if ($verify.Sha256) { $detail += "；SHA256 $($verify.Sha256)" }
            [void](Add-LabItemResult -Category "离线缓存" -Name $entry.Name -Status "Success" -Reason "缓存校验通过" -Detail $detail)
        } else {
            [void](Add-LabItemResult -Category "离线缓存" -Name $entry.Name -Status "Failed" -Reason $verify.Reason -Detail $entry.OutFile)
        }
    }
    if ($newManifest.Count -gt 0 -and -not $script:LabDryRun) {
        try {
            $newManifest | ConvertTo-Json | Out-File -LiteralPath $manifestPath -Encoding UTF8
            Write-LabLog "已更新缓存 SHA256 清单：$manifestPath" "INFO"
        } catch {
            Write-LabLog "缓存 SHA256 清单写入失败：$($_.Exception.Message)" "WARN"
        }
    }
    $status = if ($valid -eq $entries.Count) { "Success" } elseif ($valid -gt 0) { "Partial" } else { "Failed" }
    return [PSCustomObject]@{ Status = $status; Reason = "$valid / $($entries.Count) 个缓存包校验通过"; ValidCount = $valid; TotalCount = $entries.Count }
}

function Show-LabRetryCenter {
    param(
        [Parameter(Mandatory = $true)]$Config,
        [Parameter(Mandatory = $true)][string]$RootDir,
        [Parameter(Mandatory = $true)][string]$CacheDir,
        $MirrorContext = $null
    )
    while ($true) {
        Write-Host ""
        Write-Host "   🔁 失败重试中心（每项隔离执行，失败不会阻断其他项目）" -ForegroundColor Yellow
        $failed = @($script:LabStats.ItemResults | Where-Object { $_.Status -in @("Failed", "Partial", "Residual") })
        if ($failed.Count -eq 0) {
            Write-Host "   当前没有记录到失败项。" -ForegroundColor Green
        } else {
            foreach ($item in $failed) {
                Write-Host "   - [$(ConvertTo-LabStatusText $item.Status)] [$($item.Category)] $($item.Name)：$($item.Reason)" -ForegroundColor Red
            }
        }
        Write-Host "   [1] 重试软件/运行库安装"
        Write-Host "   [2] 重新打开流氓清理与残留复查"
        Write-Host "   [3] 重试网络优化与 GitHub Hosts"
        Write-Host "   [4] 重试系统优化与舒适度优化"
        Write-Host "   [5] 检查离线缓存完整性"
        Write-Host "   [6] 导出诊断报告并打包日志到桌面"
        Write-Host "   [0] 返回"
        $choice = Read-Host "   请选择"
        switch ($choice.Trim()) {
            "1" {
                if (-not $MirrorContext) {
                    $MirrorContext = Invoke-LabStepSafely -Name "重试前镜像检测" -Action { Invoke-MirrorDetection -Config $Config }
                }
                if (-not $MirrorContext) {
                    $MirrorContext = [PSCustomObject]@{ UseDomesticMirror = $true; NpmMirrorAvailable = $false; AliveGitHubProxies = @(); IsOnline = $false }
                }
                [void](Invoke-LabStepSafely -Name "重试软件安装" -Action {
                    Invoke-SoftwareInstallation -Config $Config -MirrorContext $MirrorContext -CacheDir $CacheDir
                })
            }
            "2" {
                [void](Invoke-LabStepSafely -Name "重试流氓清理" -PartialWhenResidual -Action {
                    Invoke-BloatwarePurge -Config $Config
                })
            }
            "3" {
                [void](Invoke-LabStepSafely -Name "重试网络优化" -Action {
                    Invoke-NetworkOptimization -Config $Config -RootDir $RootDir
                })
                [void](Invoke-LabStepSafely -Name "重试 GitHub Hosts" -FailureWhenFalse -Action {
                    Update-GitHubHostsBoost
                })
            }
            "4" {
                [void](Invoke-LabStepSafely -Name "重试系统优化" -Action { Invoke-SystemOptimization -Config $Config })
                [void](Invoke-LabStepSafely -Name "重试舒适度优化" -Action { Invoke-ComfortOptimization -Config $Config })
            }
            "5" {
                [void](Invoke-LabStepSafely -Name "离线缓存完整性检查" -Action {
                    Test-LabOfflineCacheIntegrity -Config $Config -CacheDir $CacheDir -ComputeHash
                })
            }
            "6" {
                [void](Export-LabDiagnosticReport -Config $Config -RootDir $RootDir)
                [void](Export-LabLogPackage -RootDir $RootDir)
            }
            "0" { return }
            default { Write-Host "   无效输入" -ForegroundColor Red }
        }
    }
}


function Get-LabWindowsCompatibility {
    $build = [System.Environment]::OSVersion.Version.Build
    $generation = if ($build -ge 22000) { "Windows 11" } elseif ($build -ge 10240) { "Windows 10" } else { "旧版 Windows" }
    return [PSCustomObject]@{
        Build = $build
        Generation = $generation
        SupportsWin11ContextMenuTweak = ($build -ge 22000)
        SupportsModernRuntime = ($build -ge 10240)
        Note = if ($build -ge 22000) { "启用 Windows 11 适配项" } elseif ($build -ge 10240) { "跳过 Windows 11 专属项，其余按 Windows 10 执行" } else { "系统过旧，仅建议只检查与导出报告" }
    }
}

function Test-LabConfigObject {
    param($Candidate)
    $errors = [System.Collections.Generic.List[string]]::new()
    if (-not $Candidate) { $errors.Add("配置为空") }
    else {
        if (-not $Candidate.meta -or -not $Candidate.meta.version) { $errors.Add("缺少 meta.version") }
        if (-not $Candidate.settings) { $errors.Add("缺少 settings") }
        if (-not $Candidate.software -or @($Candidate.software).Count -eq 0) { $errors.Add("缺少 software 组件列表") }
        if (-not $Candidate.bloatwareRules) { $errors.Add("缺少 bloatwareRules") }
        foreach ($item in @($Candidate.software)) {
            if (-not $item.id -or -not $item.name) { $errors.Add("software 中存在缺少 id/name 的项目") }
        }
    }
    return [PSCustomObject]@{ Valid = ($errors.Count -eq 0); Errors = $errors.ToArray() }
}

function Export-LabConfig {
    param([string]$RootDir, [string]$DestinationPath)
    $source = Join-Path $RootDir "config.json"
    if (-not (Test-Path $source -PathType Leaf)) {
        [void](Add-LabItemResult -Category "配置" -Name "导出配置" -Status "Failed" -Reason "未找到 $source")
        return $false
    }
    try {
        $candidate = Get-Content -LiteralPath $source -Raw -Encoding UTF8 | ConvertFrom-Json
        $check = Test-LabConfigObject -Candidate $candidate
        if (-not $check.Valid) { throw ($check.Errors -join "；") }
        $destDir = Split-Path $DestinationPath -Parent
        if ($destDir -and -not (Test-Path $destDir)) { New-Item -ItemType Directory -Path $destDir -Force | Out-Null }
        Copy-Item -LiteralPath $source -Destination $DestinationPath -Force -ErrorAction Stop
        [void](Add-LabItemResult -Category "配置" -Name "导出配置" -Status "Success" -Reason $DestinationPath)
        return $true
    } catch {
        [void](Add-LabItemResult -Category "配置" -Name "导出配置" -Status "Failed" -Reason $_.Exception.Message)
        return $false
    }
}

function Import-LabConfig {
    param([string]$RootDir, [string]$SourcePath)
    try {
        if (-not (Test-Path $SourcePath -PathType Leaf)) { throw "导入文件不存在：$SourcePath" }
        $candidate = Get-Content -LiteralPath $SourcePath -Raw -Encoding UTF8 | ConvertFrom-Json
        $check = Test-LabConfigObject -Candidate $candidate
        if (-not $check.Valid) { throw ("配置校验失败：" + ($check.Errors -join "；")) }
        $target = Join-Path $RootDir "config.json"
        if (Test-Path $target) {
            $backup = Join-Path $RootDir ("config.before-import." + (Get-Date -Format "yyyyMMdd_HHmmss") + ".json")
            Copy-Item -LiteralPath $target -Destination $backup -Force -ErrorAction Stop
        }
        Copy-Item -LiteralPath $SourcePath -Destination $target -Force -ErrorAction Stop
        [void](Add-LabItemResult -Category "配置" -Name "导入配置" -Status "Success" -Reason "已导入并备份原配置，重新启动 LabBoost 后生效")
        return $true
    } catch {
        [void](Add-LabItemResult -Category "配置" -Name "导入配置" -Status "Failed" -Reason $_.Exception.Message)
        return $false
    }
}

function Restore-LabPreRunBackup {
    param(
        [string]$RootDir,
        [string]$BackupDirectory,
        [switch]$IncludeRegistry
    )
    if ([string]::IsNullOrWhiteSpace($BackupDirectory) -or -not (Test-Path $BackupDirectory -PathType Container)) {
        [void](Add-LabItemResult -Category "备份恢复" -Name "运行前备份" -Status "Failed" -Reason "备份目录不存在：$BackupDirectory")
        return [PSCustomObject]@{ Status = "Failed"; Reason = "备份目录不存在" }
    }
    $done = [System.Collections.Generic.List[string]]::new()
    $failed = [System.Collections.Generic.List[string]]::new()
    $configBackup = Join-Path $BackupDirectory "config.json"
    if (Test-Path $configBackup) {
        try {
            Copy-Item -LiteralPath $configBackup -Destination (Join-Path $RootDir "config.json") -Force -ErrorAction Stop
            $done.Add("config.json")
        } catch { $failed.Add("config.json：$($_.Exception.Message)") }
    }
    $hostsBackup = Join-Path $BackupDirectory "hosts.bak"
    if (Test-Path $hostsBackup) {
        if (-not (Test-IsAdministrator)) {
            $failed.Add("hosts：恢复需要管理员权限")
        } else {
            try {
                Copy-Item -LiteralPath $hostsBackup -Destination (Join-Path $env:SystemRoot "System32\drivers\etc\hosts") -Force -ErrorAction Stop
                & ipconfig /flushdns | Out-Null
                $done.Add("hosts")
            } catch { $failed.Add("hosts：$($_.Exception.Message)") }
        }
    }
    $networkBackup = Join-Path $BackupDirectory "network_backup.json"
    if (Test-Path $networkBackup) {
        try {
            $logDir = Join-Path $RootDir "logs"
            New-Item -ItemType Directory -Path $logDir -Force | Out-Null
            Copy-Item -LiteralPath $networkBackup -Destination (Join-Path $logDir "network_backup.json") -Force -ErrorAction Stop
            Restore-LabNetworkConfig -RootDir $RootDir
            $done.Add("DNS/网络")
        } catch { $failed.Add("DNS/网络：$($_.Exception.Message)") }
    }
    if ($IncludeRegistry) {
        foreach ($regFile in @(Get-ChildItem -LiteralPath $BackupDirectory -Filter "*.reg" -File -ErrorAction SilentlyContinue)) {
            try {
                $proc = Start-Process -FilePath "reg.exe" -ArgumentList @("import", $regFile.FullName) -Wait -PassThru -WindowStyle Hidden -ErrorAction Stop
                if ($proc.ExitCode -eq 0) { $done.Add($regFile.Name) } else { $failed.Add("$($regFile.Name)：reg.exe 退出码 $($proc.ExitCode)") }
            } catch { $failed.Add("$($regFile.Name)：$($_.Exception.Message)") }
        }
    }
    $status = if ($failed.Count -eq 0 -and $done.Count -gt 0) { "Success" } elseif ($done.Count -gt 0) { "Partial" } else { "Failed" }
    $reason = "已恢复：$($done -join '、')"
    if ($failed.Count -gt 0) { $reason += "；失败：$($failed -join '；')" }
    if (-not $IncludeRegistry) { $reason += "；注册表快照未导入（需显式 -RestoreRegistry）" }
    [void](Add-LabItemResult -Category "备份恢复" -Name "运行前备份" -Status $status -Reason $reason)
    return [PSCustomObject]@{ Status = $status; Reason = $reason }
}

function Get-LabExitCode {
    $hasFailure = @($script:LabStats.ItemResults | Where-Object { $_.Status -in @("Failed", "Partial", "Residual") }).Count -gt 0
    $hasStepFailure = @($script:LabStats.StepResults | Where-Object { $_.Status -in @("Failed", "Partial", "Residual", "NotExecuted") }).Count -gt 0
    if ($hasFailure -or $hasStepFailure -or $script:LabStats.BloatwareResidualCount -gt 0) {
        return 2
    }
    return 0
}
