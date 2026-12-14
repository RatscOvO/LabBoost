# ==============================================================================
# LabBoost Core Module v4.4 UI - 核心工具函数、极客UI渲染、日志、可靠下载与缓存管理
# 兼容 Windows PowerShell 5.1 & PowerShell 7+
# ==============================================================================

$script:LabLiveFile = $null
$script:LabLogFile = $null
$script:LabAria2Exe = $null
$script:LabRefreshCache = $false
$script:LabProxyMode = $null
$script:LabDownloadRootDir = $null
$script:LabDownloadCircuit = @{}
$script:LabDownloadState = [ordered]@{
    state = "idle"; source = ""; rateBps = [int64]0; retries = 0
    resume = $false; verified = $false; message = ""
    displayName = ""; bytes = [int64]0; updated = ""; pid = $PID
}
$script:LabStats = [ordered]@{
    StartTime          = Get-Date
    UseDomesticMirror  = $true
    BestDnsName        = "未变更"
    BestDnsServers     = @()
    DnsLatencyBefore   = -1
    DnsLatencyAfter    = -1
    CacheHits          = 0
    DownloadsDone      = 0
    InstalledItems     = [System.Collections.Generic.List[string]]::new()
    SkippedItems       = [System.Collections.Generic.List[string]]::new()
    FailedItems        = [System.Collections.Generic.List[string]]::new()
    OptimizationsDone     = [System.Collections.Generic.List[string]]::new()
    ComfortTweaksDone     = [System.Collections.Generic.List[string]]::new()
    BloatwarePurgedCount  = 0
    BloatwareResidualCount = 0
    DiskFreedMB           = 0
    ItemResults           = [System.Collections.Generic.List[PSCustomObject]]::new()
    StepResults           = [System.Collections.Generic.List[PSCustomObject]]::new()
    ExpectedSteps         = [System.Collections.Generic.List[string]]::new()
    ResidualItems         = [System.Collections.Generic.List[PSCustomObject]]::new()
    PreflightWarnings     = [System.Collections.Generic.List[string]]::new()
    ReportFiles           = @()
    NetworkComparison     = $null
    LastDownloadErrors    = @{}
    # v4.4 运行前后对比：主脚本运行前把 Get-LabRunSnapshot -Phase Before 存入
    # BeforeSnapshot；AfterSnapshot 由 Show-LabSummary/诊断报告自动采集刷新。
    BeforeSnapshot        = $null
    AfterSnapshot         = $null
    BackupDir             = ""
    RetryCommand          = '.\app\LabBoost.ps1 -RetryCenter'
}

# 启用 TLS 1.2 / 1.3，避免 Win10 老版 PowerShell 5.1 请求 HTTPS 报 SSL/TLS 错误
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls11 -bor [Net.SecurityProtocolType]::Tls
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 12288 # TLS 1.3
    } catch {}
} catch {}


# --- 终端 UI：Win10 conhost 兼容。优先开启 ANSI VT 24-bit 色，失败回退 ConsoleColor。
# 不使用 Emoji（conhost 默认字体会显示为方框），统一语义徽章 [OK]/[WARN]/[ERR]/[SKIP]/[>>]。
$script:LabVtEnabled = $null
function Enable-LabVirtualTerminal {
    if ($null -ne $script:LabVtEnabled) { return $script:LabVtEnabled }
    $script:LabVtEnabled = $false
    try {
        if (-not ("LabBoost.ConsoleNative" -as [type])) {
            Add-Type -Namespace LabBoost -Name ConsoleNative -MemberDefinition @"
[System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError=true)]
public static extern System.IntPtr GetStdHandle(int nStdHandle);
[System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError=true)]
public static extern bool GetConsoleMode(System.IntPtr hConsoleHandle, out uint lpMode);
[System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError=true)]
public static extern bool SetConsoleMode(System.IntPtr hConsoleHandle, uint dwMode);
"@ -ErrorAction Stop
        }
        $handle = [LabBoost.ConsoleNative]::GetStdHandle(-11)
        $mode = [uint32]0
        if ([LabBoost.ConsoleNative]::GetConsoleMode($handle, [ref]$mode)) {
            # ENABLE_VIRTUAL_TERMINAL_PROCESSING = 0x0004
            if ([LabBoost.ConsoleNative]::SetConsoleMode($handle, ($mode -bor 0x0004))) {
                $script:LabVtEnabled = $true
            }
        }
    } catch { $script:LabVtEnabled = $false }
    return $script:LabVtEnabled
}
function Write-LabBadge {
    param([string]$Badge, [string]$Message, [string]$AnsiColor = "56;189;248", [string]$FallbackColor = "Cyan")
    if (Enable-LabVirtualTerminal) {
        $esc = [char]27
        Write-Host ("  $esc[38;2;${AnsiColor}m[$Badge]$esc[0m $Message")
    } else {
        Write-Host "  [$Badge] " -ForegroundColor $FallbackColor -NoNewline
        Write-Host $Message -ForegroundColor Gray
    }
}
# --- v4.4 UI：固定内宽 62（不含边框与两侧空格），超长截断，右边框始终闭合对齐。
$script:LabBoxInnerWidth = 62
# 配色：冰蓝（快捷键/强调）/ 柔白（选项）/ 冷灰（说明）/ 深冷灰（边框）。
$script:LabAnsiIceBlue = "125;211;252"
$script:LabAnsiSoftWhite = "226;232;240"
$script:LabAnsiColdGray = "148;163;184"
$script:LabAnsiBorder = "71;85;105"

function Get-LabDisplayWidth {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return 0 }
    $w = 0
    foreach ($ch in $Text.ToCharArray()) {
        if ([int]$ch -gt 0x7F) { $w += 2 } else { $w += 1 }
    }
    return $w
}

function Format-DisplayPadRight {
    # 按显示宽度（非 ASCII 按 2 列）右补空格到 TargetWidth；超长截断并以 ... 收尾，
    # 保证返回值显示宽度恒等于 TargetWidth（TargetWidth<=0 时原样返回）。
    param(
        [string]$Text,
        [int]$TargetWidth
    )
    if ($null -eq $Text) { $Text = "" }
    if ($TargetWidth -le 0) { return $Text }
    $w = Get-LabDisplayWidth $Text
    if ($w -le $TargetWidth) { return $Text + (" " * ($TargetWidth - $w)) }
    $ellipsis = if ($TargetWidth -ge 6) { "..." } else { "" }
    $limit = $TargetWidth - $ellipsis.Length
    $sb = New-Object System.Text.StringBuilder
    $used = 0
    foreach ($ch in $Text.ToCharArray()) {
        $cw = if ([int]$ch -gt 0x7F) { 2 } else { 1 }
        if (($used + $cw) -gt $limit) { break }
        [void]$sb.Append($ch)
        $used += $cw
    }
    $result = $sb.ToString() + $ellipsis
    $pad = $TargetWidth - (Get-LabDisplayWidth $result)
    if ($pad -gt 0) { $result += (" " * $pad) }
    return $result
}

function Write-LabColorText {
    # VT 可用时输出 24-bit ANSI，否则回退 ConsoleColor；不使用 Emoji。
    param(
        [string]$Text,
        [string]$AnsiColor = "148;163;184",
        [string]$FallbackColor = "Gray",
        [switch]$NoNewline
    )
    if ($null -eq $Text) { $Text = "" }
    if (Enable-LabVirtualTerminal) {
        $esc = [char]27
        Write-Host ("$esc[38;2;${AnsiColor}m$Text$esc[0m") -NoNewline:$NoNewline
    } else {
        Write-Host $Text -ForegroundColor $FallbackColor -NoNewline:$NoNewline
    }
}

function Write-LabMenuLine {
    # 渲染一行菜单：[1]/[G] 等快捷键冰蓝高亮，选项柔白，括号说明/无快捷键行冷灰。
    # 先按内宽截断/补齐纯文本再上色，ANSI 码不影响对齐；-NoBorder 时不画左右边框。
    param(
        [Alias("Text")][string]$Line = "",
        [int]$InnerWidth = 62,
        [switch]$NoBorder
    )
    if ($InnerWidth -le 0) { $InnerWidth = $script:LabBoxInnerWidth }
    $plain = Format-DisplayPadRight ([string]$Line) $InnerWidth
    if (-not $NoBorder) {
        Write-LabColorText -Text "  │ " -AnsiColor $script:LabAnsiBorder -FallbackColor "DarkGray" -NoNewline
    } else {
        Write-Host "  " -NoNewline
    }
    $parts = [regex]::Split($plain, '(\[[^\]\s]{1,3}\])')
    $seenKey = $false
    foreach ($part in $parts) {
        if ($part.Length -eq 0) { continue }
        if ($part -match '^\[[^\]\s]{1,3}\]$') {
            $seenKey = $true
            Write-LabColorText -Text $part -AnsiColor $script:LabAnsiIceBlue -FallbackColor "Cyan" -NoNewline
        } elseif (-not $seenKey) {
            Write-LabColorText -Text $part -AnsiColor $script:LabAnsiColdGray -FallbackColor "Gray" -NoNewline
        } else {
            # 选项文本柔白；全角/半角括号起的说明与尾随空格冷灰。
            $m = [regex]::Match($part, '^(\s*)([^(（]*?)([（(].*)?$')
            if ($m.Success) {
                if ($m.Groups[1].Value) {
                    Write-LabColorText -Text $m.Groups[1].Value -AnsiColor $script:LabAnsiColdGray -FallbackColor "Gray" -NoNewline
                }
                if ($m.Groups[2].Value) {
                    Write-LabColorText -Text $m.Groups[2].Value -AnsiColor $script:LabAnsiSoftWhite -FallbackColor "White" -NoNewline
                }
                if ($m.Groups[3].Value) {
                    Write-LabColorText -Text $m.Groups[3].Value -AnsiColor $script:LabAnsiColdGray -FallbackColor "Gray" -NoNewline
                }
            } else {
                Write-LabColorText -Text $part -AnsiColor $script:LabAnsiSoftWhite -FallbackColor "White" -NoNewline
            }
        }
    }
    if (-not $NoBorder) {
        Write-LabColorText -Text " │" -AnsiColor $script:LabAnsiBorder -FallbackColor "DarkGray" -NoNewline
    }
    Write-Host ""
}

function Write-LabBoxLine {
    # 边框内单色一行（Banner 等非菜单行）：截断/补齐到内宽后闭合右边框。
    param(
        [string]$Text = "",
        [string]$AnsiColor = "148;163;184",
        [string]$FallbackColor = "Gray",
        [int]$InnerWidth = 62
    )
    if ($InnerWidth -le 0) { $InnerWidth = $script:LabBoxInnerWidth }
    Write-LabColorText -Text "  │ " -AnsiColor $script:LabAnsiBorder -FallbackColor "DarkGray" -NoNewline
    Write-LabColorText -Text (Format-DisplayPadRight ([string]$Text) $InnerWidth) -AnsiColor $AnsiColor -FallbackColor $FallbackColor -NoNewline
    Write-LabColorText -Text " │" -AnsiColor $script:LabAnsiBorder -FallbackColor "DarkGray"
}

