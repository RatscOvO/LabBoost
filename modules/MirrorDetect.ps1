# ==============================================================================
# LabBoost MirrorDetect Module v4.1 - 智能网络环境探测与镜像源并发测速
# ==============================================================================

function Get-SystemProxyInfo {
    if (Get-Command "Get-LabProxyForDownload" -ErrorAction SilentlyContinue) {
        $proxy = Get-LabProxyForDownload
        return [PSCustomObject]@{
            Enabled = $proxy.Enabled
            Server = $proxy.Url
            Source = $proxy.Source
            Bypass = $proxy.Bypass
            PacUrl = $proxy.PacUrl
        }
    }
    return [PSCustomObject]@{ Enabled = $false; Server = ""; Source = "直连"; Bypass = ""; PacUrl = "" }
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
    if ($proxy.Enabled) {
        Write-LabLog "检测到代理 $($proxy.Server)（来源：$($proxy.Source)），下载器将使用同一代理" "INFO"
    } elseif ($proxy.PacUrl) {
        Write-LabLog "检测到 PAC 自动代理 $($proxy.PacUrl)，curl/Aria2 无法直接解析，将尝试直连" "WARN"
    } else {
        Write-LabLog "当前为直连网络环境（未检测到系统代理）" "INFO"
    }

    # 2. 并发测速所有探测节点（使用 RunspacePool，3 秒左右全部完成）
    $probes = $Config.mirrorProbes
    Write-LabLog "正在并发测速 $($probes.Count) 个下载节点（官方直连 vs 国内高速镜像）..." "INFO"

    $pool = [runspacefactory]::CreateRunspacePool(1, [math]::Min(8, $probes.Count))
    $pool.Open()
    $jobs = @()

    $probeScript = {
        param($Probe)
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
            $req.UserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) LabBoost/1.0"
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
        [void]$ps.AddScript($probeScript).AddArgument($p)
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

    switch ($Config.settings.preferDomesticMirror) {
        "force_cn" {
            $useDomestic = $true
            $reason = "配置文件强制启用国内镜像源"
        }
        "force_direct" {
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
            param($Prefix, $TargetUrl)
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
                $req.UserAgent = "LabBoost/2.0"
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
            [void]$gps.AddScript($ghTestScript).AddArgument($cand).AddArgument($ghProbeTarget)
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
