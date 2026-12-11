# ==============================================================================
# LabBoost Reliability Module v4.4 UI
# 结构化结果、步骤隔离、预检、备份、诊断报告、日志打包、缓存检查、失败重试中心
# ==============================================================================

$script:LabPreflightReport = $null
$script:LabBackupDirectory = $null
$script:LabKeepGhostLog = $true
$script:LabDryRun = $false
$script:LabSafeMode = $false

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
        [switch]$PartialWhenResidual,
        [switch]$ReadOnly
    )
    # H10: DryRun 放行靠显式 -ReadOnly，不再靠步骤名正则匹配（曾漏“镜像与下载源检测”）。
    if ($script:LabDryRun -and -not $ReadOnly) {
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
        $req.UserAgent = "LabBoost/4.4"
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
            # PS5.1 Start-Process -ArgumentList 不给含空格元素加引号（如 Internet Settings 键名），
            # 必须用调用运算符，PowerShell 才会正确引用带空格参数。
            & reg.exe export $item.Key $out /y 2>&1 | Out-Null
            $regRc = $LASTEXITCODE
            if ($regRc -eq 0 -and (Test-Path $out)) {
                $saved.Add($item.Name)
            } else {
                $failed.Add("$($item.Name)：reg.exe 退出码 $regRc")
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
                Checkpoint-Computer -Description "LabBoost v4.3 运行前备份 $stamp" -RestorePointType "MODIFY_SETTINGS" -ErrorAction Stop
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

    # H11: 扩大备份面（服务启动类型、PATH、电源计划）并写清单供恢复校验。
    try {
        $serviceRows = @()
        if (Get-Command "Get-LabServiceWhitelist" -ErrorAction SilentlyContinue) {
            foreach ($svcName in @(Get-LabServiceWhitelist)) {
                $svc = Get-Service -Name $svcName -ErrorAction SilentlyContinue
                if ($svc) { $serviceRows += [ordered]@{ name=$svcName; startType=[string]$svc.StartType; status=[string]$svc.Status } }
            }
        }
        $serviceRows | ConvertTo-Json -Depth 4 | Out-File -LiteralPath (Join-Path $backupDir "services_snapshot.json") -Encoding UTF8
        $saved.Add("services_snapshot.json")
    } catch { $failed.Add("services_snapshot.json：$($_.Exception.Message)") }
    try {
        [ordered]@{
            MachinePath = [System.Environment]::GetEnvironmentVariable("Path", "Machine")
            UserPath = [System.Environment]::GetEnvironmentVariable("Path", "User")
        } | ConvertTo-Json -Depth 3 | Out-File -LiteralPath (Join-Path $backupDir "path_snapshot.json") -Encoding UTF8
        $saved.Add("path_snapshot.json")
    } catch { $failed.Add("path_snapshot.json：$($_.Exception.Message)") }
    try {
        $powerOut = & powercfg.exe /getactivescheme 2>&1 | Out-String
        [System.IO.File]::WriteAllText((Join-Path $backupDir "power_scheme.txt"), $powerOut, (New-Object System.Text.UTF8Encoding($true)))
        $saved.Add("power_scheme.txt")
    } catch { $failed.Add("power_scheme.txt：$($_.Exception.Message)") }

    $status = if ($failed.Count -eq 0) { "Success" } elseif ($saved.Count -gt 0) { "Partial" } else { "Failed" }
    try {
        $manifestFiles = @()
        foreach ($file in @(Get-ChildItem -LiteralPath $backupDir -File -ErrorAction SilentlyContinue)) {
            $manifestFiles += [ordered]@{
                name = $file.Name
                size = [int64]$file.Length
                sha256 = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256 -ErrorAction Stop).Hash
            }
        }
        $manifest = [ordered]@{
            format = "LabBoostPreRunBackup"
            version = "5.2.1"
            createdAt = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
            computerName = $env:COMPUTERNAME
            userName = $env:USERNAME
            backupStatus = $status
            files = $manifestFiles
            registryKeys = @($regExports | ForEach-Object { $_.Key })
            notBackedUp = @("Appx 已卸载包", "计划任务定义", "防火墙规则", "系统/舒适度优化的全部注册表原值", "文件关联全部原值", "IFEO 原 Debugger 值")
            note = "恢复时只恢复清单内且 SHA256 匹配的文件；注册表 .reg 导入是合并而非回滚，新增键不会被删除。"
        }
        [System.IO.File]::WriteAllText((Join-Path $backupDir "backup_manifest.json"),
            ($manifest | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($true)))
    } catch {
        $failed.Add("backup_manifest.json：$($_.Exception.Message)")
        $status = if ($saved.Count -gt 0) { "Partial" } else { "Failed" }
    }
    # v4.4：成功/部分成功时把真实备份目录写入 LabStats，供汇总回滚命令与报告使用。
    if ($status -in @("Success", "Partial") -and (Test-Path -LiteralPath $backupDir -PathType Container)) {
        $script:LabStats.BackupDir = $backupDir
    }
    $reason = "备份目录 $backupDir；已保存 $($saved.Count) 项"
    if ($failed.Count -gt 0) { $reason += "；失败：" + ($failed -join "；") }
    [void](Add-LabItemResult -Category "运行前备份" -Name "配置与注册表快照" -Status $status -Reason $reason)
    return [PSCustomObject]@{ Status = $status; Reason = $reason; BackupDirectory = $backupDir; BackupDir = $backupDir }
}

