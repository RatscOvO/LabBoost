# ==============================================================================
# LabBoost MirrorDetect Module v4.3 - 智能网络环境探测与镜像源并发测速
# ==============================================================================

# --- v5.2 代理感知 -----------------------------------------------------------
# 检测环境变量代理、Windows 系统代理/PAC 与常见本地代理端口监听
# （127.0.0.1:7890/7897/10808/10809），识别指向已死本地端口的残留代理。
# 模式 auto/direct/proxy：auto 跳过死代理选存活者（无存活则直连），
# direct 强制直连，proxy 强制使用检测到的代理（哪怕已死，也如实标记）。
# 模式持久化：优先 config settings.proxyMode（写入前用现有配置校验器验证，
# 校验器不认识该键时绝不写坏 config.json），同时写 logs/network-settings.json
# 旁路文件与脚本变量，保证下次启动可恢复且不触发配置校验失败。
$script:LabProxyCandidatesCache = $null
$script:LabProxyCandidatesCacheAt = $null

function Test-LabTcpPort {
    param([string]$HostName, [int]$Port, [int]$TimeoutMs = 600)
    if ([string]::IsNullOrWhiteSpace($HostName) -or $Port -le 0 -or $Port -gt 65535) { return $false }
    $client = $null
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $async = $client.BeginConnect($HostName, $Port, $null, $null)
        if (-not $async.AsyncWaitHandle.WaitOne($TimeoutMs, $false)) { return $false }
        $client.EndConnect($async)
        return [bool]$client.Connected
    } catch {
        return $false
    } finally {
        if ($client) { try { $client.Close() } catch {} }
    }
}

function ConvertTo-LabProxyUrl {
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return "" }
    $v = $Value.Trim()
    if ($v -notmatch '^[a-zA-Z][a-zA-Z0-9+.-]*://') { $v = "http://$v" }
    return $v
}

function Get-LabNetworkSettingsPath {
    param([string]$RootDir = "")
    $logsDir = $null
    if (Get-Command "Get-LabDownloadLogsDir" -ErrorAction SilentlyContinue) {
        $logsDir = Get-LabDownloadLogsDir -RootDir $RootDir
    }
    if (-not $logsDir -and $RootDir) { $logsDir = Join-Path $RootDir "logs" }
    if (-not $logsDir) { return $null }
    return (Join-Path $logsDir "network-settings.json")
}

function Get-LabProxyMode {
    param($Config = $null, [string]$RootDir = "")
    if ($script:LabProxyMode -in @("auto", "direct", "proxy")) { return [string]$script:LabProxyMode }
    try {
        if ($Config -and $Config.settings -and $Config.settings.PSObject.Properties["proxyMode"]) {
            $mode = ([string]$Config.settings.proxyMode).ToLowerInvariant()
            if ($mode -in @("auto", "direct", "proxy")) { $script:LabProxyMode = $mode; return $mode }
        }
    } catch {}
    try {
        $path = Get-LabNetworkSettingsPath -RootDir $RootDir
        if ($path -and (Test-Path -LiteralPath $path -PathType Leaf)) {
            $obj = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            $mode = ([string]$obj.proxyMode).ToLowerInvariant()
            if ($mode -in @("auto", "direct", "proxy")) { $script:LabProxyMode = $mode; return $mode }
        }
    } catch {}
    $script:LabProxyMode = "auto"
    return "auto"
}

