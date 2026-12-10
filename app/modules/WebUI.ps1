# LabBoost v5.1.0 本地 Web 控制台后端
# 安全边界：HttpListener 仅绑定 127.0.0.1 随机高端口；每次启动生成高熵 Token，
# 所有 /api/* 必须带 X-LabBoost-Token（或 ?token= 仅用于浏览器下载链接）；
# 写操作仅 POST。局域网秒传是独立 TcpListener（用户显式启动，独立 Token + LabDrop 隔离）。
# 零外部依赖：前端 app/web/index.html 本地内联 CSS/JS/SVG，便携单文件版内嵌 Base64。

$script:LabWebState = $null
$script:LabLanState = $null
$script:LabLanTexts = [System.Collections.ArrayList]::Synchronized((New-Object System.Collections.ArrayList))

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

function Get-LabWebMetrics {
    param($Config, [string]$RootDir, [bool]$IsAdmin)
    $cpu = -1; $memPct = -1; $memUsed = -1; $memTotal = -1
    try {
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
        $memTotal = [math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
        $free = [math]::Round($os.FreePhysicalMemory / 1MB, 1)
        $memUsed = [math]::Round($memTotal - $free, 1)
        if ($memTotal -gt 0) { $memPct = [math]::Round(100.0 * $memUsed / $memTotal, 0) }
    } catch {}
    try {
        $cpuObj = Get-CimInstance Win32_Processor -ErrorAction Stop | Select-Object -First 1
        if ($null -ne $cpuObj.LoadPercentage) { $cpu = [int]$cpuObj.LoadPercentage }
    } catch {}
    $snap = $null
    try { $snap = Get-LabRunSnapshot -Phase "Current" } catch {}
    $diskFree = if ($snap) { $snap.DiskFreeGB } else { -1 }
    $diskTotal = -1
    try {
        $driveRoot = if ($env:SystemDrive -match '^[A-Za-z]:$') { $env:SystemDrive + "\" } else { "C:\" }
        $di = New-Object System.IO.DriveInfo($driveRoot)
        if ($di.IsReady) { $diskTotal = [math]::Round($di.TotalSize / 1GB, 1) }
    } catch {}
    $latency = -1; $online = $false; $netNote = "未探测"
    try {
        $ping = Test-Connection -ComputerName "223.5.5.5" -Count 1 -ErrorAction SilentlyContinue
        if ($ping) {
            $online = $true
            $latency = [int]$ping.ResponseTime
            $netNote = "ICMP 可达（校园网认证状态以浏览器为准）"
        } else {
            $netNote = "ICMP 不可达，可能未认证校园网或禁 ping"
        }
    } catch { $netNote = "网络探测失败：$($_.Exception.Message)" }
    # 安全评分：透明规则扣分，不冒充杀毒扫描。
    $score = 100
    $notes = [System.Collections.Generic.List[string]]::new()
    if (-not $IsAdmin) { $score -= 10; $notes.Add("非管理员运行，机器级修复受限") }
    if ($diskFree -ge 0 -and $diskFree -lt 10) { $score -= 20; $notes.Add("系统盘可用不足 10 GB") }
    elseif ($diskFree -ge 0 -and $diskFree -lt 20) { $score -= 10; $notes.Add("系统盘可用不足 20 GB") }
    if (-not $online) { $score -= 15; $notes.Add("网络 ICMP 不可达") }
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
        version = if ($Config -and $Config.meta.version) { [string]$Config.meta.version } else { "5.1.0" }
        isAdmin = $IsAdmin
        cpuPercent = $cpu
        memoryPercent = $memPct
        memoryUsedGB = $memUsed
        memoryTotalGB = $memTotal
        diskFreeGB = $diskFree
        diskTotalGB = $diskTotal
        network = @{ online = $online; latencyMs = $latency; note = $netNote }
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
<input type="file" id="f"><button onclick="up()">上传到电脑</button><p class="msg" id="m"></p></div>
<div class="card"><h3>电脑 LabDrop 文件（点下载到手机）</h3><div id="files">加载中…</div>
<button onclick="loadFiles()" style="margin-top:10px">刷新列表</button></div>
<div class="card"><h3>文字 / 代码剪贴板秒传</h3><textarea id="tx" placeholder="粘贴链接、报错或代码片段…"></textarea>
<button onclick="sendText()" style="margin-top:10px">发送到电脑</button><div id="texts"></div></div>
<script>
var token=new URLSearchParams(location.search).get("token")||"";
function esc(s){return String(s==null?"":s).replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;").replace(/"/g,"&quot;")}
function fmt(n){n=Number(n);if(n<1024)return n+" B";if(n<1048576)return (n/1024).toFixed(1)+" KB";return (n/1048576).toFixed(1)+" MB"}
async function up(){var f=document.getElementById("f").files[0];if(!f)return;var m=document.getElementById("m");m.textContent="上传中…";
try{var r=await fetch("/upload?name="+encodeURIComponent(f.name)+"&token="+encodeURIComponent(token),{method:"POST",body:f});
m.textContent=await r.text();loadFiles();}catch(e){m.textContent="上传失败："+e.message}}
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

function Get-LabWebTaskStatus {
    param([string]$RootDir)
    $idle = @{ state = "idle"; kind = ""; current = ""; index = 0; total = 0; percent = 0; pid = 0; logTail = @(); message = "" }
    try {
        $paths = Get-LabWebTaskPaths -RootDir $RootDir
        if (-not (Test-Path -LiteralPath $paths.Status -PathType Leaf)) { return $idle }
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
        return @{ state = $state; kind = [string]$st.kind; current = [string]$st.current
                  index = [int]$st.index; total = [int]$st.total; percent = [int]$st.percent
                  pid = [int]$st.pid; logTail = $tail; message = [string]$st.message }
    } catch { return $idle }
}

function Start-LabQueuedTasks {
    # 单任务队列：多选课程/武装串行执行，避免并发抢安装器锁、日志与 PATH。
    param([string]$RootDir, [string]$MainScript, [string]$Kind, $Tasks)
    $taskList = @($Tasks)
    $paths = Get-LabWebTaskPaths -RootDir $RootDir
    $existing = Get-LabWebTaskStatus -RootDir $RootDir
    if ($existing.state -eq "running") {
        return @{ ok = $false; implemented = $true; message = "已有任务在串行队列中运行（$($existing.current)），请等它完成"; data = @{ task = $existing } }
    }
    $queue = @{ kind = $Kind; mainScript = $MainScript; statusPath = $paths.Status; logPath = $paths.Log
                tasks = @($taskList | ForEach-Object { @{ label = [string]$_.label; args = @($_.args | ForEach-Object { [string]$_ }) } }) }
    [System.IO.File]::WriteAllText($paths.Queue, ($queue | ConvertTo-Json -Depth 6),
        (New-Object System.Text.UTF8Encoding($true)))
    [System.IO.File]::WriteAllText($paths.Log, "", (New-Object System.Text.UTF8Encoding($false)))
    $runner = @'
param([string]$QueuePath)
$ErrorActionPreference = "Continue"
$q = [System.IO.File]::ReadAllText($QueuePath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
$tasks = @($q.tasks)
function Write-TaskStatus {
    param([string]$State, [string]$Current, [int]$Index, [string]$Message)
    $pct = 0
    if ($tasks.Count -gt 0) { $pct = [int][math]::Round(100.0 * $Index / $tasks.Count) }
    if ($State -eq "completed") { $pct = 100 }
    $obj = @{ state = $State; kind = [string]$q.kind; current = $Current; index = $Index
              total = $tasks.Count; percent = $pct; pid = $PID; message = $Message
              updated = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss") }
    [System.IO.File]::WriteAllText([string]$q.statusPath, ($obj | ConvertTo-Json -Depth 4),
        (New-Object System.Text.UTF8Encoding($false)))
}
$psExe = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
$failures = 0
for ($i = 0; $i -lt $tasks.Count; $i++) {
    $task = $tasks[$i]
    Write-TaskStatus -State "running" -Current ([string]$task.label) -Index $i -Message "串行执行中（$($i + 1)/$($tasks.Count)）"
    Add-Content -LiteralPath ([string]$q.logPath) -Encoding UTF8 -Value ("==== [{0}] {1} ====" -f (Get-Date).ToString("HH:mm:ss"), $task.label)
    $outFile = [string]$q.logPath + ".out"; $errFile = [string]$q.logPath + ".err"
    $argList = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", ('"' + [string]$q.mainScript + '"')) + @($task.args)
    try {
        $proc = Start-Process -FilePath $psExe -ArgumentList $argList -Wait -PassThru -NoNewWindow `
            -RedirectStandardOutput $outFile -RedirectStandardError $errFile
        foreach ($f in @($outFile, $errFile)) {
            if (Test-Path -LiteralPath $f) {
                Get-Content -LiteralPath $f -Encoding UTF8 -ErrorAction SilentlyContinue |
                    Add-Content -LiteralPath ([string]$q.logPath) -Encoding UTF8
                Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue
            }
        }
        if ($proc.ExitCode -ne 0) { $failures++; Add-Content -LiteralPath ([string]$q.logPath) -Encoding UTF8 -Value ("[退出码 $($proc.ExitCode)] $($task.label)") }
    } catch {
        $failures++
        Add-Content -LiteralPath ([string]$q.logPath) -Encoding UTF8 -Value ("[启动失败] $($task.label)：$($_.Exception.Message)")
    }
}
if ($failures -eq 0) {
    Write-TaskStatus -State "completed" -Current "" -Index $tasks.Count -Message "全部串行任务完成"
} else {
    Write-TaskStatus -State "failed" -Current "" -Index $tasks.Count -Message "$failures 个任务失败，详见日志"
}
'@
    [System.IO.File]::WriteAllText($paths.Runner, $runner, (New-Object System.Text.UTF8Encoding($true)))
    $init = @{ state = "running"; kind = $Kind; current = [string]$taskList[0].label; index = 0
               total = $taskList.Count; percent = 0; pid = 0; message = "串行队列已启动"
               updated = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss") }
    [System.IO.File]::WriteAllText($paths.Status, ($init | ConvertTo-Json -Depth 4),
        (New-Object System.Text.UTF8Encoding($false)))
    $psExe = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
    $proc = Start-Process -FilePath $psExe -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$($paths.Runner)`"", "-QueuePath", "`"$($paths.Queue)`"") -PassThru -WindowStyle Hidden
    return @{ ok = $true; implemented = $true
              message = "已加入串行任务队列（共 $($taskList.Count) 项，逐个执行不并发），进度见右下角任务胶囊"
              data = @{ pid = $proc.Id; total = $taskList.Count } }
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
    return @{ ok = $true; implemented = $true; results = $ranked
              best = $best; message = if ($best) { "最快可用源：$($best.name)（$($best.latencyMs) ms）" } else { "全部节点不可达，请检查校园网认证" } }
}

function Invoke-LabMirrorApply {
    param($Body, $Config, [string]$RootDir)
    $id = [string]$Body.id
    $probe = @(Get-LabMirrorProbeList -Config $Config | Where-Object { $_.id -eq $id }) | Select-Object -First 1
    if (-not $probe) { return @{ ok = $false; implemented = $true; message = "未知镜像源：$id" } }
    $prefer = if ($probe.type -eq "direct") { "force_direct" } else { "force_cn" }
    try { $Config.settings.preferDomesticMirror = $prefer } catch {}
    if ($probe.type -eq "github_proxy") {
        try { $Config.settings | Add-Member -NotePropertyName "preferredGitHubProxy" -NotePropertyValue $probe.url -Force } catch {}
    }
    $persisted = $false
    $configPath = Join-Path $RootDir "config.json"
    if (Test-Path -LiteralPath $configPath -PathType Leaf) {
        try {
            Copy-Item -LiteralPath $configPath -Destination ($configPath + ".bak") -Force
            [System.IO.File]::WriteAllText($configPath, ($Config | ConvertTo-Json -Depth 12),
                (New-Object System.Text.UTF8Encoding($false)))
            $persisted = $true
        } catch {}
    }
    return @{ ok = $true; implemented = $true
              message = "已应用最优源 $($probe.name)：preferDomesticMirror=$prefer" + $(if ($persisted) { "（已写入 config.json，原文件备份 .bak）" } else { "（仅本次运行生效，未找到可写 config.json）" }) }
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
    Write-Host "  LabBoost v5.1.0 本地 Web 控制台已启动（仅 127.0.0.1，Token 鉴权）" -ForegroundColor Green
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
        try { [void](Stop-LabLanDrop) } catch {}
        try { $listener.Stop() } catch {}
        try { $listener.Close() } catch {}
    }
    return $true
}
