# LabBoost v5.2.1 本地 Web 控制台后端
# 安全边界：HttpListener 仅绑定 127.0.0.1 随机高端口；每次启动生成高熵 Token，
# 所有 /api/* 必须带 X-LabBoost-Token（或 ?token= 仅用于浏览器下载链接）；
# 写操作仅 POST。局域网秒传是独立 TcpListener（用户显式启动，独立 Token + LabDrop 隔离）。
# 零外部依赖：前端 app/web/index.html 本地内联 CSS/JS/SVG，便携单文件版内嵌 Base64。

$script:LabWebState = $null
$script:LabLanState = $null
$script:LabLanTexts = [System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))
$script:LabMirrorBenchCache = $null
$script:LabMirrorBenchCacheAt = $null
$script:LabEnvCache = $null
$script:LabEnvCacheAt = $null
$script:LabWebMetricsCache = $null
$script:LabWebCpuCounter = $null
$script:LabWebMetricsWorker = $null

function New-LabWebToken {
    $bytes = New-Object byte[] 32
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    return ([System.BitConverter]::ToString($bytes)).Replace("-", "").ToLowerInvariant()
}

function Get-LabWebFreePort {
    $listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, 0)
    try {
        $listener.Start()
        return ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
    } finally { $listener.Stop() }
}

function Test-LabWebToken {
    param($Context, [string]$Expected)
    if ([string]::IsNullOrWhiteSpace($Expected)) { return $false }
    $given = $Context.Request.Headers["X-LabBoost-Token"]
    if ([string]::IsNullOrWhiteSpace($given)) {
        $given = $Context.Request.QueryString["token"]
    }
    if ([string]::IsNullOrWhiteSpace($given)) { return $false }
    # 长度不同直接拒绝；同长度逐字符比较避免短路时序差异（本地场景足够）。
    if ($given.Length -ne $Expected.Length) { return $false }
    $diff = 0
    for ($i = 0; $i -lt $Expected.Length; $i++) {
        $diff = $diff -bor ([int][char]$given[$i] -bxor [int][char]$Expected[$i])
    }
    return ($diff -eq 0)
}

function Send-LabWebBytes {
    param($Context, [int]$StatusCode, [string]$ContentType, [byte[]]$Bytes)
    try {
        $Context.Response.StatusCode = $StatusCode
        $Context.Response.ContentType = $ContentType
        $Context.Response.Headers["Cache-Control"] = "no-store"
        $Context.Response.Headers["X-Content-Type-Options"] = "nosniff"
        $Context.Response.ContentLength64 = $Bytes.Length
        $Context.Response.OutputStream.Write($Bytes, 0, $Bytes.Length)
    } catch {} finally {
        try { $Context.Response.OutputStream.Close() } catch {}
    }
}

function Send-LabWebJson {
    param($Context, [int]$StatusCode, $Object)
    $json = $Object | ConvertTo-Json -Depth 8 -Compress
    Send-LabWebBytes -Context $Context -StatusCode $StatusCode -ContentType "application/json; charset=utf-8" -Bytes ([System.Text.Encoding]::UTF8.GetBytes($json))
}

function Read-LabWebBody {
    param($Context, [int64]$MaxBytes = 1048576)
    $stream = $Context.Request.InputStream
    $ms = New-Object System.IO.MemoryStream
    try {
        $buffer = New-Object byte[] 65536
        $total = 0
        while ($true) {
            $read = $stream.Read($buffer, 0, $buffer.Length)
            if ($read -le 0) { break }
            $total += $read
            if ($total -gt $MaxBytes) { throw "请求体超过上限 $MaxBytes 字节" }
            $ms.Write($buffer, 0, $read)
        }
        return $ms.ToArray()
    } finally { $ms.Dispose() }
}

