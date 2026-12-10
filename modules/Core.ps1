# ==============================================================================
# LabBoost Core Module v4.3 - 核心工具函数、极客UI渲染、日志、可靠下载与缓存管理
# 兼容 Windows PowerShell 5.1 & PowerShell 7+
# ==============================================================================

$script:LabLogFile = $null
$script:LabAria2Exe = $null
$script:LabRefreshCache = $false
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
function Write-LabSectionBox {
    param([string]$Title, [string[]]$Lines)
    Write-Host ("  ┌─ " + $Title) -ForegroundColor DarkGray
    foreach ($line in $Lines) { Write-Host ("  │ " + $line) -ForegroundColor Gray }
    Write-Host "  └─" -ForegroundColor DarkGray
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
    Write-Host "  ┌──────────────────────────────────────────────────────────────┐" -ForegroundColor DarkGray
    Write-Host ("  │ LabBoost v$Version | $osName (Build $osBuild) | 权限: $adminText | 缓存: $cacheCount 个") -ForegroundColor Gray
    Write-Host "  │ 机房可靠性 / 系统修复 / 安全优化（首次使用建议先 -DryRun）" -ForegroundColor DarkGray
    Write-Host "  └──────────────────────────────────────────────────────────────┘" -ForegroundColor DarkGray
}

function Format-DisplayPadRight {
    param(
        [string]$Text,
        [int]$TargetWidth
    )
    if ($null -eq $Text) { $Text = "" }
    $w = 0
    foreach ($ch in $Text.ToCharArray()) {
        if ([int]$ch -gt 0x7F) { $w += 2 } else { $w += 1 }
    }
    $pad = $TargetWidth - $w
    if ($pad -gt 0) { return $Text + (" " * $pad) }
    return $Text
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
        $req.UserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) LabBoost/4.3"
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

function Get-LabSignerCommonName {
    param([string]$Subject)
    if ([string]::IsNullOrWhiteSpace($Subject)) { return "" }
    $m = [regex]::Match($Subject, '(?:^|,\s*)CN=([^,]+)')
    if ($m.Success) { return $m.Groups[1].Value.Trim().Trim('"') }
    return $Subject.Trim()
}