function Write-LabSectionBox {
    param([string]$Title, [string[]]$Lines, [int]$InnerWidth = 62)
    if ($InnerWidth -le 0) { $InnerWidth = $script:LabBoxInnerWidth }
    $frameWidth = $InnerWidth + 2
    $safeTitle = (Format-DisplayPadRight ([string]$Title) ([math]::Max(1, $InnerWidth - 4))).TrimEnd()
    $head = "─ " + $safeTitle + " "
    # 制表符实际占 1 列，而 Get-LabDisplayWidth 按 2 列计，故 +1 修正右边框对齐。
    $fill = [math]::Max(0, $frameWidth - (Get-LabDisplayWidth $head) + 1)
    Write-LabColorText -Text "  ┌─ " -AnsiColor $script:LabAnsiBorder -FallbackColor "DarkGray" -NoNewline
    Write-LabColorText -Text $safeTitle -AnsiColor $script:LabAnsiSoftWhite -FallbackColor "White" -NoNewline
    Write-LabColorText -Text (" " + ("─" * $fill) + "┐") -AnsiColor $script:LabAnsiBorder -FallbackColor "DarkGray"
    foreach ($line in @($Lines)) {
        Write-LabMenuLine -Line ([string]$line) -InnerWidth $InnerWidth
    }
    Write-LabColorText -Text ("  └" + ("─" * $frameWidth) + "┘") -AnsiColor $script:LabAnsiBorder -FallbackColor "DarkGray"
}
function Get-LabItemsUnderRoot {
    # 非穿透遍历：手动栈枚举，绝不进入重解析点（Junction/Symlink）目录。
    # -IncludeReparseItems 时把重解析点本身列出（供摘除链接），但仍不进入其目标。
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [switch]$FilesOnly,
        [switch]$IncludeReparseItems
    )
    $items = [System.Collections.Generic.List[object]]::new()
    if (-not (Test-Path -LiteralPath $Root -PathType Container)) { return @($items) }
    $stack = [System.Collections.Generic.Stack[string]]::new()
    $stack.Push($Root)
    while ($stack.Count -gt 0) {
        $dir = $stack.Pop()
        foreach ($child in @(Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue)) {
            $isReparse = [bool]($child.Attributes -band [System.IO.FileAttributes]::ReparsePoint)
            if ($isReparse) {
                if ($IncludeReparseItems) { $items.Add($child) }
                continue
            }
            if ($child.PSIsContainer) {
                if (-not $FilesOnly) { $items.Add($child) }
                $stack.Push($child.FullName)
            } else {
                $items.Add($child)
            }
        }
    }
    return @($items)
}

function Initialize-LabLogger {
    param([string]$RootDir)
    $stamp = Get-Date -Format "yyyyMMdd_HHmmss"
    $candidates = @(
        (Join-Path $RootDir "logs"),
        (Join-Path ([Environment]::GetFolderPath("Desktop")) "LabBoost_logs"),
        (Join-Path $env:TEMP "LabBoost\logs")
    )
    foreach ($logDir in $candidates) {
        try {
            if (-not (Test-Path $logDir -PathType Container)) {
                New-Item -ItemType Directory -Path $logDir -Force -ErrorAction Stop | Out-Null
            }
            $candidateFile = Join-Path $logDir ("labboost_" + $stamp + "_" + $PID + ".log")
            $header = "=== LabBoost 启动日志 $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') | PID=$PID | Root=$RootDir ===`r`n"
            [System.IO.File]::WriteAllText($candidateFile, $header, (New-Object System.Text.UTF8Encoding($true)))
            $script:LabLogFile = $candidateFile
            $script:LabLogWriteFailed = $false
            return $candidateFile
        } catch {
            continue
        }
    }
    $script:LabLogFile = $null
    Write-Host "  [X] 无法创建日志文件，已尝试脚本目录、桌面和 TEMP；本次运行将只有控制台输出。" -ForegroundColor Red
    return $null
}

function Write-LabLog {
    param(
        [string]$Message,
        [ValidateSet("INFO", "OK", "WARN", "ERROR", "STEP", "DEBUG")]
        [string]$Level = "INFO"
    )
    $ts = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    if ($script:LabLiveFile -and $Level -ne "DEBUG") {
        try {
            $text = ($Message -replace 'https?://\S+', '[链接]' -replace '[\r\n]+',' ')
            $live = "[$ts][$Level] $text`r`n"
            $enc = New-Object System.Text.UTF8Encoding($false)
            [System.IO.File]::AppendAllText($script:LabLiveFile,$live,$enc)
            if ($Level -eq "STEP" -and $text.StartsWith("[步骤 ")) {
                [System.IO.File]::WriteAllText(($script:LabLiveFile + ".stage"),$text,$enc)
            }
        } catch {}
    }
    if ($script:LabLogFile) {
        try {
            $line = "[$ts][$Level] $Message`r`n"
            [System.IO.File]::AppendAllText($script:LabLogFile, $line, (New-Object System.Text.UTF8Encoding($false)))
        } catch {
            if (-not $script:LabLogWriteFailed) {
                $script:LabLogWriteFailed = $true
                Write-Host "  [X] 日志写入失败，后续日志可能丢失：$($_.Exception.Message)" -ForegroundColor Red
                try {
                    $fallbackDir = Join-Path ([Environment]::GetFolderPath("Desktop")) "LabBoost_logs"
                    New-Item -ItemType Directory -Path $fallbackDir -Force -ErrorAction Stop | Out-Null
                    $script:LabLogFile = Join-Path $fallbackDir ("labboost_fallback_" + (Get-Date -Format "yyyyMMdd_HHmmss") + "_" + $PID + ".log")
                    [System.IO.File]::AppendAllText($script:LabLogFile, "[$ts][WARN] 原日志写入失败，已切换到备用日志：$($_.Exception.Message)`r`n", (New-Object System.Text.UTF8Encoding($true)))
                    Write-Host "  [!] 已切换备用日志：$script:LabLogFile" -ForegroundColor Yellow
                } catch {}
            }
        }
    }

    switch ($Level) {
        "INFO"  { Write-LabBadge -Badge ">>" -Message $Message -AnsiColor "56;189;248" -FallbackColor "Cyan" }
        "OK"    { Write-LabBadge -Badge "OK" -Message $Message -AnsiColor "52;211;153" -FallbackColor "Green" }
        "WARN"  { Write-LabBadge -Badge "WARN" -Message $Message -AnsiColor "251;191;36" -FallbackColor "Yellow" }
        "ERROR" { Write-LabBadge -Badge "ERR" -Message $Message -AnsiColor "248;113;113" -FallbackColor "Red" }
        "STEP"  {
            Write-Host ""
            Write-Host "  ────────────────────────────────────────────────────────────────" -ForegroundColor DarkGray
            Write-LabBadge -Badge ">>" -Message $Message -AnsiColor "56;189;248" -FallbackColor "Cyan"
        }
        "DEBUG" { }
    }
}

function Show-LabBanner {
    param([string]$Version = "1.0.0", [bool]$IsAdmin = $false, [string]$CacheDir = "")
    Clear-Host
    $osBuild = [System.Environment]::OSVersion.Version.Build
    $osName = if ($osBuild -ge 22000) { "Windows 11" } elseif ($osBuild -ge 10240) { "Windows 10" } else { "Windows" }
    $adminText = if ($IsAdmin) { "管理员" } else { "标准用户" }
    $cacheCount = 0
    if ($CacheDir -and (Test-Path $CacheDir)) {
        $cacheCount = @(Get-ChildItem -Path $CacheDir -File -ErrorAction SilentlyContinue).Count
    }
    $frameWidth = $script:LabBoxInnerWidth + 2
    Write-LabColorText -Text ("  ┌" + ("─" * $frameWidth) + "┐") -AnsiColor $script:LabAnsiBorder -FallbackColor "DarkGray"
    Write-LabBoxLine -Text "LabBoost v$Version | $osName ($osBuild) | $adminText | 缓存 $cacheCount 个" -AnsiColor $script:LabAnsiSoftWhite -FallbackColor "White"
    Write-LabBoxLine -Text "[W] 图形控制台与同学互传    [2] 只读体检    [0] 退出" -AnsiColor $script:LabAnsiColdGray -FallbackColor "Gray"
    Write-LabColorText -Text ("  └" + ("─" * $frameWidth) + "┘") -AnsiColor $script:LabAnsiBorder -FallbackColor "DarkGray"
}

function Write-LabProgressBar {
    # 单行进度：  [ 4/16 ] ████░░░░░░░░░░░░  25% 名称（已完成冰蓝，未完成冷灰）
    param(
        [int]$Current = 0,
        [int]$Total = 0,
        [string]$Name = "",
        [int]$BarWidth = 16
    )
    if ($Total -lt 1) { $Total = 1 }
    if ($Current -lt 0) { $Current = 0 }
    if ($Current -gt $Total) { $Current = $Total }
    if ($BarWidth -lt 4) { $BarWidth = 4 }
    $pct = [int][math]::Round(100.0 * $Current / $Total)
    $filled = [int][math]::Round($BarWidth * $Current / $Total)
    if ($filled -lt 0) { $filled = 0 }
    if ($filled -gt $BarWidth) { $filled = $BarWidth }
    $counter = "[ {0}/{1} ]" -f $Current, $Total
    $safeName = (Format-DisplayPadRight ([string]$Name) 40).TrimEnd()
    Write-LabColorText -Text "  $counter " -AnsiColor $script:LabAnsiIceBlue -FallbackColor "Cyan" -NoNewline
    if ($filled -gt 0) {
        Write-LabColorText -Text ("█" * $filled) -AnsiColor $script:LabAnsiIceBlue -FallbackColor "Cyan" -NoNewline
    }
    if ($filled -lt $BarWidth) {
        Write-LabColorText -Text ("░" * ($BarWidth - $filled)) -AnsiColor $script:LabAnsiColdGray -FallbackColor "DarkGray" -NoNewline
    }
    Write-LabColorText -Text (" {0,3}%" -f $pct) -AnsiColor $script:LabAnsiSoftWhite -FallbackColor "White" -NoNewline
    if ($safeName) {
        Write-LabColorText -Text " $safeName" -AnsiColor $script:LabAnsiColdGray -FallbackColor "Gray" -NoNewline
    }
    Write-Host ""
}