function Set-LabProxyMode {
    param(
        [Parameter(Mandatory = $true)][ValidateSet("auto", "direct", "proxy")][string]$Mode,
        $Config = $null,
        [string]$RootDir = ""
    )
    $script:LabProxyMode = $Mode
    $persistedTo = [System.Collections.Generic.List[string]]::new()
    if ($Config -and $Config.settings) {
        try {
            $Config.settings | Add-Member -NotePropertyName "proxyMode" -NotePropertyValue $Mode -Force
        } catch {}
    }
    # 旁路文件始终写（不依赖 config schema）。
    try {
        $path = Get-LabNetworkSettingsPath -RootDir $RootDir
        if ($path) {
            $dir = Split-Path -Parent $path
            if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
            $obj = @{}
            if (Test-Path -LiteralPath $path -PathType Leaf) {
                try {
                    $old = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
                    foreach ($prop in $old.PSObject.Properties) { $obj[$prop.Name] = $prop.Value }
                } catch {}
            }
            $obj["proxyMode"] = $Mode
            $obj["updated"] = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
            [System.IO.File]::WriteAllText($path, ($obj | ConvertTo-Json -Depth 6),
                (New-Object System.Text.UTF8Encoding($false)))
            $persistedTo.Add("logs/network-settings.json")
        }
    } catch {}
    # config.json settings.proxyMode：仅当现有校验器接受时才写，避免下次启动被拒。
    $configNote = ""
    try {
        $root = $RootDir
        if ([string]::IsNullOrWhiteSpace($root)) {
            try { $root = [string]$script:RootDir } catch {}
        }
        if ($root) {
            $configPath = Join-Path $root "config.json"
            if (Test-Path -LiteralPath $configPath -PathType Leaf) {
                $candidate = [System.IO.File]::ReadAllText($configPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
                $candidate.settings | Add-Member -NotePropertyName "proxyMode" -NotePropertyValue $Mode -Force
                $acceptable = $true
                if (Get-Command "Test-LabConfigObject" -ErrorAction SilentlyContinue) {
                    $check = Test-LabConfigObject -Candidate $candidate
                    $acceptable = [bool]$check.Valid
                    if (-not $acceptable) {
                        $configNote = "当前配置校验器不接受 settings.proxyMode，未写入 config.json（避免下次启动失败），已用旁路文件持久化"
                    }
                }
                if ($acceptable) {
                    Copy-Item -LiteralPath $configPath -Destination ($configPath + ".bak") -Force
                    [System.IO.File]::WriteAllText($configPath, ($candidate | ConvertTo-Json -Depth 12),
                        (New-Object System.Text.UTF8Encoding($false)))
                    $persistedTo.Add("config.json settings.proxyMode")
                }
            }
        }
    } catch {
        $configNote = "写入 config.json 失败：$($_.Exception.Message)；已用旁路文件持久化"
    }
    $message = "代理模式已设为 $Mode"
    if ($persistedTo.Count -gt 0) { $message += "（持久化：$($persistedTo -join '、')）" }
    else { $message += "（仅本次运行生效，未找到可写持久化位置）" }
    if ($configNote) { $message += "；$configNote" }
    return [PSCustomObject]@{
        mode = $Mode; persisted = ($persistedTo.Count -gt 0)
        persistedTo = @($persistedTo); message = $message
    }
}

function Get-LabProxyCandidates {
    param([switch]$ForceRefresh)
    if (-not $ForceRefresh -and $script:LabProxyCandidatesCache -and $script:LabProxyCandidatesCacheAt) {
        if (((Get-Date) - $script:LabProxyCandidatesCacheAt).TotalSeconds -lt 15) {
            return @($script:LabProxyCandidatesCache)
        }
    }
    $list = [System.Collections.Generic.List[object]]::new()
    $seen = @{}
    $addCandidate = {
        param([string]$Url, [string]$Source, [string]$Kind)
        if ([string]::IsNullOrWhiteSpace($Url)) { return }
        $key = $Url.ToLowerInvariant()
        if ($seen.ContainsKey($key)) { return }
        $seen[$key] = $true
        $hostName = ""
        $port = 0
        $alive = $false
        $dead = $false
        if ($Kind -eq "pac") {
            # PAC 无法用 TCP 探活判定，alive/dead 均 false 表示未知。
            $list.Add([PSCustomObject]@{
                url = $Url; source = $Source; kind = $Kind; host = ""; port = 0
                alive = $false; dead = $false; bypass = ""
            })
            return
        }
        try {
            $uri = [System.Uri]$Url
            $hostName = $uri.Host
            $port = $uri.Port
            if ($port -le 0) { $port = if ($uri.Scheme -eq "https") { 443 } else { 80 } }
        } catch {}
        if ($hostName -and $port -gt 0) {
            $alive = Test-LabTcpPort -HostName $hostName -Port $port -TimeoutMs 600
            $dead = (-not $alive)
        }
        $list.Add([PSCustomObject]@{
            url = $Url; source = $Source; kind = $Kind; host = $hostName; port = $port
            alive = [bool]$alive; dead = [bool]$dead; bypass = ""
        })
    }
    foreach ($name in @("HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy", "ALL_PROXY", "all_proxy")) {
        $value = [System.Environment]::GetEnvironmentVariable($name, "Process")
        if (-not [string]::IsNullOrWhiteSpace([string]$value)) {
            & $addCandidate (ConvertTo-LabProxyUrl -Value ([string]$value)) "环境变量 $name" "env"
        }
    }
    try {
        $reg = Get-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings" -ErrorAction SilentlyContinue
        if ($reg) {
            if ($reg.ProxyEnable -eq 1 -and -not [string]::IsNullOrWhiteSpace([string]$reg.ProxyServer)) {
                $server = ([string]$reg.ProxyServer).Trim()
                $selected = $server
                if ($server -match '(?:^|;)\s*https=([^;]+)') { $selected = $Matches[1].Trim() }
                elseif ($server -match '(?:^|;)\s*http=([^;]+)') { $selected = $Matches[1].Trim() }
                elseif ($server -match '(?:^|;)\s*socks=([^;]+)') { $selected = "socks5://" + $Matches[1].Trim() }
                elseif ($server.Contains("=")) { $selected = (($server -split ";")[0] -split "=", 2)[1].Trim() }
                & $addCandidate (ConvertTo-LabProxyUrl -Value $selected) "Windows 系统代理" "system"
                foreach ($item in $list) {
                    if ($item.kind -eq "system") { $item.bypass = [string]$reg.ProxyOverride }
                }
            }
            if (-not [string]::IsNullOrWhiteSpace([string]$reg.AutoConfigURL)) {
                & $addCandidate ([string]$reg.AutoConfigURL) "PAC 自动代理（curl/Aria2 无法直接解析）" "pac"
            }
        }
    } catch {}
    foreach ($localPort in @(7890, 7897, 10808, 10809)) {
        if (Test-LabTcpPort -HostName "127.0.0.1" -Port $localPort -TimeoutMs 400) {
            & $addCandidate "http://127.0.0.1:$localPort" "本地监听端口 $localPort（疑似代理软件混合/HTTP 端口）" "local"
        }
    }
    $script:LabProxyCandidatesCache = @($list)
    $script:LabProxyCandidatesCacheAt = Get-Date
    return @($list)
}

function Get-LabProxyAwareness {
    param($Config = $null, [string]$RootDir = "", [switch]$ForceRefresh)
    $mode = Get-LabProxyMode -Config $Config -RootDir $RootDir
    $candidates = @(Get-LabProxyCandidates -ForceRefresh:$ForceRefresh)
    $pac = @($candidates | Where-Object { $_.kind -eq "pac" }) | Select-Object -First 1
    $usable = @($candidates | Where-Object { $_.kind -ne "pac" })
    $chosen = $null
    $message = ""
    if ($mode -eq "direct") {
        $message = "代理模式 direct：强制直连（已检测到 $($usable.Count) 个代理候选，未使用）"
    } elseif ($mode -eq "proxy") {
        $chosen = @($usable | Where-Object { $_.alive }) | Select-Object -First 1
        if (-not $chosen) { $chosen = $usable | Select-Object -First 1 }
        if ($chosen -and $chosen.dead) {
            $message = "代理模式 proxy：强制使用 $($chosen.url)，但该代理当前不可达（死代理）"
        } elseif ($chosen) {
            $message = "代理模式 proxy：使用 $($chosen.url)（$($chosen.source)）"
        } else {
            $message = "代理模式 proxy，但未检测到任何代理候选，回退直连"
        }
    } else {
        $chosen = @($usable | Where-Object { $_.alive }) | Select-Object -First 1
        $deadOnes = @($usable | Where-Object { $_.dead })
        if ($chosen) {
            $message = "代理模式 auto：使用存活代理 $($chosen.url)（$($chosen.source)）"
            if ($deadOnes.Count -gt 0) {
                $message += "；已跳过死代理：$(($deadOnes | ForEach-Object { $_.url }) -join '、')"
            }
        } elseif ($deadOnes.Count -gt 0) {
            $message = "代理模式 auto：检测到的代理均不可达（$(($deadOnes | ForEach-Object { $_.url }) -join '、')），已跳过并直连"
        } elseif ($pac) {
            $message = "检测到 PAC 自动代理 $($pac.url)，curl/Aria2 无法直接解析，将尝试直连"
        } else {
            $message = "代理模式 auto：未检测到代理，直连"
        }
    }
    return [PSCustomObject]@{
        Enabled = [bool]($chosen -ne $null)
        Url = if ($chosen) { [string]$chosen.url } else { "" }
        Source = if ($chosen) { [string]$chosen.source } else { "直连" }
        Bypass = if ($chosen) { [string]$chosen.bypass } else { "" }
        PacUrl = if ($pac) { [string]$pac.url } else { "" }
        Mode = $mode
        Alive = if ($chosen) { [bool]$chosen.alive } else { $false }
        Dead = if ($chosen) { [bool]$chosen.dead } else { $false }
        Candidates = $candidates
        Message = $message
    }
}

function Invoke-LabProxyCleanDead {
    # 一键清理死代理：仅当 Windows 系统代理指向已死的本地端口时才关闭它，
    # 原值先备份到 logs/proxy-backup-*.json；不碰环境变量/PAC/远程代理。
    param([switch]$Confirm, [string]$RootDir = "")
    if (-not $Confirm) {
        return [PSCustomObject]@{
            ok = $false; cleaned = $false
            message = "清理死代理需要 confirm=true 二次确认"
        }
    }
    $regPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings"
    $reg = $null
    try { $reg = Get-ItemProperty -Path $regPath -ErrorAction Stop } catch {}
    if (-not $reg -or $reg.ProxyEnable -ne 1 -or [string]::IsNullOrWhiteSpace([string]$reg.ProxyServer)) {
        return [PSCustomObject]@{ ok = $true; cleaned = $false; message = "未检测到启用的 Windows 系统代理，无需清理" }
    }
    $server = ([string]$reg.ProxyServer).Trim()
    $selected = $server
    if ($server -match '(?:^|;)\s*https=([^;]+)') { $selected = $Matches[1].Trim() }
    elseif ($server -match '(?:^|;)\s*http=([^;]+)') { $selected = $Matches[1].Trim() }
    elseif ($server -match '(?:^|;)\s*socks=([^;]+)') { $selected = $Matches[1].Trim() }
    elseif ($server.Contains("=")) { $selected = (($server -split ";")[0] -split "=", 2)[1].Trim() }
    $uri = $null
    try { $uri = [System.Uri](ConvertTo-LabProxyUrl -Value $selected) } catch {}
    if (-not $uri -or -not $uri.Host) {
        return [PSCustomObject]@{ ok = $false; cleaned = $false; message = "系统代理地址无法解析：$server，未自动修改" }
    }
    $isLocal = $uri.Host.ToLowerInvariant() -in @("127.0.0.1", "localhost", "::1")
    if (-not $isLocal) {
        return [PSCustomObject]@{
            ok = $true; cleaned = $false
            message = "系统代理 $($uri.Host):$($uri.Port) 不是本地端口，不在自动清理范围（仅清理指向已死本地端口的代理）"
        }
    }
    $port = if ($uri.Port -gt 0) { $uri.Port } else { 80 }
    if (Test-LabTcpPort -HostName $uri.Host -Port $port -TimeoutMs 800) {
        return [PSCustomObject]@{
            ok = $true; cleaned = $false
            message = "系统代理 $($uri.Host):$port 当前可达（存活），已保留未清理"
        }
    }
    $backupPath = ""
    try {
        $logsDir = $null
        if (Get-Command "Get-LabDownloadLogsDir" -ErrorAction SilentlyContinue) {
            $logsDir = Get-LabDownloadLogsDir -RootDir $RootDir
        }
        if ($logsDir) {
            if (-not (Test-Path -LiteralPath $logsDir)) {
                New-Item -ItemType Directory -Path $logsDir -Force | Out-Null
            }
            $backupPath = Join-Path $logsDir ("proxy-backup-" + (Get-Date -Format "yyyyMMddHHmmss") + ".json")
            $backup = [ordered]@{
                backedUpAt = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
                registryPath = $regPath
                ProxyEnable = $reg.ProxyEnable
                ProxyServer = [string]$reg.ProxyServer
                ProxyOverride = [string]$reg.ProxyOverride
                AutoConfigURL = [string]$reg.AutoConfigURL
                note = "恢复方法：将 ProxyEnable 改回原值（ProxyServer 未删除，仅关闭开关）"
            }
            [System.IO.File]::WriteAllText($backupPath, ($backup | ConvertTo-Json -Depth 4),
                (New-Object System.Text.UTF8Encoding($false)))
        }
    } catch {
        return [PSCustomObject]@{
            ok = $false; cleaned = $false
            message = "备份原代理配置失败，已中止清理：$($_.Exception.Message)"
        }
    }
    try {
        Set-ItemProperty -Path $regPath -Name "ProxyEnable" -Value 0 -Type DWord -Force -ErrorAction Stop
    } catch {
        return [PSCustomObject]@{ ok = $false; cleaned = $false; message = "关闭死代理失败：$($_.Exception.Message)" }
    }
    $script:LabProxyCandidatesCache = $null
    $after = $null
    try { $after = Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue } catch {}
    $verified = [bool]($after -and $after.ProxyEnable -ne 1)
    return [PSCustomObject]@{
        ok = $verified; cleaned = $verified; backupPath = $backupPath
        message = if ($verified) {
            "已关闭指向已死本地端口 $($uri.Host):$port 的系统代理（ProxyServer 原值保留，备份：$backupPath）"
        } else {
            "已尝试关闭死代理但复查 ProxyEnable 仍为启用状态，请手动检查系统代理设置（备份：$backupPath）"
        }
    }
}

function Get-SystemProxyInfo {
    $proxy = Get-LabProxyAwareness
    return [PSCustomObject]@{
        Enabled = $proxy.Enabled
        Server = $proxy.Url
        Url = $proxy.Url
        Source = $proxy.Source
        Bypass = $proxy.Bypass
        PacUrl = $proxy.PacUrl
        Mode = $proxy.Mode
        Alive = $proxy.Alive
        Dead = $proxy.Dead
        Candidates = $proxy.Candidates
        Message = $proxy.Message
    }
}

function Invoke-MirrorDetection {
    param(
        [Parameter(Mandatory = $true)]
        $Config
    )

    Write-LabLog "阶段 1/5 : 智能探测网络环境与国内镜像源速度" "STEP"

    # 0. 校园网认证页劫持检测 (Captive Portal)
    $captive = Test-LabCaptivePortal -TimeoutSec 4
    if ($captive.CaptiveSuspected) {
        Write-LabLog "检测到校园网认证拦截：$($captive.Reason)。请先打开浏览器完成认证；后续仍会尝试离线缓存" "WARN"
        [void](Add-LabItemResult -Category "校园网修复" -Name "校园网认证检测" -Status "Partial" -Reason $captive.Reason)
    } elseif ($captive.Online) {
        Write-LabLog "校园网联网探测正常" "OK"
        [void](Add-LabItemResult -Category "校园网修复" -Name "校园网认证检测" -Status "Success" -Reason $captive.Reason)
    } else {
        Write-LabLog "联网探测未通过：$($captive.Reason)" "WARN"
        [void](Add-LabItemResult -Category "校园网修复" -Name "校园网认证检测" -Status "Failed" -Reason $captive.Reason)
    }

    # 1. 检测本地/校园网代理状态，并统一传给 curl/Aria2
    $proxy = Get-SystemProxyInfo
    if ($proxy.Message) {
        Write-LabLog ([string]$proxy.Message) $(if ($proxy.Enabled -and $proxy.Dead) { "WARN" } else { "INFO" })
    } elseif ($proxy.Enabled) {
        Write-LabLog "检测到代理 $($proxy.Server)（来源：$($proxy.Source)），下载器将使用同一代理" "INFO"
    } else {
        Write-LabLog "当前为直连网络环境（未检测到系统代理）" "INFO"
    }
    $probeProxyUrl = if ($proxy.Enabled) { [string]$proxy.Server } else { "" }
    $probeUseProxy = [bool]$proxy.Enabled

    # 2. 并发测速所有探测节点（使用 RunspacePool，3 秒左右全部完成）
    $probes = $Config.mirrorProbes
    Write-LabLog "正在并发测速 $($probes.Count) 个下载节点（官方直连 vs 国内高速镜像）..." "INFO"

    $pool = [runspacefactory]::CreateRunspacePool(1, [math]::Min(8, $probes.Count))
    $pool.Open()
    $jobs = @()

    $probeScript = {
        param($Probe, $ProxyUrl, $UseProxy)
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls11 -bor [Net.SecurityProtocolType]::Tls
        } catch {}

        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $reachable = $false
        $statusCode = 0
        $errMsg = ""
        $finalUrl = ""
        $contentType = ""
        try {
            $req = [System.Net.HttpWebRequest]::Create($Probe.url)
            $req.Method = "HEAD"
            $req.Timeout = 3500
            $req.ReadWriteTimeout = 3500
            $req.AllowAutoRedirect = $true
            if ($UseProxy) { $req.Proxy = New-Object System.Net.WebProxy($ProxyUrl) } else { $req.Proxy = $null }
            $req.UserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) LabBoost/5.2"
            $resp = $req.GetResponse()
            $statusCode = [int]$resp.StatusCode
            $finalUrl = [string]$resp.ResponseUri.AbsoluteUri
            $contentType = [string]$resp.ContentType
            $resp.Close()
            $reachable = ($statusCode -in @(200, 206, 301, 302, 307, 308))
        } catch [System.Net.WebException] {
            if ($_.Exception.Response) {
                $statusCode = [int]$_.Exception.Response.StatusCode
                $reachable = $false
            }
            $errMsg = $_.Exception.Message
        } catch {
            $errMsg = $_.Exception.Message
        }
        $sw.Stop()

        return [PSCustomObject]@{
            Id         = $Probe.id
            Name       = $Probe.name
            Type       = $Probe.type
            Url        = $Probe.url
            Reachable  = $reachable
            LatencyMs  = if ($reachable) { [int]$sw.ElapsedMilliseconds } else { 9999 }
            StatusCode = $statusCode
            FinalUrl   = $finalUrl
            ContentType = $contentType
            Error      = $errMsg
        }
    }

    foreach ($p in $probes) {
        $ps = [powershell]::Create()
        $ps.RunspacePool = $pool
        [void]$ps.AddScript($probeScript).AddArgument($p).AddArgument($probeProxyUrl).AddArgument($probeUseProxy)
        $handle = $ps.BeginInvoke()
        $jobs += [PSCustomObject]@{ PS = $ps; Handle = $handle }
    }

    $results = @()
    foreach ($j in $jobs) {
        try {
            $results += $j.PS.EndInvoke($j.Handle)
        } catch {}
        $j.PS.Dispose()
    }
    $pool.Close()
    $pool.Dispose()

    # 3. 展示可视化测速结果
    Write-Host ""
    Write-Host ("    " + (Format-DisplayPadRight "节点名称" 28) + (Format-DisplayPadRight "类型" 12) + (Format-DisplayPadRight "响应延迟" 11) + "状态") -ForegroundColor DarkGray
    Write-Host "    ────────────────────────────────────────────────────────────" -ForegroundColor DarkGray

    foreach ($r in ($results | Sort-Object LatencyMs)) {
        $typeLabel = if ($r.Type -eq "cn_mirror") { "国内镜像" } else { "官方直连" }
        if ($r.Reachable) {
            $latColor = if ($r.LatencyMs -lt 150) { "Green" } elseif ($r.LatencyMs -lt 500) { "Yellow" } else { "DarkYellow" }
            $latStr = "{0,4} ms" -f $r.LatencyMs
            $statusStr = "可用"
        } else {
            $latColor = "Red"
            $latStr = "  超时 "
            $statusStr = "不可达"
        }

        Write-Host ("    " + (Format-DisplayPadRight $r.Name 28)) -ForegroundColor White -NoNewline
        Write-Host (Format-DisplayPadRight $typeLabel 12) -ForegroundColor DarkCyan -NoNewline
        Write-Host (Format-DisplayPadRight $latStr 11) -ForegroundColor $latColor -NoNewline
        Write-Host $statusStr -ForegroundColor $latColor
    }
    Write-Host ""

    foreach ($r in @($results | Where-Object { -not $_.Reachable })) {
        Write-LabLog "下载节点不可用 [$($r.Name)] HTTP $($r.StatusCode)：$($r.Error)" "DEBUG"
    }

    # 4. 智能决策是否使用国内镜像源
    $githubProbe = $results | Where-Object { $_.Id -eq "github_direct" } | Select-Object -First 1
    $npmmirrorProbe = $results | Where-Object { $_.Id -eq "npmmirror" } | Select-Object -First 1
    $azureCnProbe = $results | Where-Object { $_.Id -eq "azure_cn_vscode" } | Select-Object -First 1

    $directNodes = @($results | Where-Object { $_.Type -eq "direct" -and $_.Reachable })
    $cnNodes = @($results | Where-Object { $_.Type -eq "cn_mirror" -and $_.Reachable })

    $avgDirect = if ($directNodes.Count -gt 0) {
        [int](($directNodes | Measure-Object -Property LatencyMs -Average).Average)
    } else { 9999 }

    $avgCn = if ($cnNodes.Count -gt 0) {
        [int](($cnNodes | Measure-Object -Property LatencyMs -Average).Average)
    } else { 9999 }

    $online = (($directNodes.Count -gt 0) -or ($cnNodes.Count -gt 0)) -and (-not $captive.CaptiveSuspected)
    $useDomestic = $true
    $reason = ""

    switch ([string]$Config.settings.preferDomesticMirror) {
        { $_ -in @("force_cn", "true") } {
            $useDomestic = $true
            $reason = "配置文件强制启用国内镜像源"
        }
        { $_ -in @("force_direct", "false") } {
            $useDomestic = $false
            $reason = "配置文件强制使用官方直连"
        }
        default {
            if (-not $online) {
                $useDomestic = $true
                $reason = "当前网络未连通或受限，将优先尝试本地离线缓存"
            } elseif (-not $githubProbe -or -not $githubProbe.Reachable) {
                $useDomestic = $true
                $reason = "GitHub 直连超时/不可达，自动切换国内高速镜像源"
            } elseif ($githubProbe.LatencyMs -gt 300 -and $avgCn -lt $githubProbe.LatencyMs) {
                $useDomestic = $true
                $reason = "国内镜像平均延迟 (${avgCn}ms) 明显优于直连 (${avgDirect}ms)，自动启用国内镜像加速"
            } elseif ($avgCn -lt ($avgDirect * 0.7)) {
                $useDomestic = $true
                $reason = "国内镜像响应更快 (${avgCn}ms vs ${avgDirect}ms)，启用国内高速镜像"
            } else {
                $useDomestic = $false
                $reason = "官方直连速度极佳 (${avgDirect}ms)，直接使用官方源"
            }
        }
    }

    $script:LabStats.UseDomesticMirror = $useDomestic

    if (-not $online) {
        Write-LabLog "警告: 未检测到有效互联网连接，若本地 cache 目录有离线包仍可正常安装！" "WARN"
    } elseif ($useDomestic) {
        Write-LabLog "镜像决策: 启用【国内高速镜像源】($reason)" "OK"
    } else {
        Write-LabLog "镜像决策: 启用【官方直连线路】($reason)" "OK"
    }

    # 5. 若启用国内镜像，快速并发测活 GitHub Releases 加速代理池，淘汰当天失效的免费节点
    $aliveGhProxies = @()
    if ($useDomestic -and $online) {
        $ghCandidates = @(
            "https://gh-proxy.org/",
            "https://hk.gh-proxy.com/",
            "https://gh-proxy.com/",
            "https://ghfast.top/"
        )
        $ghProbeTarget = "https://github.com/aria2/aria2/releases/download/release-1.37.0/aria2-1.37.0-win-64bit-build1.zip"
        $ghPool = [runspacefactory]::CreateRunspacePool(1, 4)
        $ghPool.Open()
        $ghJobs = @()
        $ghTestScript = {
            param($Prefix, $TargetUrl, $ProxyUrl, $UseProxy)
            try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            $ok = $false
            try {
                $req = [System.Net.HttpWebRequest]::Create("${Prefix}${TargetUrl}")
                $req.Method = "GET"
                $req.AddRange(0, 3)
                $req.Timeout = 3000
                $req.ReadWriteTimeout = 3000
                $req.AllowAutoRedirect = $true
                if ($UseProxy) { $req.Proxy = New-Object System.Net.WebProxy($ProxyUrl) } else { $req.Proxy = $null }
                $req.UserAgent = "LabBoost/5.2"
                $resp = $req.GetResponse()
                if ([int]$resp.StatusCode -in @(200, 206)) {
                    $stream = $resp.GetResponseStream()
                    $buf = New-Object byte[] 2
                    $read = $stream.Read($buf, 0, 2)
                    $stream.Close()
                    if ($read -eq 2 -and $buf[0] -eq 0x50 -and $buf[1] -eq 0x4B) { $ok = $true }
                }
                $resp.Close()
            } catch {}
            $sw.Stop()
            return [PSCustomObject]@{ Prefix = $Prefix; Alive = $ok; LatencyMs = if ($ok) { [int]$sw.ElapsedMilliseconds } else { 9999 } }
        }
        foreach ($cand in $ghCandidates) {
            $gps = [powershell]::Create()
            $gps.RunspacePool = $ghPool
            [void]$gps.AddScript($ghTestScript).AddArgument($cand).AddArgument($ghProbeTarget).AddArgument($probeProxyUrl).AddArgument($probeUseProxy)
            $ghJobs += [PSCustomObject]@{ PS = $gps; Handle = $gps.BeginInvoke() }
        }
        $ghRes = @()
        foreach ($gj in $ghJobs) {
            try { $ghRes += $gj.PS.EndInvoke($gj.Handle) } catch {}
            $gj.PS.Dispose()
        }
        $ghPool.Close()
        $ghPool.Dispose()
        $aliveGhProxies = @($ghRes | Where-Object { $_.Alive } | Sort-Object LatencyMs | ForEach-Object { $_.Prefix })
        if ($aliveGhProxies.Count -gt 0) {
            Write-LabLog "已自动筛出 $($aliveGhProxies.Count) 个存活的 GitHub Releases 国内高速加速节点 (首选: $($aliveGhProxies[0]))" "OK"
        }
    }

    return [PSCustomObject]@{
        IsOnline           = $online
        UseDomesticMirror  = $useDomestic
        Reason             = $reason
        NpmMirrorAvailable = ($npmmirrorProbe -and $npmmirrorProbe.Reachable)
        AzureCnAvailable   = $false
        GitHubDirectOk     = ($githubProbe -and $githubProbe.Reachable -and $githubProbe.LatencyMs -lt 800)
        AliveGitHubProxies = $aliveGhProxies
        FastestCnMirror    = ($cnNodes | Sort-Object LatencyMs | Select-Object -First 1)
        ProbeResults       = $results
        CaptivePortal      = $captive
        Proxy              = $proxy
        GitHubProxiesProbed = ($useDomestic -and $online)
    }
}
