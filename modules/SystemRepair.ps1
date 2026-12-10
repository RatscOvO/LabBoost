# ==============================================================================
# LabBoost SystemRepair Module v4.3
# 机房系统修复中心、校园网核心修复、驱动/运行库健康检查
# 原则：先检测、再修复、后验证；高风险操作需确认；不盲目重置系统；不装第三方驱动包
# ==============================================================================

$script:LabNetworkBefore = $null
$script:LabNetworkAfter = $null

function Get-LabProxyForDownload {
    $candidates = @(
        @{ Name = "HTTPS_PROXY"; Value = $env:HTTPS_PROXY },
        @{ Name = "https_proxy"; Value = $env:https_proxy },
        @{ Name = "HTTP_PROXY"; Value = $env:HTTP_PROXY },
        @{ Name = "http_proxy"; Value = $env:http_proxy },
        @{ Name = "ALL_PROXY"; Value = $env:ALL_PROXY },
        @{ Name = "all_proxy"; Value = $env:all_proxy }
    )
    foreach ($candidate in $candidates) {
        if (-not [string]::IsNullOrWhiteSpace([string]$candidate.Value)) {
            $value = ([string]$candidate.Value).Trim()
            if ($value -notmatch '^[a-zA-Z][a-zA-Z0-9+.-]*://') { $value = "http://$value" }
            return [PSCustomObject]@{
                Enabled = $true
                Url = $value
                Source = "环境变量 $($candidate.Name)"
                Bypass = [string]$env:NO_PROXY
                PacUrl = ""
            }
        }
    }

    try {
        $reg = Get-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings" -ErrorAction SilentlyContinue
        if ($reg) {
            $pac = [string]$reg.AutoConfigURL
            if ($reg.ProxyEnable -eq 1 -and -not [string]::IsNullOrWhiteSpace([string]$reg.ProxyServer)) {
                $server = ([string]$reg.ProxyServer).Trim()
                $selected = $server
                if ($server -match '(?:^|;)\s*https=([^;]+)') {
                    $selected = $Matches[1].Trim()
                } elseif ($server -match '(?:^|;)\s*http=([^;]+)') {
                    $selected = $Matches[1].Trim()
                } elseif ($server.Contains("=")) {
                    $selected = (($server -split ";")[0] -split "=", 2)[1].Trim()
                }
                if ($selected -notmatch '^[a-zA-Z][a-zA-Z0-9+.-]*://') {
                    $selected = "http://$selected"
                }
                return [PSCustomObject]@{
                    Enabled = $true
                    Url = $selected
                    Source = "Windows 系统代理"
                    Bypass = [string]$reg.ProxyOverride
                    PacUrl = $pac
                }
            }
            if (-not [string]::IsNullOrWhiteSpace($pac)) {
                return [PSCustomObject]@{
                    Enabled = $false
                    Url = ""
                    Source = "PAC 自动代理（curl/Aria2 无法直接解析）"
                    Bypass = ""
                    PacUrl = $pac
                }
            }
        }
    } catch {}
    return [PSCustomObject]@{ Enabled = $false; Url = ""; Source = "直连"; Bypass = ""; PacUrl = "" }
}

function Test-LabTcpEndpoint {
    param(
        [string]$HostName,
        [int]$Port,
        [int]$TimeoutMs = 2000
    )
    $client = $null
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $async = $client.BeginConnect($HostName, $Port, $null, $null)
        if (-not $async.AsyncWaitHandle.WaitOne($TimeoutMs, $false)) {
            return $false
        }
        $client.EndConnect($async)
        return $client.Connected
    } catch {
        return $false
    } finally {
        if ($client) { $client.Close() }
    }
}

function Get-LabNetworkSnapshot {
    param($Config = $null)
    $adapter = $null
    try { $adapter = Get-PrimaryNetworkAdapter } catch {}
    $ipv4 = @()
    $ipv6 = @()
    $dns = @()
    $gateway = @()
    $mtu = $null
    if ($adapter) {
        $ipv4 = @((Get-NetIPAddress -InterfaceIndex $adapter.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue) | ForEach-Object { $_.IPAddress })
        $ipv6 = @((Get-NetIPAddress -InterfaceIndex $adapter.ifIndex -AddressFamily IPv6 -ErrorAction SilentlyContinue) | ForEach-Object { $_.IPAddress })
        $dns = @((Get-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ErrorAction SilentlyContinue).ServerAddresses)
        $gateway = @((Get-NetRoute -InterfaceIndex $adapter.ifIndex -DestinationPrefix "0.0.0.0/0" -ErrorAction SilentlyContinue) | ForEach-Object { $_.NextHop })
        try {
            $ipInterface = Get-NetIPInterface -InterfaceIndex $adapter.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
            if ($ipInterface) { $mtu = $ipInterface.NlMtu }
        } catch {}
    }
    $proxy = Get-LabProxyForDownload
    $captive = Test-LabCaptivePortal -TimeoutSec 4
    $dnsLatency = -1
    if ($dns.Count -gt 0) {
        try {
            $probe = Measure-DnsAverage -DnsIp $dns[0] -Rounds 1
            if ($probe.Reachable) { $dnsLatency = $probe.LatencyMs }
        } catch {}
    }
    return [PSCustomObject]@{
        Time = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
        AdapterName = if ($adapter) { $adapter.Name } else { "" }
        AdapterDescription = if ($adapter) { $adapter.InterfaceDescription } else { "" }
        AdapterStatus = if ($adapter) { [string]$adapter.Status } else { "未检测到" }
        LinkSpeed = if ($adapter) { [string]$adapter.LinkSpeed } else { "" }
        IPv4 = $ipv4
        IPv6 = $ipv6
        Gateway = $gateway
        DnsServers = $dns
        DnsLatencyMs = $dnsLatency
        Mtu = $mtu
        ProxyEnabled = $proxy.Enabled
        ProxyUrl = $proxy.Url
        ProxySource = $proxy.Source
        PacUrl = $proxy.PacUrl
        CaptiveSuspected = $captive.CaptiveSuspected
        Online = $captive.Online
        CaptiveReason = $captive.Reason
    }
}