function Get-LabDiagnosticData {
    param($Config, [string]$RootDir)
    $expected = @()
    if ($script:LabStats.ExpectedSteps) { $expected = @($script:LabStats.ExpectedSteps) }
    $doneNames = @($script:LabStats.StepResults | ForEach-Object { $_.Name })
    $notExecuted = @($expected | Where-Object { $doneNames -notcontains $_ } | ForEach-Object {
        [PSCustomObject]@{ Name = $_; Status = "NotExecuted"; Reason = "流程未到达该步骤或已取消" }
    })
    # v4.4：采集运行后快照并生成对比行（Core 提供接口；缺失时降级为空，不阻断报告）。
    $beforeSnapshot = $null
    $afterSnapshot = $null
    $comparisonRows = @()
    $backupDirValue = ""
    $retryCommandValue = '.\app\LabBoost.ps1 -RetryCenter'
    try { $beforeSnapshot = $script:LabStats.BeforeSnapshot } catch {}
    try { if ($script:LabStats.BackupDir) { $backupDirValue = [string]$script:LabStats.BackupDir } } catch {}
    if ([string]::IsNullOrWhiteSpace($backupDirValue) -and $script:LabBackupDirectory) {
        $backupDirValue = [string]$script:LabBackupDirectory
    }
    try { if ($script:LabStats.RetryCommand) { $retryCommandValue = [string]$script:LabStats.RetryCommand } } catch {}
    if (Get-Command "Get-LabRunSnapshot" -ErrorAction SilentlyContinue) {
        $afterSnapshot = Get-LabRunSnapshot -Phase "After"
        $script:LabStats.AfterSnapshot = $afterSnapshot
        if (Get-Command "Get-LabComparisonRows" -ErrorAction SilentlyContinue) {
            $comparisonRows = @(Get-LabComparisonRows -Before $beforeSnapshot -After $afterSnapshot)
        }
    }
    return [ordered]@{
        GeneratedAt       = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
        LabBoostVersion   = if ($Config -and $Config.meta.version) { [string]$Config.meta.version } else { "5.2.1" }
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
        BeforeSnapshot    = $beforeSnapshot
        AfterSnapshot     = $afterSnapshot
        ComparisonRows    = $comparisonRows
        BackupDir         = $backupDirValue
        RetryCommand      = $retryCommandValue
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
    $lines.Add("[运行前后对比]")
    if (@($data.ComparisonRows).Count -gt 0) {
        foreach ($row in @($data.ComparisonRows)) {
            $lines.Add("- $($row.Label)：$($row.Before) -> $($row.After)（$($row.Delta)）")
        }
    } else {
        $lines.Add("- 未采集运行前后快照")
    }
    if ($data.BackupDir -and (Test-Path -LiteralPath $data.BackupDir -PathType Container)) {
        $lines.Add("回滚命令：.\app\LabBoost.ps1 -RestoreBackup `"$($data.BackupDir)`"")
    }
    $lines.Add("重试命令：$($data.RetryCommand)")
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
        "<tr data-status='$(& $encode $step.Status)'><td>$(& $encode (ConvertTo-LabStatusText $step.Status))</td><td>$(& $encode $step.Name)</td><td>$(& $encode $step.Reason)</td><td>$($step.ElapsedSeconds)s</td></tr>"
    }
    $notRows = foreach ($step in $data.NotExecutedSteps) {
        "<tr data-status='NotExecuted'><td>未执行</td><td>$(& $encode $step.Name)</td><td>$(& $encode $step.Reason)</td><td>-</td></tr>"
    }
    $itemRows = foreach ($item in $data.ItemResults) {
        "<tr data-status='$(& $encode $item.Status)'><td>$(& $encode (ConvertTo-LabStatusText $item.Status))</td><td>$(& $encode $item.Category)</td><td>$(& $encode $item.Name)</td><td>$(& $encode $item.Reason)</td></tr>"
    }
    $residualRows = foreach ($item in $data.ResidualItems) {
        "<tr data-status='Residual'><td>$(& $encode $item.Type)</td><td>$(& $encode $item.Name)</td><td>$(& $encode $item.Reason)</td><td>$(& $encode $item.Detail)</td></tr>"
    }
    $kpiTotal = @($data.StepResults).Count + @($data.NotExecutedSteps).Count
    $kpiOk = @($data.ItemResults | Where-Object { $_.Status -eq "Success" }).Count
    $kpiSkip = @($data.ItemResults | Where-Object { $_.Status -eq "Skipped" }).Count
    $kpiFail = @($data.ItemResults | Where-Object { $_.Status -in @("Failed","Partial","Residual","NotExecuted") }).Count + @($data.ResidualItems).Count
    $failedItems = @($data.ItemResults | Where-Object { $_.Status -in @("Failed","Partial","Residual") })
    $failedCards = foreach ($item in $failedItems) {
        "<div class='card fail' data-status='$(& $encode $item.Status)'><strong>$(& $encode $item.Name)</strong> [$(& $encode $item.Category)]<br>$(& $encode $item.Reason)<br>定点重试：<code>$(& $encode $data.RetryCommand)</code> <button type='button' class='copy-btn' data-copy='$(& $encode $data.RetryCommand)'>复制命令</button></div>"
    }
    if (-not $failedCards) { $failedCards = @("<div class='card ok' data-status='Success'>无失败项</div>") }
    $comparisonRowHtml = foreach ($row in @($data.ComparisonRows)) {
        "<tr><td>$(& $encode $row.Label)</td><td>$(& $encode $row.Before)</td><td>$(& $encode $row.After)</td><td>$(& $encode $row.Delta)</td></tr>"
    }
    if (-not $comparisonRowHtml) {
        $comparisonRowHtml = @("<tr><td colspan='4'>未采集运行前后快照</td></tr>")
    }
    $commandHtml = "<p>重试命令：<code>$(& $encode $data.RetryCommand)</code> " +
        "<button type='button' class='copy-btn' data-copy='$(& $encode $data.RetryCommand)'>复制命令</button></p>"
    if ($data.BackupDir -and (Test-Path -LiteralPath $data.BackupDir -PathType Container)) {
        $rollbackCommand = '.\app\LabBoost.ps1 -RestoreBackup "' + [string]$data.BackupDir + '"'
        $commandHtml = "<p>回滚命令：<code>$(& $encode $rollbackCommand)</code> " +
            "<button type='button' class='copy-btn' data-copy='$(& $encode $rollbackCommand)'>复制命令</button></p>" + $commandHtml
    }
    $comparisonHtml = "<div class='card compare'><h2>运行前后对比</h2>" +
        "<table><tr><th>指标</th><th>运行前</th><th>运行后</th><th>变化</th></tr>" +
        ($comparisonRowHtml -join "`n") + "</table>" + $commandHtml + "</div>"
    $filterHtml = "<div class='filters' role='group' aria-label='状态筛选'>" +
        "<button type='button' class='filter-btn active' data-filter='all'>全部</button>" +
        "<button type='button' class='filter-btn' data-filter='failed'>失败/残留</button>" +
        "<button type='button' class='filter-btn' data-filter='skipped'>跳过</button>" +
        "<button type='button' class='filter-btn' data-filter='success'>成功</button></div>"
    $html = @"
<!DOCTYPE html>
<html lang="zh-CN"><head><meta charset="utf-8"><title>LabBoost 诊断报告</title>
<style>
body{font-family:'Microsoft YaHei',system-ui,sans-serif;margin:24px;background:#f6f8fa;color:#1f2937}
h1{font-size:22px}.kpis{display:flex;gap:12px;flex-wrap:wrap;margin:16px 0}
.kpi{background:#fff;border-radius:10px;padding:14px 18px;min-width:130px;box-shadow:0 1px 3px rgba(0,0,0,.08);border-top:4px solid #38bdf8}
.kpi b{font-size:26px;display:block}.kpi.ok{border-top-color:#34d399}.kpi.skip{border-top-color:#94a3b8}.kpi.fail{border-top-color:#f87171}
.card{background:#fff;border-radius:10px;padding:14px 18px;margin:12px 0;box-shadow:0 1px 3px rgba(0,0,0,.08)}
.card.fail{border-left:4px solid #f87171}.card.ok{border-left:4px solid #34d399}
details{background:#fff;border-radius:10px;padding:12px 18px;margin:12px 0;box-shadow:0 1px 3px rgba(0,0,0,.08)}
summary{cursor:pointer;font-weight:600}
table{border-collapse:collapse;width:100%;margin:12px 0}th,td{border:1px solid #e5e7eb;padding:7px;text-align:left;vertical-align:top}th{background:#eef6ff}
code{background:#f1f5f9;padding:2px 6px;border-radius:4px}
.card.compare{border-left:4px solid #38bdf8}.card.compare h2{margin:0 0 8px;font-size:18px}
.filters{display:flex;gap:8px;flex-wrap:wrap;margin:16px 0 4px}
.filter-btn,.copy-btn{cursor:pointer;border:1px solid #cbd5e1;background:#fff;color:#334155;border-radius:999px;padding:5px 14px;font-size:14px}
.filter-btn.active{background:#0ea5e9;border-color:#0ea5e9;color:#fff}
.copy-btn{border-radius:6px;padding:2px 10px;font-size:13px}
.filter-btn:hover,.copy-btn:hover{border-color:#38bdf8}
</style></head>
<body><h1>LabBoost 诊断报告</h1>
<p>生成时间：$(& $encode $data.GeneratedAt)；版本：$(& $encode $data.LabBoostVersion)</p>
<p>日志：<code>$(& $encode $data.LogFile)</code><br>备份目录：<code>$(& $encode $data.BackupDirectory)</code></p>
$comparisonHtml
<div class="kpis">
<div class="kpi"><b>$kpiTotal</b>总步骤</div>
<div class="kpi ok"><b>$kpiOk</b>成功</div>
<div class="kpi skip"><b>$kpiSkip</b>跳过</div>
<div class="kpi fail"><b>$kpiFail</b>失败与残留</div>
</div>
$filterHtml
<h2>失败项与重试</h2>$($failedCards -join "`n")
<details open><summary>步骤结果</summary><table><tr><th>状态</th><th>步骤</th><th>原因</th><th>耗时</th></tr>$($stepRows -join "`n")$($notRows -join "`n")</table></details>
<details><summary>逐项结果</summary><table><tr><th>状态</th><th>类别</th><th>项目</th><th>原因</th></tr>$($itemRows -join "`n")</table></details>
<details><summary>流氓清理残留</summary><table><tr><th>类型</th><th>名称</th><th>可能原因</th><th>详情</th></tr>$($residualRows -join "`n")</table></details>
<p>驱动问题请优先通过 Windows Update 或电脑/主板厂商官方来源处理，不要安装来源不明的第三方驱动包。</p>
<script>
(function () {
  var groups = {
    failed: ["Failed", "Partial", "Residual", "NotExecuted"],
    skipped: ["Skipped"],
    success: ["Success"]
  };
  function applyFilter(name) {
    var rows = document.querySelectorAll("[data-status]");
    for (var i = 0; i < rows.length; i++) {
      var status = rows[i].getAttribute("data-status");
      var show = name === "all" || (groups[name] && groups[name].indexOf(status) >= 0);
      rows[i].style.display = show ? "" : "none";
    }
    var btns = document.querySelectorAll(".filter-btn");
    for (var j = 0; j < btns.length; j++) {
      if (btns[j].getAttribute("data-filter") === name) {
        btns[j].classList.add("active");
      } else {
        btns[j].classList.remove("active");
      }
    }
  }
  var filterBtns = document.querySelectorAll(".filter-btn");
  for (var k = 0; k < filterBtns.length; k++) {
    filterBtns[k].addEventListener("click", function () {
      applyFilter(this.getAttribute("data-filter"));
    });
  }
  function markCopied(btn, ok) {
    var old = btn.getAttribute("data-label") || btn.textContent;
    btn.setAttribute("data-label", old);
    btn.textContent = ok ? "已复制" : "复制失败，请手动复制";
    setTimeout(function () { btn.textContent = old; }, 1600);
  }
  function fallbackCopy(text, btn) {
    var ta = document.createElement("textarea");
    ta.value = text;
    ta.setAttribute("readonly", "readonly");
    ta.style.position = "fixed";
    ta.style.opacity = "0";
    document.body.appendChild(ta);
    ta.select();
    try { ta.setSelectionRange(0, ta.value.length); } catch (e) {}
    var ok = false;
    try { ok = document.execCommand("copy"); } catch (e2) { ok = false; }
    document.body.removeChild(ta);
    markCopied(btn, ok);
  }
  var copyBtns = document.querySelectorAll(".copy-btn");
  for (var m = 0; m < copyBtns.length; m++) {
    copyBtns[m].addEventListener("click", function () {
      var btn = this;
      var text = btn.getAttribute("data-copy") || "";
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(text).then(function () {
          markCopied(btn, true);
        }, function () {
          fallbackCopy(text, btn);
        });
      } else {
        fallbackCopy(text, btn);
      }
    });
  }
})();
</script>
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
        ExpectedSha256 = (Get-LabComponentSha256 -Config $Config -Id "aria2"); ExpectedPublisherPatterns = @()
    })
    foreach ($item in @($Config.software | Where-Object { $_.enabled -and $_.id -ne "aria2" })) {
        try {
            $desc = Get-SoftwareComponentDescriptor -Id $item.id -CacheDir $CacheDir -ToolsDir $toolsDir -MirrorContext $null -Config $Config
            if ($desc) {
                $entries.Add([PSCustomObject]@{
                    Name = $item.name
                    OutFile = $desc.OutFile
                    MinSizeBytes = $desc.MinSizeBytes
                    RequireValidSignature = [bool]$desc.RequireValidSignature
                    ExpectedSha256 = [string]$desc.ExpectedSha256
                    ExpectedPublisherPatterns = @($desc.ExpectedPublisherPatterns)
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
        $pinnedHash = [string]$entry.ExpectedSha256
        $expectedHash = if ($pinnedHash) { $pinnedHash } elseif ($manifest.ContainsKey($leaf)) { $manifest[$leaf] } else { "" }
        $verify = Get-LabFileVerification -FilePath $entry.OutFile -MinSizeBytes $entry.MinSizeBytes -RequireValidSignature:$entry.RequireValidSignature -ComputeHash:($ComputeHash -or $expectedHash) -ExpectedSha256 $expectedHash -ExpectedPublisherPatterns @($entry.ExpectedPublisherPatterns)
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
        Write-Host "    失败重试中心（每项隔离执行，失败不会阻断其他项目）" -ForegroundColor Yellow
        $failed = @($script:LabStats.ItemResults | Where-Object { $_.Status -in @("Failed", "Partial", "Residual") })
        if ($failed.Count -eq 0) {
            Write-Host "   当前没有记录到失败项。" -ForegroundColor Green
        } else {
            foreach ($item in $failed) {
                Write-Host "   - [$(ConvertTo-LabStatusText $item.Status)] [$($item.Category)] $($item.Name)：$($item.Reason)" -ForegroundColor Red
            }
        }
        Write-LabMenuLine -Line "[1] 重试软件/运行库安装" -NoBorder
        Write-LabMenuLine -Line "[2] 重新打开流氓清理与残留复查" -NoBorder
        Write-LabMenuLine -Line "[3] 重试网络优化与 GitHub Hosts" -NoBorder
        Write-LabMenuLine -Line "[4] 重试系统优化与舒适度优化" -NoBorder
        Write-LabMenuLine -Line "[5] 检查离线缓存完整性" -NoBorder
        Write-LabMenuLine -Line "[6] 导出诊断报告并打包日志到桌面" -NoBorder
        Write-LabMenuLine -Line "[0] 返回" -NoBorder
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
    if (-not $Candidate) { $errors.Add("配置为空"); return [PSCustomObject]@{ Valid=$false; Errors=$errors.ToArray() } }
    # H16: 完整 schema 校验。配置即权限：类型/范围/正则/DNS/工具目录/扩展 ID 全验，
    # 字符串 "false" 不再当真值，未知 settings 键直接拒绝。
    if (-not $Candidate.meta -or [string]$Candidate.meta.version -notmatch '^\d+\.\d+\.\d+$') {
        $errors.Add("meta.version 必须是 x.y.z 版本号")
    }
    if (-not $Candidate.settings) {
        $errors.Add("缺少 settings")
    } else {
        $boolKeys = @("keepCampusDnsAsFallback","enableGitHubHostsBoost","autoPurgeBloatwareInPipeline",
            "enableAria2Acceleration","enableVsCodeExtensionCache","allowAutoPurgeMedium","createRestorePoint",
            "verifyAuthenticode","enableSystemRepairInPipeline","enablePrefetchPipeline","enableIfeoShieldInPipeline",
            "autoImportLabProfile","enableSafeOptimizeCheckInPipeline","appxCleanupRequireConfirm",
            "serviceOptimizationRequireConfirm","activationCheckInDryRun")
        $intRanges = @{
            downloadTimeoutSec = @(10, 3600); downloadRetryCount = @(0, 10)
            bloatwareCleanupRounds = @(1, 5); bloatwareUninstallTimeoutSec = @(10, 600)
            junkCleanupMinAgeDays = @(1, 90)
        }
        $knownKeys = @($boolKeys) + @($intRanges.Keys) + @("cacheDirName","toolsInstallDir","preferDomesticMirror","proxyMode","minFreeDiskGB","componentSha256")
        foreach ($prop in $Candidate.settings.PSObject.Properties) {
            if ($knownKeys -notcontains $prop.Name) { $errors.Add("settings 含未知键：$($prop.Name)") }
        }
        foreach ($key in $boolKeys) {
            $prop = $Candidate.settings.PSObject.Properties[$key]
            if ($prop -and $prop.Value -isnot [bool]) { $errors.Add("settings.$key 必须是布尔值，不能是字符串/数字") }
        }
        foreach ($key in $intRanges.Keys) {
            $prop = $Candidate.settings.PSObject.Properties[$key]
            if ($prop) {
                $isInt = ($prop.Value -is [int] -or $prop.Value -is [long])
                if (-not $isInt -or $prop.Value -lt $intRanges[$key][0] -or $prop.Value -gt $intRanges[$key][1]) {
                    $errors.Add("settings.$key 必须是 $($intRanges[$key][0])-$($intRanges[$key][1]) 的整数")
                }
            }
        }
        $cacheProp = $Candidate.settings.PSObject.Properties["cacheDirName"]
        if ($cacheProp -and [string]$cacheProp.Value -notmatch '^[A-Za-z0-9._-]+$') {
            $errors.Add("settings.cacheDirName 必须是单层目录名")
        }
        $toolsProp = $Candidate.settings.PSObject.Properties["toolsInstallDir"]
        if ($toolsProp) {
            $toolsDir = [string]$toolsProp.Value
            if ($toolsDir -notmatch '^[A-Za-z]:\\[^"\*\?\[\]]+$' -or $toolsDir -match '\.\.') {
                $errors.Add("settings.toolsInstallDir 必须是本地绝对路径且不含通配符/..")
            }
        }
        $mirrorProp = $Candidate.settings.PSObject.Properties["preferDomesticMirror"]
        if ($mirrorProp -and [string]$mirrorProp.Value -notin @("auto","true","false")) {
            $errors.Add("settings.preferDomesticMirror 只能是 auto/true/false")
        }
        $proxyModeProp = $Candidate.settings.PSObject.Properties["proxyMode"]
        if ($proxyModeProp -and [string]$proxyModeProp.Value -notin @("auto","direct","proxy")) {
            $errors.Add("settings.proxyMode 只能是 auto/direct/proxy")
        }
        $diskProp = $Candidate.settings.PSObject.Properties["minFreeDiskGB"]
        if ($diskProp -and ($diskProp.Value -is [string] -or [double]$diskProp.Value -lt 0 -or [double]$diskProp.Value -gt 1000)) {
            $errors.Add("settings.minFreeDiskGB 必须是 0-1000 的数字")
        }
        $hashProp = $Candidate.settings.PSObject.Properties["componentSha256"]
        if ($hashProp) {
            foreach ($hp in $hashProp.Value.PSObject.Properties) {
                if ($hp.Name -notin @("aria2","jetbrains_mono","snipaste","trafficmonitor","7zip","dev_uv","dev_w64devkit","dev_openjdk21","dev_maven")) {
                    $errors.Add("settings.componentSha256 含未知组件：$($hp.Name)")
                } elseif ([string]$hp.Value -ne "" -and [string]$hp.Value -notmatch '^[0-9A-Fa-f]{64}$') {
                    $errors.Add("settings.componentSha256.$($hp.Name) 必须是空字符串或 64 位十六进制 SHA256")
                }
            }
        }
    }
    foreach ($dns in @($Candidate.dnsProviders)) {
        foreach ($field in @("primary","secondary")) {
            $value = [string]$dns.$field
            $ip = $null
            if ($value -and -not [System.Net.IPAddress]::TryParse($value, [ref]$ip)) {
                $errors.Add("dnsProviders.$field 不是合法 IP：$value")
            }
        }
    }
    foreach ($probe in @($Candidate.mirrorProbes)) {
        if ([string]$probe.url -notmatch '^https://') { $errors.Add("mirrorProbes.url 必须是 https：$($probe.url)") }
    }
    $knownSoftware = @("aria2","vcredist_x64","vcredist_x86","dotnet8_desktop","webview2","jetbrains_mono","7zip","git","everything","snipaste","trafficmonitor","vscode")
    if (-not $Candidate.software -or @($Candidate.software).Count -eq 0) {
        $errors.Add("缺少 software 组件列表")
    } else {
        $seenIds = @{}
        foreach ($item in @($Candidate.software)) {
            if ([string]$item.id -notin $knownSoftware) { $errors.Add("software 含未知 id：$($item.id)") }
            if ($seenIds.ContainsKey([string]$item.id)) { $errors.Add("software id 重复：$($item.id)") }
            $seenIds[[string]$item.id] = $true
            if (-not $item.name) { $errors.Add("software $($item.id) 缺少 name") }
            if ($null -ne $item.enabled -and $item.enabled -isnot [bool]) { $errors.Add("software $($item.id).enabled 必须是布尔值") }
        }
    }
    foreach ($ext in @($Candidate.vscodeExtensions)) {
        if ([string]$ext.id -notmatch '^[A-Za-z0-9][A-Za-z0-9_-]*\.[A-Za-z0-9][A-Za-z0-9_-]*$') {
            $errors.Add("vscodeExtensions id 不合法（防参数注入）：$($ext.id)")
        }
        if ($null -ne $ext.enabled -and $ext.enabled -isnot [bool]) { $errors.Add("vscodeExtensions $($ext.id).enabled 必须是布尔值") }
    }
    foreach ($section in @("systemOptimizations","comfortOptimizations")) {
        $obj = $Candidate.$section
        if ($obj) {
            foreach ($prop in $obj.PSObject.Properties) {
                if ($prop.Value -isnot [bool]) { $errors.Add("$section.$($prop.Name) 必须是布尔值") }
            }
        }
    }
    if (-not $Candidate.bloatwareRules) {
        $errors.Add("缺少 bloatwareRules")
    } else {
        $rules = $Candidate.bloatwareRules
        foreach ($listName in @("protectedPatterns","strongProtectedPatterns","heuristicNamePatterns","roguePublisherPatterns","rogueFolderPatterns","processPatterns")) {
            foreach ($pat in @($rules.$listName)) {
                if ($pat -isnot [string]) { $errors.Add("bloatwareRules.$listName 含非字符串项"); continue }
                try { [void][regex]::new($pat) } catch { $errors.Add("bloatwareRules.$listName 正则不合法：$pat") }
            }
        }
        foreach ($exeName in @($rules.ifeoBlockExecutables)) {
            if ([string]$exeName -notmatch '^[A-Za-z0-9_.-]+\.exe$') {
                $errors.Add("ifeoBlockExecutables 含非法 exe 名（不允许路径）：$exeName")
            }
        }
        foreach ($cat in @($rules.categories)) {
            if (-not $cat.category) { $errors.Add("bloatwareRules.categories 缺少 category") }
            foreach ($pat in @($cat.patterns)) {
                try { [void][regex]::new([string]$pat) } catch { $errors.Add("categories 正则不合法：$pat") }
            }
        }
    }
    return [PSCustomObject]@{ Valid = ($errors.Count -eq 0); Errors = $errors.ToArray() }
}

function Export-LabConfig {
    param([string]$RootDir, [string]$DestinationPath, [switch]$Confirmed)
    if ($script:LabDryRun) {
        [void](Add-LabItemResult -Category "配置" -Name "导出配置" -Status "Skipped" -Reason "DryRun 只检查，拒绝导出覆盖文件")
        return $false
    }
    $source = Join-Path $RootDir "config.json"
    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
        [void](Add-LabItemResult -Category "配置" -Name "导出配置" -Status "Failed" -Reason "未找到 $source")
        return $false
    }
    if ((Test-Path -LiteralPath $DestinationPath -PathType Leaf) -and -not $Confirmed) {
        $answer = Read-Host "  目标文件已存在：$DestinationPath，输入 Y 覆盖，直接回车取消"
        if ($answer -notmatch '^[Yy](es)?$') {
            [void](Add-LabItemResult -Category "配置" -Name "导出配置" -Status "Skipped" -Reason "目标已存在且用户未确认覆盖")
            return $false
        }
    }
    try {
        $candidate = Get-Content -LiteralPath $source -Raw -Encoding UTF8 | ConvertFrom-Json
        $check = Test-LabConfigObject -Candidate $candidate
        if (-not $check.Valid) { throw ($check.Errors -join "；") }
        $destDir = Split-Path $DestinationPath -Parent
        if ($destDir -and -not (Test-Path -LiteralPath $destDir)) { New-Item -ItemType Directory -Path $destDir -Force | Out-Null }
        Copy-Item -LiteralPath $source -Destination $DestinationPath -Force -ErrorAction Stop
        [void](Add-LabItemResult -Category "配置" -Name "导出配置" -Status "Success" -Reason $DestinationPath)
        return $true
    } catch {
        [void](Add-LabItemResult -Category "配置" -Name "导出配置" -Status "Failed" -Reason $_.Exception.Message)
        return $false
    }
}

function Get-LabConfigDiff {
    param($Current, $Candidate)
    $diff = [System.Collections.Generic.List[string]]::new()
    $criticalSettings = @("allowAutoPurgeMedium","enableIfeoShieldInPipeline","autoPurgeBloatwareInPipeline",
        "enableSystemRepairInPipeline","enableGitHubHostsBoost","verifyAuthenticode","toolsInstallDir",
        "cacheDirName","enablePrefetchPipeline","autoImportLabProfile","junkCleanupMinAgeDays")
    foreach ($key in $criticalSettings) {
        $oldValue = if ($Current -and $Current.settings) { [string]$Current.settings.$key } else { "" }
        $newValue = if ($Candidate -and $Candidate.settings) { [string]$Candidate.settings.$key } else { "" }
        if ($oldValue -ne $newValue) { $diff.Add("settings.$key：$oldValue -> $newValue") }
    }
    if ($Candidate -and $Candidate.settings -and $Candidate.settings.componentSha256) {
        foreach ($hp in $Candidate.settings.componentSha256.PSObject.Properties) {
            $oldHash = ""
            if ($Current -and $Current.settings -and $Current.settings.componentSha256) {
                $oldProp = $Current.settings.componentSha256.PSObject.Properties[$hp.Name]
                if ($oldProp) { $oldHash = [string]$oldProp.Value }
            }
            if ($oldHash -ne [string]$hp.Value) {
                $diff.Add("settings.componentSha256.$($hp.Name)：$(if ($oldHash) { '已设置' } else { '空' }) -> $(if ([string]$hp.Value) { '已设置' } else { '空' })")
            }
        }
    }
    $oldEnabled = @{}
    foreach ($item in @($Current.software)) { $oldEnabled[[string]$item.id] = [bool]$item.enabled }
    foreach ($item in @($Candidate.software)) {
        if ($oldEnabled.ContainsKey([string]$item.id) -and $oldEnabled[[string]$item.id] -ne [bool]$item.enabled) {
            $diff.Add("software.$($item.id).enabled：$($oldEnabled[[string]$item.id]) -> $($item.enabled)")
        }
    }
    $oldDns = (@($Current.dnsProviders) | ForEach-Object { "$($_.primary)/$($_.secondary)" }) -join ","
    $newDns = (@($Candidate.dnsProviders) | ForEach-Object { "$($_.primary)/$($_.secondary)" }) -join ","
    if ($oldDns -ne $newDns) { $diff.Add("dnsProviders 已变化") }
    $oldExt = (@($Current.vscodeExtensions) | ForEach-Object { $_.id }) -join ","
    $newExt = (@($Candidate.vscodeExtensions) | ForEach-Object { $_.id }) -join ","
    if ($oldExt -ne $newExt) { $diff.Add("vscodeExtensions 已变化") }
    return @($diff)
}

function Import-LabConfig {
    param([string]$RootDir, [string]$SourcePath, [switch]$Confirmed)
    if ($script:LabDryRun) {
        [void](Add-LabItemResult -Category "配置" -Name "导入配置" -Status "Skipped" -Reason "DryRun 只检查，拒绝导入覆盖 config.json")
        return $false
    }
    try {
        if (-not (Test-Path -LiteralPath $SourcePath -PathType Leaf)) { throw "导入文件不存在：$SourcePath" }
        $candidate = Get-Content -LiteralPath $SourcePath -Raw -Encoding UTF8 | ConvertFrom-Json
        $check = Test-LabConfigObject -Candidate $candidate
        if (-not $check.Valid) { throw ("配置校验失败：" + ($check.Errors -join "；")) }
        $target = Join-Path $RootDir "config.json"
        $current = $null
        if (Test-Path -LiteralPath $target -PathType Leaf) {
            try { $current = Get-Content -LiteralPath $target -Raw -Encoding UTF8 | ConvertFrom-Json } catch {}
        }
        $diff = @(Get-LabConfigDiff -Current $current -Candidate $candidate)
        if ($diff.Count -gt 0) {
            Write-Host "  导入配置关键差异（配置即权限，请核对）：" -ForegroundColor Yellow
            foreach ($line in ($diff | Select-Object -First 50)) { Write-Host "    $line" -ForegroundColor White }
            if (-not $Confirmed) {
                $answer = Read-Host "  输入 Y 确认导入并覆盖 config.json，直接回车取消"
                if ($answer -notmatch '^[Yy](es)?$') {
                    [void](Add-LabItemResult -Category "配置" -Name "导入配置" -Status "Skipped" -Reason "用户未确认配置差异")
                    return $false
                }
            }
        }
        if (Test-Path -LiteralPath $target) {
            $backup = Join-Path $RootDir ("config.before-import." + (Get-Date -Format "yyyyMMdd_HHmmss") + ".json")
            Copy-Item -LiteralPath $target -Destination $backup -Force -ErrorAction Stop
        }
        Copy-Item -LiteralPath $SourcePath -Destination $target -Force -ErrorAction Stop
        [void](Add-LabItemResult -Category "配置" -Name "导入配置" -Status "Success" -Reason "已导入并备份原配置，关键差异 $($diff.Count) 项，重新启动 LabBoost 后生效")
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
        [switch]$IncludeRegistry,
        [switch]$Confirmed
    )
    if ($script:LabDryRun) {
        [void](Add-LabItemResult -Category "备份恢复" -Name "运行前备份" -Status "Skipped" -Reason "DryRun 只检查，拒绝恢复")
        return [PSCustomObject]@{ Status = "Skipped"; Reason = "DryRun" }
    }
    if ([string]::IsNullOrWhiteSpace($BackupDirectory) -or -not (Test-Path -LiteralPath $BackupDirectory -PathType Container)) {
        [void](Add-LabItemResult -Category "备份恢复" -Name "运行前备份" -Status "Failed" -Reason "备份目录不存在：$BackupDirectory")
        return [PSCustomObject]@{ Status = "Failed"; Reason = "备份目录不存在" }
    }
    # H11: 恢复清单校验。无清单/清单格式不对/文件哈希不匹配一律拒绝，
    # 不再导入备份目录里任意 *.reg。
    $manifestPath = Join-Path $BackupDirectory "backup_manifest.json"
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        [void](Add-LabItemResult -Category "备份恢复" -Name "运行前备份" -Status "Failed" -Reason "备份目录缺少 backup_manifest.json，拒绝恢复（旧版无清单备份需人工核对后处理）")
        return [PSCustomObject]@{ Status = "Failed"; Reason = "缺少备份清单" }
    }
    try { $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json }
    catch {
        [void](Add-LabItemResult -Category "备份恢复" -Name "运行前备份" -Status "Failed" -Reason "备份清单无法解析：$($_.Exception.Message)")
        return [PSCustomObject]@{ Status = "Failed"; Reason = "清单无法解析" }
    }
    if ($manifest.format -ne "LabBoostPreRunBackup" -or -not $manifest.files) {
        [void](Add-LabItemResult -Category "备份恢复" -Name "运行前备份" -Status "Failed" -Reason "备份清单格式不合法，拒绝恢复")
        return [PSCustomObject]@{ Status = "Failed"; Reason = "清单格式不合法" }
    }
    if ($manifest.computerName -and $manifest.computerName -ine $env:COMPUTERNAME -and -not $Confirmed) {
        $answer = Read-Host "  备份来自另一台机器（$($manifest.computerName)，当前 $env:COMPUTERNAME），输入 Y 才继续恢复"
        if ($answer -notmatch '^[Yy](es)?$') {
            [void](Add-LabItemResult -Category "备份恢复" -Name "运行前备份" -Status "Skipped" -Reason "跨机器备份未确认")
            return [PSCustomObject]@{ Status = "Skipped"; Reason = "跨机器未确认" }
        }
    }
    $verifiedFiles = @{}
    foreach ($entry in @($manifest.files)) {
        $name = [string]$entry.name
        if ($name -notmatch '^[A-Za-z0-9._-]+$') {
            [void](Add-LabItemResult -Category "备份恢复" -Name "运行前备份" -Status "Failed" -Reason "清单含非法文件名：$name")
            return [PSCustomObject]@{ Status = "Failed"; Reason = "清单文件名非法" }
        }
        $filePath = Join-Path $BackupDirectory $name
        if (-not (Test-Path -LiteralPath $filePath -PathType Leaf)) {
            [void](Add-LabItemResult -Category "备份恢复" -Name "运行前备份" -Status "Failed" -Reason "清单文件缺失：$name")
            return [PSCustomObject]@{ Status = "Failed"; Reason = "清单文件缺失 $name" }
        }
        $actualHash = (Get-FileHash -LiteralPath $filePath -Algorithm SHA256 -ErrorAction Stop).Hash
        if ($actualHash -ine [string]$entry.sha256) {
            [void](Add-LabItemResult -Category "备份恢复" -Name "运行前备份" -Status "Failed" -Reason "备份文件哈希不匹配：$name，拒绝恢复")
            return [PSCustomObject]@{ Status = "Failed"; Reason = "哈希不匹配 $name" }
        }
        $verifiedFiles[$name.ToLowerInvariant()] = $filePath
    }
    Write-LabLog "备份清单校验通过：$($verifiedFiles.Count) 个文件，来自 $($manifest.computerName) $($manifest.createdAt)；未备份项：$($manifest.notBackedUp -join '、')" "INFO"
    # 恢复前快照当前 config/hosts，避免恢复错了无路可退。
    try {
        $preDir = Join-Path (Join-Path $RootDir "logs") ("pre_restore_" + (Get-Date -Format "yyyyMMdd_HHmmss") + "_" + $PID)
        New-Item -ItemType Directory -Path $preDir -Force -ErrorAction Stop | Out-Null
        $currentConfig = Join-Path $RootDir "config.json"
        if (Test-Path -LiteralPath $currentConfig) { Copy-Item -LiteralPath $currentConfig -Destination (Join-Path $preDir "config.json") -Force }
        $currentHosts = Join-Path $env:SystemRoot "System32\drivers\etc\hosts"
        if (Test-Path -LiteralPath $currentHosts) { Copy-Item -LiteralPath $currentHosts -Destination (Join-Path $preDir "hosts.bak") -Force }
        Write-LabLog "恢复前当前状态快照：$preDir" "INFO"
    } catch {
        [void](Add-LabItemResult -Category "备份恢复" -Name "运行前备份" -Status "Failed" -Reason "恢复前快照失败，已中止恢复：$($_.Exception.Message)")
        return [PSCustomObject]@{ Status = "Failed"; Reason = "恢复前快照失败" }
    }
    $done = [System.Collections.Generic.List[string]]::new()
    $failed = [System.Collections.Generic.List[string]]::new()
    if ($verifiedFiles.ContainsKey("config.json")) {
        try {
            $candidate = Get-Content -LiteralPath $verifiedFiles["config.json"] -Raw -Encoding UTF8 | ConvertFrom-Json
            $check = Test-LabConfigObject -Candidate $candidate
            if (-not $check.Valid) { throw ("备份 config 校验失败：" + ($check.Errors -join "；")) }
            Copy-Item -LiteralPath $verifiedFiles["config.json"] -Destination (Join-Path $RootDir "config.json") -Force -ErrorAction Stop
            $done.Add("config.json")
        } catch { $failed.Add("config.json：$($_.Exception.Message)") }
    }
    if ($verifiedFiles.ContainsKey("hosts.bak")) {
        if (-not (Test-IsAdministrator)) {
            $failed.Add("hosts：恢复需要管理员权限")
        } else {
            try {
                Copy-Item -LiteralPath $verifiedFiles["hosts.bak"] -Destination (Join-Path $env:SystemRoot "System32\drivers\etc\hosts") -Force -ErrorAction Stop
                & ipconfig /flushdns | Out-Null
                $done.Add("hosts")
            } catch { $failed.Add("hosts：$($_.Exception.Message)") }
        }
    }
    if ($verifiedFiles.ContainsKey("network_backup.json")) {
        try {
            $logDir = Join-Path $RootDir "logs"
            New-Item -ItemType Directory -Path $logDir -Force | Out-Null
            Copy-Item -LiteralPath $verifiedFiles["network_backup.json"] -Destination (Join-Path $logDir "network_backup.json") -Force -ErrorAction Stop
            $netResult = Restore-LabNetworkConfig -RootDir $RootDir
            if ($netResult -and $netResult.Status -eq "Success") { $done.Add("DNS/网络") }
            else { $failed.Add("DNS/网络：$(if ($netResult) { $netResult.Reason } else { '无返回' })") }
        } catch { $failed.Add("DNS/网络：$($_.Exception.Message)") }
    }
    if ($IncludeRegistry) {
        foreach ($name in @($verifiedFiles.Keys | Where-Object { $_ -like "*.reg" } | Sort-Object)) {
            try {
                & reg.exe import $verifiedFiles[$name] 2>&1 | Out-Null
                $regRc = $LASTEXITCODE
                if ($regRc -eq 0) { $done.Add($name) } else { $failed.Add("$name：reg.exe 退出码 $regRc") }
            } catch { $failed.Add("$name：$($_.Exception.Message)") }
        }
    }
    $status = if ($failed.Count -eq 0 -and $done.Count -gt 0) { "Success" } elseif ($done.Count -gt 0) { "Partial" } else { "Failed" }
    $reason = "已恢复：$($done -join '、')"
    if ($failed.Count -gt 0) { $reason += "；失败：$($failed -join '；')" }
    if (-not $IncludeRegistry) { $reason += "；注册表快照未导入（需显式 -RestoreRegistry；导入为合并非回滚）" }
    [void](Add-LabItemResult -Category "备份恢复" -Name "运行前备份" -Status $status -Reason $reason)
    return [PSCustomObject]@{ Status = $status; Reason = $reason }
}

function Get-LabExitCode {
    $hasFailure = @($script:LabStats.ItemResults | Where-Object { $_.Status -in @("Failed", "Partial", "Residual", "NotExecuted") }).Count -gt 0
    $hasStepFailure = @($script:LabStats.StepResults | Where-Object { $_.Status -in @("Failed", "Partial", "Residual", "NotExecuted") }).Count -gt 0
    $doneNames = @($script:LabStats.StepResults | ForEach-Object { $_.Name })
    $notExecuted = @()
    if ($script:LabStats.ExpectedSteps) {
        $notExecuted = @($script:LabStats.ExpectedSteps | Where-Object { $doneNames -notcontains $_ })
    }
    if ($hasFailure -or $hasStepFailure -or $notExecuted.Count -gt 0 -or $script:LabStats.BloatwareResidualCount -gt 0) {
        return 2
    }
    return 0
}