function Test-LabExpectedPublisher {
    param([string]$Subject, [string[]]$ExpectedPublisherPatterns)
    if (-not $ExpectedPublisherPatterns -or $ExpectedPublisherPatterns.Count -eq 0) { return $true }
    if ([string]::IsNullOrWhiteSpace($Subject)) { return $false }
    $cn = Get-LabSignerCommonName -Subject $Subject
    foreach ($pat in $ExpectedPublisherPatterns) {
        if ($cn -match $pat -or $Subject -match $pat) { return $true }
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
        # 若文件名带 .downloading / .prefetching 临时后缀，剥离后判断真实扩展名
        if ($ext -in @(".downloading", ".prefetching")) {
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
        if ($ext -in @(".downloading", ".prefetching")) {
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

    if (-not $forceRefresh -and (Test-Path $OutFile -PathType Leaf)) {
        $verify = Get-LabFileVerification -FilePath $OutFile -MinSizeBytes $MinSizeBytes -ExpectedSha256 $ExpectedSha256 -RequireValidSignature:$RequireValidSignature -ComputeHash -ExpectedPublisherPatterns $ExpectedPublisherPatterns
        if ($verify.Valid) {
            $sizeMB = [math]::Round($verify.SizeBytes / 1MB, 2)
            Write-LabLog "命中本地缓存 [$DisplayName] ($sizeMB MB，SHA256=$($verify.Sha256)，签名=$($verify.SignatureStatus))" "OK"
            $script:LabStats.CacheHits++
            $script:LabStats.LastDownloadErrors[$DisplayName] = ""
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

    if ($uniqueUrls.Count -eq 0) {
        $msg = "没有可用下载地址，且本地缓存不存在或校验失败"
        $script:LabStats.LastDownloadErrors[$DisplayName] = $msg
        Write-LabLog "下载失败 [$DisplayName]：$msg" "ERROR"
        return $false
    }

    $parentDir = Split-Path $OutFile -Parent
    if (-not (Test-Path $parentDir)) {
        New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
    }
    $tempFile = "$OutFile.downloading"
    $curlExe = Join-Path $env:SystemRoot "System32\curl.exe"
    $hasCurl = Test-Path $curlExe
    $hasAria2 = ($script:LabAria2Exe -and (Test-Path $script:LabAria2Exe))
    $proxy = $null
    if (Get-Command "Get-LabProxyForDownload" -ErrorAction SilentlyContinue) {
        $proxy = Get-LabProxyForDownload
    }
    if ($proxy -and $proxy.Enabled) {
        Write-LabLog "下载将使用代理 $($proxy.Url)（来源：$($proxy.Source)）" "INFO"
    } elseif ($proxy -and $proxy.PacUrl) {
        Write-LabLog "检测到 PAC 代理 $($proxy.PacUrl)，curl/Aria2 无法直接解析，将尝试直连" "WARN"
    }

    foreach ($url in $uniqueUrls) {
        for ($attempt = 1; $attempt -le [math]::Max(1, $RetryCount); $attempt++) {
            $engineTag = if ($hasAria2 -and $MinSizeBytes -ge 5000000) { "Aria2c" } elseif ($hasCurl) { "curl" } else { "WebClient" }
            Write-LabLog "正在下载 [$DisplayName] ($engineTag，尝试 $attempt/$RetryCount)：$url" "INFO"
            $attemptErrors = [System.Collections.Generic.List[string]]::new()
            try {
                $downloaded = $false
                if ($hasAria2 -and $MinSizeBytes -ge 5000000) {
                    $ariaOutName = Split-Path $tempFile -Leaf
                    $ariaDir = Split-Path $tempFile -Parent
                    $ariaArgs = @(
                        "-x", "8", "-s", "8", "-k", "1M",
                        "--continue=true", "--auto-file-renaming=false", "--allow-overwrite=true",
                        "--connect-timeout=15", "--timeout=60", "--max-tries=2",
                        "--summary-interval=0", "--console-log-level=warn",
                        "--user-agent=LabBoost/4.3",
                        "-d", $ariaDir, "-o", $ariaOutName
                    )
                    if ($proxy -and $proxy.Enabled) { $ariaArgs += @("--all-proxy=$($proxy.Url)") }
                    $ariaArgs += $url
                    $ariaOutput = & $script:LabAria2Exe @ariaArgs 2>&1
                    $ariaExit = $LASTEXITCODE
                    if ($ariaOutput) {
                        Write-LabLog "Aria2c 输出：$(($ariaOutput | Select-Object -Last 5) -join ' | ')" "DEBUG"
                    }
                    if ($ariaExit -eq 0 -and (Test-Path $tempFile)) {
                        $downloaded = $true
                    } else {
                        $attemptErrors.Add("Aria2c 退出码 $ariaExit")
                        # 保留 .downloading 与 .aria2 以便续传；只有校验失败时才删除。
                    }
                }

                if (-not $downloaded -and $hasCurl) {
                    $curlArgs = @(
                        "-L", "--fail", "--ssl-no-revoke",
                        "--connect-timeout", "15",
                        "--max-time", "$TimeoutSec",
                        "--speed-limit", "10240", "--speed-time", "30",
                        "--retry", "2", "--retry-delay", "2", "--retry-all-errors",
                        "-C", "-",
                        "-A", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) LabBoost/4.3",
                        "-sS", "-w", "`nLABBOOST_HTTP:%{http_code}|%{content_type}|%{size_download}|%{url_effective}",
                        "-o", $tempFile
                    )
                    if ($proxy -and $proxy.Enabled) { $curlArgs += @("--proxy", $proxy.Url) }
                    $curlArgs += $url
                    $curlOutput = & $curlExe @curlArgs 2>&1
                    $exitCode = $LASTEXITCODE
                    $curlText = ($curlOutput | ForEach-Object { [string]$_ }) -join "`n"
                    if ($curlText) {
                        Write-LabLog "curl 结果：$(($curlText -split "`n" | Select-Object -Last 5) -join ' | ')" "DEBUG"
                    }
                    if ($exitCode -ne 0) {
                        $attemptErrors.Add("curl 退出码 $exitCode：$(($curlText -split "`n" | Select-Object -Last 2) -join ' ')")
                        # 416/33/36 常表示服务器不支持续传或本地残片大于远端文件，此时删除残片重试一次。
                        if ($exitCode -in @(33, 36) -or $curlText -match '416|range') {
                            Remove-Item -LiteralPath $tempFile -Force -ErrorAction SilentlyContinue
                            $fallbackArgs = @($curlArgs | Where-Object { $_ -notin @("-C", "-") })
                            $fallbackOutput = & $curlExe @fallbackArgs 2>&1
                            $exitCode = $LASTEXITCODE
                            if ($exitCode -ne 0) {
                                $attemptErrors.Add("curl 无续传重试退出码 $exitCode")
                            }
                        }
                    }
                    if ($exitCode -eq 0 -and (Test-Path $tempFile)) {
                        $downloaded = $true
                    }
                } elseif (-not $downloaded) {
                    $wc = New-Object System.Net.WebClient
                    try {
                        $wc.Headers.Add("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) LabBoost/4.3")
                        if ($proxy -and $proxy.Enabled) {
                            $wc.Proxy = New-Object System.Net.WebProxy($proxy.Url)
                        }
                        $wc.DownloadFile($url, $tempFile)
                        $downloaded = $true
                    } finally {
                        $wc.Dispose()
                    }
                }

                if ($downloaded -and (Test-Path $tempFile -PathType Leaf)) {
                    $verify = Get-LabFileVerification -FilePath $tempFile -MinSizeBytes $MinSizeBytes -ExpectedSha256 $ExpectedSha256 -RequireValidSignature:$RequireValidSignature -ComputeHash -ExpectedPublisherPatterns $ExpectedPublisherPatterns
                    if ($verify.Valid) {
                        Move-Item -LiteralPath $tempFile -Destination $OutFile -Force -ErrorAction Stop
                        if (Test-Path "$tempFile.aria2") { Remove-Item -LiteralPath "$tempFile.aria2" -Force -ErrorAction SilentlyContinue }
                        try { Unblock-File -LiteralPath $OutFile -ErrorAction SilentlyContinue } catch {}
                        $sizeMB = [math]::Round($verify.SizeBytes / 1MB, 2)
                        Write-LabLog "下载完成 [$DisplayName]：$sizeMB MB，SHA256=$($verify.Sha256)，签名=$($verify.SignatureStatus)" "OK"
                        $script:LabStats.DownloadsDone++
                        $script:LabStats.LastDownloadErrors[$DisplayName] = ""
                        return $true
                    }
                    $attemptErrors.Add("下载后校验失败：$($verify.Reason)")
                    Remove-Item -LiteralPath $tempFile -Force -ErrorAction SilentlyContinue
                    Remove-Item -LiteralPath "$tempFile.aria2" -Force -ErrorAction SilentlyContinue
                } elseif ($attemptErrors.Count -eq 0) {
                    $attemptErrors.Add("下载器未生成临时文件")
                }
            } catch {
                $attemptErrors.Add($_.Exception.Message)
            }

            $errorText = $attemptErrors -join "；"
            $errors.Add("$url 第 $attempt 次：$errorText")
            Write-LabLog "下载尝试失败 [$DisplayName]：$errorText" "WARN"
            if ($attempt -lt $RetryCount) {
                Start-Sleep -Seconds ([math]::Min(10, 2 * $attempt))
            }
        }
        Write-LabLog "当前源不可用，切换下一个备用源：$DisplayName" "WARN"
    }

    $summary = $errors -join " | "
    $script:LabStats.LastDownloadErrors[$DisplayName] = $summary
    Write-LabLog "所有下载源均失败 [$DisplayName]：$summary" "ERROR"
    return $false
}

function Get-HttpJson {
    param(
        [string]$Url,
        [int]$TimeoutSec = 10
    )
    try {
        return Invoke-RestMethod -Uri $Url -TimeoutSec $TimeoutSec -Headers @{ "User-Agent" = "LabBoost/4.3" } -ErrorAction Stop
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
        $resp = Invoke-WebRequest -Uri $Url -TimeoutSec $TimeoutSec -UseBasicParsing -Headers @{ "User-Agent" = "LabBoost/4.3" } -ErrorAction Stop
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
}