function Compare-LabNetworkSnapshot {
    param($Before, $After)
    if (-not $Before -or -not $After) { return $null }
    $comparison = [PSCustomObject]@{
        Before = $Before
        After = $After
        DnsBefore = ($Before.DnsServers -join ", ")
        DnsAfter = ($After.DnsServers -join ", ")
        DnsLatencyBefore = $Before.DnsLatencyMs
        DnsLatencyAfter = $After.DnsLatencyMs
        OnlineBefore = $Before.Online
        OnlineAfter = $After.Online
        CaptiveBefore = $Before.CaptiveSuspected
        CaptiveAfter = $After.CaptiveSuspected
        ProxyBefore = $Before.ProxyUrl
        ProxyAfter = $After.ProxyUrl
    }
    $script:LabStats.NetworkComparison = $comparison
    Write-LabLog "网络修复对比：在线 $($Before.Online) -> $($After.Online)；DNS [$($comparison.DnsBefore)] -> [$($comparison.DnsAfter)]；DNS 延迟 $($Before.DnsLatencyMs)ms -> $($After.DnsLatencyMs)ms；认证劫持疑似 $($Before.CaptiveSuspected) -> $($After.CaptiveSuspected)" "INFO"
    return $comparison
}

function Repair-LabProxyResidual {
    param([switch]$ConfirmHighRisk)
    $proxy = Get-LabProxyForDownload
    if (-not [string]::IsNullOrWhiteSpace($proxy.PacUrl) -and -not $proxy.Enabled) {
        [void](Add-LabItemResult -Category "机房系统修复" -Name "代理/PAC" -Status "Partial" -Reason "检测到 PAC 自动代理 $($proxy.PacUrl)，浏览器可使用，但 curl/Aria2 无法直接解析；未擅自删除")
        return
    }
    if (-not $proxy.Enabled) {
        [void](Add-LabItemResult -Category "机房系统修复" -Name "代理残留" -Status "Success" -Reason "未检测到启用的系统或环境代理")
        return
    }
    $uri = $null
    try { $uri = [System.Uri]$proxy.Url } catch {}
    if (-not $uri -or [string]::IsNullOrWhiteSpace($uri.Host)) {
        [void](Add-LabItemResult -Category "机房系统修复" -Name "代理残留" -Status "Failed" -Reason "代理地址无法解析：$($proxy.Url)；未自动修改")
        return
    }
    $port = if ($uri.Port -gt 0) { $uri.Port } else { 80 }
    $reachable = Test-LabTcpEndpoint -HostName $uri.Host -Port $port -TimeoutMs 2000
    if ($reachable) {
        [void](Add-LabItemResult -Category "机房系统修复" -Name "代理残留" -Status "Success" -Reason "代理 $($proxy.Url) 可连接，已保留并会传给 curl/Aria2")
        return
    }
    if (-not $ConfirmHighRisk) {
        [void](Add-LabItemResult -Category "机房系统修复" -Name "代理残留" -Status "Partial" -Reason "代理 $($proxy.Url) 无法连接，疑似残留；安全模式未自动关闭，请在修复中心确认后清理")
        return
    }
    try {
        $regPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings"
        $before = Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue
        if ($before -and $before.ProxyEnable -eq 1) {
            Set-ItemProperty -Path $regPath -Name "ProxyEnable" -Value 0 -Type DWord -Force -ErrorAction Stop
        }
        foreach ($name in @("HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "http_proxy", "https_proxy", "all_proxy")) {
            Remove-Item -Path "Env:$name" -ErrorAction SilentlyContinue
        }
        $after = Get-LabProxyForDownload
        if (-not $after.Enabled) {
            [void](Add-LabItemResult -Category "机房系统修复" -Name "代理残留" -Status "Success" -Reason "已关闭无法连接的代理 $($proxy.Url)，原配置已备份到运行前快照")
        } else {
            [void](Add-LabItemResult -Category "机房系统修复" -Name "代理残留" -Status "Failed" -Reason "尝试关闭后仍检测到代理 $($after.Url)")
        }
    } catch {
        [void](Add-LabItemResult -Category "机房系统修复" -Name "代理残留" -Status "Failed" -Reason $_.Exception.Message)
    }
}

function Repair-LabHostsHijack {
    param([switch]$ConfirmHighRisk)
    $hostsPath = Join-Path $env:SystemRoot "System32\drivers\etc\hosts"
    if (-not (Test-Path $hostsPath)) {
        [void](Add-LabItemResult -Category "机房系统修复" -Name "Hosts 劫持" -Status "Skipped" -Reason "hosts 文件不存在")
        return
    }
    try {
        $lines = @(Get-Content -LiteralPath $hostsPath -Encoding UTF8 -ErrorAction Stop)
        $roguePattern = '(?i)(2345\.|hao123\.|duba\.|so\.com|360\.cn|114la\.|tt98\.)'
        $badLines = @($lines | Where-Object { $_ -match '^\s*\d+\.\d+\.\d+\.\d+\s+' -and $_ -match $roguePattern })
        if ($badLines.Count -eq 0) {
            [void](Add-LabItemResult -Category "机房系统修复" -Name "Hosts 劫持" -Status "Success" -Reason "未发现已知流氓导航域名 Hosts 记录")
            return
        }
        if (-not (Test-IsAdministrator)) {
            [void](Add-LabItemResult -Category "机房系统修复" -Name "Hosts 劫持" -Status "Failed" -Reason "发现 $($badLines.Count) 条疑似劫持记录，但修改 Hosts 需要管理员权限")
            return
        }
        if (-not $ConfirmHighRisk) {
            [void](Add-LabItemResult -Category "机房系统修复" -Name "Hosts 劫持" -Status "Partial" -Reason "发现 $($badLines.Count) 条疑似劫持记录；安全模式未自动删除，请确认后修复")
            return
        }
        $kept = @($lines | Where-Object { -not ($_ -match '^\s*\d+\.\d+\.\d+\.\d+\s+' -and $_ -match $roguePattern) })
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllLines($hostsPath, [string[]]$kept, $utf8NoBom)
        & ipconfig /flushdns | Out-Null
        $after = @(Get-Content -LiteralPath $hostsPath -Encoding UTF8 -ErrorAction SilentlyContinue | Where-Object { $_ -match $roguePattern })
        if ($after.Count -eq 0) {
            [void](Add-LabItemResult -Category "机房系统修复" -Name "Hosts 劫持" -Status "Success" -Reason "已移除 $($badLines.Count) 条疑似劫持记录并刷新 DNS 缓存")
        } else {
            [void](Add-LabItemResult -Category "机房系统修复" -Name "Hosts 劫持" -Status "Failed" -Reason "修复后仍有 $($after.Count) 条疑似记录")
        }
    } catch {
        [void](Add-LabItemResult -Category "机房系统修复" -Name "Hosts 劫持" -Status "Failed" -Reason $_.Exception.Message)
    }
}

function Repair-LabCommonServices {
    $services = @(
        @{ Name = "Dhcp"; Label = "DHCP Client"; Critical = $true },
        @{ Name = "Dnscache"; Label = "DNS Client"; Critical = $true },
        @{ Name = "NlaSvc"; Label = "Network Location Awareness"; Critical = $false },
        @{ Name = "netprofm"; Label = "Network List Service"; Critical = $false },
        @{ Name = "W32Time"; Label = "Windows Time"; Critical = $false },
        @{ Name = "Audiosrv"; Label = "Windows Audio"; Critical = $false },
        @{ Name = "AudioEndpointBuilder"; Label = "Windows Audio Endpoint Builder"; Critical = $false },
        @{ Name = "Spooler"; Label = "Print Spooler"; Critical = $false },
        @{ Name = "BITS"; Label = "Background Intelligent Transfer Service"; Critical = $false },
        @{ Name = "CryptSvc"; Label = "Cryptographic Services"; Critical = $false },
        @{ Name = "LanmanWorkstation"; Label = "Workstation（共享访问）"; Critical = $false }
    )
    foreach ($entry in $services) {
        $svc = Get-Service -Name $entry.Name -ErrorAction SilentlyContinue
        if (-not $svc) {
            [void](Add-LabItemResult -Category "机房系统修复" -Name "服务 $($entry.Label)" -Status "Skipped" -Reason "系统未找到该服务")
            continue
        }
        if ($svc.Status -eq "Running") {
            [void](Add-LabItemResult -Category "机房系统修复" -Name "服务 $($entry.Label)" -Status "Success" -Reason "服务正在运行")
            continue
        }
        $cim = Get-CimInstance Win32_Service -Filter "Name='$($entry.Name)'" -ErrorAction SilentlyContinue
        $startMode = if ($cim) { [string]$cim.StartMode } else { "未知" }
        if ($startMode -eq "Disabled") {
            [void](Add-LabItemResult -Category "机房系统修复" -Name "服务 $($entry.Label)" -Status "Partial" -Reason "服务被禁用，未擅自改启动类型；如确需使用请由管理员确认")
            continue
        }
        if (-not (Test-IsAdministrator)) {
            [void](Add-LabItemResult -Category "机房系统修复" -Name "服务 $($entry.Label)" -Status "Failed" -Reason "服务未运行（$($svc.Status)），启动需要管理员权限")
            continue
        }
        try {
            Start-Service -Name $entry.Name -ErrorAction Stop
            Start-Sleep -Milliseconds 500
            $after = Get-Service -Name $entry.Name -ErrorAction SilentlyContinue
            if ($after -and $after.Status -eq "Running") {
                [void](Add-LabItemResult -Category "机房系统修复" -Name "服务 $($entry.Label)" -Status "Success" -Reason "已启动并验证正在运行")
            } else {
                [void](Add-LabItemResult -Category "机房系统修复" -Name "服务 $($entry.Label)" -Status "Failed" -Reason "启动后状态仍为 $($after.Status)")
            }
        } catch {
            [void](Add-LabItemResult -Category "机房系统修复" -Name "服务 $($entry.Label)" -Status "Failed" -Reason $_.Exception.Message)
        }
    }
}

function Repair-LabTimeAndUpdate {
    try {
        $timeService = Get-Service -Name "W32Time" -ErrorAction SilentlyContinue
        if ($timeService -and $timeService.Status -ne "Running" -and (Test-IsAdministrator)) {
            Start-Service -Name "W32Time" -ErrorAction SilentlyContinue
        }
        $query = (& w32tm /query /status 2>&1) -join " "
        $exitCode = $LASTEXITCODE
        if ($exitCode -eq 0) {
            [void](Add-LabItemResult -Category "机房系统修复" -Name "时间同步" -Status "Success" -Reason "w32tm 状态查询成功" -Detail $query)
        } elseif (Test-IsAdministrator) {
            & w32tm /resync /force 2>$null | Out-Null
            $resyncCode = $LASTEXITCODE
            if ($resyncCode -eq 0) {
                [void](Add-LabItemResult -Category "机房系统修复" -Name "时间同步" -Status "Success" -Reason "已执行 w32tm 重新同步")
            } else {
                [void](Add-LabItemResult -Category "机房系统修复" -Name "时间同步" -Status "Failed" -Reason "w32tm 查询退出码 $exitCode，重新同步退出码 $resyncCode；证书和校园网认证可能受系统时间影响")
            }
        } else {
            [void](Add-LabItemResult -Category "机房系统修复" -Name "时间同步" -Status "Partial" -Reason "w32tm 查询退出码 $exitCode，非管理员未强制同步")
        }
    } catch {
        [void](Add-LabItemResult -Category "机房系统修复" -Name "时间同步" -Status "Failed" -Reason $_.Exception.Message)
    }

    $updateServices = @("wuauserv", "UsoSvc", "BITS", "CryptSvc")
    $states = foreach ($name in $updateServices) {
        $svc = Get-Service -Name $name -ErrorAction SilentlyContinue
        if ($svc) { "$name=$($svc.Status)" } else { "$name=不存在" }
    }
    $disabled = @()
    foreach ($name in $updateServices) {
        $cim = Get-CimInstance Win32_Service -Filter "Name='$name'" -ErrorAction SilentlyContinue
        if ($cim -and $cim.StartMode -eq "Disabled") { $disabled += $name }
    }
    if ($disabled.Count -gt 0) {
        [void](Add-LabItemResult -Category "机房系统修复" -Name "Windows Update" -Status "Partial" -Reason "以下更新服务被禁用：$($disabled -join ', ')；未擅自更改策略，驱动更新可能无法获取" -Detail ($states -join "; "))
    } else {
        [void](Add-LabItemResult -Category "机房系统修复" -Name "Windows Update" -Status "Success" -Reason "更新相关服务未被禁用（未强制立即安装更新）" -Detail ($states -join "; "))
    }
}

function Repair-LabShellAndDesktop {
    param([switch]$ConfirmHighRisk)
    $issues = [System.Collections.Generic.List[string]]::new()
    try {
        $winlogon = Get-ItemProperty -Path "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon" -ErrorAction SilentlyContinue
        if ($winlogon -and $winlogon.Shell -and $winlogon.Shell -ne "explorer.exe") {
            $issues.Add("Winlogon Shell=$($winlogon.Shell)")
        }
        if ($winlogon -and $winlogon.Userinit -and $winlogon.Userinit -notmatch 'userinit\.exe') {
            $issues.Add("Winlogon Userinit=$($winlogon.Userinit)")
        }
    } catch {}
    $explorer = Get-Process -Name "explorer" -ErrorAction SilentlyContinue
    if (-not $explorer) { $issues.Add("explorer.exe 未运行") }

    if ($issues.Count -eq 0) {
        [void](Add-LabItemResult -Category "机房系统修复" -Name "桌面/任务栏/开始菜单" -Status "Success" -Reason "Explorer 正在运行，Winlogon Shell/Userinit 未见明显异常")
    } elseif (-not $ConfirmHighRisk) {
        [void](Add-LabItemResult -Category "机房系统修复" -Name "桌面/任务栏/开始菜单" -Status "Partial" -Reason "发现异常：$($issues -join '；')；安全模式未自动重启 Explorer 或改 Winlogon")
    } else {
        try {
            if (-not $explorer) {
                Start-Process -FilePath "explorer.exe" -ErrorAction Stop
                Start-Sleep -Seconds 1
            }
            $after = Get-Process -Name "explorer" -ErrorAction SilentlyContinue
            if ($after) {
                [void](Add-LabItemResult -Category "机房系统修复" -Name "桌面/任务栏/开始菜单" -Status "Partial" -Reason "Explorer 已运行；注册表异常仍需管理员核查：$($issues -join '；')")
            } else {
                [void](Add-LabItemResult -Category "机房系统修复" -Name "桌面/任务栏/开始菜单" -Status "Failed" -Reason "尝试启动 Explorer 后仍未运行")
            }
        } catch {
            [void](Add-LabItemResult -Category "机房系统修复" -Name "桌面/任务栏/开始菜单" -Status "Failed" -Reason $_.Exception.Message)
        }
    }

    $broken = [System.Collections.Generic.List[string]]::new()
    try {
        $shell = New-Object -ComObject WScript.Shell
        foreach ($dir in @([Environment]::GetFolderPath("Desktop"), [Environment]::GetFolderPath("CommonDesktopDirectory"))) {
            if (-not $dir -or -not (Test-Path $dir)) { continue }
            foreach ($file in @(Get-ChildItem -LiteralPath $dir -Filter "*.lnk" -File -ErrorAction SilentlyContinue)) {
                try {
                    $lnk = $shell.CreateShortcut($file.FullName)
                    $target = [string]$lnk.TargetPath
                    if (-not [string]::IsNullOrWhiteSpace($target) -and $target -notmatch '^https?://' -and -not (Test-Path -LiteralPath $target)) {
                        $broken.Add("$($file.Name) -> $target")
                    }
                } catch {}
            }
        }
    } catch {}
    if ($broken.Count -eq 0) {
        [void](Add-LabItemResult -Category "机房系统修复" -Name "桌面快捷方式" -Status "Success" -Reason "未发现目标不存在的桌面快捷方式")
    } else {
        [void](Add-LabItemResult -Category "机房系统修复" -Name "桌面快捷方式" -Status "Partial" -Reason "发现 $($broken.Count) 个失效快捷方式，未自动删除" -Detail ($broken -join "；"))
    }
}

function Repair-LabInputAudioDisplay {
    $ctfmon = Get-Process -Name "ctfmon" -ErrorAction SilentlyContinue
    if ($ctfmon) {
        [void](Add-LabItemResult -Category "机房系统修复" -Name "输入法" -Status "Success" -Reason "ctfmon 正在运行")
    } else {
        try {
            Start-Process -FilePath (Join-Path $env:SystemRoot "System32\ctfmon.exe") -ErrorAction Stop
            Start-Sleep -Milliseconds 500
            if (Get-Process -Name "ctfmon" -ErrorAction SilentlyContinue) {
                [void](Add-LabItemResult -Category "机房系统修复" -Name "输入法" -Status "Success" -Reason "已启动 ctfmon 并验证")
            } else {
                [void](Add-LabItemResult -Category "机房系统修复" -Name "输入法" -Status "Failed" -Reason "启动 ctfmon 后仍未检测到进程")
            }
        } catch {
            [void](Add-LabItemResult -Category "机房系统修复" -Name "输入法" -Status "Failed" -Reason $_.Exception.Message)
        }
    }

    $audio = Get-Service -Name "Audiosrv" -ErrorAction SilentlyContinue
    $soundDevices = @(Get-CimInstance Win32_SoundDevice -ErrorAction SilentlyContinue)
    if ($soundDevices.Count -eq 0) {
        [void](Add-LabItemResult -Category "机房系统修复" -Name "声音设备" -Status "Partial" -Reason "未检测到声卡设备，可能是驱动缺失或虚拟机未提供声卡")
    } elseif ($audio -and $audio.Status -eq "Running") {
        [void](Add-LabItemResult -Category "机房系统修复" -Name "声音设备" -Status "Success" -Reason "检测到 $($soundDevices.Count) 个声音设备，Windows Audio 正在运行")
    } else {
        [void](Add-LabItemResult -Category "机房系统修复" -Name "声音设备" -Status "Partial" -Reason "检测到声音设备，但 Windows Audio 状态为 $($audio.Status)")
    }

    try {
        $desktop = Get-ItemProperty -Path "HKCU:\Control Panel\Desktop" -ErrorAction SilentlyContinue
        $logPixels = if ($desktop) { $desktop.LogPixels } else { $null }
        $scaling = if ($logPixels) { "$([math]::Round(($logPixels / 96) * 100))%" } else { "系统默认" }
        [void](Add-LabItemResult -Category "机房系统修复" -Name "显示缩放" -Status "Success" -Reason "当前用户缩放记录：$scaling；未自动更改，避免机房投影/分辨率适配问题")
    } catch {
        [void](Add-LabItemResult -Category "机房系统修复" -Name "显示缩放" -Status "Failed" -Reason $_.Exception.Message)
    }
}

function Repair-LabFileAssociationsAndBrowser {
    param($Config, [switch]$ConfirmHighRisk)
    $associations = foreach ($ext in @(".zip", ".txt", ".pdf", ".docx")) {
        $key = "HKCU:\Software\Classes\$ext"
        $value = $null
        if (Test-Path $key) {
            $value = (Get-ItemProperty -Path $key -ErrorAction SilentlyContinue).'(default)'
        }
        "$ext=$value"
    }
    $rogueAssoc = @($associations | Where-Object { $_ -match 'HaoZip|KuaiZip|360Zip|2345|ZipMaster|QuickZip' })
    if ($rogueAssoc.Count -gt 0 -and (Test-Path "C:\Program Files\7-Zip\7zFM.exe")) {
        Repair-ArchiveFileAssociations
        [void](Add-LabItemResult -Category "机房系统修复" -Name "文件关联" -Status "Partial" -Reason "发现流氓压缩关联并已尝试恢复给 7-Zip，请复查报告" -Detail ($associations -join "; "))
    } elseif ($rogueAssoc.Count -gt 0) {
        [void](Add-LabItemResult -Category "机房系统修复" -Name "文件关联" -Status "Partial" -Reason "发现疑似流氓压缩关联，但 7-Zip 未安装" -Detail ($associations -join "; "))
    } else {
        [void](Add-LabItemResult -Category "机房系统修复" -Name "文件关联" -Status "Success" -Reason "常用扩展名未发现已知流氓关联" -Detail ($associations -join "; "))
    }

    try {
        $policies = Get-BrowserPolicyHijacks
        if ($policies.Count -eq 0) {
            [void](Add-LabItemResult -Category "机房系统修复" -Name "浏览器劫持" -Status "Success" -Reason "未发现已知浏览器主页/搜索策略劫持")
        } else {
            $fixed = Repair-BrowserPolicyHijack -PolicyList $policies -ConfirmHighRisk:$ConfirmHighRisk
            $after = Get-BrowserPolicyHijacks
            if ($after.Count -eq 0) {
                [void](Add-LabItemResult -Category "机房系统修复" -Name "浏览器劫持" -Status "Success" -Reason "已修复 $fixed 项并复查无残留")
            } else {
                [void](Add-LabItemResult -Category "机房系统修复" -Name "浏览器劫持" -Status "Failed" -Reason "修复 $fixed 项后仍有 $($after.Count) 项，可能需要管理员权限或被策略锁定")
            }
        }
    } catch {
        [void](Add-LabItemResult -Category "机房系统修复" -Name "浏览器劫持" -Status "Failed" -Reason $_.Exception.Message)
    }
}

function Repair-LabDiskAndTemp {
    $free = Get-LabFreeSpaceGB -Path $env:SystemRoot
    # H14: 只清当前用户 Temp 白名单根，不信任 $env:TEMP 任意指向；系统 Temp 不在此清理。
    $tempDir = Join-Path $env:LOCALAPPDATA "Temp"
    $cutoff = (Get-Date).AddDays(-7)
    $freed = [int64]0
    $failed = 0
    if ((Test-Path -LiteralPath $tempDir -PathType Container) -and -not (Test-LabReparsePoint -Path $tempDir)) {
        $stack = [System.Collections.Generic.Stack[string]]::new()
        $stack.Push($tempDir)
        while ($stack.Count -gt 0) {
            $dir = $stack.Pop()
            foreach ($child in @(Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue)) {
                if ($child.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { continue }
                if ($child.PSIsContainer) { $stack.Push($child.FullName); continue }
                if ($child.LastWriteTime -ge $cutoff) { continue }
                try {
                    if (-not (Test-LabPathUnderRoot -Path $child.FullName -Root $tempDir)) { $failed++; continue }
                    $current = Get-Item -LiteralPath $child.FullName -Force -ErrorAction Stop
                    if ($current.LastWriteTime -ge $cutoff -or ($current.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) { continue }
                    $length = $current.Length
                    Remove-Item -LiteralPath $child.FullName -Force -ErrorAction Stop
                    $freed += $length
                } catch { $failed++ }
            }
        }
    }
    $freedMB = [math]::Round($freed / 1MB, 1)
    $status = if ($free -ge 0 -and $free -lt 5) { "Partial" } else { "Success" }
    $reason = "系统盘剩余 $free GB；已清理 7 天前当前用户临时文件 $freedMB MB（系统 Temp 未清理）"
    if ($failed -gt 0) { $reason += "；$failed 个文件被占用或无权限，未强删" }
    [void](Add-LabItemResult -Category "机房系统修复" -Name "临时文件/磁盘空间" -Status $status -Reason $reason)
}

function Repair-LabUsbHiddenFiles {
    $drives = @(Get-CimInstance Win32_LogicalDisk -Filter "DriveType=2" -ErrorAction SilentlyContinue)
    if ($drives.Count -eq 0) {
        [void](Add-LabItemResult -Category "机房系统修复" -Name "U 盘隐藏文件" -Status "Skipped" -Reason "未检测到可移动 U 盘")
        return
    }
    foreach ($drive in $drives) {
        $root = $drive.DeviceID + "\"
        $hidden = @(Get-ChildItem -LiteralPath $root -Force -ErrorAction SilentlyContinue | Where-Object {
            ($_.Attributes -band [IO.FileAttributes]::Hidden) -and $_.Name -notin @("System Volume Information", "$RECYCLE.BIN")
        })
        $shortcuts = @(Get-ChildItem -LiteralPath $root -Filter "*.lnk" -File -Force -ErrorAction SilentlyContinue)
        if ($hidden.Count -eq 0 -and $shortcuts.Count -eq 0) {
            [void](Add-LabItemResult -Category "机房系统修复" -Name "U 盘 $($drive.DeviceID) 隐藏文件" -Status "Success" -Reason "根目录未发现异常隐藏项或快捷方式")
        } else {
            [void](Add-LabItemResult -Category "机房系统修复" -Name "U 盘 $($drive.DeviceID) 隐藏文件" -Status "Partial" -Reason "根目录有 $($hidden.Count) 个隐藏项、$($shortcuts.Count) 个快捷方式；未批量改属性，请用工具箱 U 盘急救确认后处理")
        }
    }
}

function Repair-LabCertificateAndCampusHints {
    $captive = Test-LabCaptivePortal -TimeoutSec 4
    if ($captive.CaptiveSuspected) {
        [void](Add-LabItemResult -Category "机房系统修复" -Name "校园网认证/证书提示" -Status "Partial" -Reason "$($captive.Reason)。请先完成校园网认证，并检查系统时间；不要随意安装来源不明的根证书")
    } elseif ($captive.Online) {
        [void](Add-LabItemResult -Category "机房系统修复" -Name "校园网认证/证书提示" -Status "Success" -Reason "联网探测正常，未发现认证页劫持")
    } else {
        [void](Add-LabItemResult -Category "机房系统修复" -Name "校园网认证/证书提示" -Status "Partial" -Reason $captive.Reason)
    }
    try {
        $roots = @(Get-ChildItem -Path "Cert:\LocalMachine\Root" -ErrorAction SilentlyContinue)
        Write-LabLog "本机受信任根证书数量：$($roots.Count)（仅记录，不自动增删证书）" "INFO"
    } catch {}
}

function Get-LabDriverRuntimeHealth {
    param(
        $Config = $null,
        [string]$CacheDir = "",
        $MirrorContext = $null,
        [switch]$AutoRepairRuntimes
    )
    Write-LabLog "驱动/运行库健康检查：设备异常、显卡/声卡/网卡、VC++/.NET/WebView2/DirectX" "STEP"
    $problemDevices = @()
    try {
        $problemDevices = @(Get-CimInstance Win32_PnPEntity -ErrorAction Stop | Where-Object {
            $_.ConfigManagerErrorCode -and $_.ConfigManagerErrorCode -ne 0
        })
    } catch {
        [void](Add-LabItemResult -Category "驱动健康" -Name "设备管理器异常设备" -Status "Failed" -Reason "无法读取 PnP 设备：$($_.Exception.Message)")
    }
    if ($problemDevices.Count -eq 0) {
        [void](Add-LabItemResult -Category "驱动健康" -Name "设备管理器异常设备" -Status "Success" -Reason "未发现 ConfigManagerErrorCode 非 0 的设备")
    } else {
        foreach ($device in $problemDevices) {
            $hardwareId = ""
            try { $hardwareId = @($device.HardwareID)[0] } catch {}
            [void](Add-LabItemResult -Category "驱动健康" -Name ([string]$device.Name) -Status "Partial" -Reason "设备错误码 $($device.ConfigManagerErrorCode)，状态 $($device.Status)；请优先通过 Windows Update 或电脑/主板厂商官方驱动处理，不要安装第三方驱动包" -Detail "DeviceID=$($device.DeviceID); HardwareID=$hardwareId")
        }
    }

    $video = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue)
    if ($video.Count -eq 0) {
        [void](Add-LabItemResult -Category "驱动健康" -Name "显卡驱动" -Status "Partial" -Reason "未检测到显卡控制器信息")
    } else {
        foreach ($gpu in $video) {
            $status = if ($gpu.Status -eq "OK" -and $gpu.DriverVersion) { "Success" } else { "Partial" }
            [void](Add-LabItemResult -Category "驱动健康" -Name "显卡 $($gpu.Name)" -Status $status -Reason "状态 $($gpu.Status)，驱动版本 $($gpu.DriverVersion)，驱动日期 $($gpu.DriverDate)")
        }
    }

    $sound = @(Get-CimInstance Win32_SoundDevice -ErrorAction SilentlyContinue)
    if ($sound.Count -eq 0) {
        [void](Add-LabItemResult -Category "驱动健康" -Name "声卡驱动" -Status "Partial" -Reason "未检测到声卡设备")
    } else {
        foreach ($device in $sound) {
            $status = if ($device.Status -eq "OK") { "Success" } else { "Partial" }
            [void](Add-LabItemResult -Category "驱动健康" -Name "声卡 $($device.Name)" -Status $status -Reason "状态 $($device.Status)，制造商 $($device.Manufacturer)")
        }
    }

    $nics = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue)
    if ($nics.Count -eq 0) {
        [void](Add-LabItemResult -Category "驱动健康" -Name "网卡驱动" -Status "Partial" -Reason "未检测到物理网卡")
    } else {
        foreach ($nic in $nics) {
            $driver = Get-NetAdapterAdvancedProperty -Name $nic.Name -ErrorAction SilentlyContinue | Select-Object -First 1
            $status = if ($nic.Status -in @("Up", "Disconnected")) { "Success" } else { "Partial" }
            [void](Add-LabItemResult -Category "驱动健康" -Name "网卡 $($nic.Name)" -Status $status -Reason "状态 $($nic.Status)，速率 $($nic.LinkSpeed)，驱动描述 $($nic.InterfaceDescription)，驱动版本 $($nic.DriverVersion)")
        }
    }

    $directXOk = (Test-Path (Join-Path $env:SystemRoot "System32\d3d11.dll")) -and (Test-Path (Join-Path $env:SystemRoot "System32\dxgi.dll"))
    $runtimeChecks = @(
        @{ Id = "vcredist_x64"; Name = "VC++ 2015-2022 x64"; Ok = (Test-VcRedistInstalled) },
        @{ Id = "vcredist_x86"; Name = "VC++ 2015-2022 x86"; Ok = (Test-VcRedistX86Installed) },
        @{ Id = "dotnet8_desktop"; Name = ".NET 8 Desktop Runtime"; Ok = (Test-DotNet8DesktopInstalled) },
        @{ Id = "webview2"; Name = "Microsoft Edge WebView2"; Ok = (Test-WebView2Installed) },
        @{ Id = "directx"; Name = "DirectX 核心 DLL"; Ok = $directXOk }
    )
    $missingRuntimeIds = [System.Collections.Generic.List[string]]::new()
    foreach ($check in $runtimeChecks) {
        if ($check.Ok) {
            [void](Add-LabItemResult -Category "运行库健康" -Name $check.Name -Status "Success" -Reason "已检测到")
        } else {
            [void](Add-LabItemResult -Category "运行库健康" -Name $check.Name -Status "Partial" -Reason "未检测到或版本不足")
            if ($check.Id -ne "directx") { $missingRuntimeIds.Add($check.Id) }
        }
    }

    if ($AutoRepairRuntimes -and $missingRuntimeIds.Count -gt 0 -and $Config -and $CacheDir) {
        if (-not $MirrorContext) {
            $MirrorContext = [PSCustomObject]@{ UseDomesticMirror = $true; NpmMirrorAvailable = $false; AliveGitHubProxies = @(); IsOnline = $false }
        }
        Write-LabLog "自动补齐缺失运行库：$($missingRuntimeIds -join ', ')" "INFO"
        Invoke-SoftwareInstallation -Config $Config -MirrorContext $MirrorContext -CacheDir $CacheDir -OnlyIds $missingRuntimeIds.ToArray()
        foreach ($check in $runtimeChecks) {
            if ($check.Id -in $missingRuntimeIds) {
                $nowOk = switch ($check.Id) {
                    "vcredist_x64" { Test-VcRedistInstalled }
                    "vcredist_x86" { Test-VcRedistX86Installed }
                    "dotnet8_desktop" { Test-DotNet8DesktopInstalled }
                    "webview2" { Test-WebView2Installed }
                    default { $false }
                }
                if ($nowOk) {
                    [void](Add-LabItemResult -Category "运行库健康" -Name $check.Name -Status "Success" -Reason "自动补齐后复查已检测到")
                } else {
                    [void](Add-LabItemResult -Category "运行库健康" -Name $check.Name -Status "Failed" -Reason "自动补齐后复查仍未检测到，详见软件安装失败原因")
                }
            }
        }
    }

    $status = if ($problemDevices.Count -gt 0 -or $missingRuntimeIds.Count -gt 0) { "Partial" } else { "Success" }
    return [PSCustomObject]@{
        Status = $status
        Reason = "异常设备 $($problemDevices.Count) 个，缺失可自动补运行库 $($missingRuntimeIds.Count) 项"
        ProblemDeviceCount = $problemDevices.Count
        MissingRuntimeIds = $missingRuntimeIds.ToArray()
    }
}

function Invoke-LabNetworkCoreRepair {
    param(
        [Parameter(Mandatory = $true)]$Config,
        [Parameter(Mandatory = $true)][string]$RootDir,
        [switch]$ConfirmHighRisk
    )
    Write-LabLog "校园网核心修复：认证劫持、代理、Hosts、DNS 回退、网卡状态与 TCP 谨慎优化" "STEP"
    if (-not $script:LabNetworkBefore) {
        $script:LabNetworkBefore = Get-LabNetworkSnapshot -Config $Config
    }
    $before = $script:LabNetworkBefore
    Write-LabLog "修复前网络：网卡 $($before.AdapterName) $($before.AdapterStatus)，IPv4 $($before.IPv4 -join ',')，DNS $($before.DnsServers -join ',')，在线 $($before.Online)，认证疑似 $($before.CaptiveSuspected)" "INFO"

    if ($before.IPv4 | Where-Object { $_ -like "169.254.*" }) {
        [void](Add-LabItemResult -Category "校园网修复" -Name "IPv4 地址" -Status "Partial" -Reason "检测到 APIPA 地址 169.254.x.x，通常表示 DHCP 未成功；未自动释放/续租，避免断开当前连接")
    } elseif ($before.IPv4.Count -eq 0) {
        [void](Add-LabItemResult -Category "校园网修复" -Name "IPv4 地址" -Status "Failed" -Reason "活动网卡没有 IPv4 地址")
    } else {
        [void](Add-LabItemResult -Category "校园网修复" -Name "IPv4 地址" -Status "Success" -Reason "IPv4：$($before.IPv4 -join ', ')；网关：$($before.Gateway -join ', ')")
    }
    if ($before.IPv6.Count -gt 0) {
        [void](Add-LabItemResult -Category "校园网修复" -Name "IPv6" -Status "Success" -Reason "检测到 IPv6 地址，未禁用 IPv6")
    } else {
        [void](Add-LabItemResult -Category "校园网修复" -Name "IPv6" -Status "Skipped" -Reason "未检测到 IPv6 地址，未擅自修改协议绑定")
    }
    if ($before.Mtu -and ($before.Mtu -lt 1280 -or $before.Mtu -gt 1500)) {
        [void](Add-LabItemResult -Category "校园网修复" -Name "MTU" -Status "Partial" -Reason "当前 MTU=$($before.Mtu)，不在常见 1280-1500 范围；未自动修改，避免校园网兼容问题")
    } else {
        [void](Add-LabItemResult -Category "校园网修复" -Name "MTU" -Status "Success" -Reason "当前 MTU=$($before.Mtu)，未做激进调整")
    }

    Repair-LabProxyResidual -ConfirmHighRisk:$ConfirmHighRisk
    Repair-LabHostsHijack -ConfirmHighRisk:$ConfirmHighRisk

    try {
        & ipconfig /flushdns | Out-Null
        if ($LASTEXITCODE -eq 0) {
            [void](Add-LabItemResult -Category "校园网修复" -Name "DNS 缓存" -Status "Success" -Reason "已刷新 DNS 缓存")
        } else {
            [void](Add-LabItemResult -Category "校园网修复" -Name "DNS 缓存" -Status "Failed" -Reason "ipconfig /flushdns 退出码 $LASTEXITCODE")
        }
    } catch {
        [void](Add-LabItemResult -Category "校园网修复" -Name "DNS 缓存" -Status "Failed" -Reason $_.Exception.Message)
    }

    # DNS 优化在 Invoke-NetworkOptimization 中执行并保留校园 DNS 回退；这里只做连通性复查。
    $after = Get-LabNetworkSnapshot -Config $Config
    $script:LabNetworkAfter = $after
    [void](Compare-LabNetworkSnapshot -Before $before -After $after)
    $status = if ($after.Online) { "Success" } elseif ($after.CaptiveSuspected) { "Partial" } else { "Failed" }
    $reason = if ($after.Online) { "联网探测正常" } elseif ($after.CaptiveSuspected) { "仍疑似校园网认证拦截：$($after.CaptiveReason)" } else { "联网探测未通过：$($after.CaptiveReason)" }
    [void](Add-LabItemResult -Category "校园网修复" -Name "校园网连通性" -Status $status -Reason $reason)
    return [PSCustomObject]@{ Status = $status; Reason = $reason; Before = $before; After = $after }
}

function Invoke-LabSystemRepairCenter {
    param(
        [Parameter(Mandatory = $true)]$Config,
        [Parameter(Mandatory = $true)][string]$RootDir,
        [string]$CacheDir = "",
        $MirrorContext = $null,
        [switch]$AutoSafe,
        [switch]$ConfirmHighRisk
    )
    Write-LabLog "机房系统修复中心：逐项检测、修复、验证，失败记录原因" "STEP"
    $confirm = $ConfirmHighRisk
    if (-not $AutoSafe -and -not $confirm) {
        Write-Host ""
        Write-Host "   安全模式将只做低风险修复；关闭失效代理、删除 Hosts 劫持记录、重启 Explorer 等需确认。" -ForegroundColor Yellow
        $answer = Read-Host "   是否允许本次执行需确认的修复？输入 Y 允许，直接回车仅安全修复"
        $confirm = ($answer -match '^[Yy](es)?$')
    }

    $steps = @(
        @{ Name = "校园网核心修复"; Action = { Invoke-LabNetworkCoreRepair -Config $Config -RootDir $RootDir -ConfirmHighRisk:$confirm } },
        @{ Name = "常用服务修复"; Action = { Repair-LabCommonServices } },
        @{ Name = "时间同步与 Windows Update"; Action = { Repair-LabTimeAndUpdate } },
        @{ Name = "桌面/任务栏/快捷方式"; Action = { Repair-LabShellAndDesktop -ConfirmHighRisk:$confirm } },
        @{ Name = "输入法/声音/显示"; Action = { Repair-LabInputAudioDisplay } },
        @{ Name = "文件关联与浏览器劫持"; Action = { Repair-LabFileAssociationsAndBrowser -Config $Config -ConfirmHighRisk:$confirm } },
        @{ Name = "PATH 环境变量"; Action = { [void](Repair-EnvironmentPathDoctor -Config $Config) } },
        @{ Name = "临时文件与磁盘空间"; Action = { Repair-LabDiskAndTemp } },
        @{ Name = "U 盘隐藏文件检测"; Action = { Repair-LabUsbHiddenFiles } },
        @{ Name = "证书与校园网认证提示"; Action = { Repair-LabCertificateAndCampusHints } },
        @{ Name = "驱动/运行库健康检查"; Action = { Get-LabDriverRuntimeHealth -Config $Config -CacheDir $CacheDir -MirrorContext $MirrorContext -AutoRepairRuntimes } }
    )
    foreach ($step in $steps) {
        [void](Invoke-LabStepSafely -Name $step.Name -Action $step.Action)
    }
    $failed = @($script:LabStats.ItemResults | Where-Object { $_.Category -in @("机房系统修复", "校园网修复", "驱动健康", "运行库健康") -and $_.Status -in @("Failed", "Partial", "Residual") })
    $status = if ($failed.Count -eq 0) { "Success" } else { "Partial" }
    return [PSCustomObject]@{ Status = $status; Reason = "系统修复中心完成，仍有 $($failed.Count) 项失败/部分成功/需人工处理" }
}