function Initialize-LabWebMetricsCache {
    # v5.2.1: /api/status must return in <150ms. Slow probes (CIM memory,
    # ICMP ping) run in a background runspace writing a synchronized
    # snapshot; the request thread only reads the snapshot + a primed
    # PerformanceCounter NextValue() (<1ms) + DriveInfo.
    if ($script:LabWebMetricsCache) { return }
    $cache = [hashtable]::Synchronized(@{
        stop = $false
        memPct = -1; memUsedGB = -1; memTotalGB = -1
        online = $null; latencyMs = -1; netNote = "后台探测中"
        updated = ""
    })
    $script:LabWebMetricsCache = $cache
    try {
        $counter = New-Object System.Diagnostics.PerformanceCounter("Processor", "% Processor Time", "_Total")
        [void]$counter.NextValue()
        $script:LabWebCpuCounter = $counter
    } catch { $script:LabWebCpuCounter = $null }
    $workerScript = {
        param($Cache)
        $lastPing = [datetime]::MinValue
        while (-not $Cache.stop) {
            try {
                $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
                $total = [math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
                $free = [math]::Round($os.FreePhysicalMemory / 1MB, 1)
                $used = [math]::Round($total - $free, 1)
                $Cache.memTotalGB = $total
                $Cache.memUsedGB = $used
                if ($total -gt 0) { $Cache.memPct = [math]::Round(100.0 * $used / $total, 0) }
            } catch {}
            if (((Get-Date) - $lastPing).TotalSeconds -ge 20) {
                $lastPing = Get-Date
                $ping = $null
                try {
                    $ping = New-Object System.Net.NetworkInformation.Ping
                    $reply = $ping.Send("223.5.5.5", 2000)
                    if ($reply -and $reply.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
                        $Cache.online = $true
                        $Cache.latencyMs = [int]$reply.RoundtripTime
                        $Cache.netNote = "ICMP 可达（校园网认证状态以浏览器为准）"
                    } else {
                        $Cache.online = $false
                        $Cache.latencyMs = -1
                        $Cache.netNote = "ICMP 不可达，可能未认证校园网或禁 ping"
                    }
                } catch {
                    $Cache.online = $false
                    $Cache.latencyMs = -1
                    $Cache.netNote = "网络探测失败：$($_.Exception.Message)"
                } finally {
                    if ($ping) { try { $ping.Dispose() } catch {} }
                }
            }
            $Cache.updated = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
            Start-Sleep -Seconds 5
        }
    }
    try {
        $ps = [powershell]::Create()
        [void]$ps.AddScript($workerScript).AddArgument($cache)
        $handle = $ps.BeginInvoke()
        $script:LabWebMetricsWorker = @{ PS = $ps; Handle = $handle }
    } catch { $script:LabWebMetricsWorker = $null }
}

function Stop-LabWebMetricsCache {
    try { if ($script:LabWebMetricsCache) { $script:LabWebMetricsCache.stop = $true } } catch {}
    try { if ($script:LabWebCpuCounter) { $script:LabWebCpuCounter.Dispose() } } catch {}
    $script:LabWebCpuCounter = $null
    # Do not wait on the worker: it may sit in a CIM/ping call; process
    # exit reaps it. Waiting here could hang shutdown.
    $script:LabWebMetricsWorker = $null
    $script:LabWebMetricsCache = $null
}

function Get-LabWebMetrics {
    param($Config, [string]$RootDir, [bool]$IsAdmin)
    # Fast path only: cached snapshot + PerformanceCounter + DriveInfo.
    # No synchronous ping or CIM processor/OS queries here.
    Initialize-LabWebMetricsCache
    $cache = $script:LabWebMetricsCache
    $cpu = -1
    try {
        if ($script:LabWebCpuCounter) {
            $cpu = [int][math]::Round($script:LabWebCpuCounter.NextValue(), 0)
            if ($cpu -lt 0) { $cpu = 0 }
            if ($cpu -gt 100) { $cpu = 100 }
        }
    } catch { $cpu = -1 }
    $memPct = -1; $memUsed = -1; $memTotal = -1
    $online = $null; $latency = -1; $netNote = "后台探测中"
    if ($cache) {
        $memPct = $cache.memPct; $memUsed = $cache.memUsedGB; $memTotal = $cache.memTotalGB
        $online = $cache.online; $latency = $cache.latencyMs; $netNote = [string]$cache.netNote
    }
    $diskFree = -1; $diskTotal = -1
    try {
        $driveRoot = if ($env:SystemDrive -match '^[A-Za-z]:$') { $env:SystemDrive + "\" } else { "C:\" }
        $di = New-Object System.IO.DriveInfo($driveRoot)
        if ($di.IsReady) {
            $diskTotal = [math]::Round($di.TotalSize / 1GB, 1)
            $diskFree = [math]::Round($di.AvailableFreeSpace / 1GB, 1)
        }
    } catch {}
    # 安全评分：透明规则扣分，不冒充杀毒扫描。网络未探测完不扣分。
    $score = 100
    $notes = [System.Collections.Generic.List[string]]::new()
    if (-not $IsAdmin) { $score -= 10; $notes.Add("非管理员运行，机器级修复受限") }
    if ($diskFree -ge 0 -and $diskFree -lt 10) { $score -= 20; $notes.Add("系统盘可用不足 10 GB") }
    elseif ($diskFree -ge 0 -and $diskFree -lt 20) { $score -= 10; $notes.Add("系统盘可用不足 20 GB") }
    if ($online -eq $false) { $score -= 15; $notes.Add("网络 ICMP 不可达") }
    elseif ($null -eq $online) { $notes.Add("网络连通性后台探测中") }
    try {
        $residual = [int]$script:LabStats.BloatwareResidualCount
        if ($residual -gt 0) { $score -= [math]::Min(30, $residual * 5); $notes.Add("已知流氓残留 $residual 项") }
    } catch {}
    if ($notes.Count -eq 0) { $notes.Add("未发现上述规则命中的问题（非杀毒扫描）") }
    if ($score -lt 0) { $score = 0 }
    $comparison = @()
    try {
        $comparison = @(Get-LabComparisonRows | ForEach-Object {
            @{ label = $_.Label; before = $_.Before; after = $_.After; delta = $_.Delta }
        })
    } catch {}
    $logTail = @()
    try {
        if ($script:LabLogFile -and (Test-Path -LiteralPath $script:LabLogFile)) {
            $logTail = @(Get-Content -LiteralPath $script:LabLogFile -Tail 60 -Encoding UTF8 -ErrorAction SilentlyContinue)
        }
    } catch {}
    return @{
        ok = $true
        version = if ($Config -and $Config.meta.version) { [string]$Config.meta.version } else { "5.2.1" }
        isAdmin = $IsAdmin
        cpuPercent = $cpu
        memoryPercent = $memPct
        memoryUsedGB = $memUsed
        memoryTotalGB = $memTotal
        diskFreeGB = $diskFree
        diskTotalGB = $diskTotal
        network = @{ online = [bool]$online; pending = ($null -eq $online); latencyMs = $latency; note = $netNote }
        safetyScore = $score
        safetyNotes = @($notes)
        comparison = $comparison
        logTail = $logTail
        task = (Get-LabWebTaskStatus -RootDir $RootDir)
    }
}

function Get-LabWebCourses {
    param($Config, [string]$CacheDir)
    $cacheNames = @()
    try {
        if ($CacheDir -and (Test-Path -LiteralPath $CacheDir)) {
            $cacheNames = @(Get-ChildItem -LiteralPath $CacheDir -File -ErrorAction SilentlyContinue | ForEach-Object { $_.Name.ToLowerInvariant() })
        }
    } catch {}
    $keywords = @{
        cpp = @("w64devkit"); algo = @("w64devkit"); java = @("jdk", "openjdk", "maven")
        python = @("uv"); web = @("node")
    }
    $courses = @()
    foreach ($preset in @(Get-LabCoursePresets -Config $Config)) {
        $hit = $false
        foreach ($kw in @($keywords[$preset.Id])) {
            foreach ($n in $cacheNames) { if ($n.Contains($kw)) { $hit = $true } }
        }
        $courses += @{
            id = $preset.Id; name = $preset.Name; description = $preset.Description
            components = @($preset.Components); cacheHit = $hit
            cacheNote = if ($hit) { "离线缓存疑似命中（按文件名匹配）" } else { "未发现离线缓存，将在线下载并校验" }
        }
    }
    return @{ ok = $true; courses = $courses }
}

function Get-LabWebProcesses {
    param($Config = $null)
    $procs = @()
    try {
        $perf = @{}
        try {
            foreach ($row in @(Get-CimInstance Win32_PerfFormattedData_PerfProc_Process -ErrorAction SilentlyContinue)) {
                $perf[[int]$row.IDProcess] = [int]$row.PercentProcessorTime
            }
        } catch {}
        $list = @(Get-Process -ErrorAction SilentlyContinue |
            Sort-Object WorkingSet64 -Descending | Select-Object -First 30)
        foreach ($proc in $list) {
            $isProtected = (Test-LabProtectedProcess -TargetPid ([int]$proc.Id) -Config $Config).protected
            $cpuPct = if ($perf.ContainsKey([int]$proc.Id)) { $perf[[int]$proc.Id] } else { -1 }
            $procs += @{
                pid = [int]$proc.Id; name = [string]$proc.ProcessName
                cpuPercent = $cpuPct
                memoryMB = [math]::Round($proc.WorkingSet64 / 1MB, 0)
                protected = [bool]$isProtected
            }
        }
    } catch {}
    $ports = @()
    try {
        $watch = @(3000, 5173, 8000, 8080, 8888, 9000)
        foreach ($conn in @(Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue |
            Where-Object { $watch -contains $_.LocalPort })) {
            $pname = ""
            try { $pname = (Get-Process -Id $conn.OwningProcess -ErrorAction Stop).ProcessName } catch {}
            $ports += @{ port = [int]$conn.LocalPort; pid = [int]$conn.OwningProcess; process = $pname; protected = [bool](Test-LabProtectedProcess -TargetPid ([int]$conn.OwningProcess) -Config $Config).protected }
        }
    } catch {}
    return @{ ok = $true; processes = $procs; ports = $ports }
}

function Get-LabWebBackups {
    param([string]$RootDir)
    $backups = @()
    try {
        $logDir = Join-Path $RootDir "logs"
        if (Test-Path -LiteralPath $logDir) {
            foreach ($dir in @(Get-ChildItem -LiteralPath $logDir -Directory -Filter "backup_*" -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTime -Descending)) {
                $backups += @{
                    name = $dir.Name; path = $dir.FullName
                    time = $dir.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss")
                }
            }
        }
    } catch {}
    return @{ ok = $true; backups = $backups }
}

function Invoke-LabLeaveClean {
    # Leave-Clean：只清理明确的个人痕迹，绝不删作业/文档。DryRun 只列清单。
    param([switch]$DryRun)
    $items = [System.Collections.Generic.List[object]]::new()
    $addItem = {
        param([string]$Name, [string]$Target, [scriptblock]$Action)
        $exists = $false
        try { $exists = [bool](& $Action "check") } catch {}
        $done = $false; $note = ""
        if ($exists -and -not $DryRun) {
            try { & $Action "clean"; $done = $true } catch { $note = $_.Exception.Message }
        }
        $items.Add(@{ name = $Name; target = $Target; found = $exists; cleaned = $done; note = $note })
    }
    & $addItem "剪贴板" "系统剪贴板" {
        param($Mode)
        if ($Mode -eq "check") { return $true }
        & cmd.exe /c "echo off | clip" 2>$null | Out-Null
    }
    & $addItem "Git 全局账号" "~/.gitconfig user.name/user.email" {
        param($Mode)
        $git = Get-Command "git.exe" -ErrorAction SilentlyContinue
        if (-not $git) { return $false }
        if ($Mode -eq "check") {
            $n = & $git.Source config --global --get user.name 2>$null
            $e = & $git.Source config --global --get user.email 2>$null
            return [bool]($n -or $e)
        }
        & $git.Source config --global --unset user.name 2>$null
        & $git.Source config --global --unset user.email 2>$null
    }
    & $addItem "Git 登录凭据" "Windows 凭据管理器 git:http*" {
        param($Mode)
        $targets = @()
        foreach ($line in @(& cmdkey /list 2>$null)) {
            if ($line -match 'Target:\s*(git:http.+)$') { $targets += $Matches[1].Trim() }
        }
        if ($Mode -eq "check") { return ($targets.Count -gt 0) }
        foreach ($target in $targets) { & cmdkey "/delete:$target" 2>$null | Out-Null }
    }
    $recentDir = Join-Path $env:APPDATA "Microsoft\Windows\Recent"
    & $addItem "最近文件记录" $recentDir {
        param($Mode)
        if (-not (Test-Path -LiteralPath $recentDir)) { return $false }
        if ($Mode -eq "check") { return (@(Get-ChildItem -LiteralPath $recentDir -File -ErrorAction SilentlyContinue).Count -gt 0) }
        Get-ChildItem -LiteralPath $recentDir -File -ErrorAction SilentlyContinue |
            Remove-Item -Force -ErrorAction SilentlyContinue
    }
    $psHist = Join-Path $env:APPDATA "Microsoft\Windows\PowerShell\PSReadLine\ConsoleHost_history.txt"
    & $addItem "PowerShell 历史" $psHist {
        param($Mode)
        if ($Mode -eq "check") { return (Test-Path -LiteralPath $psHist -PathType Leaf) }
        Remove-Item -LiteralPath $psHist -Force -ErrorAction SilentlyContinue
    }
    $vscodeStorage = Join-Path $env:APPDATA "Code\User\globalStorage\storage.json"
    & $addItem "VS Code 最近记录" $vscodeStorage {
        param($Mode)
        if (-not (Test-Path -LiteralPath $vscodeStorage -PathType Leaf)) { return $false }
        $raw = [System.IO.File]::ReadAllText($vscodeStorage)
        if ($Mode -eq "check") { return ($raw -match 'recent|openedPaths|windowsState') }
        # 只删除最近/窗口状态相关键，解析失败绝不覆盖原文件。
        $obj = $raw | ConvertFrom-Json -ErrorAction Stop
        foreach ($key in @("windowsState", "recentlyOpenedPathsList", "backupWorkspaces")) {
            if ($obj.PSObject.Properties[$key]) { $obj.PSObject.Properties.Remove($key) }
        }
        $json = $obj | ConvertTo-Json -Depth 10
        [System.IO.File]::WriteAllText($vscodeStorage, $json, (New-Object System.Text.UTF8Encoding($false)))
    }
    $downloads = Join-Path $env:USERPROFILE "Downloads"
    & $addItem "临时下载痕迹（仅 .crdownload/.tmp）" $downloads {
        param($Mode)
        if (-not (Test-Path -LiteralPath $downloads)) { return $false }
        $temps = @(Get-ChildItem -LiteralPath $downloads -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Extension -in @(".crdownload", ".tmp", ".part") })
        if ($Mode -eq "check") { return ($temps.Count -gt 0) }
        foreach ($temp in $temps) { Remove-Item -LiteralPath $temp.FullName -Force -ErrorAction SilentlyContinue }
    }
    if (-not $DryRun) {
        [void](Add-LabItemResult -Category "下机收尾" -Name "Leave-Clean 隐私擦除" -Status "Success" -Reason "已执行痕迹清理（不删作业文件），逐项见 Web 返回")
    }
    return @{ ok = $true; implemented = $true; dryRun = [bool]$DryRun; items = @($items)
              message = if ($DryRun) { "预览完成，未删除任何内容" } else { "Leave-Clean 已执行，作业文件未动" } }
}

function Get-LabDropDir {
    $desktop = [Environment]::GetFolderPath("Desktop")
    if ([string]::IsNullOrWhiteSpace($desktop)) { $desktop = $env:USERPROFILE }
    $dir = Join-Path $desktop "LabDrop_共享目录"
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    return $dir
}

function Get-LabLanFiles {
    $dir = Get-LabDropDir
    $files = @()
    foreach ($file in @(Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending)) {
        $files += @{ name = $file.Name; size = [int64]$file.Length }
    }
    return $files
}

function Save-LabLanUpload {
    param([string]$FileName, [byte[]]$Bytes)
    if ($Bytes.Length -gt 500MB) { throw "文件超过 500 MB 上限" }
    $safe = [System.IO.Path]::GetFileName($FileName)
    foreach ($ch in [System.IO.Path]::GetInvalidFileNameChars()) { $safe = $safe.Replace([string]$ch, "_") }
    if ([string]::IsNullOrWhiteSpace($safe)) { throw "文件名为空" }
    $dir = Get-LabDropDir
    $dest = Join-Path $dir $safe
    $base = [System.IO.Path]::GetFileNameWithoutExtension($safe)
    $ext = [System.IO.Path]::GetExtension($safe)
    $n = 2
    while (Test-Path -LiteralPath $dest) {
        $dest = Join-Path $dir ("{0}_{1}{2}" -f $base, $n, $ext)
        $n++
    }
    [System.IO.File]::WriteAllBytes($dest, $Bytes)
    return $dest
}

function Start-LabLanDrop {
    if ($script:LabLanState -and $script:LabLanState.Running) {
        return @{ ok = $true; implemented = $true; running = $true
                  url = $script:LabLanState.Url; token = $script:LabLanState.Token
                  dir = $script:LabLanState.Dir; message = "局域网秒传已在运行" }
    }
    $dir = Get-LabDropDir
    $token = "{0:D6}" -f (Get-Random -Minimum 0 -Maximum 1000000)
    $port = 8989
    $listener = $null
    while ($port -le 9004) {
        try {
            $listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Any, $port)
            $listener.Start()
            break
        } catch { $listener = $null; $port++ }
    }
    if (-not $listener) {
        return @{ ok = $false; implemented = $true; running = $false; message = "8989-9004 端口均被占用，秒传未启动" }
    }
    $lanIp = "127.0.0.1"
    try {
        $addr = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Where-Object { $_.IPAddress -notlike "169.254.*" -and $_.IPAddress -ne "127.0.0.1" } |
            Select-Object -First 1
        if ($addr) { $lanIp = $addr.IPAddress }
    } catch {}
    $state = [hashtable]::Synchronized(@{
        Running = $true; Port = $port; Token = $token; Dir = $dir
        Url = "http://${lanIp}:${port}/?token=$token"; Listener = $listener; Texts = $script:LabLanTexts
    })
    $script:LabLanState = $state
    $runspace = [runspacefactory]::CreateRunspace()
    $runspace.ApartmentState = "STA"
    $runspace.ThreadOptions = "ReuseThread"
    $runspace.Open()
    $runspace.SessionStateProxy.SetVariable("state", $state)
    $ps = [powershell]::Create()
    $ps.Runspace = $runspace
    [void]$ps.AddScript({
        $utf8 = New-Object System.Text.UTF8Encoding($false)
        function Send-Resp {
            param($Stream, [string]$Status, [string]$Type, [byte[]]$Body)
            $head = "HTTP/1.1 $Status`r`nContent-Type: $Type`r`nContent-Length: $($Body.Length)`r`nCache-Control: no-store`r`nConnection: close`r`n`r`n"
            $headBytes = [System.Text.Encoding]::ASCII.GetBytes($head)
            $Stream.Write($headBytes, 0, $headBytes.Length)
            if ($Body.Length -gt 0) { $Stream.Write($Body, 0, $Body.Length) }
            $Stream.Flush()
        }
        while ($state.Running) {
            $client = $null
            try {
                $client = $state.Listener.AcceptTcpClient()
                $stream = $client.GetStream()
                $stream.ReadTimeout = 30000
                $headerBytes = New-Object System.Collections.Generic.List[byte]
                $window = New-Object System.Collections.Generic.Queue[byte]
                while ($true) {
                    $b = $stream.ReadByte()
                    if ($b -lt 0) { break }
                    $headerBytes.Add([byte]$b)
                    $window.Enqueue([byte]$b)
                    if ($window.Count -gt 4) { [void]$window.Dequeue() }
                    $arr = $window.ToArray()
                    if ($arr.Count -eq 4 -and $arr[0] -eq 13 -and $arr[1] -eq 10 -and $arr[2] -eq 13 -and $arr[3] -eq 10) { break }
                    if ($headerBytes.Count -gt 65536) { break }
                }
                $header = [System.Text.Encoding]::ASCII.GetString($headerBytes.ToArray())
                $firstLine = ($header -split "`r`n")[0]
                $parts = $firstLine -split " "
                $method = $parts[0]; $target = $parts[1]
                $contentLength = 0
                if ($header -match '(?im)^Content-Length:\s*(\d+)') { $contentLength = [int64]$Matches[1] }
                $reqToken = ""
                if ($target -match '[?&]token=([^&]+)') { $reqToken = $Matches[1] }
                if ($reqToken -ne $state.Token) {
                    Send-Resp $stream "403 Forbidden" "text/plain; charset=utf-8" ($utf8.GetBytes("Forbidden: token required"))
                    continue
                }
                $pathOnly = ($target -split "\?")[0]
                if ($method -eq "GET" -and $pathOnly -eq "/") {
                    $html = @'
<!doctype html><html lang="zh"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>LabDrop 秒传 2.5</title><style>
*{box-sizing:border-box}body{margin:0;font-family:"Segoe UI","Microsoft YaHei",sans-serif;color:#0F172A;min-height:100vh;padding:18px;
background:radial-gradient(600px 400px at 15% 0%,rgba(56,189,248,.35),transparent 60%),radial-gradient(500px 380px at 90% 20%,rgba(16,185,129,.28),transparent 60%),linear-gradient(150deg,#F4F7FB,#EBF1FA)}
.card{background:rgba(255,255,255,.78);backdrop-filter:blur(16px);-webkit-backdrop-filter:blur(16px);border:1px solid rgba(255,255,255,.9);
box-shadow:inset 0 1px 0 #fff,0 12px 32px rgba(37,99,235,.12);border-radius:20px;padding:20px;margin:0 auto 14px;max-width:640px}
h2{margin:0 0 6px;font-size:20px}h3{margin:0 0 10px;font-size:16px}p{color:#64748B;font-size:13.5px;line-height:1.6}
button{background:linear-gradient(135deg,#2563EB,#3B82F6);color:#fff;border:0;border-radius:12px;padding:11px 18px;font-size:15px;transition:transform .35s cubic-bezier(0.34,1.56,0.64,1)}
button:active{transform:scale(.96)}input[type=file]{width:100%;margin:8px 0}textarea{width:100%;min-height:84px;border:1px solid rgba(148,163,184,.4);
border-radius:12px;padding:11px;font:inherit;background:rgba(255,255,255,.9)}
.file{display:flex;gap:10px;align-items:center;padding:10px 0;border-bottom:1px solid rgba(148,163,184,.2);font-size:14px}
.file span{flex:1;word-break:break-all}.file a{color:#2563EB;text-decoration:none;font-weight:600;white-space:nowrap}
.txt{background:rgba(37,99,235,.07);border-radius:12px;padding:10px 12px;margin:8px 0;white-space:pre-wrap;word-break:break-all;font-size:14px}
.txt small{display:block;color:#64748B;margin-top:5px}.msg{font-size:13.5px;color:#065F46;min-height:20px}
</style></head><body>
<div class="card"><h2>LabDrop 局域网秒传 2.5</h2><p>手机与电脑双向传文件、传文字（同一局域网，Token 鉴权）。</p>
<input type="file" id="f" multiple><button onclick="up()">上传到电脑（可多选，逐个上传）</button><p class="msg" id="m"></p><div id="prog"></div></div>
<div class="card"><h3>电脑 LabDrop 文件（点下载到手机）</h3><div id="files">加载中…</div>
<button onclick="loadFiles()" style="margin-top:10px">刷新列表</button></div>
<div class="card"><h3>文字 / 代码剪贴板秒传</h3><textarea id="tx" placeholder="粘贴链接、报错或代码片段…"></textarea>
<button onclick="sendText()" style="margin-top:10px">发送到电脑</button><div id="texts"></div></div>
<script>
var token=new URLSearchParams(location.search).get("token")||"";
function esc(s){return String(s==null?"":s).replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;").replace(/"/g,"&quot;")}
function fmt(n){n=Number(n);if(n<1024)return n+" B";if(n<1048576)return (n/1024).toFixed(1)+" KB";return (n/1048576).toFixed(1)+" MB"}
function upOne(f,row){return new Promise(function(resolve){var xhr=new XMLHttpRequest();
xhr.open("POST","/upload?name="+encodeURIComponent(f.name)+"&token="+encodeURIComponent(token));
xhr.upload.onprogress=function(e){if(e.lengthComputable){row.textContent=f.name+"："+Math.round(100*e.loaded/e.total)+"%（"+fmt(e.loaded)+" / "+fmt(e.total)+"）"}};
xhr.onload=function(){row.textContent=f.name+"："+(xhr.status===200?xhr.responseText:("失败 HTTP "+xhr.status));resolve()};
xhr.onerror=function(){row.textContent=f.name+"：上传失败（网络错误）";resolve()};
xhr.send(f)})}
async function up(){var files=document.getElementById("f").files;if(!files.length)return;
var m=document.getElementById("m");var prog=document.getElementById("prog");prog.innerHTML="";
m.textContent="逐个上传 "+files.length+" 个文件…";
for(var i=0;i<files.length;i++){var row=document.createElement("p");row.className="msg";
row.textContent=files[i].name+"：等待中";prog.appendChild(row);await upOne(files[i],row)}
m.textContent="全部上传处理完成";loadFiles();}
async function loadFiles(){try{var r=await fetch("/files?token="+encodeURIComponent(token));var d=await r.json();
var el=document.getElementById("files");if(!d.files||!d.files.length){el.innerHTML="<p>暂无文件</p>";return}
el.innerHTML=d.files.map(function(x){return "<div class=\"file\"><span>"+esc(x.name)+"<br><small>"+fmt(x.size)+"</small></span><a href=\"/download?f="+encodeURIComponent(x.name)+"&token="+encodeURIComponent(token)+"\">下载</a></div>"}).join("");
}catch(e){document.getElementById("files").textContent="加载失败："+e.message}}
async function loadTexts(){try{var r=await fetch("/text?token="+encodeURIComponent(token));var d=await r.json();
document.getElementById("texts").innerHTML=(d.texts||[]).map(function(x){return "<div class=\"txt\">"+esc(x.text)+"<small>"+esc(x.time)+"</small></div>"}).join("")||"<p>暂无文字</p>";
}catch(e){}}
async function sendText(){var v=document.getElementById("tx").value.trim();if(!v)return;
await fetch("/text?token="+encodeURIComponent(token),{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify({text:v})});
document.getElementById("tx").value="";loadTexts();}
loadFiles();loadTexts();setInterval(loadTexts,5000);
</script></body></html>
'@
                    Send-Resp $stream "200 OK" "text/html; charset=utf-8" ($utf8.GetBytes($html))
                } elseif ($pathOnly -eq "/text" -and $method -eq "GET") {
                    $arr = @()
                    foreach ($item in @($state.Texts)) { $arr += @{ text = [string]$item.text; time = [string]$item.time } }
                    $json = @{ ok = $true; texts = $arr } | ConvertTo-Json -Depth 4 -Compress
                    Send-Resp $stream "200 OK" "application/json; charset=utf-8" ($utf8.GetBytes($json))
                } elseif ($pathOnly -eq "/text" -and $method -eq "POST") {
                    if ($contentLength -gt 65536) {
                        Send-Resp $stream "413 Payload Too Large" "application/json; charset=utf-8" ($utf8.GetBytes('{"ok":false,"message":"文字超过 64 KB"}'))
                        continue
                    }
                    $bodyBytes = New-Object byte[] ([int]$contentLength)
                    $offset = 0
                    while ($offset -lt $contentLength) {
                        $read = $stream.Read($bodyBytes, $offset, [int]($contentLength - $offset))
                        if ($read -le 0) { break }
                        $offset += $read
                    }
                    $bodyText = $utf8.GetString($bodyBytes, 0, $offset)
                    $textValue = $bodyText
                    try { $parsed = $bodyText | ConvertFrom-Json -ErrorAction Stop; if ($parsed.text) { $textValue = [string]$parsed.text } } catch {}
                    $textValue = $textValue.Trim()
                    if ($textValue) {
                        [void]$state.Texts.Insert(0, @{ text = $textValue; time = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss") })
                        while ($state.Texts.Count -gt 20) { $state.Texts.RemoveAt($state.Texts.Count - 1) }
                    }
                    $json = @{ ok = $true; count = $state.Texts.Count } | ConvertTo-Json -Compress
                    Send-Resp $stream "200 OK" "application/json; charset=utf-8" ($utf8.GetBytes($json))
                } elseif ($method -eq "POST" -and $pathOnly -eq "/upload") {
                    if ($contentLength -gt 500MB) {
                        Send-Resp $stream "413 Payload Too Large" "text/plain; charset=utf-8" ($utf8.GetBytes("文件超过 500 MB"))
                        continue
                    }
                    $name = "upload.bin"
                    if ($target -match '[?&]name=([^&]+)') { $name = [System.Uri]::UnescapeDataString($Matches[1]) }
                    $safe = [System.IO.Path]::GetFileName($name)
                    foreach ($ch in [System.IO.Path]::GetInvalidFileNameChars()) { $safe = $safe.Replace([string]$ch, "_") }
                    if ([string]::IsNullOrWhiteSpace($safe)) { $safe = "upload.bin" }
                    $dest = Join-Path $state.Dir $safe
                    $base = [System.IO.Path]::GetFileNameWithoutExtension($safe)
                    $ext = [System.IO.Path]::GetExtension($safe)
                    $n = 2
                    while (Test-Path -LiteralPath $dest) { $dest = Join-Path $state.Dir ("{0}_{1}{2}" -f $base, $n, $ext); $n++ }
                    $fs = [System.IO.File]::Create($dest)
                    try {
                        $buffer = New-Object byte[] 65536
                        $remaining = $contentLength
                        while ($remaining -gt 0) {
                            $toRead = [math]::Min($buffer.Length, $remaining)
                            $read = $stream.Read($buffer, 0, $toRead)
                            if ($read -le 0) { break }
                            $fs.Write($buffer, 0, $read)
                            $remaining -= $read
                        }
                    } finally { $fs.Dispose() }
                    Send-Resp $stream "200 OK" "text/plain; charset=utf-8" ($utf8.GetBytes("上传完成: $([System.IO.Path]::GetFileName($dest))"))
                } elseif ($method -eq "GET" -and $pathOnly -eq "/download") {
                    $name = ""
                    if ($target -match '[?&]f=([^&]+)') { $name = [System.Uri]::UnescapeDataString($Matches[1]) }
                    $safe = [System.IO.Path]::GetFileName($name)
                    $filePath = Join-Path $state.Dir $safe
                    if (-not (Test-Path -LiteralPath $filePath -PathType Leaf)) {
                        Send-Resp $stream "404 Not Found" "text/plain; charset=utf-8" ($utf8.GetBytes("Not found"))
                    } else {
                        $info = Get-Item -LiteralPath $filePath
                        $head = "HTTP/1.1 200 OK`r`nContent-Type: application/octet-stream`r`nContent-Length: $($info.Length)`r`nContent-Disposition: attachment; filename*=UTF-8''$([System.Uri]::EscapeDataString($safe))`r`nConnection: close`r`n`r`n"
                        $headBytes = [System.Text.Encoding]::ASCII.GetBytes($head)
                        $stream.Write($headBytes, 0, $headBytes.Length)
                        $fs = [System.IO.File]::OpenRead($filePath)
                        try { $fs.CopyTo($stream) } finally { $fs.Dispose() }
                    }
                } elseif ($method -eq "GET" -and $pathOnly -eq "/files") {
                    $files = @(Get-ChildItem -LiteralPath $state.Dir -File -ErrorAction SilentlyContinue |
                        ForEach-Object { @{ name = $_.Name; size = [int64]$_.Length } })
                    $json = @{ ok = $true; files = $files } | ConvertTo-Json -Depth 4 -Compress
                    Send-Resp $stream "200 OK" "application/json; charset=utf-8" ($utf8.GetBytes($json))
                } else {
                    Send-Resp $stream "404 Not Found" "text/plain; charset=utf-8" ($utf8.GetBytes("Not found"))
                }
            } catch {
                if (-not $state.Running) { break }
            } finally {
                if ($client) { try { $client.Close() } catch {} }
            }
        }
    })
    $state.PowerShell = $ps
    $state.Runspace = $runspace
    [void]$ps.BeginInvoke()
    Write-LabLog "局域网秒传 2.0 已启动：$($state.Url)（目录 $dir）" "OK"
    return @{ ok = $true; implemented = $true; running = $true; url = $state.Url
              token = $token; dir = $dir; message = "秒传已启动，手机扫码或打开链接（同一局域网）" }
}

function Stop-LabLanDrop {
    if ($script:LabLanState -and $script:LabLanState.Running) {
        $script:LabLanState.Running = $false
        try { $script:LabLanState.Listener.Stop() } catch {}
        $script:LabLanState = $null
$script:LabLanTexts = [System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))
$script:LabMirrorBenchCache = $null
$script:LabMirrorBenchCacheAt = $null
$script:LabEnvCache = $null
$script:LabEnvCacheAt = $null
$script:LabWebMetricsCache = $null
$script:LabWebCpuCounter = $null
$script:LabWebMetricsWorker = $null
        return @{ ok = $true; implemented = $true; running = $false; message = "秒传已停止" }
    }
    return @{ ok = $true; implemented = $true; running = $false; message = "秒传未在运行" }
}


function Test-LabProtectedProcess {
    # 受保护判定：系统关键进程 + config 教学/认证/系统白名单（strongProtectedPatterns + protectedPatterns）。
    param([int]$TargetPid, $Config = $null)
    if ($TargetPid -le 4) { return @{ protected = $true; name = "System"; reason = "系统进程（PID <= 4）" } }
    if ($TargetPid -eq $PID) { return @{ protected = $true; name = "LabBoost"; reason = "LabBoost 自身进程" } }
    $name = ""; $path = ""
    try {
        $proc = Get-Process -Id $TargetPid -ErrorAction Stop
        $name = [string]$proc.ProcessName
        try { $path = [string]$proc.Path } catch {}
    } catch { return @{ protected = $false; name = ""; reason = "进程不存在" } }
    $systemNames = @("system", "idle", "registry", "smss", "csrss", "wininit", "winlogon",
        "services", "lsass", "svchost", "dwm", "explorer", "fontdrvhost", "sihost", "ctfmon",
        "spoolsv", "searchindexer", "msmpeng", "securityhealthservice")
    if ($systemNames -contains $name.ToLowerInvariant()) {
        return @{ protected = $true; name = $name; reason = "系统关键进程白名单" }
    }
    try {
        if ($Config -and $Config.bloatwareRules) {
            $checkText = "$name $path"
            foreach ($listName in @("strongProtectedPatterns", "protectedPatterns")) {
                foreach ($pat in @($Config.bloatwareRules.$listName)) {
                    if ($pat -and $checkText -match [string]$pat) {
                        return @{ protected = $true; name = $name; reason = "教学/认证/系统软件白名单（$listName）" }
                    }
                }
            }
        }
    } catch {}
    return @{ protected = $false; name = $name; reason = "" }
}

function Get-LabWebTaskPaths {
    param([string]$RootDir)
    $logDir = Join-Path $RootDir "logs"
    if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
    return @{ Dir = $logDir; Status = (Join-Path $logDir "web-task-status.json")
              Log = (Join-Path $logDir "web-task.log"); Queue = (Join-Path $logDir "web-task-queue.json")
              Runner = (Join-Path $logDir "web-task-runner.ps1") }
}

function Read-LabQueueFile {
    param($Paths)
    if (-not (Test-Path -LiteralPath $Paths.Queue -PathType Leaf)) { return $null }
    try {
        $obj = [System.IO.File]::ReadAllText($Paths.Queue, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        $tasks = New-Object System.Collections.ArrayList
        foreach ($task in @($obj.tasks)) {
            $id = [string]$task.id
            if ([string]::IsNullOrWhiteSpace($id)) {
                $id = [guid]::NewGuid().ToString("N").Substring(0, 12)
            }
            $state = [string]$task.state
            if ($state -notin @("pending", "running", "done", "cancelled", "failed")) { $state = "pending" }
            [void]$tasks.Add(@{
                id = $id; label = [string]$task.label; kind = [string]$task.kind
                args = @($task.args | ForEach-Object { [string]$_ }); state = $state
                created = [string]$task.created
            })
        }
        return @{
            kind = [string]$obj.kind; mainScript = [string]$obj.mainScript
            statusPath = [string]$obj.statusPath; logPath = [string]$obj.logPath
            tasks = $tasks
        }
    } catch {
        return $null
    }
}

function Write-LabQueueFile {
    param($Paths, $Queue)
    $obj = @{
        kind = [string]$Queue.kind; mainScript = [string]$Queue.mainScript
        statusPath = [string]$Queue.statusPath; logPath = [string]$Queue.logPath
        tasks = @($Queue.tasks)
    }
    $tmp = $Paths.Queue + ".tmp" + $PID
    [System.IO.File]::WriteAllText($tmp, ($obj | ConvertTo-Json -Depth 6),
        (New-Object System.Text.UTF8Encoding($true)))
    Move-Item -LiteralPath $tmp -Destination $Paths.Queue -Force
}

function Invoke-LabQueueLocked {
    # 简单文件锁（FileShare.None + 重试），Web 进程与 runner 子进程共用同一把锁，
    # 保护队列文件的读-改-写，避免动态追加/取消/认领互相覆盖。
    param($Paths, [scriptblock]$Action)
    $lockPath = Join-Path $Paths.Dir "web-task-queue.lock"
    $stream = $null
    for ($i = 0; $i -lt 100; $i++) {
        try {
            $stream = New-Object System.IO.FileStream($lockPath,
                [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite,
                [System.IO.FileShare]::None)
            break
        } catch {
            Start-Sleep -Milliseconds 100
        }
    }
    if (-not $stream) { throw "任务队列文件锁获取超时" }
    try {
        return (& $Action)
    } finally {
        try { $stream.Dispose() } catch {}
    }
}

function Get-LabQueueSnapshot {
    param($Queue)
    if (-not $Queue) { return @() }
    return @($Queue.tasks | ForEach-Object {
        @{ id = [string]$_.id; label = [string]$_.label; kind = [string]$_.kind; state = [string]$_.state }
    })
}

function Get-LabWebTaskStatus {
    param([string]$RootDir)
    $idle = @{ state = "idle"; kind = ""; current = ""; index = 0; total = 0; percent = 0; pid = 0; logTail = @(); message = ""; queue = @() }
    try {
        $paths = Get-LabWebTaskPaths -RootDir $RootDir
        $queue = Read-LabQueueFile -Paths $paths
        $queueSnapshot = @(Get-LabQueueSnapshot -Queue $queue)
        if (-not (Test-Path -LiteralPath $paths.Status -PathType Leaf)) {
            $idle.queue = $queueSnapshot
            $idle.total = $queueSnapshot.Count
            return $idle
        }
        $st = [System.IO.File]::ReadAllText($paths.Status, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        $state = [string]$st.state
        if ($state -eq "running" -and [int]$st.pid -gt 0) {
            $alive = $false
            try { $alive = [bool](Get-Process -Id ([int]$st.pid) -ErrorAction Stop) } catch {}
            if (-not $alive) { $state = "interrupted" }
        }
        if ($state -eq "running" -and [int]$st.pid -le 0 -and $st.updated) {
            try {
                if (((Get-Date) - [datetime]::Parse([string]$st.updated)).TotalSeconds -gt 120) { $state = "interrupted" }
            } catch {}
        }
        $tail = @()
        if (Test-Path -LiteralPath $paths.Log -PathType Leaf) {
            $tail = @(Get-Content -LiteralPath $paths.Log -Tail 80 -Encoding UTF8 -ErrorAction SilentlyContinue)
        }
        $total = [int]$st.total
        $percent = [int]$st.percent
        if ($queueSnapshot.Count -gt 0) {
            $total = $queueSnapshot.Count
            $terminal = @($queueSnapshot | Where-Object { $_.state -in @("done", "failed", "cancelled") }).Count
            $percent = [int][math]::Round(100.0 * $terminal / $total)
            if ($state -eq "completed") { $percent = 100 }
        }
        return @{ state = $state; kind = [string]$st.kind; current = [string]$st.current
                  index = [int]$st.index; total = $total; percent = $percent
                  pid = [int]$st.pid; logTail = $tail; message = [string]$st.message
                  queue = $queueSnapshot }
    } catch { return $idle }
}

function Start-LabQueuedTasks {
    # 串行任务队列（支持运行中动态追加）：任务写入队列文件（每项 id/state），
    # runner 每轮在文件锁内重读队列认领下一个 pending 项，逐个执行不并发；
    # 已有 runner 存活时只追加不新起进程。queueCancel 只能取消 pending 项。
    param([string]$RootDir, [string]$MainScript, [string]$Kind, $Tasks)
    $taskList = @($Tasks)
    if ($taskList.Count -eq 0) {
        return @{ ok = $false; implemented = $true; message = "没有要加入队列的任务" }
    }
    $paths = Get-LabWebTaskPaths -RootDir $RootDir
    $outcome = Invoke-LabQueueLocked -Paths $paths -Action {
        $queue = Read-LabQueueFile -Paths $paths
        $statusObj = $null
        if (Test-Path -LiteralPath $paths.Status -PathType Leaf) {
            try {
                $statusObj = [System.IO.File]::ReadAllText($paths.Status, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            } catch {}
        }
        $runnerAlive = $false
        if ($statusObj -and [string]$statusObj.state -eq "running" -and [int]$statusObj.pid -gt 0) {
            try {
                $proc = Get-Process -Id ([int]$statusObj.pid) -ErrorAction Stop
                $runnerAlive = ([string]$proc.ProcessName -match 'powershell')
            } catch {}
        }
        $hasActive = $false
        if ($queue) {
            $hasActive = (@($queue.tasks | Where-Object { $_.state -in @("pending", "running") }).Count -gt 0)
        }
        $fresh = $false
        if (-not $queue -or (-not $hasActive -and -not $runnerAlive)) {
            $queue = @{
                kind = $Kind; mainScript = $MainScript
                statusPath = $paths.Status; logPath = $paths.Log
                tasks = (New-Object System.Collections.ArrayList)
            }
            $fresh = $true
            try {
                [System.IO.File]::WriteAllText($paths.Log, "", (New-Object System.Text.UTF8Encoding($false)))
            } catch {}
        } else {
            if (-not $runnerAlive) {
                # runner 已死但队列有残留：running 项标记 failed，pending 项保留待新 runner 执行。
                foreach ($task in @($queue.tasks)) {
                    if ($task.state -eq "running") { $task.state = "failed" }
                }
            }
            $queue.kind = $Kind
            $queue.mainScript = $MainScript
            $queue.statusPath = $paths.Status
            $queue.logPath = $paths.Log
        }
        $addedIds = @()
        foreach ($task in $taskList) {
            $id = [guid]::NewGuid().ToString("N").Substring(0, 12)
            $addedIds += $id
            [void]$queue.tasks.Add(@{
                id = $id; label = [string]$task.label; kind = $Kind
                args = @($task.args | ForEach-Object { [string]$_ })
                state = "pending"; created = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
            })
        }
        Write-LabQueueFile -Paths $paths -Queue $queue
        if ($runnerAlive) {
            return @{
                appended = $true; fresh = $fresh; addedIds = $addedIds
                total = $queue.tasks.Count; queue = @(Get-LabQueueSnapshot -Queue $queue)
                pid = [int]$statusObj.pid
            }
        }
        $runner = @'
param([string]$QueuePath)
$ErrorActionPreference = "Continue"
$queueDir = Split-Path -Parent $QueuePath
$lockPath = Join-Path $queueDir "web-task-queue.lock"
function Invoke-QueueLocked {
    param([scriptblock]$Action)
    $stream = $null
    for ($i = 0; $i -lt 100; $i++) {
        try {
            $stream = New-Object System.IO.FileStream($lockPath,
                [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite,
                [System.IO.FileShare]::None)
            break
        } catch { Start-Sleep -Milliseconds 100 }
    }
    if (-not $stream) { throw "queue lock timeout" }
    try { return (& $Action) } finally { try { $stream.Dispose() } catch {} }
}
function Read-Queue {
    return ([System.IO.File]::ReadAllText($QueuePath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
}
function Write-Queue {
    param($Queue)
    $tmp = $QueuePath + ".tmp" + $PID
    [System.IO.File]::WriteAllText($tmp, ($Queue | ConvertTo-Json -Depth 6),
        (New-Object System.Text.UTF8Encoding($true)))
    Move-Item -LiteralPath $tmp -Destination $QueuePath -Force
}
function Write-TaskStatus {
    param($Queue, [string]$State, [string]$Current, [string]$Kind, [string]$Message)
    $tasks = @($Queue.tasks)
    $terminal = @($tasks | Where-Object { $_.state -in @("done", "failed", "cancelled") }).Count
    $pct = 0
    if ($tasks.Count -gt 0) { $pct = [int][math]::Round(100.0 * $terminal / $tasks.Count) }
    if ($State -eq "completed") { $pct = 100 }
    $snapshot = @($tasks | ForEach-Object {
        @{ id = [string]$_.id; label = [string]$_.label; kind = [string]$_.kind; state = [string]$_.state }
    })
    $obj = @{ state = $State; kind = $Kind; current = $Current; index = $terminal
              total = $tasks.Count; percent = $pct; pid = $PID; message = $Message
              queue = $snapshot; updated = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss") }
    [System.IO.File]::WriteAllText([string]$Queue.statusPath, ($obj | ConvertTo-Json -Depth 6),
        (New-Object System.Text.UTF8Encoding($false)))
}
$psExe = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
$failures = 0
$emptyRounds = 0
while ($true) {
    $claimed = Invoke-QueueLocked -Action {
        $q = Read-Queue
        $next = @($q.tasks | Where-Object { $_.state -eq "pending" }) | Select-Object -First 1
        if (-not $next) {
            if ($emptyRounds -ge 1) {
                $finalState = if (@($q.tasks | Where-Object { $_.state -eq "failed" }).Count -gt 0) { "failed" } else { "completed" }
                $finalMsg = if ($finalState -eq "completed") { "全部串行任务完成" } else { "部分任务失败，详见日志" }
                Write-TaskStatus -Queue $q -State $finalState -Current "" -Kind ([string]$q.kind) -Message $finalMsg
            }
            return $null
        }
        $next.state = "running"
        Write-Queue -Queue $q
        $doneCount = @($q.tasks | Where-Object { $_.state -in @("done", "failed", "cancelled") }).Count
        Write-TaskStatus -Queue $q -State "running" -Current ([string]$next.label) -Kind ([string]$next.kind) `
            -Message "串行执行中（已完成 $doneCount/$($q.tasks.Count)）"
        return @{
            id = [string]$next.id; label = [string]$next.label; kind = [string]$next.kind
            args = @($next.args | ForEach-Object { [string]$_ })
            mainScript = [string]$q.mainScript; logPath = [string]$q.logPath
        }
    }
    if (-not $claimed) {
        $emptyRounds++
        if ($emptyRounds -ge 2) { break }
        Start-Sleep -Milliseconds 1500
        continue
    }
    $emptyRounds = 0
    Add-Content -LiteralPath ([string]$claimed.logPath) -Encoding UTF8 -Value ("==== [{0}] {1} ====" -f (Get-Date).ToString("HH:mm:ss"), $claimed.label)
    $outFile = [string]$claimed.logPath + ".out"; $errFile = [string]$claimed.logPath + ".err"
    $argList = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", ('"' + [string]$claimed.mainScript + '"')) + @($claimed.args)
    $exitCode = 0
    try {
        $proc = Start-Process -FilePath $psExe -ArgumentList $argList -Wait -PassThru -NoNewWindow `
            -RedirectStandardOutput $outFile -RedirectStandardError $errFile
        $exitCode = $proc.ExitCode
        foreach ($f in @($outFile, $errFile)) {
            if (Test-Path -LiteralPath $f) {
                Get-Content -LiteralPath $f -Encoding UTF8 -ErrorAction SilentlyContinue |
                    Add-Content -LiteralPath ([string]$claimed.logPath) -Encoding UTF8
                Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue
            }
        }
        if ($exitCode -ne 0) {
            $failures++
            Add-Content -LiteralPath ([string]$claimed.logPath) -Encoding UTF8 -Value ("[退出码 $exitCode] $($claimed.label)")
        }
    } catch {
        $failures++
        $exitCode = 1
        Add-Content -LiteralPath ([string]$claimed.logPath) -Encoding UTF8 -Value ("[启动失败] $($claimed.label)：$($_.Exception.Message)")
    }
    [void](Invoke-QueueLocked -Action {
        $q = Read-Queue
        foreach ($task in @($q.tasks)) {
            if ([string]$task.id -eq [string]$claimed.id -and $task.state -eq "running") {
                $task.state = if ($exitCode -eq 0) { "done" } else { "failed" }
            }
        }
        Write-Queue -Queue $q
        Write-TaskStatus -Queue $q -State "running" -Current "" -Kind ([string]$q.kind) -Message "串行队列执行中"
        return $null
    })
}
'@
        [System.IO.File]::WriteAllText($paths.Runner, $runner, (New-Object System.Text.UTF8Encoding($true)))
        $init = @{ state = "running"; kind = $Kind; current = [string]$taskList[0].label; index = 0
                   total = $queue.tasks.Count; percent = 0; pid = 0; message = "串行队列已启动"
                   queue = @(Get-LabQueueSnapshot -Queue $queue)
                   updated = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss") }
        [System.IO.File]::WriteAllText($paths.Status, ($init | ConvertTo-Json -Depth 6),
            (New-Object System.Text.UTF8Encoding($false)))
        $psExe = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
        $proc = Start-Process -FilePath $psExe -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$($paths.Runner)`"", "-QueuePath", "`"$($paths.Queue)`"") -PassThru -WindowStyle Hidden
        $init.pid = $proc.Id
        [System.IO.File]::WriteAllText($paths.Status, ($init | ConvertTo-Json -Depth 6),
            (New-Object System.Text.UTF8Encoding($false)))
        return @{
            appended = $false; fresh = $fresh; addedIds = $addedIds
            total = $queue.tasks.Count; queue = @(Get-LabQueueSnapshot -Queue $queue)
            pid = $proc.Id
        }
    }
    if ($outcome.appended) {
        return @{ ok = $true; implemented = $true
                  message = "已动态追加到运行中的串行队列（新增 $($taskList.Count) 项，队列共 $($outcome.total) 项，逐个执行不并发）"
                  data = @{ pid = $outcome.pid; total = $outcome.total; appended = $true
                            ids = @($outcome.addedIds); queue = @($outcome.queue) } }
    }
    return @{ ok = $true; implemented = $true
              message = "已加入串行任务队列（共 $($outcome.total) 项，逐个执行不并发），进度见任务胶囊"
              data = @{ pid = $outcome.pid; total = $outcome.total; appended = $false
                        ids = @($outcome.addedIds); queue = @($outcome.queue) } }
}

function Invoke-LabQueueCancel {
    param([string]$RootDir, [string]$Id)
    if ([string]::IsNullOrWhiteSpace($Id)) {
        return @{ ok = $false; implemented = $true; message = "queueCancel 需要 id" }
    }
    $paths = Get-LabWebTaskPaths -RootDir $RootDir
    $outcome = Invoke-LabQueueLocked -Paths $paths -Action {
        $queue = Read-LabQueueFile -Paths $paths
        if (-not $queue) {
            return @{ ok = $false; message = "任务队列不存在"; queue = @() }
        }
        $target = @($queue.tasks | Where-Object { $_.id -eq $Id }) | Select-Object -First 1
        if (-not $target) {
            return @{ ok = $false; message = "队列中没有 id=$Id 的任务"; queue = @(Get-LabQueueSnapshot -Queue $queue) }
        }
        if ($target.state -ne "pending") {
            return @{
                ok = $false
                message = "任务 [$($target.label)] 当前状态 $($target.state)，只能取消 pending 任务"
                queue = @(Get-LabQueueSnapshot -Queue $queue)
            }
        }
        $target.state = "cancelled"
        Write-LabQueueFile -Paths $paths -Queue $queue
        # 同步状态文件里的 queue 快照，避免前端等到下一次状态转换才看到取消。
        try {
            if (Test-Path -LiteralPath $paths.Status -PathType Leaf) {
                $st = [System.IO.File]::ReadAllText($paths.Status, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
                $snapshot = @(Get-LabQueueSnapshot -Queue $queue)
                $st | Add-Member -NotePropertyName "queue" -NotePropertyValue $snapshot -Force
                $st | Add-Member -NotePropertyName "total" -NotePropertyValue $snapshot.Count -Force
                $st | Add-Member -NotePropertyName "updated" -NotePropertyValue (Get-Date).ToString("yyyy-MM-dd HH:mm:ss") -Force
                [System.IO.File]::WriteAllText($paths.Status, ($st | ConvertTo-Json -Depth 6),
                    (New-Object System.Text.UTF8Encoding($false)))
            }
        } catch {}
        return @{
            ok = $true; message = "已取消 pending 任务 [$($target.label)]"
            queue = @(Get-LabQueueSnapshot -Queue $queue)
        }
    }
    return @{ ok = [bool]$outcome.ok; implemented = $true; message = [string]$outcome.message
              data = @{ queue = @($outcome.queue) } }
}

function Get-LabMirrorProbeList {
    param($Config)
    $list = [System.Collections.Generic.List[object]]::new()
    $seen = @{}
    $add = {
        param($Id, $Name, $Url, $Type)
        if (-not $seen.ContainsKey($Id)) { $seen[$Id] = $true; $list.Add(@{ id = $Id; name = $Name; url = $Url; type = $Type }) }
    }
    try {
        foreach ($probe in @($Config.mirrorProbes)) { & $add ([string]$probe.id) ([string]$probe.name) ([string]$probe.url) ([string]$probe.type) }
    } catch {}
    & $add "tuna" "清华大学 TUNA" "https://mirrors.tuna.tsinghua.edu.cn/" "cn_mirror"
    & $add "ustc" "中科大 USTC" "https://mirrors.ustc.edu.cn/" "cn_mirror"
    & $add "aliyun" "阿里云镜像" "https://mirrors.aliyun.com/" "cn_mirror"
    & $add "npmmirror" "阿里云 npmmirror" "https://registry.npmmirror.com/" "cn_mirror"
    & $add "pypi_tuna" "PyPI 清华源" "https://pypi.tuna.tsinghua.edu.cn/simple/" "cn_mirror"
    & $add "gh_proxy_org" "GitHub 代理 gh-proxy.org" "https://gh-proxy.org/" "github_proxy"
    & $add "ghfast" "GitHub 代理 ghfast.top" "https://ghfast.top/" "github_proxy"
    & $add "github_direct" "GitHub 直连" "https://github.com/robots.txt" "direct"
    return @($list)
}

function Invoke-LabMirrorBench {
    param($Config)
    $probes = @(Get-LabMirrorProbeList -Config $Config)
    $pool = [runspacefactory]::CreateRunspacePool(1, [math]::Min(8, $probes.Count))
    $pool.Open()
    $jobs = @()
    $script = {
        param($Probe)
        try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $ok = $false; $code = 0; $err = ""
        try {
            $req = [System.Net.HttpWebRequest]::Create([string]$Probe.url)
            $req.Method = "HEAD"; $req.Timeout = 3500; $req.ReadWriteTimeout = 3500
            $req.AllowAutoRedirect = $true; $req.UserAgent = "LabBoost/5.1"
            $resp = $req.GetResponse(); $code = [int]$resp.StatusCode; $resp.Close()
            $ok = ($code -ge 200 -and $code -lt 400)
        } catch {
            if ($_.Exception.Response) { $code = [int]$_.Exception.Response.StatusCode; $ok = ($code -ge 200 -and $code -lt 400) }
            $err = $_.Exception.Message
        }
        $sw.Stop()
        return @{ id = [string]$Probe.id; name = [string]$Probe.name; url = [string]$Probe.url
                  type = [string]$Probe.type; reachable = [bool]$ok
                  latencyMs = if ($ok) { [int]$sw.ElapsedMilliseconds } else { 9999 }
                  statusCode = $code; error = $err }
    }
    foreach ($probe in $probes) {
        $ps = [powershell]::Create(); $ps.RunspacePool = $pool
        [void]$ps.AddScript($script).AddArgument($probe)
        $jobs += @{ PS = $ps; Handle = $ps.BeginInvoke() }
    }
    $results = @()
    foreach ($job in $jobs) {
        try { $results += @($job.PS.EndInvoke($job.Handle)) } catch {}
        $job.PS.Dispose()
    }
    $pool.Close(); $pool.Dispose()
    $ranked = @($results | Sort-Object @{ Expression = { if ($_.reachable) { 0 } else { 1 } } }, latencyMs)
    $best = @($ranked | Where-Object { $_.reachable }) | Select-Object -First 1
    $benchResult = @{ ok = $true; implemented = $true; results = $ranked
              best = $best; message = if ($best) { "最快可用源：$($best.name)（$($best.latencyMs) ms）" } else { "全部节点不可达，请检查校园网认证" } }
    $script:LabMirrorBenchCache = $benchResult
    $script:LabMirrorBenchCacheAt = Get-Date
    return $benchResult
}

function Invoke-LabMirrorApply {
    param($Body, $Config, [string]$RootDir)
    $id = [string]$Body.id
    $probe = @(Get-LabMirrorProbeList -Config $Config | Where-Object { $_.id -eq $id }) | Select-Object -First 1
    if (-not $probe) { return @{ ok = $false; implemented = $true; message = "未知镜像源：$id" } }
    # preferDomesticMirror 合法值只有 auto/true/false（配置校验器），旧版写
    # force_cn/force_direct 会让下次启动配置校验失败；preferredGitHubProxy
    # 是未知键，同样不能写进 config.json，改存 logs/network-settings.json。
    $prefer = if ($probe.type -eq "direct") { "false" } else { "true" }
    try { $Config.settings.preferDomesticMirror = $prefer } catch {}
    if ($probe.type -eq "github_proxy") {
        try { $Config.settings | Add-Member -NotePropertyName "preferredGitHubProxy" -NotePropertyValue $probe.url -Force } catch {}
        try {
            $settingsPath = Join-Path (Join-Path $RootDir "logs") "network-settings.json"
            $obj = @{}
            if (Test-Path -LiteralPath $settingsPath -PathType Leaf) {
                $parsed = [System.IO.File]::ReadAllText($settingsPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
                foreach ($prop in $parsed.PSObject.Properties) { $obj[$prop.Name] = $prop.Value }
            }
            $obj["preferredGitHubProxy"] = [string]$probe.url
            $dir = Split-Path -Parent $settingsPath
            if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
            [System.IO.File]::WriteAllText($settingsPath, ($obj | ConvertTo-Json -Depth 6),
                (New-Object System.Text.UTF8Encoding($false)))
        } catch {}
    }
    $persisted = $false
    $configPath = Join-Path $RootDir "config.json"
    if (Test-Path -LiteralPath $configPath -PathType Leaf) {
        try {
            $candidate = [System.IO.File]::ReadAllText($configPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            $candidate.settings.preferDomesticMirror = $prefer
            $acceptable = $true
            if (Get-Command "Test-LabConfigObject" -ErrorAction SilentlyContinue) {
                $acceptable = [bool](Test-LabConfigObject -Candidate $candidate).Valid
            }
            if ($acceptable) {
                Copy-Item -LiteralPath $configPath -Destination ($configPath + ".bak") -Force
                [System.IO.File]::WriteAllText($configPath, ($candidate | ConvertTo-Json -Depth 12),
                    (New-Object System.Text.UTF8Encoding($false)))
                $persisted = $true
            }
        } catch {}
    }
    return @{ ok = $true; implemented = $true
              message = "已应用最优源 $($probe.name)：preferDomesticMirror=$prefer" + $(if ($persisted) { "（已写入 config.json，原文件备份 .bak）" } else { "（仅本次运行生效，config.json 未写入）" }) }
}

function Get-LabUsbRoot {
    param([string]$Requested)
    if (-not [string]::IsNullOrWhiteSpace($Requested)) {
        $full = [System.IO.Path]::GetFullPath($Requested)
        if (-not (Test-Path -LiteralPath $full)) { throw "指定路径不存在：$full" }
        return $full
    }
    foreach ($drive in [System.IO.DriveInfo]::GetDrives()) {
        if ($drive.IsReady -and $drive.DriveType -eq [System.IO.DriveType]::Removable) { return $drive.RootDirectory.FullName }
    }
    throw "未检测到 U 盘，请插入后重试或填写 U 盘路径"
}

function Export-LabProfileCapsule {
    param($Body)
    $usb = Get-LabUsbRoot -Requested ([string]$Body.usbPath)
    $dest = Join-Path $usb "LabProfile.zip"
    if ((Test-Path -LiteralPath $dest) -and -not $Body.confirm) {
        return @{ ok = $false; implemented = $true; message = "$dest 已存在，覆盖需要 confirm=true" }
    }
    $stage = Join-Path ([System.IO.Path]::GetTempPath()) ("LabProfile_" + [guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $stage -Force | Out-Null
    $included = [System.Collections.Generic.List[string]]::new()
    try {
        $settings = Join-Path $env:APPDATA "Code\User\settings.json"
        if (Test-Path -LiteralPath $settings -PathType Leaf) {
            New-Item -ItemType Directory -Path (Join-Path $stage "vscode") -Force | Out-Null
            Copy-Item -LiteralPath $settings -Destination (Join-Path $stage "vscode\settings.json")
            $included.Add("VS Code settings.json")
        }
        $extensions = @()
        $code = Get-Command "code.cmd" -ErrorAction SilentlyContinue
        if (-not $code) { $code = Get-Command "code" -ErrorAction SilentlyContinue }
        if ($code) { try { $extensions = @(& $code.Source --list-extensions 2>$null) } catch {} }
        if ($extensions.Count -eq 0) {
            $extDir = Join-Path $env:USERPROFILE ".vscode\extensions"
            if (Test-Path -LiteralPath $extDir) {
                $extensions = @(Get-ChildItem -LiteralPath $extDir -Directory -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
            }
        }
        New-Item -ItemType Directory -Path (Join-Path $stage "vscode") -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $stage "vscode\extensions.txt"), ($extensions -join "`r`n"),
            (New-Object System.Text.UTF8Encoding($false)))
        $included.Add("VS Code 扩展清单（$($extensions.Count) 项）")
        $gitLines = [System.Collections.Generic.List[string]]::new()
        $git = Get-Command "git.exe" -ErrorAction SilentlyContinue
        if ($git) {
            foreach ($line in @(& $git.Source config --global --list 2>$null)) {
                if ($line -match '(?i)token|password|credential|secret|auth') { continue }
                if ($line -match '^(user\.name|user\.email|core\.editor|core\.autocrlf|init\.defaultbranch|pull\.rebase)=') { $gitLines.Add($line) }
            }
        }
        [System.IO.File]::WriteAllText((Join-Path $stage "git-config.txt"), ($gitLines -join "`r`n"),
            (New-Object System.Text.UTF8Encoding($false)))
        $included.Add("Git 非敏感配置（$($gitLines.Count) 项，已过滤凭据/密钥）")
        foreach ($tplRoot in @((Join-Path ([Environment]::GetFolderPath("Desktop")) "AlgoTemplates"),
                               (Join-Path $env:USERPROFILE "LabTemplates"))) {
            if (Test-Path -LiteralPath $tplRoot) {
                $tplDest = Join-Path $stage ("templates\" + (Split-Path -Leaf $tplRoot))
                New-Item -ItemType Directory -Path $tplDest -Force | Out-Null
                Get-ChildItem -LiteralPath $tplRoot -File -ErrorAction SilentlyContinue |
                    Where-Object { $_.Length -lt 5MB } | ForEach-Object {
                        Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $tplDest $_.Name) -Force
                    }
                $included.Add("代码模板：$(Split-Path -Leaf $tplRoot)")
            }
        }
        $manifest = @{ created = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss"); included = @($included)
                       note = "不包含任何密钥/Token/凭据" }
        [System.IO.File]::WriteAllText((Join-Path $stage "manifest.json"), ($manifest | ConvertTo-Json -Depth 4),
            (New-Object System.Text.UTF8Encoding($false)))
        if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Force }
        Compress-Archive -Path (Join-Path $stage "*") -DestinationPath $dest -CompressionLevel Optimal
        return @{ ok = $true; implemented = $true; message = "配置胶囊已导出：$dest（$($included -join "；")）"; data = @{ zip = $dest } }
    } finally {
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Import-LabProfileCapsule {
    param($Body)
    $usb = Get-LabUsbRoot -Requested ([string]$Body.usbPath)
    $zip = Join-Path $usb "LabProfile.zip"
    if (-not (Test-Path -LiteralPath $zip -PathType Leaf)) {
        return @{ ok = $false; implemented = $true; message = "未找到 $zip" }
    }
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
    $archive = [System.IO.Compression.ZipFile]::OpenRead($zip)
    try {
        foreach ($entry in $archive.Entries) {
            if ($entry.FullName -match '(^|/)\.\.(/|$)' -or [System.IO.Path]::IsPathRooted($entry.FullName)) {
                return @{ ok = $false; implemented = $true; message = "胶囊含不安全路径条目，拒绝导入：$($entry.FullName)" }
            }
        }
    } finally { $archive.Dispose() }
    $stage = Join-Path ([System.IO.Path]::GetTempPath()) ("LabProfileIn_" + [guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $stage -Force | Out-Null
    $done = [System.Collections.Generic.List[string]]::new()
    try {
        Expand-Archive -LiteralPath $zip -DestinationPath $stage -Force
        $settingsSrc = Join-Path $stage "vscode\settings.json"
        if (Test-Path -LiteralPath $settingsSrc -PathType Leaf) {
            $settingsDst = Join-Path $env:APPDATA "Code\User\settings.json"
            New-Item -ItemType Directory -Path (Split-Path -Parent $settingsDst) -Force | Out-Null
            if (Test-Path -LiteralPath $settingsDst) {
                Copy-Item -LiteralPath $settingsDst -Destination ($settingsDst + ".bak-" + (Get-Date).ToString("yyyyMMddHHmmss")) -Force
            }
            Copy-Item -LiteralPath $settingsSrc -Destination $settingsDst -Force
            $done.Add("VS Code settings.json（原文件已备份）")
        }
        $gitFile = Join-Path $stage "git-config.txt"
        $git = Get-Command "git.exe" -ErrorAction SilentlyContinue
        if ($git -and (Test-Path -LiteralPath $gitFile -PathType Leaf)) {
            foreach ($line in @(Get-Content -LiteralPath $gitFile -Encoding UTF8)) {
                if ($line -match '(?i)token|password|credential|secret|auth') { continue }
                if ($line -match '^(user\.name|user\.email|core\.editor|core\.autocrlf|init\.defaultbranch|pull\.rebase)=(.+)$') {
                    & $git.Source config --global $Matches[1] $Matches[2] 2>$null
                }
            }
            $done.Add("Git 非敏感配置")
        }
        $tplRoot = Join-Path $stage "templates"
        if (Test-Path -LiteralPath $tplRoot) {
            foreach ($dir in @(Get-ChildItem -LiteralPath $tplRoot -Directory -ErrorAction SilentlyContinue)) {
                $dst = Join-Path ([Environment]::GetFolderPath("Desktop")) $dir.Name
                New-Item -ItemType Directory -Path $dst -Force | Out-Null
                Get-ChildItem -LiteralPath $dir.FullName -File -ErrorAction SilentlyContinue | ForEach-Object {
                    $target = Join-Path $dst $_.Name
                    if (-not (Test-Path -LiteralPath $target)) { Copy-Item -LiteralPath $_.FullName -Destination $target }
                }
            }
            $done.Add("代码模板（不覆盖已有文件）")
        }
        $extFile = Join-Path $stage "vscode\extensions.txt"
        if (Test-Path -LiteralPath $extFile -PathType Leaf) {
            $exts = @(Get-Content -LiteralPath $extFile -Encoding UTF8 | Where-Object { $_ -match '^[A-Za-z0-9][A-Za-z0-9._-]*$' })
            $code = Get-Command "code.cmd" -ErrorAction SilentlyContinue
            if (-not $code) { $code = Get-Command "code" -ErrorAction SilentlyContinue }
            if ($code -and $exts.Count -gt 0) {
                foreach ($ext in $exts) { & $code.Source --install-extension $ext 2>$null | Out-Null }
                $done.Add("VS Code 扩展安装尝试 $($exts.Count) 项（结果以 VS Code 为准）")
            } else {
                $done.Add("扩展清单 $($exts.Count) 项（未找到 code 命令，未自动安装）")
            }
        }
        return @{ ok = $true; implemented = $true; message = "配置胶囊已导入：$($done -join "；")" }
    } finally {
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Get-LabDownloadStatusForWeb {
    param([string]$RootDir)
    $download = @{
        state = "idle"; source = ""; rateBps = [int64]0; retries = 0
        resume = $false; verified = $false; message = ""
    }
    $fromFile = $null
    try {
        $path = Join-Path (Join-Path $RootDir "logs") "download-status.json"
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            $fromFile = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        }
    } catch {}
    $src = $fromFile
    if (-not $src -and $script:LabDownloadState) {
        $src = [PSCustomObject]$script:LabDownloadState
    }
    if ($src) {
        if ($src.state) { $download.state = [string]$src.state }
        if ($null -ne $src.source) { $download.source = [string]$src.source }
        try { $download.rateBps = [int64]$src.rateBps } catch {}
        try { $download.retries = [int]$src.retries } catch {}
        $download.resume = [bool]$src.resume
        $download.verified = [bool]$src.verified
        if ($null -ne $src.message) { $download.message = [string]$src.message }
    }
    return $download
}

function Get-LabCircuitForWeb {
    param([string]$RootDir, [string]$Url)
    $hostName = ""
    try { $hostName = ([System.Uri]$Url).Host.ToLowerInvariant() } catch {}
    if (-not $hostName) { return "closed" }
    # 下载子进程把熔断表写到 logs/download-circuit.json，Web 进程合并读取。
    try {
        $path = Join-Path (Join-Path $RootDir "logs") "download-circuit.json"
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            $table = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            $entry = $table.PSObject.Properties[$hostName]
            if ($entry -and $entry.Value.circuit) { return [string]$entry.Value.circuit }
        }
    } catch {}
    if (Get-Command "Get-LabDownloadCircuit" -ErrorAction SilentlyContinue) {
        try { return [string](Get-LabDownloadCircuit -Url $Url).circuit } catch {}
    }
    return "closed"
}

function Get-LabRegistryProxyInfo {
    # Fast path for /api/network: registry + env only, no TCP port scan.
    # alive/dead stay $false = unknown until a real probe runs elsewhere.
    param($Config, [string]$RootDir)
    $mode = "auto"
    try {
        if (Get-Command "Get-LabProxyMode" -ErrorAction SilentlyContinue) {
            $mode = [string](Get-LabProxyMode -Config $Config -RootDir $RootDir)
        }
    } catch {}
    $proxies = @()
    $seen = @{}
    foreach ($name in @("HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy", "ALL_PROXY", "all_proxy")) {
        $value = [System.Environment]::GetEnvironmentVariable($name, "Process")
        if ([string]::IsNullOrWhiteSpace([string]$value)) { continue }
        $url = ([string]$value).Trim()
        if ($url -notmatch '^[a-zA-Z][a-zA-Z0-9+.-]*://') { $url = "http://$url" }
        if ($seen.ContainsKey($url.ToLowerInvariant())) { continue }
        $seen[$url.ToLowerInvariant()] = $true
        $proxies += @{ url = $url; source = "环境变量 $name"; alive = $false; dead = $false; probed = $false }
    }
    try {
        $reg = Get-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings" -ErrorAction SilentlyContinue
        if ($reg -and $reg.ProxyEnable -eq 1 -and -not [string]::IsNullOrWhiteSpace([string]$reg.ProxyServer)) {
            $server = ([string]$reg.ProxyServer).Trim()
            $selected = $server
            if ($server -match '(?:^|;)\s*https=([^;]+)') { $selected = $Matches[1].Trim() }
            elseif ($server -match '(?:^|;)\s*http=([^;]+)') { $selected = $Matches[1].Trim() }
            elseif ($server -match '(?:^|;)\s*socks=([^;]+)') { $selected = "socks5://" + $Matches[1].Trim() }
            elseif ($server.Contains("=")) { $selected = (($server -split ";")[0] -split "=", 2)[1].Trim() }
            if ($selected -notmatch '^[a-zA-Z][a-zA-Z0-9+.-]*://') { $selected = "http://$selected" }
            if (-not $seen.ContainsKey($selected.ToLowerInvariant())) {
                $proxies += @{ url = $selected; source = "Windows 系统代理"; alive = $false; dead = $false; probed = $false }
            }
        }
        if ($reg -and -not [string]::IsNullOrWhiteSpace([string]$reg.AutoConfigURL)) {
            $proxies += @{ url = [string]$reg.AutoConfigURL; source = "PAC 自动代理"; alive = $false; dead = $false; probed = $false }
        }
    } catch {}
    return @{ mode = $mode; proxies = $proxies }
}

function Get-LabNetworkInfo {
    param($Config, [string]$RootDir)
    # v5.2.1: never bench synchronously here. No cache -> pending list
    # immediately; latency fills in after user clicks bench (POST
    # /api/mirrors/bench updates the cache). Proxy info is registry-only.
    $proxyInfo = Get-LabRegistryProxyInfo -Config $Config -RootDir $RootDir
    $bench = $null
    if ($script:LabMirrorBenchCache -and $script:LabMirrorBenchCacheAt -and
        ((Get-Date) - $script:LabMirrorBenchCacheAt).TotalSeconds -lt 120) {
        $bench = $script:LabMirrorBenchCache
    }
    if ($bench) {
        $mirrors = @($bench.results | ForEach-Object {
            @{ id = [string]$_.id; name = [string]$_.name; url = [string]$_.url
               latencyMs = [int]$_.latencyMs; reachable = [bool]$_.reachable; pending = $false
               circuit = (Get-LabCircuitForWeb -RootDir $RootDir -Url ([string]$_.url)) }
        })
    } else {
        $mirrors = @(Get-LabMirrorProbeList -Config $Config | ForEach-Object {
            @{ id = [string]$_.id; name = [string]$_.name; url = [string]$_.url
               latencyMs = -1; reachable = $false; pending = $true; state = "pending"; note = "待测速"
               circuit = (Get-LabCircuitForWeb -RootDir $RootDir -Url ([string]$_.url)) }
        })
    }
    return @{
        ok = $true; proxyMode = [string]$proxyInfo.mode; proxies = @($proxyInfo.proxies)
        mirrors = $mirrors; benchCached = [bool]$bench
        download = (Get-LabDownloadStatusForWeb -RootDir $RootDir)
    }
}

function Invoke-LabToolVersionProbe {
    param([string[]]$Candidates, [string[]]$VersionArgs)
    foreach ($candidate in $Candidates) {
        $exe = $null
        if ($candidate -match '^[A-Za-z]:\\' -and (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            $exe = $candidate
        } else {
            $cmd = Get-Command $candidate -ErrorAction SilentlyContinue
            if ($cmd) { $exe = $cmd.Source }
        }
        if (-not $exe) { continue }
        $outFile = Join-Path ([System.IO.Path]::GetTempPath()) ("labver_" + [guid]::NewGuid().ToString("N") + ".out")
        $errFile = $outFile + ".err"
        try {
            if ($exe -match '\.(cmd|bat)$') {
                $quoted = '"' + $exe + '" ' + ($VersionArgs -join " ")
                $proc = Start-Process -FilePath (Join-Path $env:SystemRoot "System32\cmd.exe") `
                    -ArgumentList @("/c", $quoted) -PassThru -WindowStyle Hidden `
                    -RedirectStandardOutput $outFile -RedirectStandardError $errFile
            } else {
                $proc = Start-Process -FilePath $exe -ArgumentList $VersionArgs -PassThru -WindowStyle Hidden `
                    -RedirectStandardOutput $outFile -RedirectStandardError $errFile
            }
            if (-not $proc.WaitForExit(2500)) {
                try { $proc.Kill() } catch {}
                return @{ installed = $true; version = ""; note = "版本探测超时（2.5 秒），已终止探测进程" }
            }
            $lines = @()
            foreach ($f in @($outFile, $errFile)) {
                if (Test-Path -LiteralPath $f) {
                    $lines += @(Get-Content -LiteralPath $f -Encoding UTF8 -ErrorAction SilentlyContinue)
                }
            }
            $version = ""
            foreach ($line in $lines) {
                $trimmed = ([string]$line).Trim()
                if ($trimmed) { $version = $trimmed; break }
            }
            if ($version.Length -gt 90) { $version = $version.Substring(0, 90) }
            return @{ installed = $true; version = $version; note = "" }
        } catch {
            return @{ installed = $true; version = ""; note = "版本探测失败：$($_.Exception.Message)" }
        } finally {
            Remove-Item -LiteralPath $outFile -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $errFile -Force -ErrorAction SilentlyContinue
        }
    }
    return @{ installed = $false; version = ""; note = "" }
}

function Get-LabEnvInfo {
    if ($script:LabEnvCache -and $script:LabEnvCacheAt -and
        ((Get-Date) - $script:LabEnvCacheAt).TotalSeconds -lt 60) {
        return $script:LabEnvCache
    }
    $vscodePaths = @("code.cmd", "code.exe",
        (Join-Path $env:LOCALAPPDATA "Programs\Microsoft VS Code\bin\code.cmd"),
        (Join-Path $env:ProgramFiles "Microsoft VS Code\bin\code.cmd"))
    $defs = @(
        @{ id = "git"; name = "Git"; candidates = @("git.exe"); args = @("--version") },
        @{ id = "python"; name = "Python"; candidates = @("python.exe", "python3.exe", "py.exe"); args = @("--version") },
        @{ id = "node"; name = "Node.js"; candidates = @("node.exe"); args = @("--version") },
        @{ id = "java"; name = "Java"; candidates = @("java.exe"); args = @("-version") },
        @{ id = "gcc"; name = "GCC"; candidates = @("gcc.exe"); args = @("--version") },
        @{ id = "vscode"; name = "VS Code"; candidates = $vscodePaths; args = @("--version") }
    )
    $tools = @()
    foreach ($def in $defs) {
        $probe = Invoke-LabToolVersionProbe -Candidates $def.candidates -VersionArgs $def.args
        $tools += @{
            id = $def.id; name = $def.name
            installed = [bool]$probe.installed; version = [string]$probe.version
        }
    }
    $result = @{ ok = $true; tools = $tools }
    $script:LabEnvCache = $result
    $script:LabEnvCacheAt = Get-Date
    return $result
}

function Get-LabBuiltinScenarios {
    # changes 与 actions 一一对应，apply 实际执行的正是 actions 里的 CLI 参数。
    return @(
        @{
            id = "fast"; name = "极速课前"
            desc = "上课前快速就绪：换国内镜像、预下载软件包到缓存、安全优化只检查"
            changes = @(
                "镜像全家桶换源（pip/npm/GitHub/Go/Rust/Maven/Conda/HF，winget 明确跳过）",
                "预下载软件与运行库安装包到本地缓存（只下载校验，不安装）",
                "安全优化只检查（不卸载 Appx、不改服务、不清垃圾）"
            )
            actions = @(
                @{ label = "极速课前：镜像全家桶换源"; args = @("-SwapMirrors") },
                @{ label = "极速课前：预下载软件包到缓存"; args = @("-DownloadOnly") },
                @{ label = "极速课前：安全优化只检查"; args = @("-SafeOptimize") }
            )
        },
        @{
            id = "fullstack"; name = "全栈开发"
            desc = "前端 + 后端开发环境：镜像换源后依次部署 Python、Web、Java 课程预设"
            changes = @(
                "镜像全家桶换源（pip/npm/GitHub/Go/Rust/Maven/Conda/HF，winget 明确跳过）",
                "Python 课程预设（uv + 清华 PyPI 镜像）",
                "Web 前端课程预设（Node.js LTS + npmmirror）",
                "Java 课程预设（OpenJDK 21 + Maven + 阿里云仓库）"
            )
            actions = @(
                @{ label = "全栈开发：镜像全家桶换源"; args = @("-SwapMirrors") },
                @{ label = "全栈开发：Python 课程预设"; args = @("-CoursePreset", "python", "-Yes") },
                @{ label = "全栈开发：Web 前端课程预设"; args = @("-CoursePreset", "web", "-Yes") },
                @{ label = "全栈开发：Java 课程预设"; args = @("-CoursePreset", "java", "-Yes") }
            )
        },
        @{
            id = "pure"; name = "纯净清理"
            desc = "清理流氓软件与垃圾文件（备份闸门保护，不动作业文件）"
            changes = @(
                "流氓软件清理（仅 HIGH 项自动处理，运行前备份失败则跳过）",
                "垃圾文件清理（临时文件等，确认后执行）"
            )
            actions = @(
                @{ label = "纯净清理：流氓软件清理"; args = @("-PurgeBloatware", "-Yes") },
                @{ label = "纯净清理：垃圾文件清理"; args = @("-JunkCleanup", "-Yes") }
            )
        }
    )
}

function Test-LabScenarioPreset {
    # .labpreset.json schema 白名单校验：只允许预置 CLI 开关与课程名，
    # 拒绝任意命令/参数注入（-SelfDestruct/-ConfirmHighRisk 等不在白名单）。
    param($Preset)
    $errors = [System.Collections.Generic.List[string]]::new()
    if (-not $Preset) { $errors.Add("preset 为空"); return @{ valid = $false; errors = @($errors); scenario = $null } }
    if ([string]$Preset.schema -ne "labboost.labpreset/1") {
        $errors.Add("schema 必须是 labboost.labpreset/1")
    }
    $id = [string]$Preset.id
    if ($id -notmatch '^[a-z0-9][a-z0-9_-]{0,31}$') { $errors.Add("id 必须是 1-32 位小写字母/数字/下划线/连字符") }
    $name = [string]$Preset.name
    if ([string]::IsNullOrWhiteSpace($name) -or $name.Length -gt 60) { $errors.Add("name 必填且不超过 60 字") }
    $desc = [string]$Preset.desc
    if ($desc.Length -gt 200) { $errors.Add("desc 不超过 200 字") }
    $changes = @()
    foreach ($change in @($Preset.changes | Where-Object { $null -ne $_ })) {
        $text = [string]$change
        if ($text.Length -gt 200) { $errors.Add("changes 单项不超过 200 字") }
        $changes += $text
    }
    if ($changes.Count -gt 20) { $errors.Add("changes 不超过 20 项") }
    $allowedSwitches = @("-Auto", "-Yes", "-SwapMirrors", "-DownloadOnly", "-SafeOptimize",
        "-JunkCleanup", "-PurgeBloatware", "-CheckSources", "-PreflightOnly", "-Audit",
        "-CheckCache", "-SystemRepair", "-RestoreNetwork", "-IncludeMedium",
        "-EnvironmentClean", "-CoursePreset")
    $allowedCourses = @("cpp", "java", "python", "web", "algo")
    $actions = @()
    $rawActions = @($Preset.actions)
    if ($rawActions.Count -lt 1 -or $rawActions.Count -gt 12) {
        $errors.Add("actions 必须是 1-12 项")
    }
    foreach ($raw in $rawActions) {
        if ([string]$raw.type -ne "cli") {
            $errors.Add("action.type 只允许 cli，收到：$([string]$raw.type)")
            continue
        }
        $label = [string]$raw.label
        if ([string]::IsNullOrWhiteSpace($label) -or $label.Length -gt 80) {
            $errors.Add("action.label 必填且不超过 80 字")
        }
        $args = @($raw.args | ForEach-Object { [string]$_ })
        if ($args.Count -lt 1 -or $args.Count -gt 6) {
            $errors.Add("action.args 必须是 1-6 项：$label")
            continue
        }
        for ($i = 0; $i -lt $args.Count; $i++) {
            $arg = $args[$i]
            if ($arg -eq "-CoursePreset") {
                if ($i + 1 -ge $args.Count -or $args[$i + 1] -notin $allowedCourses) {
                    $errors.Add("-CoursePreset 后必须是 cpp/java/python/web/algo 之一：$label")
                } else {
                    $i++
                }
            } elseif ($arg -notin $allowedSwitches) {
                $errors.Add("不允许的参数（白名单外）：$arg")
            }
        }
        $actions += @{ label = $label; args = $args }
    }
    if ($errors.Count -gt 0) {
        return @{ valid = $false; errors = @($errors); scenario = $null }
    }
    if ($changes.Count -eq 0) {
        $changes = @($actions | ForEach-Object { "$($_.label)（$($_.args -join ' ')）" })
    }
    return @{
        valid = $true; errors = @()
        scenario = @{
            id = $id; name = $name; desc = $desc
            changes = $changes; actions = $actions; imported = $true
        }
    }
}

function Get-LabImportedScenarios {
    param([string]$RootDir)
    $result = @()
    try {
        $dir = Join-Path (Join-Path $RootDir "logs") "scenarios"
        if (Test-Path -LiteralPath $dir) {
            foreach ($file in @(Get-ChildItem -LiteralPath $dir -Filter "*.labpreset.json" -File -ErrorAction SilentlyContinue)) {
                try {
                    $preset = [System.IO.File]::ReadAllText($file.FullName, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
                    $check = Test-LabScenarioPreset -Preset $preset
                    if ($check.valid) { $result += $check.scenario }
                } catch {}
            }
        }
    } catch {}
    return $result
}

function Get-LabScenarios {
    param([string]$RootDir)
    $all = @(Get-LabBuiltinScenarios)
    $builtinIds = @($all | ForEach-Object { $_.id })
    foreach ($imported in @(Get-LabImportedScenarios -RootDir $RootDir)) {
        if ($imported.id -notin $builtinIds) { $all += $imported }
    }
    return $all
}

function ConvertTo-LabScenarioPreset {
    param($Scenario)
    return [ordered]@{
        schema = "labboost.labpreset/1"
        id = [string]$Scenario.id
        name = [string]$Scenario.name
        desc = [string]$Scenario.desc
        changes = @($Scenario.changes)
        actions = @($Scenario.actions | ForEach-Object {
            [ordered]@{ type = "cli"; label = [string]$_.label; args = @($_.args) }
        })
    }
}

function Invoke-LabScenarioApply {
    param([string]$Id, [string]$RootDir, [string]$MainScriptPath = "")
    $scenario = @(Get-LabScenarios -RootDir $RootDir | Where-Object { $_.id -eq $Id }) | Select-Object -First 1
    if (-not $scenario) {
        return @{ ok = $false; implemented = $true; message = "未知场景：$Id" }
    }
    $mainScript = Join-Path $RootDir "LabBoost.ps1"
    if (-not (Test-Path -LiteralPath $mainScript) -and $MainScriptPath) { $mainScript = $MainScriptPath }
    if (-not (Test-Path -LiteralPath $mainScript)) {
        return @{ ok = $false; implemented = $false; message = "未找到主脚本，无法启动场景子进程" }
    }
    $tasks = @($scenario.actions | ForEach-Object {
        @{ label = [string]$_.label; args = @($_.args) }
    })
    $result = Start-LabQueuedTasks -RootDir $RootDir -MainScript $mainScript `
        -Kind "scenario:$Id" -Tasks $tasks
    if ($result.ok) {
        $result.message = "场景 [$($scenario.name)] 已加入串行队列：$($result.message)"
    }
    return $result
}

function Invoke-LabWebAction {
    param($Body, $Config, [string]$RootDir, [string]$PackageRoot, [string]$CacheDir, [bool]$IsAdmin, [string]$MainScriptPath = "")
    $action = [string]$Body.action
    switch ($action) {
        "arm" {
            if (-not $Body.confirm) { return @{ ok = $false; implemented = $true; message = "一键武装需要 confirm=true 二次确认" } }
            $mainScript = Join-Path $RootDir "LabBoost.ps1"
            if (-not (Test-Path -LiteralPath $mainScript) -and $MainScriptPath) { $mainScript = $MainScriptPath }
            if (-not (Test-Path -LiteralPath $mainScript)) { return @{ ok = $false; implemented = $false; message = "未找到主脚本，无法启动流水线子进程" } }
            return Start-LabQueuedTasks -RootDir $RootDir -MainScript $mainScript -Kind "arm" `
                -Tasks @(@{ label = "一键机房武装"; args = @("-Auto", "-Yes") })
        }
        "course" {
            if (-not $Body.confirm) { return @{ ok = $false; implemented = $true; message = "课程部署需要 confirm=true 二次确认" } }
            $presets = @($Body.presets | ForEach-Object { [string]$_ } | Where-Object { $_ -in @("cpp", "java", "python", "web", "algo") })
            if ($presets.Count -eq 0) { return @{ ok = $false; implemented = $true; message = "未选择有效课程预设" } }
            $mainScript = Join-Path $RootDir "LabBoost.ps1"
            if (-not (Test-Path -LiteralPath $mainScript) -and $MainScriptPath) { $mainScript = $MainScriptPath }
            if (-not (Test-Path -LiteralPath $mainScript)) { return @{ ok = $false; implemented = $false; message = "未找到主脚本，无法启动课程子进程" } }
            $tasks = @($presets | ForEach-Object { @{ label = "课程预设 $_"; args = @("-CoursePreset", $_, "-Yes") } })
            return Start-LabQueuedTasks -RootDir $RootDir -MainScript $mainScript -Kind "course" -Tasks $tasks
        }
        "homework" {
            $zip = Invoke-LabHomeworkPackager -SourceDir ([string]$Body.sourceDir) `
                -StudentId ([string]$Body.studentId) -Name ([string]$Body.name) `
                -Experiment ([string]$Body.experiment) -SyncUsb:([bool]$Body.syncUsb) -NonInteractive
            if ($zip) { return @{ ok = $true; implemented = $true; message = "作业包已生成：$zip"; data = @{ zip = [string]$zip } } }
            return @{ ok = $false; implemented = $true; message = "作业打包失败，原因见日志（目录/学号/姓名必填）" }
        }
        "leaveClean" {
            return Invoke-LabLeaveClean -DryRun:([bool]$Body.dryRun)
        }
        "lanStart" { return Start-LabLanDrop }
        "lanStop" { return Stop-LabLanDrop }
        "killProcess" {
            $targetPid = [int]$Body.pid
            $check = Test-LabProtectedProcess -TargetPid $targetPid -Config $Config
            if ($check.protected) {
                return @{ ok = $false; implemented = $true; message = "PID $targetPid（$($check.name)）受保护：$($check.reason)，拒绝查杀" }
            }
            try {
                Stop-Process -Id $targetPid -Force -ErrorAction Stop
                return @{ ok = $true; implemented = $true; message = "已终止 PID $targetPid（$($check.name)）" }
            } catch {
                return @{ ok = $false; implemented = $true; message = "终止失败：$($_.Exception.Message)" }
            }
        }
        "killPort" {
            $port = [int]$Body.port
            $conns = @(Get-NetTCPConnection -LocalPort $port -ErrorAction SilentlyContinue)
            if ($conns.Count -eq 0) { return @{ ok = $true; implemented = $true; message = "端口 $port 当前空闲" } }
            $killed = @(); $refused = @(); $failed = @()
            foreach ($ownerPid in @($conns | Select-Object -ExpandProperty OwningProcess -Unique)) {
                $check = Test-LabProtectedProcess -TargetPid ([int]$ownerPid) -Config $Config
                if ($check.protected) { $refused += "$ownerPid($($check.name)：$($check.reason))"; continue }
                try { Stop-Process -Id $ownerPid -Force -ErrorAction Stop; $killed += $ownerPid }
                catch { $failed += "$ownerPid($($_.Exception.Message))" }
            }
            $msg = "端口 $port 已终止 PID: $($killed -join ", ")"
            if ($refused.Count) { $msg += "；受保护拒绝强杀: $($refused -join ", ")" }
            if ($failed.Count) { $msg += "；失败: $($failed -join ", ")" }
            return @{ ok = ($failed.Count -eq 0 -and $refused.Count -eq 0); implemented = $true; message = $msg }
        }
        "mirrorApply" { return Invoke-LabMirrorApply -Body $Body -Config $Config -RootDir $RootDir }
        "profileExport" {
            try { return Export-LabProfileCapsule -Body $Body }
            catch { return @{ ok = $false; implemented = $true; message = "胶囊导出失败：$($_.Exception.Message)" } }
        }
        "profileImport" {
            if (-not $Body.confirm) { return @{ ok = $false; implemented = $true; message = "导入胶囊会覆盖 VS Code 设置（自动备份），需要 confirm=true" } }
            try { return Import-LabProfileCapsule -Body $Body }
            catch { return @{ ok = $false; implemented = $true; message = "胶囊导入失败：$($_.Exception.Message)" } }
        }
        "rollback" {
            if (-not $Body.confirm) { return @{ ok = $false; implemented = $true; message = "回滚需要 confirm=true 二次确认" } }
            $backupPath = [string]$Body.backupPath
            $logRoot = [System.IO.Path]::GetFullPath((Join-Path $RootDir "logs"))
            $full = ""
            try { $full = [System.IO.Path]::GetFullPath($backupPath) } catch {}
            if (-not $full -or -not $full.StartsWith($logRoot, [System.StringComparison]::OrdinalIgnoreCase) -or
                (Split-Path -Leaf $full) -notlike "backup_*") {
                return @{ ok = $false; implemented = $true; message = "备份路径不在 app\logs\backup_* 范围内，拒绝回滚" }
            }
            $result = Restore-LabPreRunBackup -RootDir $RootDir -BackupDirectory $full -Confirmed
            $status = if ($result -and $result.Status) { [string]$result.Status } else { "Unknown" }
            return @{ ok = ($status -eq "Success"); implemented = $true
                      message = "回滚结果：$status $(if ($result) { $result.Reason })" }
        }
        "proxyMode" {
            $mode = ([string]$Body.mode).ToLowerInvariant()
            if ($mode -notin @("auto", "direct", "proxy")) {
                return @{ ok = $false; implemented = $true; message = "proxyMode 只能是 auto/direct/proxy，收到：$mode" }
            }
            if (-not (Get-Command "Set-LabProxyMode" -ErrorAction SilentlyContinue)) {
                return @{ ok = $false; implemented = $false; message = "代理模式函数未加载" }
            }
            $result = Set-LabProxyMode -Mode $mode -Config $Config -RootDir $RootDir
            return @{ ok = $true; implemented = $true; message = [string]$result.message
                      data = @{ proxyMode = $mode; persisted = [bool]$result.persisted
                                persistedTo = @($result.persistedTo) } }
        }
        "proxyCleanDead" {
            if (-not (Get-Command "Invoke-LabProxyCleanDead" -ErrorAction SilentlyContinue)) {
                return @{ ok = $false; implemented = $false; message = "死代理清理函数未加载" }
            }
            $result = Invoke-LabProxyCleanDead -Confirm:([bool]$Body.confirm) -RootDir $RootDir
            return @{ ok = [bool]$result.ok; implemented = $true; message = [string]$result.message
                      data = @{ cleaned = [bool]$result.cleaned; backupPath = [string]$result.backupPath } }
        }
        "mirrorSuiteApply" {
            if (-not $Body.confirm) { return @{ ok = $false; implemented = $true; message = "镜像全家桶换源需要 confirm=true 二次确认" } }
            if (-not (Get-Command "Invoke-LabMirrorSuite" -ErrorAction SilentlyContinue)) {
                return @{ ok = $false; implemented = $false; message = "镜像全家桶函数未加载" }
            }
            $result = Invoke-LabMirrorSuite -Mode Apply -Config $Config -RootDir $RootDir
            return @{ ok = ($result.Status -eq "Success"); implemented = $true
                      message = [string]$result.Reason
                      data = @{ status = [string]$result.Status; items = @($result.Items) } }
        }
        "mirrorSuiteRestore" {
            if (-not $Body.confirm) { return @{ ok = $false; implemented = $true; message = "镜像全家桶还原需要 confirm=true 二次确认" } }
            if (-not (Get-Command "Invoke-LabMirrorSuite" -ErrorAction SilentlyContinue)) {
                return @{ ok = $false; implemented = $false; message = "镜像全家桶函数未加载" }
            }
            $result = Invoke-LabMirrorSuite -Mode Restore -Config $Config -RootDir $RootDir
            return @{ ok = ($result.Status -eq "Success"); implemented = $true
                      message = [string]$result.Reason
                      data = @{ status = [string]$result.Status; items = @($result.Items) } }
        }
        "queueCancel" {
            return Invoke-LabQueueCancel -RootDir $RootDir -Id ([string]$Body.id)
        }
        "scenarioApply" {
            if (-not $Body.confirm) { return @{ ok = $false; implemented = $true; message = "场景应用需要 confirm=true 二次确认" } }
            return Invoke-LabScenarioApply -Id ([string]$Body.id) -RootDir $RootDir -MainScriptPath $MainScriptPath
        }
        "scenarioExport" {
            $scenario = @(Get-LabScenarios -RootDir $RootDir | Where-Object { $_.id -eq [string]$Body.id }) | Select-Object -First 1
            if (-not $scenario) {
                return @{ ok = $false; implemented = $true; message = "未知场景：$([string]$Body.id)" }
            }
            return @{ ok = $true; implemented = $true
                      message = "场景 [$($scenario.name)] 已导出为 .labpreset.json"
                      data = @{ preset = (ConvertTo-LabScenarioPreset -Scenario $scenario)
                                filename = "$($scenario.id).labpreset.json" } }
        }
        "scenarioImport" {
            if (-not $Body.confirm) { return @{ ok = $false; implemented = $true; message = "场景导入需要 confirm=true 二次确认" } }
            $presetInput = $Body.preset
            if ($presetInput -is [string]) {
                try { $presetInput = $presetInput | ConvertFrom-Json -ErrorAction Stop } catch {}
            }
            $check = Test-LabScenarioPreset -Preset $presetInput
            if (-not $check.valid) {
                return @{ ok = $false; implemented = $true
                          message = "preset 校验失败（schema 白名单）：$($check.errors -join '；')" }
            }
            $scenario = $check.scenario
            if ($scenario.id -in @("fast", "fullstack", "pure")) {
                return @{ ok = $false; implemented = $true; message = "导入场景 id 不能与内置场景重名：$($scenario.id)" }
            }
            try {
                $dir = Join-Path (Join-Path $RootDir "logs") "scenarios"
                if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
                $path = Join-Path $dir "$($scenario.id).labpreset.json"
                $presetObj = ConvertTo-LabScenarioPreset -Scenario $scenario
                [System.IO.File]::WriteAllText($path, ($presetObj | ConvertTo-Json -Depth 8),
                    (New-Object System.Text.UTF8Encoding($false)))
            } catch {
                return @{ ok = $false; implemented = $true; message = "导入场景保存失败：$($_.Exception.Message)" }
            }
            return @{ ok = $true; implemented = $true
                      message = "场景 [$($scenario.name)] 已导入保存，可通过 scenarioApply 应用"
                      data = @{ id = [string]$scenario.id; name = [string]$scenario.name
                                changes = @($scenario.changes) } }
        }
        default {
            return @{ ok = $false; implemented = $false; message = "未实现的 action：$action" }
        }
    }
}

function Start-LabWebUI {
    param(
        [Parameter(Mandatory = $true)]$Config,
        [Parameter(Mandatory = $true)][string]$RootDir,
        [string]$PackageRoot = "",
        [string]$CacheDir = "",
        [bool]$IsAdmin = $false,
        [string]$MainScriptPath = ""
    )
    $indexPath = Join-Path $RootDir "web\index.html"
    $htmlBytes = $null
    if (Test-Path -LiteralPath $indexPath -PathType Leaf) {
        $htmlBytes = [System.IO.File]::ReadAllBytes($indexPath)
    } elseif ($script:LabWebHtmlBase64) {
        $htmlBytes = [Convert]::FromBase64String($script:LabWebHtmlBase64)
    } else {
        Write-LabLog "未找到 Web 控制台页面：$indexPath" "ERROR"
        return $false
    }
    Initialize-LabWebMetricsCache
    $port = Get-LabWebFreePort
    $token = New-LabWebToken
    $listener = New-Object System.Net.HttpListener
    $prefix = "http://127.0.0.1:$port/"
    $listener.Prefixes.Add($prefix)
    try {
        $listener.Start()
    } catch {
        Write-LabLog "Web 控制台启动失败（$prefix）：$($_.Exception.Message)" "ERROR"
        return $false
    }
    $script:LabWebState = @{ Port = $port; Token = $token; Url = "${prefix}?token=$token" }
    Write-Host ""
    Write-Host "  LabBoost v5.2.1 本地 Web 控制台已启动（仅 127.0.0.1，Token 鉴权）" -ForegroundColor Green
    Write-Host "  地址: $($script:LabWebState.Url)" -ForegroundColor Cyan
    Write-Host "  关闭此窗口或按 Ctrl+C 停止；命令行 TUI 请用 -Cli。" -ForegroundColor Gray
    try { Start-Process $script:LabWebState.Url } catch {
        Write-Host "  浏览器自动打开失败，请手动复制上方地址。" -ForegroundColor Yellow
    }
    try {
        while ($listener.IsListening) {
            $context = $listener.GetContext()
            try {
                $path = $context.Request.Url.AbsolutePath
                $method = $context.Request.HttpMethod
                if ($path -eq "/" -and $method -eq "GET") {
                    if (-not (Test-LabWebToken -Context $context -Expected $token)) {
                        Send-LabWebBytes -Context $context -StatusCode 403 -ContentType "text/plain; charset=utf-8" `
                            -Bytes ([System.Text.Encoding]::UTF8.GetBytes("Forbidden: token required. 请从启动窗口的完整地址打开。"))
                        continue
                    }
                    Send-LabWebBytes -Context $context -StatusCode 200 -ContentType "text/html; charset=utf-8" -Bytes $htmlBytes
                    continue
                }
                if (-not $path.StartsWith("/api/")) {
                    Send-LabWebJson -Context $context -StatusCode 404 -Object @{ ok = $false; message = "Not found" }
                    continue
                }
                if (-not (Test-LabWebToken -Context $context -Expected $token)) {
                    Send-LabWebJson -Context $context -StatusCode 403 -Object @{ ok = $false; message = "Token 无效" }
                    continue
                }
                switch ($path) {
                    "/api/status" {
                        if ($method -ne "GET") { Send-LabWebJson $context 405 @{ ok = $false; message = "仅 GET" }; break }
                        Send-LabWebJson $context 200 (Get-LabWebMetrics -Config $Config -RootDir $RootDir -IsAdmin $IsAdmin)
                    }
                    "/api/courses" {
                        if ($method -ne "GET") { Send-LabWebJson $context 405 @{ ok = $false; message = "仅 GET" }; break }
                        Send-LabWebJson $context 200 (Get-LabWebCourses -Config $Config -CacheDir $CacheDir)
                    }
                    "/api/processes" {
                        if ($method -ne "GET") { Send-LabWebJson $context 405 @{ ok = $false; message = "仅 GET" }; break }
                        Send-LabWebJson $context 200 (Get-LabWebProcesses -Config $Config)
                    }
                    "/api/backups" {
                        if ($method -ne "GET") { Send-LabWebJson $context 405 @{ ok = $false; message = "仅 GET" }; break }
                        Send-LabWebJson $context 200 (Get-LabWebBackups -RootDir $RootDir)
                    }
                    "/api/lan" {
                        if ($method -ne "GET") { Send-LabWebJson $context 405 @{ ok = $false; message = "仅 GET" }; break }
                        if ($script:LabLanState -and $script:LabLanState.Running) {
                            Send-LabWebJson $context 200 @{ ok = $true; running = $true; url = $script:LabLanState.Url
                                token = $script:LabLanState.Token; dir = $script:LabLanState.Dir }
                        } else {
                            Send-LabWebJson $context 200 @{ ok = $true; running = $false; url = ""; token = ""; dir = (Get-LabDropDir) }
                        }
                    }
                    "/api/lan/files" {
                        if ($method -ne "GET") { Send-LabWebJson $context 405 @{ ok = $false; message = "仅 GET" }; break }
                        Send-LabWebJson $context 200 @{ ok = $true; files = @(Get-LabLanFiles) }
                    }
                    "/api/lan/download" {
                        if ($method -ne "GET") { Send-LabWebJson $context 405 @{ ok = $false; message = "仅 GET" }; break }
                        $name = [System.IO.Path]::GetFileName([string]$context.Request.QueryString["name"])
                        $filePath = Join-Path (Get-LabDropDir) $name
                        if (-not $name -or -not (Test-Path -LiteralPath $filePath -PathType Leaf)) {
                            Send-LabWebJson $context 404 @{ ok = $false; message = "文件不存在" }
                            break
                        }
                        $info = Get-Item -LiteralPath $filePath
                        $context.Response.StatusCode = 200
                        $context.Response.ContentType = "application/octet-stream"
                        $context.Response.Headers["Content-Disposition"] = "attachment; filename*=UTF-8''$([System.Uri]::EscapeDataString($name))"
                        $context.Response.ContentLength64 = $info.Length
                        $fs = [System.IO.File]::OpenRead($filePath)
                        try { $fs.CopyTo($context.Response.OutputStream) } finally {
                            $fs.Dispose()
                            try { $context.Response.OutputStream.Close() } catch {}
                        }
                    }
                    "/api/lan/upload" {
                        if ($method -ne "POST") { Send-LabWebJson $context 405 @{ ok = $false; message = "写操作仅 POST" }; break }
                        $fileName = [string]$context.Request.Headers["X-File-Name"]
                        if ([string]::IsNullOrWhiteSpace($fileName)) { $fileName = [string]$context.Request.QueryString["name"] }
                        $bytes = Read-LabWebBody -Context $context -MaxBytes 500MB
                        $dest = Save-LabLanUpload -FileName $fileName -Bytes $bytes
                        Send-LabWebJson $context 200 @{ ok = $true; implemented = $true; message = "上传完成：$dest" }
                    }
                    "/api/mirrors/bench" {
                        if ($method -ne "POST") { Send-LabWebJson $context 405 @{ ok = $false; message = "测速仅 POST" }; break }
                        Send-LabWebJson $context 200 (Invoke-LabMirrorBench -Config $Config)
                    }
                    "/api/lan/text" {
                        if ($method -eq "GET") {
                            $arr = @()
                            foreach ($item in @($script:LabLanTexts)) { $arr += @{ text = [string]$item.text; time = [string]$item.time } }
                            Send-LabWebJson $context 200 @{ ok = $true; texts = $arr }
                        } elseif ($method -eq "POST") {
                            $bytes = Read-LabWebBody -Context $context -MaxBytes 65536
                            $body = ([System.Text.Encoding]::UTF8.GetString($bytes)) | ConvertFrom-Json
                            $textValue = ([string]$body.text).Trim()
                            if (-not $textValue) { Send-LabWebJson $context 400 @{ ok = $false; message = "文字为空" }; break }
                            [void]$script:LabLanTexts.Insert(0, @{ text = $textValue; time = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss") })
                            while ($script:LabLanTexts.Count -gt 20) { $script:LabLanTexts.RemoveAt($script:LabLanTexts.Count - 1) }
                            Send-LabWebJson $context 200 @{ ok = $true; implemented = $true; message = "已发送，手机端刷新可见" }
                        } else { Send-LabWebJson $context 405 @{ ok = $false; message = "仅 GET/POST" } }
                    }
                    "/api/action" {
                        if ($method -ne "POST") { Send-LabWebJson $context 405 @{ ok = $false; message = "写操作仅 POST" }; break }
                        $bytes = Read-LabWebBody -Context $context -MaxBytes 1MB
                        $bodyText = [System.Text.Encoding]::UTF8.GetString($bytes)
                        $body = $bodyText | ConvertFrom-Json
                        $result = Invoke-LabWebAction -Body $body -Config $Config -RootDir $RootDir `
                            -PackageRoot $PackageRoot -CacheDir $CacheDir -IsAdmin $IsAdmin -MainScriptPath $MainScriptPath
                        Send-LabWebJson $context 200 $result
                    }
                    "/api/network" {
                        if ($method -ne "GET") { Send-LabWebJson $context 405 @{ ok = $false; message = "仅 GET" }; break }
                        Send-LabWebJson $context 200 (Get-LabNetworkInfo -Config $Config -RootDir $RootDir)
                    }
                    "/api/scenarios" {
                        if ($method -ne "GET") { Send-LabWebJson $context 405 @{ ok = $false; message = "仅 GET" }; break }
                        $scenarioList = @(Get-LabScenarios -RootDir $RootDir | ForEach-Object {
                            @{ id = [string]$_.id; name = [string]$_.name
                               desc = [string]$_.desc; changes = @($_.changes) }
                        })
                        Send-LabWebJson $context 200 @{ ok = $true; scenarios = $scenarioList }
                    }
                    "/api/env" {
                        if ($method -ne "GET") { Send-LabWebJson $context 405 @{ ok = $false; message = "仅 GET" }; break }
                        Send-LabWebJson $context 200 (Get-LabEnvInfo)
                    }
                    default {
                        Send-LabWebJson $context 404 @{ ok = $false; implemented = $false; message = "未实现的 API：$path" }
                    }
                }
            } catch {
                try {
                    Send-LabWebJson -Context $context -StatusCode 500 -Object @{
                        ok = $false; implemented = $true; message = "服务器错误：$($_.Exception.Message)" }
                } catch {}
            }
        }
    } finally {
        try { Stop-LabWebMetricsCache } catch {}
        try { [void](Stop-LabLanDrop) } catch {}
        try { $listener.Stop() } catch {}
        try { $listener.Close() } catch {}
    }
    return $true
}

function Get-LabProxyForDownload {
    # 增强版覆盖：模块加载顺序为 MirrorDetect -> ... -> SystemRepair -> WebUI，
    # SystemRepair 的旧实现会覆盖 MirrorDetect，因此在最后加载的 WebUI 中
    # 重新定义，使全部调用方（下载/预取/巡检/修复中心）都走代理感知逻辑
    # （auto 跳过死代理、direct 强制直连、proxy 强制使用并标记死活）。
    if (Get-Command "Get-LabProxyAwareness" -ErrorAction SilentlyContinue) {
        try { return (Get-LabProxyAwareness) } catch {}
    }
    return [PSCustomObject]@{ Enabled = $false; Url = ""; Source = "直连"; Bypass = ""; PacUrl = ""; Mode = "auto" }
}
