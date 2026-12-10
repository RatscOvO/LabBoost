# LabBoost v5.0.0 本地 Web 控制台后端
# 安全边界：HttpListener 仅绑定 127.0.0.1 随机高端口；每次启动生成高熵 Token，
# 所有 /api/* 必须带 X-LabBoost-Token（或 ?token= 仅用于浏览器下载链接）；
# 写操作仅 POST。局域网秒传是独立 TcpListener（用户显式启动，独立 Token + LabDrop 隔离）。
# 零外部依赖：前端 app/web/index.html 本地内联 CSS/JS/SVG，便携单文件版内嵌 Base64。

$script:LabWebState = $null
$script:LabLanState = $null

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
        version = if ($Config -and $Config.meta.version) { [string]$Config.meta.version } else { "5.0.0" }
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
    $protectedNames = @("system", "idle", "registry", "smss", "csrss", "wininit", "winlogon",
        "services", "lsass", "svchost", "dwm", "explorer", "fontdrvhost", "sihost", "ctfmon")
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
            $isProtected = ($proc.Id -le 4) -or ($protectedNames -contains $proc.ProcessName.ToLowerInvariant()) -or ($proc.Id -eq $PID)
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
            $ports += @{ port = [int]$conn.LocalPort; pid = [int]$conn.OwningProcess; process = $pname }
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
        Url = "http://${lanIp}:${port}/?token=$token"; Listener = $listener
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
                    $html = "<!doctype html><html lang='zh'><head><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'><title>LabDrop 秒传</title><style>body{font-family:sans-serif;background:#F4F7FB;padding:24px} .card{background:rgba(255,255,255,.85);border-radius:16px;padding:20px} button{background:#2563EB;color:#fff;border:0;border-radius:10px;padding:10px 18px}</style></head><body><div class='card'><h2>LabDrop 局域网秒传</h2><p>选择文件上传到电脑 LabDrop_共享目录</p><input type='file' id='f'><button onclick='up()'>上传</button><p id='m'></p></div><script>async function up(){var f=document.getElementById('f').files[0];if(!f)return;document.getElementById('m').textContent='上传中...';var r=await fetch('/upload?name='+encodeURIComponent(f.name)+'&token=$($state.Token)',{method:'POST',body:f});document.getElementById('m').textContent=await r.text();}</script></body></html>"
                    Send-Resp $stream "200 OK" "text/html; charset=utf-8" ($utf8.GetBytes($html))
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
        return @{ ok = $true; implemented = $true; running = $false; message = "秒传已停止" }
    }
    return @{ ok = $true; implemented = $true; running = $false; message = "秒传未在运行" }
}

function Invoke-LabWebAction {
    param($Body, $Config, [string]$RootDir, [string]$PackageRoot, [string]$CacheDir, [bool]$IsAdmin, [string]$MainScriptPath = "")
    $action = [string]$Body.action
    switch ($action) {
        "arm" {
            if (-not $Body.confirm) { return @{ ok = $false; implemented = $true; message = "一键武装需要 confirm=true 二次确认" } }
            $psExe = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
            $mainScript = Join-Path $RootDir "LabBoost.ps1"
            if (-not (Test-Path -LiteralPath $mainScript) -and $MainScriptPath) { $mainScript = $MainScriptPath }
            if (-not (Test-Path -LiteralPath $mainScript)) { return @{ ok = $false; implemented = $false; message = "未找到主脚本，无法启动流水线子进程" } }
            $proc = Start-Process -FilePath $psExe -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$mainScript`"", "-Auto", "-Yes") -PassThru
            return @{ ok = $true; implemented = $true; message = "全自动流水线已在独立进程启动（PID $($proc.Id)），进度见仪表盘日志"; data = @{ pid = $proc.Id } }
        }
        "course" {
            if (-not $Body.confirm) { return @{ ok = $false; implemented = $true; message = "课程部署需要 confirm=true 二次确认" } }
            $presets = @($Body.presets | ForEach-Object { [string]$_ } | Where-Object { $_ -in @("cpp", "java", "python", "web", "algo") })
            if ($presets.Count -eq 0) { return @{ ok = $false; implemented = $true; message = "未选择有效课程预设" } }
            $psExe = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
            $mainScript = Join-Path $RootDir "LabBoost.ps1"
            if (-not (Test-Path -LiteralPath $mainScript) -and $MainScriptPath) { $mainScript = $MainScriptPath }
            if (-not (Test-Path -LiteralPath $mainScript)) { return @{ ok = $false; implemented = $false; message = "未找到主脚本，无法启动课程子进程" } }
            $pids = @()
            foreach ($preset in $presets) {
                $proc = Start-Process -FilePath $psExe -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$mainScript`"", "-CoursePreset", $preset, "-Yes") -PassThru
                $pids += $proc.Id
            }
            return @{ ok = $true; implemented = $true; message = "课程预设已启动：$($presets -join ', ')（进程 $($pids -join ', ')）"; data = @{ pids = $pids } }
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
            $radar = Get-LabWebProcesses
            $entry = @($radar.processes | Where-Object { $_.pid -eq $targetPid }) | Select-Object -First 1
            if ($entry -and $entry.protected) {
                return @{ ok = $false; implemented = $true; message = "PID $targetPid 是受保护进程，拒绝查杀" }
            }
            if ($targetPid -le 4 -or $targetPid -eq $PID) {
                return @{ ok = $false; implemented = $true; message = "拒绝查杀系统/自身进程" }
            }
            try {
                Stop-Process -Id $targetPid -Force -ErrorAction Stop
                return @{ ok = $true; implemented = $true; message = "已终止 PID $targetPid" }
            } catch {
                return @{ ok = $false; implemented = $true; message = "终止失败：$($_.Exception.Message)" }
            }
        }
        "killPort" {
            $port = [int]$Body.port
            $conns = @(Get-NetTCPConnection -LocalPort $port -ErrorAction SilentlyContinue |
                Where-Object { $_.OwningProcess -gt 4 })
            if ($conns.Count -eq 0) { return @{ ok = $true; implemented = $true; message = "端口 $port 当前空闲" } }
            $killed = @(); $failed = @()
            foreach ($ownerPid in @($conns | Select-Object -ExpandProperty OwningProcess -Unique)) {
                if ($ownerPid -eq $PID) { $failed += "$ownerPid(自身)"; continue }
                try { Stop-Process -Id $ownerPid -Force -ErrorAction Stop; $killed += $ownerPid }
                catch { $failed += "$ownerPid($($_.Exception.Message))" }
            }
            return @{ ok = ($failed.Count -eq 0); implemented = $true
                      message = "端口 $port 已终止 PID: $($killed -join ', ')" + $(if ($failed.Count) { "；失败: $($failed -join ', ')" } else { "" }) }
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
    Write-Host "  LabBoost v5.0.0 本地 Web 控制台已启动（仅 127.0.0.1，Token 鉴权）" -ForegroundColor Green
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
                        Send-LabWebJson $context 200 (Get-LabWebProcesses)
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