function Get-LabRunSnapshot {
    # 采集运行前/后快照。磁盘可用取系统盘实时值；已清理MB/DNS延迟/已装组件数/
    # 修复异常数取现有 LabStats 字段尽力填充，未测到的 DNS 延迟为 -1。
    # FixedCount = OptimizationsDone + ComfortTweaksDone（已记录的优化/修复项数）。
    param([ValidateSet("Before", "After", "Current")][string]$Phase = "Current")
    $driveRoot = "C:\"
    if ($env:SystemDrive -match '^[A-Za-z]:$') { $driveRoot = $env:SystemDrive + "\" }
    $diskFreeGB = -1
    try {
        $drive = New-Object System.IO.DriveInfo($driveRoot)
        if ($drive.IsReady) { $diskFreeGB = [math]::Round($drive.AvailableFreeSpace / 1GB, 2) }
    } catch {}
    $dnsBefore = -1
    $dnsAfter = -1
    try { $dnsBefore = [int]$script:LabStats.DnsLatencyBefore } catch {}
    try { $dnsAfter = [int]$script:LabStats.DnsLatencyAfter } catch {}
    if (($dnsBefore -lt 0 -or $dnsAfter -lt 0) -and $script:LabStats.NetworkComparison) {
        try {
            if ($dnsBefore -lt 0) { $dnsBefore = [int]$script:LabStats.NetworkComparison.DnsLatencyBefore }
            if ($dnsAfter -lt 0) { $dnsAfter = [int]$script:LabStats.NetworkComparison.DnsLatencyAfter }
        } catch {}
    }
    $dnsLatency = -1
    if ($Phase -eq "Before") {
        $dnsLatency = if ($dnsBefore -ge 0) { $dnsBefore } else { $dnsAfter }
    } else {
        $dnsLatency = if ($dnsAfter -ge 0) { $dnsAfter } else { $dnsBefore }
    }
    $countOf = {
        param($List)
        if ($null -eq $List) { return 0 }
        try { return [int]$List.Count } catch { return @($List).Count }
    }
    $optCount = & $countOf $script:LabStats.OptimizationsDone
    $comfortCount = & $countOf $script:LabStats.ComfortTweaksDone
    return [PSCustomObject]@{
        Phase                = $Phase
        Time                 = Get-Date
        TimeText             = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
        DiskDrive            = $driveRoot
        DiskFreeGB           = $diskFreeGB
        DiskFreedMB          = [math]::Round([double]$script:LabStats.DiskFreedMB, 1)
        DnsLatencyMs         = $dnsLatency
        DnsLatencyBeforeMs   = $dnsBefore
        DnsLatencyAfterMs    = $dnsAfter
        InstalledCount       = (& $countOf $script:LabStats.InstalledItems)
        SkippedCount         = (& $countOf $script:LabStats.SkippedItems)
        FailedCount          = (& $countOf $script:LabStats.FailedItems)
        FixedCount           = ($optCount + $comfortCount)
        OptimizationsCount   = $optCount
        ComfortCount         = $comfortCount
        BloatwarePurgedCount = [int]$script:LabStats.BloatwarePurgedCount
        ResidualCount        = [int]$script:LabStats.BloatwareResidualCount
        CacheHits            = [int]$script:LabStats.CacheHits
        DownloadsDone        = [int]$script:LabStats.DownloadsDone
    }
}

function Get-LabComparisonRows {
    # 生成对比行（Label/Before/After/Delta 均为文本），供控制台卡片与 HTML 报告共用。
    param($Before = $null, $After = $null)
    if (-not $After) { $After = Get-LabRunSnapshot -Phase "After" }
    $fmtGB = { param($v) if ($null -eq $v -or [double]$v -lt 0) { "未采集" } else { "{0} GB" -f [math]::Round([double]$v, 2) } }
    $fmtMs = { param($v) if ($null -eq $v -or [int]$v -lt 0) { "未测" } else { "{0} ms" -f [int]$v } }
    $rows = [System.Collections.Generic.List[PSCustomObject]]::new()
    $diskDelta = "-"
    if ($Before -and $Before.DiskFreeGB -ge 0 -and $After.DiskFreeGB -ge 0) {
        $diffMB = [math]::Round(($After.DiskFreeGB - $Before.DiskFreeGB) * 1024, 0)
        $diskDelta = if ($diffMB -ge 0) { "+$diffMB MB" } else { "$diffMB MB" }
    }
    $rows.Add([PSCustomObject]@{
        Label = "系统盘可用"
        Before = if ($Before) { & $fmtGB $Before.DiskFreeGB } else { "未采集" }
        After = & $fmtGB $After.DiskFreeGB
        Delta = $diskDelta
    })
    $cleanedMB = if ($Before) { [math]::Round($After.DiskFreedMB - $Before.DiskFreedMB, 1) } else { [math]::Round($After.DiskFreedMB, 1) }
    $rows.Add([PSCustomObject]@{
        Label = "本次已清理"
        Before = if ($Before) { "{0} MB" -f $Before.DiskFreedMB } else { "未采集" }
        After = "{0} MB" -f $After.DiskFreedMB
        Delta = "+$cleanedMB MB"
    })
    $dnsDelta = "-"
    if ($Before -and $Before.DnsLatencyMs -ge 0 -and $After.DnsLatencyMs -ge 0) {
        $diffMs = [int]$After.DnsLatencyMs - [int]$Before.DnsLatencyMs
        $dnsDelta = if ($diffMs -le 0) { "$diffMs ms" } else { "+$diffMs ms" }
    }
    $rows.Add([PSCustomObject]@{
        Label = "DNS 延迟"
        Before = if ($Before) { & $fmtMs $Before.DnsLatencyMs } else { "未采集" }
        After = & $fmtMs $After.DnsLatencyMs
        Delta = $dnsDelta
    })
    $installedDelta = if ($Before) { "+$($After.InstalledCount - $Before.InstalledCount)" } else { "$($After.InstalledCount)" }
    $rows.Add([PSCustomObject]@{
        Label = "已装组件"
        Before = if ($Before) { "$($Before.InstalledCount) 项" } else { "未采集" }
        After = "$($After.InstalledCount) 项"
        Delta = $installedDelta
    })
    $fixedDelta = if ($Before) { "+$($After.FixedCount - $Before.FixedCount)" } else { "$($After.FixedCount)" }
    $rows.Add([PSCustomObject]@{
        Label = "优化/修复记录"
        Before = if ($Before) { "$($Before.FixedCount) 项" } else { "未采集" }
        After = "$($After.FixedCount) 项"
        Delta = $fixedDelta
    })
    $rows.Add([PSCustomObject]@{
        Label = "流氓清理/残留"
        Before = if ($Before) { "清理 $($Before.BloatwarePurgedCount) / 残留 $($Before.ResidualCount)" } else { "未采集" }
        After = "清理 $($After.BloatwarePurgedCount) / 残留 $($After.ResidualCount)"
        Delta = "-"
    })
    return @($rows)
}

function Show-LabComparisonCard {
    # 打印运行前后对比卡片；未传 -After 时现场采集并写入 LabStats.AfterSnapshot。
    param($Before = $null, $After = $null)
    if (-not $Before) { $Before = $script:LabStats.BeforeSnapshot }
    if (-not $After) {
        $After = Get-LabRunSnapshot -Phase "After"
        $script:LabStats.AfterSnapshot = $After
    }
    $lines = [System.Collections.Generic.List[string]]::new()
    foreach ($row in @(Get-LabComparisonRows -Before $Before -After $After)) {
        $lines.Add((Format-DisplayPadRight $row.Label 16) + $row.Before + " -> " + $row.After + "  (" + $row.Delta + ")")
    }
    if (-not $Before) {
        $lines.Add("注：未采集运行前快照，磁盘/DNS 仅显示运行后值")
    }
    Write-LabSectionBox -Title "运行前后对比" -Lines @($lines)
    if ($script:LabLogFile) {
        try {
            foreach ($line in $lines) {
                [System.IO.File]::AppendAllText($script:LabLogFile, "  [对比] $line`r`n", (New-Object System.Text.UTF8Encoding($false)))
            }
        } catch {}
    }
}

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Update-SessionPath {
    $processPath = $env:Path
    $machinePath = [System.Environment]::GetEnvironmentVariable("Path", "Machine")
    $userPath = [System.Environment]::GetEnvironmentVariable("Path", "User")
    $seen = @{}
    $combined = [System.Collections.Generic.List[string]]::new()
    foreach ($part in (@($machinePath, $userPath, $processPath) -join ';') -split ';') {
        $trimmed = $part.Trim()
        if ([string]::IsNullOrWhiteSpace($trimmed)) { continue }
        $key = $trimmed.TrimEnd('\').ToLowerInvariant()
        if (-not $seen.ContainsKey($key)) {
            $seen[$key] = $true
            $combined.Add($trimmed)
        }
    }
    $env:Path = ($combined.ToArray() -join ';')
}

function Add-ToSystemPath {
    param([string]$DirPath)
    if ([string]::IsNullOrWhiteSpace($DirPath) -or -not (Test-Path $DirPath -PathType Container)) {
        Write-LabLog "PATH 添加跳过，目录不存在：$DirPath" "WARN"
        return $false
    }
    $normalizedTarget = ([System.IO.Path]::GetFullPath($DirPath)).TrimEnd('\').ToLowerInvariant()
    foreach ($scope in @("Machine", "User")) {
        try {
            $current = [System.Environment]::GetEnvironmentVariable("Path", $scope)
            $items = @($current -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            $exists = $false
            foreach ($item in $items) {
                try {
                    $expanded = [System.Environment]::ExpandEnvironmentVariables($item.Trim())
                    if (([System.IO.Path]::GetFullPath($expanded)).TrimEnd('\').ToLowerInvariant() -eq $normalizedTarget) {
                        $exists = $true
                        break
                    }
                } catch {}
            }
            if (-not $exists) {
                $newPath = (@($items) + $DirPath) -join ';'
                [System.Environment]::SetEnvironmentVariable("Path", $newPath, $scope)
            }
            $verify = [System.Environment]::GetEnvironmentVariable("Path", $scope)
            if ($verify -like "*$DirPath*") {
                Update-SessionPath
                Write-LabLog "PATH 已确认包含：$DirPath（$scope）" "DEBUG"
                return $true
            }
        } catch {
            Write-LabLog "写入 $scope PATH 失败，将尝试下一范围：$($_.Exception.Message)" "DEBUG"
            continue
        }
    }
    Write-LabLog "PATH 添加失败：$DirPath" "WARN"
    return $false
}

function New-DesktopShortcut {
    param(
        [string]$Name,
        [string]$TargetPath,
        [string]$WorkingDirectory = "",
        [string]$Description = ""
    )
    if (-not (Test-Path $TargetPath)) { return }
    try {
        $desktop = [Environment]::GetFolderPath("Desktop")
        $lnkPath = Join-Path $desktop "$Name.lnk"
        $shell = New-Object -ComObject WScript.Shell
        $shortcut = $shell.CreateShortcut($lnkPath)
        $shortcut.TargetPath = $TargetPath
        if ($WorkingDirectory) {
            $shortcut.WorkingDirectory = $WorkingDirectory
        } else {
            $shortcut.WorkingDirectory = Split-Path $TargetPath -Parent
        }
        if ($Description) { $shortcut.Description = $Description }
        $shortcut.Save()
        Write-LabLog "已创建桌面快捷方式: $Name" "DEBUG"
    } catch {
        Write-LabLog "创建桌面快捷方式失败 ($Name): $($_.Exception.Message)" "DEBUG"
    }
}

function Test-HttpEndpointLatency {
    param(
        [string]$Url,
        [int]$TimeoutMs = 3500
    )
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $req = [System.Net.HttpWebRequest]::Create($Url)
        $req.Method = "HEAD"
        $req.Timeout = $TimeoutMs
        $req.ReadWriteTimeout = $TimeoutMs
        $req.AllowAutoRedirect = $true
        $req.UserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) LabBoost/4.4"
        $resp = $req.GetResponse()
        $code = [int]$resp.StatusCode
        $resp.Close()
        $sw.Stop()
        return [PSCustomObject]@{
            Reachable  = $true
            LatencyMs  = [int]$sw.ElapsedMilliseconds
            StatusCode = $code
            Error      = $null
        }
    } catch [System.Net.WebException] {
        $sw.Stop()
        # 某些镜像站对 HEAD 返回 405/403 但连接本身是通的
        if ($_.Exception.Response) {
            $code = [int]$_.Exception.Response.StatusCode
            if ($code -in @(200, 301, 302, 403, 404, 405)) {
                return [PSCustomObject]@{
                    Reachable  = $true
                    LatencyMs  = [int]$sw.ElapsedMilliseconds
                    StatusCode = $code
                    Error      = $null
                }
            }
        }
        return [PSCustomObject]@{
            Reachable  = $false
            LatencyMs  = 9999
            StatusCode = 0
            Error      = $_.Exception.Message
        }
    } catch {
        $sw.Stop()
        return [PSCustomObject]@{
            Reachable  = $false
            LatencyMs  = 9999
            StatusCode = 0
            Error      = $_.Exception.Message
        }
    }
}


function Test-LabPathUnderRoot {
    param([string]$Path, [string]$Root)
    if ([string]::IsNullOrWhiteSpace($Path) -or [string]::IsNullOrWhiteSpace($Root)) { return $false }
    try {
        $full = ([System.IO.Path]::GetFullPath($Path)).TrimEnd('\')
        $rootFull = ([System.IO.Path]::GetFullPath($Root)).TrimEnd('\')
        return $full.Equals($rootFull, [System.StringComparison]::OrdinalIgnoreCase) -or
            $full.StartsWith($rootFull + '\', [System.StringComparison]::OrdinalIgnoreCase)
    } catch { return $false }
}

function Test-LabReparsePoint {
    param([string]$Path)
    try {
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        return [bool]($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)
    } catch { return $false }
}

function Get-LabSubjectAttributes {
    # 严格解析 X.500 Subject DN（支持引号包裹含逗号值及转义），按字段名归类以便精确校验 CN/O 等身份字段。
    param([string]$Subject)
    $map = @{}
    if ([string]::IsNullOrWhiteSpace($Subject)) { return $map }
    $parts = [System.Collections.Generic.List[string]]::new()
    $sb = New-Object System.Text.StringBuilder
    $inQuote = $false
    $escaped = $false
    for ($i = 0; $i -lt $Subject.Length; $i++) {
        $ch = $Subject[$i]
        if ($escaped) {
            [void]$sb.Append($ch)
            $escaped = $false
            continue
        }
        if ($ch -eq '\') {
            $escaped = $true
            continue
        }
        if ($ch -eq '"') {
            $inQuote = -not $inQuote
            continue
        }
        if ($ch -eq ',' -and -not $inQuote) {
            $parts.Add($sb.ToString())
            $sb.Length = 0
            continue
        }
        [void]$sb.Append($ch)
    }
    if ($sb.Length -gt 0) { $parts.Add($sb.ToString()) }
    foreach ($part in $parts) {
        $trimmed = $part.Trim()
        $eqIdx = $trimmed.IndexOf('=')
        if ($eqIdx -le 0) { continue }
        $k = $trimmed.Substring(0, $eqIdx).Trim().ToUpperInvariant()
        $v = $trimmed.Substring($eqIdx + 1).Trim()
        if (-not $map.ContainsKey($k)) {
            $map[$k] = [System.Collections.Generic.List[string]]::new()
        }
        $map[$k].Add($v)
    }
    return $map
}

function Get-LabSignerCommonName {
    param([string]$Subject)
    if ([string]::IsNullOrWhiteSpace($Subject)) { return "" }
    $attrs = Get-LabSubjectAttributes -Subject $Subject
    if ($attrs.ContainsKey("CN") -and $attrs["CN"].Count -eq 1) {
        return [string]$attrs["CN"][0]
    }
    return ""
}

function Test-LabExpectedPublisher {
    param([string]$Subject, [string[]]$ExpectedPublisherPatterns)
    if (-not $ExpectedPublisherPatterns -or $ExpectedPublisherPatterns.Count -eq 0) { return $true }
    if ([string]::IsNullOrWhiteSpace($Subject)) { return $false }
    $attrs = Get-LabSubjectAttributes -Subject $Subject
    $cn = Get-LabSignerCommonName -Subject $Subject
    foreach ($pat in $ExpectedPublisherPatterns) {
        if ([string]::IsNullOrWhiteSpace($pat)) { continue }
        if ($pat.StartsWith("DN:", [System.StringComparison]::OrdinalIgnoreCase)) {
            $clauses = $pat.Substring(3).Split(';') | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
            if ($clauses.Count -eq 0) { continue }
            $allMatch = $true
            foreach ($clause in $clauses) {
                $eqIdx = $clause.IndexOf('=')
                if ($eqIdx -le 0) { $allMatch = $false; break }
                $reqKey = $clause.Substring(0, $eqIdx).Trim().ToUpperInvariant()
                $reqVal = $clause.Substring($eqIdx + 1).Trim()
                if (-not $attrs.ContainsKey($reqKey) -or $attrs[$reqKey].Count -ne 1) {
                    $allMatch = $false; break
                }
                if ($attrs[$reqKey][0] -ine $reqVal) {
                    $allMatch = $false; break
                }
            }
            if ($allMatch) { return $true }
        } else {
            if ($cn -and ($cn -match $pat)) { return $true }
        }
    }
    return $false
}

function Test-DownloadedFileIntegrity {
    param(
        [string]$FilePath
    )
    if ([string]::IsNullOrWhiteSpace($FilePath) -or -not (Test-Path $FilePath -PathType Leaf)) {
        return $false
    }
    try {
        $fi = Get-Item -Path $FilePath -ErrorAction Stop
        if ($fi.Length -lt 4) { return $false }

        $ext = $fi.Extension.ToLowerInvariant()
        # 若文件名带 .downloading / .prefetching / .part 临时后缀，剥离后判断真实扩展名
        if ($ext -in @(".downloading", ".prefetching", ".part")) {
            $innerName = [System.IO.Path]::GetFileNameWithoutExtension($fi.Name)
            $ext = ([System.IO.Path]::GetExtension($innerName)).ToLowerInvariant()
        }

        if ($ext -notin @(".exe", ".zip", ".msi")) {
            return $true
        }

        $buf = New-Object byte[] 4
        $fs = [System.IO.File]::OpenRead($FilePath)
        try {
            $read = $fs.Read($buf, 0, 4)
        } finally {
            $fs.Close()
        }
        if ($read -lt 4) { return $false }

        if ($ext -eq ".exe") {
            return ($buf[0] -eq 0x4D -and $buf[1] -eq 0x5A) # MZ
        } elseif ($ext -eq ".zip") {
            return ($buf[0] -eq 0x50 -and $buf[1] -eq 0x4B) # PK
        } elseif ($ext -eq ".msi") {
            return ($buf[0] -eq 0xD0 -and $buf[1] -eq 0xCF -and $buf[2] -eq 0x11 -and $buf[3] -eq 0xE0)
        }
        return $true
    } catch {
        return $false
    }
}

function Get-LabFileVerification {
    param(
        [string]$FilePath,
        [int64]$MinSizeBytes = 0,
        [string]$ExpectedSha256 = "",
        [switch]$RequireValidSignature,
        [switch]$ComputeHash,
        [string[]]$ExpectedPublisherPatterns = @()
    )
    $result = [PSCustomObject]@{
        Valid = $false
        Reason = ""
        SizeBytes = [int64]0
        Sha256 = ""
        SignatureStatus = "NotChecked"
        Signer = ""
    }
    if ([string]::IsNullOrWhiteSpace($FilePath) -or -not (Test-Path $FilePath -PathType Leaf)) {
        $result.Reason = "文件不存在：$FilePath"
        return $result
    }
    try {
        $item = Get-Item -LiteralPath $FilePath -ErrorAction Stop
        $result.SizeBytes = [int64]$item.Length
        if ($item.Length -lt $MinSizeBytes) {
            $result.Reason = "文件大小 $($item.Length) 字节，低于最低要求 $MinSizeBytes 字节，疑似下载截断"
            return $result
        }
        if (-not (Test-DownloadedFileIntegrity -FilePath $FilePath)) {
            $result.Reason = "文件头校验失败，疑似校园网认证 HTML、错误页或损坏文件"
            return $result
        }
        $ext = $item.Extension.ToLowerInvariant()
        if ($ext -in @(".downloading", ".prefetching", ".part")) {
            $innerName = [System.IO.Path]::GetFileNameWithoutExtension($item.Name)
            $ext = ([System.IO.Path]::GetExtension($innerName)).ToLowerInvariant()
        }
        if ($ext -eq ".zip") {
            try {
                Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
                $archive = [System.IO.Compression.ZipFile]::OpenRead($FilePath)
                try {
                    if ($archive.Entries.Count -eq 0) {
                        $result.Reason = "ZIP 中央目录为空，疑似截断包"
                        return $result
                    }
                    # 读取每个条目的元数据；不解压，避免额外磁盘写入。
                    foreach ($entry in $archive.Entries) {
                        if ($entry.FullName.Length -gt 4096) {
                            $result.Reason = "ZIP 条目路径异常"
                            return $result
                        }
                    }
                } finally {
                    $archive.Dispose()
                }
            } catch {
                $result.Reason = "ZIP 完整性检查失败：$($_.Exception.Message)"
                return $result
            }
        }
        if ($ComputeHash -or -not [string]::IsNullOrWhiteSpace($ExpectedSha256)) {
            $result.Sha256 = (Get-FileHash -LiteralPath $FilePath -Algorithm SHA256 -ErrorAction Stop).Hash
            if (-not [string]::IsNullOrWhiteSpace($ExpectedSha256) -and $result.Sha256 -ine $ExpectedSha256.Trim()) {
                $result.Reason = "SHA256 不匹配，期望 $ExpectedSha256，实际 $($result.Sha256)"
                return $result
            }
        }
        if ($ext -eq ".exe") {
            try {
                $signature = Get-AuthenticodeSignature -LiteralPath $FilePath -ErrorAction Stop
                $result.SignatureStatus = [string]$signature.Status
                if ($signature.SignerCertificate) {
                    $result.Signer = [string]$signature.SignerCertificate.Subject
                }
                if ($RequireValidSignature -and $signature.Status -ne "Valid") {
                    $result.Reason = "Authenticode 签名状态为 $($signature.Status)，拒绝执行该安装包"
                    return $result
                }
                if ($ExpectedPublisherPatterns -and $ExpectedPublisherPatterns.Count -gt 0) {
                    if ($signature.Status -ne "Valid") {
                        $result.Reason = "要求校验发布者，但 Authenticode 签名状态为 $($signature.Status)，拒绝执行"
                        return $result
                    }
                    if (-not (Test-LabExpectedPublisher -Subject $result.Signer -ExpectedPublisherPatterns $ExpectedPublisherPatterns)) {
                        $result.Reason = "签名发布者不匹配：实际 [$($result.Signer)]，期望匹配 [$($ExpectedPublisherPatterns -join ' | ')]，拒绝执行"
                        return $result
                    }
                }
            } catch {
                $result.SignatureStatus = "CheckFailed"
                if ($RequireValidSignature) {
                    $result.Reason = "无法校验 Authenticode 签名：$($_.Exception.Message)"
                    return $result
                }
            }
        }
        $result.Valid = $true
        $result.Reason = "大小、文件头及适用校验通过"
        return $result
    } catch {
        $result.Reason = "文件校验异常：$($_.Exception.Message)"
        return $result
    }
}

# --- v5.2 弹性下载引擎 -------------------------------------------------------
# 候选源并发短超时探测排序 + 会话级熔断（同 host 连续失败 2 次降权到队尾，
# 全部熔断时仍尝试）+ .part 临时文件与 HTTP Range 续传（兼容旧 .downloading
# 迁移）+ 15 秒低于 5 KB/s 看门狗切源 + 可重试错误指数退避（2/4/8 秒 +
# 0~1.5 秒抖动），404/403/磁盘不足/校验失败快失败切源。下载状态同步写入
# $script:LabDownloadState 与 logs/download-status.json 供 Web 控制台读取。
function Get-LabDownloadLogsDir {
    param([string]$RootDir = "")
    if (-not [string]::IsNullOrWhiteSpace($RootDir)) { return (Join-Path $RootDir "logs") }
    try {
        if ($script:LabDownloadRootDir) { return (Join-Path ([string]$script:LabDownloadRootDir) "logs") }
    } catch {}
    try {
        if ($script:RootDir) { return (Join-Path ([string]$script:RootDir) "logs") }
    } catch {}
    if ($script:LabLogFile) {
        $parent = Split-Path -Parent ([string]$script:LabLogFile)
        if ($parent) { return $parent }
    }
    return $null
}

function Update-LabDownloadState {
    param([hashtable]$Fields)
    if (-not $script:LabDownloadState) {
        $script:LabDownloadState = [ordered]@{
            state = "idle"; source = ""; rateBps = [int64]0; retries = 0
            resume = $false; verified = $false; message = ""
            displayName = ""; bytes = [int64]0; updated = ""; pid = $PID
        }
    }
    foreach ($key in @($Fields.Keys)) { $script:LabDownloadState[$key] = $Fields[$key] }
    $script:LabDownloadState["updated"] = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    $script:LabDownloadState["pid"] = $PID
    # 尽量落盘供 Web 进程读取（下载通常在子进程里，脚本变量跨进程不可见）。
    try {
        $logsDir = Get-LabDownloadLogsDir
        if ($logsDir) {
            if (-not (Test-Path -LiteralPath $logsDir)) {
                New-Item -ItemType Directory -Path $logsDir -Force -ErrorAction Stop | Out-Null
            }
            $target = Join-Path $logsDir "download-status.json"
            $tmp = $target + ".tmp" + $PID
            $json = $script:LabDownloadState | ConvertTo-Json -Depth 4
            for ($i = 0; $i -lt 3; $i++) {
                try {
                    [System.IO.File]::WriteAllText($tmp, $json, (New-Object System.Text.UTF8Encoding($false)))
                    Move-Item -LiteralPath $tmp -Destination $target -Force -ErrorAction Stop
                    break
                } catch {
                    if ($i -lt 2) { Start-Sleep -Milliseconds 120 }
                }
            }
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        }
    } catch {}
}

function Get-LabDownloadHostKey {
    param([string]$Url)
    try {
        $uri = [System.Uri]$Url
        if ($uri.Host) { return $uri.Host.ToLowerInvariant() }
    } catch {}
    return ([string]$Url).ToLowerInvariant()
}

function Register-LabDownloadSourceResult {
    param([string]$Url, [bool]$Success, [string]$ErrorText = "")
    if (-not $script:LabDownloadCircuit) { $script:LabDownloadCircuit = @{} }
    $key = Get-LabDownloadHostKey -Url $Url
    $entry = $script:LabDownloadCircuit[$key]
    if (-not $entry) {
        $entry = @{ failures = 0; circuit = "closed"; lastError = ""; updated = "" }
        $script:LabDownloadCircuit[$key] = $entry
    }
    if ($Success) {
        $entry.failures = 0
        $entry.circuit = "closed"
        $entry.lastError = ""
    } else {
        $entry.failures = [int]$entry.failures + 1
        if ([int]$entry.failures -ge 2) { $entry.circuit = "open" }
        $entry.lastError = $ErrorText
    }
    $entry.updated = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    # 尽量落盘供 Web 进程读取熔断状态（下载通常在子进程里）。
    try {
        $logsDir = Get-LabDownloadLogsDir
        if ($logsDir) {
            if (-not (Test-Path -LiteralPath $logsDir)) {
                New-Item -ItemType Directory -Path $logsDir -Force -ErrorAction Stop | Out-Null
            }
            $target = Join-Path $logsDir "download-circuit.json"
            $tmp = $target + ".tmp" + $PID
            [System.IO.File]::WriteAllText($tmp,
                ($script:LabDownloadCircuit | ConvertTo-Json -Depth 4),
                (New-Object System.Text.UTF8Encoding($false)))
            Move-Item -LiteralPath $tmp -Destination $target -Force -ErrorAction Stop
        }
    } catch {}
    return $entry
}

function Get-LabDownloadCircuit {
    param([string]$Url = "", [string]$HostName = "")
    $key = if ($HostName) { $HostName.ToLowerInvariant() } else { Get-LabDownloadHostKey -Url $Url }
    if ($script:LabDownloadCircuit -and $script:LabDownloadCircuit.ContainsKey($key)) {
        $entry = $script:LabDownloadCircuit[$key]
        return [PSCustomObject]@{ circuit = [string]$entry.circuit; failures = [int]$entry.failures; host = $key }
    }
    return [PSCustomObject]@{ circuit = "closed"; failures = 0; host = $key }
}

function Get-LabDownloadBackoffSec {
    param([int]$RetryIndex)
    $bases = @(2.0, 4.0, 8.0)
    $idx = [math]::Min([math]::Max($RetryIndex, 0), 2)
    $jitter = (Get-Random -Minimum 0 -Maximum 1501) / 1000.0
    return [math]::Round($bases[$idx] + $jitter, 3)
}

function Get-LabDownloadFailureKind {
    # retry=退避后重试同源；fastfail/disk/slow/verify=立即切源；range=416 类续传冲突。
    param(
        [int]$HttpCode = 0,
        [int]$ExitCode = 0,
        [string]$Text = "",
        [string]$Engine = "",
        [switch]$VerifyFailed
    )
    if ($VerifyFailed) { return "verify" }
    if ($HttpCode -eq 416) { return "range" }
    if ($HttpCode -in @(404, 403, 401, 410)) { return "fastfail" }
    if ($HttpCode -in @(429, 502, 503, 504)) { return "retry" }
    if ($Text -match '(?i)too slow|speed.{0,20}below|lowest-speed|低速看门狗') { return "slow" }
    if ($Text -match '(?i)no space left|not enough space|disk (is )?full|磁盘空间不足|failed writing|error writing to file') { return "disk" }
    if ($Engine -eq "aria2") {
        if ($ExitCode -eq 5) { return "slow" }
        if ($ExitCode -eq 9) { return "disk" }
        if ($ExitCode -in @(3, 4)) { return "fastfail" }
        if ($ExitCode -eq 8) { return "range" }
    }
    if ($Engine -eq "curl") {
        if ($ExitCode -in @(33, 36)) { return "range" }
        if ($ExitCode -eq 23) { return "disk" }
        if ($ExitCode -in @(60, 51, 58, 59)) { return "fastfail" }
    }
    if ($Text -match '(?i)416|range not satisfiable|doesn.t seem to support byte ranges|cannot resume') { return "range" }
    if ($Text -match '(?i)timed out|timeout|connection (was )?reset|recv failure|empty reply|connection refused|could not resolve|network is unreachable') { return "retry" }
    if ($HttpCode -ge 500) { return "retry" }
    if ($HttpCode -ge 400) { return "fastfail" }
    return "retry"
}

function Get-LabDownloadSourceRanking {
    # 并发 HEAD 短超时探测（405/501 时 Range GET 兜底），按延迟排序；
    # 熔断源降权到队尾，全部熔断时仍保留排序尝试。探测失败不阻塞太久。
    param([string[]]$Urls, $Proxy, [int]$TimeoutMs = 2500)
    $items = [System.Collections.Generic.List[object]]::new()
    $index = 0
    foreach ($url in @($Urls)) {
        $circuit = Get-LabDownloadCircuit -Url $url
        $items.Add([PSCustomObject]@{
            Url = $url; Index = $index; LatencyMs = 9999; Reachable = $false
            StatusCode = 0; Circuit = $circuit.circuit; Failures = $circuit.failures
        })
        $index++
    }
    if ($items.Count -le 1) { return $items.ToArray() }
    $proxyUrl = ""
    $useProxy = $false
    if ($Proxy -and $Proxy.Enabled -and $Proxy.Url) { $proxyUrl = [string]$Proxy.Url; $useProxy = $true }
    $probeScript = {
        param($Url, $ProxyUrl, $UseProxy, $TimeoutMs)
        try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $code = 0
        $reachable = $false
        foreach ($method in @("HEAD", "RANGE")) {
            try {
                $req = [System.Net.HttpWebRequest]::Create($Url)
                if ($method -eq "HEAD") { $req.Method = "HEAD" }
                else { $req.Method = "GET"; $req.AddRange(0, 0) }
                $req.Timeout = $TimeoutMs
                $req.ReadWriteTimeout = $TimeoutMs
                $req.AllowAutoRedirect = $true
                $req.UserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) LabBoost/5.2"
                if ($UseProxy) { $req.Proxy = New-Object System.Net.WebProxy($ProxyUrl) }
                else { $req.Proxy = $null }
                $resp = $req.GetResponse()
                $code = [int]$resp.StatusCode
                $resp.Close()
            } catch {
                $code = 0
                try {
                    if ($_.Exception.Response) {
                        $code = [int]$_.Exception.Response.StatusCode
                        $_.Exception.Response.Close()
                    }
                } catch {}
            }
            if ($code -notin @(405, 501)) { break }
            if ($method -eq "RANGE") { break }
        }
        $sw.Stop()
        # 403/404 不应排在真正可下载的来源前。仍保留为后备候选。
        if ($code -ge 200 -and $code -lt 400) { $reachable = $true }
        return [PSCustomObject]@{
            Url = $Url; Reachable = $reachable; StatusCode = $code
            LatencyMs = if ($reachable) { [int]$sw.ElapsedMilliseconds } else { 9999 }
        }
    }
    $pool = $null
    try {
        $pool = [runspacefactory]::CreateRunspacePool(1, [math]::Min(8, $items.Count))
        $pool.Open()
        $jobs = @()
        foreach ($item in $items) {
            $ps = [powershell]::Create()
            $ps.RunspacePool = $pool
            [void]$ps.AddScript($probeScript).AddArgument($item.Url).AddArgument($proxyUrl).AddArgument($useProxy).AddArgument($TimeoutMs)
            $jobs += @{ PS = $ps; Handle = $ps.BeginInvoke(); Item = $item }
        }
        foreach ($job in $jobs) {
            try {
                $res = @($job.PS.EndInvoke($job.Handle)) | Select-Object -First 1
                if ($res) {
                    $job.Item.Reachable = [bool]$res.Reachable
                    $job.Item.LatencyMs = [int]$res.LatencyMs
                    $job.Item.StatusCode = [int]$res.StatusCode
                }
            } catch {}
            $job.PS.Dispose()
        }
    } catch {
        Write-LabLog "候选源探测异常，按原顺序尝试：$($_.Exception.Message)" "DEBUG"
    } finally {
        if ($pool) { try { $pool.Close(); $pool.Dispose() } catch {} }
    }
    $allOpen = (@($items | Where-Object { $_.Circuit -ne "open" }).Count -eq 0)
    $ranked = @($items | Sort-Object `
        @{ Expression = { if (-not $allOpen -and $_.Circuit -eq "open") { 1 } else { 0 } } }, `
        @{ Expression = { if ($_.Reachable) { 0 } else { 1 } } }, `
        LatencyMs, Index)
    return $ranked
}

function Invoke-LabHttpRangeDownload {
    # 无 curl/aria2 时的流式回退（替代旧 WebClient.DownloadFile：无续传、无看门狗）。
    # HttpWebRequest AddRange 续传；服务端忽略 Range 返回 200 时截断重下；
    # 15 秒窗口平均速率低于 5 KB/s 主动中止切源。
    param(
        [string]$Url,
        [string]$PartFile,
        $Proxy,
        [int]$TimeoutSec = 180,
        [string]$DisplayName = "文件"
    )
    $existing = [int64]0
    if (Test-Path -LiteralPath $PartFile -PathType Leaf) {
        try { $existing = [int64](Get-Item -LiteralPath $PartFile).Length } catch {}
    }
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $resp = $null
    $fs = $null
    try {
        $req = [System.Net.HttpWebRequest]::Create($Url)
        $req.Method = "GET"
        $req.Timeout = [math]::Min([math]::Max($TimeoutSec, 5), 30) * 1000
        $req.ReadWriteTimeout = 15000
        $req.AllowAutoRedirect = $true
        $req.UserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) LabBoost/5.2"
        if ($Proxy -and $Proxy.Enabled -and $Proxy.Url) {
            $req.Proxy = New-Object System.Net.WebProxy([string]$Proxy.Url)
        } else {
            $req.Proxy = $null
        }
        if ($existing -gt 0) { $req.AddRange($existing) }
        try {
            $resp = $req.GetResponse()
        } catch [System.Net.WebException] {
            $code = 0
            if ($_.Exception.Response) {
                $code = [int]$_.Exception.Response.StatusCode
                $_.Exception.Response.Close()
            }
            $msg = $_.Exception.Message
            return [PSCustomObject]@{
                Downloaded = $false; HttpCode = $code; ExitCode = 0; RateBps = [int64]0
                ErrorText = "HTTP $code $msg"
                Kind = (Get-LabDownloadFailureKind -HttpCode $code -Text $msg -Engine "http")
            }
        }
        $code = [int]$resp.StatusCode
        if ($code -notin @(200, 206)) {
            return [PSCustomObject]@{
                Downloaded = $false; HttpCode = $code; ExitCode = 0; RateBps = [int64]0
                ErrorText = "HTTP $code"
                Kind = (Get-LabDownloadFailureKind -HttpCode $code -Engine "http")
            }
        }
        $append = ($existing -gt 0 -and $code -eq 206)
        if ($existing -gt 0 -and $code -eq 200) {
            Write-LabLog "服务端忽略 Range（返回 200），[$DisplayName] 从头下载" "WARN"
            $existing = 0
        }
        $mode = if ($append) { [System.IO.FileMode]::Append } else { [System.IO.FileMode]::Create }
        $fs = New-Object System.IO.FileStream($PartFile, $mode, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        $stream = $resp.GetResponseStream()
        try { $stream.ReadTimeout = 15000 } catch {}
        $buffer = New-Object byte[] 262144
        $downloaded = [int64]0
        $windowStart = 0.0
        $windowBytes = [int64]0
        $lastStateAt = 0.0
        while ($true) {
            if ($sw.Elapsed.TotalSeconds -gt $TimeoutSec) {
                throw "下载超时（超过 $TimeoutSec 秒）"
            }
            $read = $stream.Read($buffer, 0, $buffer.Length)
            if ($read -le 0) { break }
            $fs.Write($buffer, 0, $read)
            $downloaded += $read
            $windowBytes += $read
            $elapsed = $sw.Elapsed.TotalSeconds
            $windowSec = $elapsed - $windowStart
            if ($windowSec -ge 15) {
                $windowRate = $windowBytes / $windowSec
                if ($windowRate -lt 5120) {
                    throw "低速看门狗：15 秒平均速率 $([int]$windowRate) B/s 低于 5120 B/s，中止切源"
                }
                $windowStart = $elapsed
                $windowBytes = [int64]0
            }
            if (($elapsed - $lastStateAt) -ge 2) {
                $lastStateAt = $elapsed
                $rate = if ($sw.Elapsed.TotalSeconds -gt 0) { [int64]($downloaded / $sw.Elapsed.TotalSeconds) } else { [int64]0 }
                Update-LabDownloadState -Fields @{
                    state = "downloading"; source = $Url; rateBps = $rate
                    resume = [bool]($existing -gt 0); bytes = [int64]($existing + $downloaded)
                    message = "HttpWebRequest 流式下载中"
                }
            }
        }
        $fs.Flush()
        $rateBps = if ($sw.Elapsed.TotalSeconds -gt 0) { [int64]($downloaded / $sw.Elapsed.TotalSeconds) } else { [int64]0 }
        return [PSCustomObject]@{
            Downloaded = $true; HttpCode = $code; ExitCode = 0; RateBps = $rateBps
            ErrorText = ""; Kind = ""
        }
    } catch {
        $msg = $_.Exception.Message
        $kind = Get-LabDownloadFailureKind -Text $msg -Engine "http"
        if ($msg -match '低速看门狗') { $kind = "slow" }
        return [PSCustomObject]@{
            Downloaded = $false; HttpCode = 0; ExitCode = 0; RateBps = [int64]0
            ErrorText = $msg; Kind = $kind
        }
    } finally {
        if ($fs) { try { $fs.Dispose() } catch {} }
        if ($resp) { try { $resp.Close() } catch {} }
        $sw.Stop()
    }
}

function Invoke-LabDownloadAttempt {
    param(
        [string]$Url,
        [string]$PartFile,
        $Proxy,
        [int]$TimeoutSec = 180,
        [int64]$MinSizeBytes = 0,
        [string]$DisplayName = "文件"
    )
    $beforeBytes = [int64]0
    if (Test-Path -LiteralPath $PartFile -PathType Leaf) {
        try { $beforeBytes = [int64](Get-Item -LiteralPath $PartFile).Length } catch {}
    }
    $curlExe = Join-Path $env:SystemRoot "System32\curl.exe"
    $hasCurl = Test-Path -LiteralPath $curlExe
    $hasAria2 = ($script:LabAria2Exe -and (Test-Path -LiteralPath $script:LabAria2Exe))
    $useProxy = [bool]($Proxy -and $Proxy.Enabled -and $Proxy.Url)
    # 直连时临时清除代理环境变量，防止 aria2/curl 自行读取死代理；结束后恢复。
    $savedEnv = @{}
    if (-not $useProxy) {
        foreach ($name in @("HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "http_proxy", "https_proxy", "all_proxy")) {
            $savedEnv[$name] = [System.Environment]::GetEnvironmentVariable($name, "Process")
            [System.Environment]::SetEnvironmentVariable($name, $null, "Process")
        }
    }
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        if ($hasAria2 -and $MinSizeBytes -ge 5000000) {
            $ariaArgs = @(
                "-x", "8", "-s", "8", "-k", "1M",
                "--continue=true", "--auto-file-renaming=false", "--allow-overwrite=true",
                "--connect-timeout=15", "--timeout=30", "--max-tries=1",
                "--lowest-speed-limit=5120",
                "--summary-interval=0", "--console-log-level=warn",
                "--user-agent=LabBoost/5.2",
                "-d", (Split-Path $PartFile -Parent), "-o", (Split-Path $PartFile -Leaf)
            )
            if ($useProxy) { $ariaArgs += @("--all-proxy=$($Proxy.Url)") }
            $ariaArgs += $Url
            $ariaOutput = & $script:LabAria2Exe @ariaArgs 2>&1
            $ariaExit = $LASTEXITCODE
            $ariaText = ($ariaOutput | ForEach-Object { [string]$_ }) -join "`n"
            if ($ariaText) {
                Write-LabLog "Aria2c 输出：$(($ariaText -split "`n" | Select-Object -Last 5) -join ' | ')" "DEBUG"
            }
            $afterBytes = [int64]0
            if (Test-Path -LiteralPath $PartFile -PathType Leaf) {
                try { $afterBytes = [int64](Get-Item -LiteralPath $PartFile).Length } catch {}
            }
            $delta = [math]::Max([int64]0, $afterBytes - $beforeBytes)
            $rate = if ($sw.Elapsed.TotalSeconds -gt 0) { [int64]($delta / $sw.Elapsed.TotalSeconds) } else { [int64]0 }
            if ($ariaExit -eq 0 -and (Test-Path -LiteralPath $PartFile -PathType Leaf)) {
                return [PSCustomObject]@{ Downloaded = $true; HttpCode = 0; ExitCode = 0; RateBps = $rate; ErrorText = ""; Kind = ""; Engine = "aria2" }
            }
            $errText = "Aria2c 退出码 $ariaExit $(($ariaText -split "`n" | Select-Object -Last 2) -join ' ')"
            return [PSCustomObject]@{
                Downloaded = $false; HttpCode = 0; ExitCode = [int]$ariaExit; RateBps = $rate
                ErrorText = $errText
                Kind = (Get-LabDownloadFailureKind -ExitCode ([int]$ariaExit) -Text $ariaText -Engine "aria2")
                Engine = "aria2"
            }
        }
        if ($hasCurl) {
            $curlArgs = @(
                "-L", "--fail", "--ssl-no-revoke",
                "--connect-timeout", "15",
                "--max-time", "$TimeoutSec",
                "--speed-limit", "5120", "--speed-time", "15",
                "-C", "-",
                "-A", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) LabBoost/5.2",
                "-sS", "-w", "`nLABBOOST_HTTP:%{http_code}|%{speed_download}|%{size_download}|%{url_effective}",
                "-o", $PartFile
            )
            if ($useProxy) { $curlArgs += @("--proxy", [string]$Proxy.Url) }
            else { $curlArgs += @("--noproxy", "*") }
            $curlArgs += $Url
            $curlOutput = & $curlExe @curlArgs 2>&1
            $exitCode = $LASTEXITCODE
            $curlText = ($curlOutput | ForEach-Object { [string]$_ }) -join "`n"
            if ($curlText) {
                Write-LabLog "curl 结果：$(($curlText -split "`n" | Select-Object -Last 5) -join ' | ')" "DEBUG"
            }
            $httpCode = 0
            $rate = [int64]0
            if ($curlText -match 'LABBOOST_HTTP:(\d+)\|([0-9.]+)\|') {
                $httpCode = [int]$Matches[1]
                $rate = [int64][double]$Matches[2]
            }
            if ($rate -le 0) {
                $afterBytes = [int64]0
                if (Test-Path -LiteralPath $PartFile -PathType Leaf) {
                    try { $afterBytes = [int64](Get-Item -LiteralPath $PartFile).Length } catch {}
                }
                $delta = [math]::Max([int64]0, $afterBytes - $beforeBytes)
                if ($sw.Elapsed.TotalSeconds -gt 0) { $rate = [int64]($delta / $sw.Elapsed.TotalSeconds) }
            }
            if ($exitCode -eq 0 -and (Test-Path -LiteralPath $PartFile -PathType Leaf)) {
                return [PSCustomObject]@{ Downloaded = $true; HttpCode = $httpCode; ExitCode = 0; RateBps = $rate; ErrorText = ""; Kind = ""; Engine = "curl" }
            }
            $errText = "curl 退出码 $exitCode HTTP $httpCode $(($curlText -split "`n" | Select-Object -Last 2) -join ' ')"
            return [PSCustomObject]@{
                Downloaded = $false; HttpCode = $httpCode; ExitCode = [int]$exitCode; RateBps = $rate
                ErrorText = $errText
                Kind = (Get-LabDownloadFailureKind -HttpCode $httpCode -ExitCode ([int]$exitCode) -Text $curlText -Engine "curl")
                Engine = "curl"
            }
        }
        $httpResult = Invoke-LabHttpRangeDownload -Url $Url -PartFile $PartFile -Proxy $Proxy `
            -TimeoutSec $TimeoutSec -DisplayName $DisplayName
        $httpResult | Add-Member -NotePropertyName Engine -NotePropertyValue "http" -Force
        return $httpResult
    } catch {
        $msg = $_.Exception.Message
        return [PSCustomObject]@{
            Downloaded = $false; HttpCode = 0; ExitCode = 0; RateBps = [int64]0
            ErrorText = $msg
            Kind = (Get-LabDownloadFailureKind -Text $msg)
            Engine = "unknown"
        }
    } finally {
        $sw.Stop()
        foreach ($name in @($savedEnv.Keys)) {
            [System.Environment]::SetEnvironmentVariable($name, $savedEnv[$name], "Process")
        }
    }
}

function Get-LabEffectiveDownloadProxy {
    # 优先代理感知（MirrorDetect 的 Get-LabProxyAwareness：模式/死代理/本地端口），
    # 其次旧 Get-LabProxyForDownload（SystemRepair 定义，WebUI 加载后会被增强版覆盖）。
    if (Get-Command "Get-LabProxyAwareness" -ErrorAction SilentlyContinue) {
        try { return (Get-LabProxyAwareness) } catch {}
    }
    if (Get-Command "Get-LabProxyForDownload" -ErrorAction SilentlyContinue) {
        try {
            $legacy = Get-LabProxyForDownload
            if ($script:LabProxyMode -eq "direct") {
                return [PSCustomObject]@{
                    Enabled = $false; Url = ""; Source = "直连（proxyMode=direct）"
                    Bypass = ""; PacUrl = [string]$legacy.PacUrl; Mode = "direct"
                }
            }
            return $legacy
        } catch {}
    }
    return [PSCustomObject]@{ Enabled = $false; Url = ""; Source = "直连"; Bypass = ""; PacUrl = ""; Mode = "auto" }
}

function Invoke-LabDownload {
    param(
        [string[]]$Urls,
        [string]$OutFile,
        [string]$DisplayName = "文件",
        [int64]$MinSizeBytes = 102400,
        [int]$TimeoutSec = 180,
        [int]$RetryCount = 2,
        [string]$ExpectedSha256 = "",
        [switch]$RequireValidSignature,
        [switch]$RefreshCache,
        [string[]]$ExpectedPublisherPatterns = @()
    )

    $forceRefresh = ($RefreshCache -or $script:LabRefreshCache)
    $errors = [System.Collections.Generic.List[string]]::new()
    $uniqueUrls = [System.Collections.Generic.List[string]]::new()
    $seenUrls = @{}
    foreach ($url in @($Urls)) {
        if ([string]::IsNullOrWhiteSpace($url)) { continue }
        $key = $url.Trim().ToLowerInvariant()
        if (-not $seenUrls.ContainsKey($key)) {
            $seenUrls[$key] = $true
            $uniqueUrls.Add($url.Trim())
        }
    }
    Update-LabDownloadState -Fields @{
        state = "probing"; source = ""; rateBps = [int64]0; retries = 0
        resume = $false; verified = $false; displayName = $DisplayName
        message = "准备下载 $DisplayName"
    }

    if (-not $forceRefresh -and (Test-Path $OutFile -PathType Leaf)) {
        $verify = Get-LabFileVerification -FilePath $OutFile -MinSizeBytes $MinSizeBytes -ExpectedSha256 $ExpectedSha256 -RequireValidSignature:$RequireValidSignature -ComputeHash -ExpectedPublisherPatterns $ExpectedPublisherPatterns
        if ($verify.Valid) {
            $sizeMB = [math]::Round($verify.SizeBytes / 1MB, 2)
            Write-LabLog "命中本地缓存 [$DisplayName] ($sizeMB MB，SHA256=$($verify.Sha256)，签名=$($verify.SignatureStatus))" "OK"
            $script:LabStats.CacheHits++
            $script:LabStats.LastDownloadErrors[$DisplayName] = ""
            Update-LabDownloadState -Fields @{
                state = "done"; source = "cache"; rateBps = [int64]0; retries = 0
                resume = $false; verified = $true; bytes = [int64]$verify.SizeBytes
                message = "命中本地缓存且校验通过"
            }
            return $true
        }
        $badPath = "$OutFile.bad." + (Get-Date -Format "yyyyMMddHHmmss")
        Write-LabLog "本地缓存 [$DisplayName] 校验失败：$($verify.Reason)。已隔离为 $badPath 并重新下载" "WARN"
        try { Move-Item -LiteralPath $OutFile -Destination $badPath -Force -ErrorAction Stop } catch {
            Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue
        }
    } elseif ($forceRefresh -and (Test-Path $OutFile)) {
        Write-LabLog "已启用强制刷新缓存，重新下载 [$DisplayName]" "INFO"
    }

    $parentDir = Split-Path $OutFile -Parent
    if (-not (Test-Path $parentDir)) {
        New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
    }
    # .part 临时文件；旧版 .downloading 残片迁移过来继续续传（保留较大的一份）。
    $tempFile = "$OutFile.part"
    $legacyFile = "$OutFile.downloading"
    try {
        if (Test-Path -LiteralPath $legacyFile -PathType Leaf) {
            $legacySize = [int64](Get-Item -LiteralPath $legacyFile).Length
            $partSize = [int64]0
            if (Test-Path -LiteralPath $tempFile -PathType Leaf) {
                $partSize = [int64](Get-Item -LiteralPath $tempFile).Length
            }
            if ($legacySize -gt $partSize) {
                Move-Item -LiteralPath $legacyFile -Destination $tempFile -Force -ErrorAction Stop
                if (Test-Path -LiteralPath "$legacyFile.aria2") {
                    Move-Item -LiteralPath "$legacyFile.aria2" -Destination "$tempFile.aria2" -Force -ErrorAction SilentlyContinue
                }
                Write-LabLog "旧 .downloading 残片（$legacySize 字节）已迁移为 .part，将尝试续传" "INFO"
            } else {
                Remove-Item -LiteralPath $legacyFile -Force -ErrorAction SilentlyContinue
                Remove-Item -LiteralPath "$legacyFile.aria2" -Force -ErrorAction SilentlyContinue
            }
        }
    } catch {
        Write-LabLog "迁移旧 .downloading 残片失败，将按现有 .part 继续：$($_.Exception.Message)" "WARN"
    }

    # 崩溃或断电可能只差最终改名。仅有精确内容哈希时才允许离线验收完整残片。
    if (-not $forceRefresh -and $ExpectedSha256 -match '\A[0-9a-f]{64}\z' -and
        (Test-Path -LiteralPath $tempFile -PathType Leaf) -and -not (Test-Path -LiteralPath "$tempFile.aria2") -and
        -not (Test-LabReparsePoint $tempFile) -and (Get-Item -LiteralPath $tempFile).Length -ge $MinSizeBytes) {
        $check = Get-LabFileVerification -FilePath $tempFile -MinSizeBytes $MinSizeBytes -ExpectedSha256 $ExpectedSha256 -ComputeHash -RequireValidSignature:$RequireValidSignature -ExpectedPublisherPatterns $ExpectedPublisherPatterns
        if ($check.Valid -and $check.Sha256 -eq $ExpectedSha256) {
            Move-Item -LiteralPath $tempFile -Destination $OutFile -ErrorAction Stop
            $script:LabStats.CacheHits++
            $script:LabStats.LastDownloadErrors[$DisplayName] = ""
            Update-LabDownloadState -Fields @{state="done";source="cache";resume=$true;verified=$true;bytes=$check.SizeBytes;message="已校验并恢复完整下载"}
            Write-LabLog "已恢复完整下载 [$DisplayName]，跳过联网" "OK"
            return $true
        }
    }
    if ($uniqueUrls.Count -eq 0) {
        $msg = "没有可用下载地址，且本地缓存不存在或校验失败"
        $script:LabStats.LastDownloadErrors[$DisplayName] = $msg
        Write-LabLog "下载失败 [$DisplayName]：$msg" "ERROR"
        Update-LabDownloadState -Fields @{ state = "failed"; verified = $false; message = $msg }
        return $false
    }

    $proxy = Get-LabEffectiveDownloadProxy
    if ($proxy -and $proxy.Enabled) {
        Write-LabLog "下载将使用代理 $($proxy.Url)（来源：$($proxy.Source)）" "INFO"
    } elseif ($proxy -and $proxy.PacUrl) {
        Write-LabLog "检测到 PAC 代理 $($proxy.PacUrl)，curl/Aria2 无法直接解析，将尝试直连" "WARN"
    } elseif ($proxy -and $proxy.Message) {
        Write-LabLog ([string]$proxy.Message) "INFO"
    }

    $ranking = @(Get-LabDownloadSourceRanking -Urls $uniqueUrls.ToArray() -Proxy $proxy)
    if ($ranking.Count -gt 1) {
        $rankText = ($ranking | ForEach-Object {
            "{0}({1}ms{2}{3})" -f (Get-LabDownloadHostKey -Url $_.Url), $_.LatencyMs,
                $(if ($_.Reachable) { "" } else { ",不可达" }),
                $(if ($_.Circuit -eq "open") { ",熔断" } else { "" })
        }) -join " > "
        Write-LabLog "候选源排序 [$DisplayName]：$rankText" "INFO"
    }
    $maxAttempts = [math]::Max(1, $RetryCount)
    $totalRetries = 0

    foreach ($source in $ranking) {
        $url = [string]$source.Url
        $attempt = 0
        $rangeRetried = $false
        while ($attempt -lt $maxAttempts) {
            $attempt++
            $partBytes = [int64]0
            if (Test-Path -LiteralPath $tempFile -PathType Leaf) {
                try { $partBytes = [int64](Get-Item -LiteralPath $tempFile).Length } catch {}
            }
            $resume = ($partBytes -gt 0)
            Write-LabLog "正在下载 [$DisplayName]（尝试 $attempt/$maxAttempts$(if ($resume) { "，续传 $partBytes 字节" })）：$url" "INFO"
            Update-LabDownloadState -Fields @{
                state = "downloading"; source = $url; retries = $totalRetries
                resume = $resume; verified = $false; bytes = $partBytes
                message = "下载中（尝试 $attempt/$maxAttempts）"
            }
            $result = Invoke-LabDownloadAttempt -Url $url -PartFile $tempFile -Proxy $proxy `
                -TimeoutSec $TimeoutSec -MinSizeBytes $MinSizeBytes -DisplayName $DisplayName

            if ($result.Downloaded -and (Test-Path -LiteralPath $tempFile -PathType Leaf)) {
                Update-LabDownloadState -Fields @{
                    state = "verifying"; source = $url; rateBps = [int64]$result.RateBps
                    retries = $totalRetries; resume = $resume; message = "下载完成，校验中"
                }
                $verify = Get-LabFileVerification -FilePath $tempFile -MinSizeBytes $MinSizeBytes -ExpectedSha256 $ExpectedSha256 -RequireValidSignature:$RequireValidSignature -ComputeHash -ExpectedPublisherPatterns $ExpectedPublisherPatterns
                if ($verify.Valid) {
                    Move-Item -LiteralPath $tempFile -Destination $OutFile -Force -ErrorAction Stop
                    Remove-Item -LiteralPath "$tempFile.aria2" -Force -ErrorAction SilentlyContinue
                    try { Unblock-File -LiteralPath $OutFile -ErrorAction SilentlyContinue } catch {}
                    [void](Register-LabDownloadSourceResult -Url $url -Success $true)
                    $sizeMB = [math]::Round($verify.SizeBytes / 1MB, 2)
                    Write-LabLog "下载完成 [$DisplayName]：$sizeMB MB，SHA256=$($verify.Sha256)，签名=$($verify.SignatureStatus)" "OK"
                    $script:LabStats.DownloadsDone++
                    $script:LabStats.LastDownloadErrors[$DisplayName] = ""
                    Update-LabDownloadState -Fields @{
                        state = "done"; source = $url; rateBps = [int64]$result.RateBps
                        retries = $totalRetries; resume = $resume; verified = $true
                        bytes = [int64]$verify.SizeBytes; message = "下载完成且校验通过（$($result.Engine)）"
                    }
                    return $true
                }
                # SHA256/签名/文件头校验失败：删 .part 快失败切源，绝不保留坏残片续传。
                $errText = "下载后校验失败：$($verify.Reason)"
                $errors.Add("$url 第 $attempt 次：$errText")
                Write-LabLog "下载尝试失败 [$DisplayName]：$errText（删除 .part 并切换源）" "WARN"
                Remove-Item -LiteralPath $tempFile -Force -ErrorAction SilentlyContinue
                Remove-Item -LiteralPath "$tempFile.aria2" -Force -ErrorAction SilentlyContinue
                [void](Register-LabDownloadSourceResult -Url $url -Success $false -ErrorText $errText)
                $totalRetries++
                Update-LabDownloadState -Fields @{
                    state = "switching"; source = $url; retries = $totalRetries
                    verified = $false; message = $errText
                }
                break
            }

            $kind = [string]$result.Kind
            $errText = [string]$result.ErrorText
            if ([string]::IsNullOrWhiteSpace($errText)) { $errText = "下载器未生成临时文件" }

            if ($kind -eq "range" -and -not $rangeRetried) {
                # 416/不支持续传：先看 .part 是否其实已完整，完整则直接验收；
                # 否则删残片同源从头重试一次（不消耗重试次数）。
                $rangeRetried = $true
                if (Test-Path -LiteralPath $tempFile -PathType Leaf) {
                    $verify = Get-LabFileVerification -FilePath $tempFile -MinSizeBytes $MinSizeBytes -ExpectedSha256 $ExpectedSha256 -RequireValidSignature:$RequireValidSignature -ComputeHash -ExpectedPublisherPatterns $ExpectedPublisherPatterns
                    if ($verify.Valid) {
                        Move-Item -LiteralPath $tempFile -Destination $OutFile -Force -ErrorAction Stop
                        Remove-Item -LiteralPath "$tempFile.aria2" -Force -ErrorAction SilentlyContinue
                        try { Unblock-File -LiteralPath $OutFile -ErrorAction SilentlyContinue } catch {}
                        [void](Register-LabDownloadSourceResult -Url $url -Success $true)
                        Write-LabLog "续传返回 416 且本地 .part 已完整校验通过 [$DisplayName]" "OK"
                        $script:LabStats.DownloadsDone++
                        $script:LabStats.LastDownloadErrors[$DisplayName] = ""
                        Update-LabDownloadState -Fields @{
                            state = "done"; source = $url; rateBps = [int64]$result.RateBps
                            retries = $totalRetries; resume = $true; verified = $true
                            bytes = [int64]$verify.SizeBytes; message = "416 后确认本地文件已完整且校验通过"
                        }
                        return $true
                    }
                    Remove-Item -LiteralPath $tempFile -Force -ErrorAction SilentlyContinue
                    Remove-Item -LiteralPath "$tempFile.aria2" -Force -ErrorAction SilentlyContinue
                }
                Write-LabLog "续传冲突（416/服务端不支持 Range），删除残片同源从头重试：$url" "WARN"
                $attempt--
                continue
            }

            $errors.Add("$url 第 $attempt 次：$errText")
            [void](Register-LabDownloadSourceResult -Url $url -Success $false -ErrorText $errText)
            $totalRetries++
            if ($kind -in @("fastfail", "disk", "slow", "verify")) {
                Write-LabLog "下载尝试失败 [$DisplayName]：$errText（$kind，快失败切换源）" "WARN"
                Update-LabDownloadState -Fields @{
                    state = "switching"; source = $url; rateBps = [int64]$result.RateBps
                    retries = $totalRetries; resume = $resume; verified = $false; message = $errText
                }
                break
            }
            Write-LabLog "下载尝试失败 [$DisplayName]：$errText" "WARN"
            if ($attempt -lt $maxAttempts) {
                $backoff = Get-LabDownloadBackoffSec -RetryIndex ($attempt - 1)
                Write-LabLog "可重试错误，退避 $backoff 秒后重试同源" "INFO"
                Update-LabDownloadState -Fields @{
                    state = "retrying"; source = $url; rateBps = [int64]$result.RateBps
                    retries = $totalRetries; resume = $resume; verified = $false
                    message = "$errText；退避 $backoff 秒"
                }
                Start-Sleep -Milliseconds ([int]($backoff * 1000))
            }
        }
        Write-LabLog "当前源不可用，切换下一个备用源：$DisplayName" "WARN"
    }

    $summary = $errors -join " | "
    $script:LabStats.LastDownloadErrors[$DisplayName] = $summary
    Write-LabLog "所有下载源均失败 [$DisplayName]：$summary" "ERROR"
    Update-LabDownloadState -Fields @{
        state = "failed"; retries = $totalRetries; verified = $false
        message = "所有下载源均失败：$summary"
    }
    return $false
}

function Get-HttpJson {
    param(
        [string]$Url,
        [int]$TimeoutSec = 10
    )
    try {
        return Invoke-RestMethod -Uri $Url -TimeoutSec $TimeoutSec -Headers @{ "User-Agent" = "LabBoost/4.4" } -ErrorAction Stop
    } catch {
        Write-LabLog "HTTP JSON 请求失败 $Url：$($_.Exception.Message)" "DEBUG"
        return $null
    }
}

function Get-HttpText {
    param(
        [string]$Url,
        [int]$TimeoutSec = 10
    )
    try {
        $resp = Invoke-WebRequest -Uri $Url -TimeoutSec $TimeoutSec -UseBasicParsing -Headers @{ "User-Agent" = "LabBoost/4.4" } -ErrorAction Stop
        return $resp.Content
    } catch {
        Write-LabLog "HTTP 文本请求失败 $Url：$($_.Exception.Message)" "DEBUG"
        return $null
    }
}

function Show-LabSummary {
    $elapsed = (Get-Date) - $script:LabStats.StartTime
    $elapsedStr = "{0:mm}分{0:ss}秒" -f $elapsed
    $mirrorMode = if ($script:LabStats.UseDomesticMirror) { "国内高速镜像源" } else { "官方直连" }
    $dnsText = if ($script:LabStats.BestDnsServers.Count -gt 0) {
        "$($script:LabStats.BestDnsName) [$($script:LabStats.BestDnsServers -join ', ')]"
    } else {
        $script:LabStats.BestDnsName
    }

    $summaryLines = [System.Collections.Generic.List[string]]::new()
    $summaryLines.Add("")
    $summaryLines.Add("  ══════════════════════════════════════════════════════════════════════")
    $summaryLines.Add("                     LabBoost 机房武装完成报告 ")
    $summaryLines.Add("  ──────────────────────────────────────────────────────────────────────")
    $summaryLines.Add("   总计耗时   : $elapsedStr")
    $summaryLines.Add("   下载线路   : $mirrorMode")
    $summaryLines.Add("   DNS 优选   : $dnsText")
    $summaryLines.Add("   缓存加速   : 命中 $($script:LabStats.CacheHits) 个离线缓存包 | 新下载 $($script:LabStats.DownloadsDone) 个安装包")
    $summaryLines.Add("   软件与组件 : 新装 $($script:LabStats.InstalledItems.Count) 项 | 跳过 $($script:LabStats.SkippedItems.Count) 项 | 失败/残留 $($script:LabStats.FailedItems.Count) 项")
    $summaryLines.Add("   底层优化   : 已记录 $($script:LabStats.OptimizationsDone.Count) 项")
    $summaryLines.Add("   舒适度调优 : 已记录 $($script:LabStats.ComfortTweaksDone.Count) 项")
    $summaryLines.Add("   流氓净化   : 已验证清理 $($script:LabStats.BloatwarePurgedCount) 项 | 仍有残留 $($script:LabStats.BloatwareResidualCount) 项")
    if ($script:LabStats.DiskFreedMB -gt 0) {
        $summaryLines.Add("   空间释放   : 本次共释放约 $([math]::Round($script:LabStats.DiskFreedMB, 1)) MB")
    }
    $summaryLines.Add("  ══════════════════════════════════════════════════════════════════════")

    if ($script:LabStats.StepResults.Count -gt 0 -or $script:LabStats.ExpectedSteps.Count -gt 0) {
        $summaryLines.Add("")
        $summaryLines.Add("  [步骤结果]")
        foreach ($step in $script:LabStats.StepResults) {
            $summaryLines.Add("   - [$(ConvertTo-LabStatusText $step.Status)] $($step.Name)：$($step.Reason)")
        }
        $doneNames = @($script:LabStats.StepResults | ForEach-Object { $_.Name })
        foreach ($name in $script:LabStats.ExpectedSteps) {
            if ($doneNames -notcontains $name) {
                $summaryLines.Add("   - [未执行] $name：流程未到达该步骤或已取消")
            }
        }
    }

    if ($script:LabStats.ItemResults.Count -gt 0) {
        $summaryLines.Add("")
        $summaryLines.Add("  [逐项结果]")
        foreach ($item in $script:LabStats.ItemResults) {
            $summaryLines.Add("   - [$(ConvertTo-LabStatusText $item.Status)] [$($item.Category)] $($item.Name)：$($item.Reason)")
        }
    }

    if ($script:LabStats.ResidualItems.Count -gt 0) {
        $summaryLines.Add("")
        $summaryLines.Add("  [流氓清理残留清单]")
        foreach ($item in $script:LabStats.ResidualItems) {
            $summaryLines.Add("   - [$($item.Type)] $($item.Name)：$($item.Reason) $($item.Detail)")
        }
    }

    if ($script:LabStats.NetworkComparison) {
        $nc = $script:LabStats.NetworkComparison
        $summaryLines.Add("")
        $summaryLines.Add("  [网络修复前后对比]")
        $summaryLines.Add("   - 在线：$($nc.OnlineBefore) -> $($nc.OnlineAfter)；认证疑似：$($nc.CaptiveBefore) -> $($nc.CaptiveAfter)")
        $summaryLines.Add("   - DNS：[$($nc.DnsBefore)] -> [$($nc.DnsAfter)]；延迟 $($nc.DnsLatencyBefore)ms -> $($nc.DnsLatencyAfter)ms")
    }

    if ($script:LabLogFile) {
        $summaryLines.Add("")
        $summaryLines.Add("  详细运行日志: $script:LabLogFile")
    }
    if ($script:LabStats.ReportFiles -and $script:LabStats.ReportFiles.Count -gt 0) {
        $summaryLines.Add("  诊断报告: $($script:LabStats.ReportFiles -join '；')")
    }

    foreach ($line in $summaryLines) {
        Write-Host $line
        if ($script:LabLogFile) {
            try {
                [System.IO.File]::AppendAllText($script:LabLogFile, $line + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
            } catch {}
        }
    }

    # v4.4：末尾打印运行前后对比卡片 + 回滚/重试命令（同时写入日志）。
    Write-Host ""
    Show-LabComparisonCard
    $commandLines = [System.Collections.Generic.List[string]]::new()
    $backupDir = ""
    try { $backupDir = [string]$script:LabStats.BackupDir } catch {}
    if ([string]::IsNullOrWhiteSpace($backupDir)) {
        try { $backupDir = [string]$script:LabBackupDirectory } catch {}
    }
    if (-not [string]::IsNullOrWhiteSpace($backupDir) -and (Test-Path -LiteralPath $backupDir -PathType Container)) {
        $commandLines.Add("  回滚命令: .\app\LabBoost.ps1 -RestoreBackup `"$backupDir`"")
    }
    $retryCommand = ""
    try { $retryCommand = [string]$script:LabStats.RetryCommand } catch {}
    if ([string]::IsNullOrWhiteSpace($retryCommand)) { $retryCommand = '.\app\LabBoost.ps1 -RetryCenter' }
    $commandLines.Add("  重试命令: $retryCommand")
    foreach ($line in $commandLines) {
        $sep = $line.IndexOf(": ")
        if ($sep -gt 0) {
            Write-LabColorText -Text $line.Substring(0, $sep + 2) -AnsiColor $script:LabAnsiColdGray -FallbackColor "Gray" -NoNewline
            Write-LabColorText -Text $line.Substring($sep + 2) -AnsiColor $script:LabAnsiIceBlue -FallbackColor "Cyan"
        } else {
            Write-Host $line
        }
        if ($script:LabLogFile) {
            try {
                [System.IO.File]::AppendAllText($script:LabLogFile, $line + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
            } catch {}
        }
    }
}
